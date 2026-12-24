import Foundation
import Testing
@testable import RemixCore

@Suite("AutoMix • Análise da biblioteca")
struct AutoMixBibliotecaTests {
    @Test("O resultado da análise acompanha o ID da faixa e preserva importações, nome, plano e opções")
    func edicoesDuranteAnalise() async throws {
        let raiz = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let sets = RepositorioDeSetsEmDisco(raiz: raiz)
        let set = try await sets.criar(nome: "Original")
        let audio = raiz.appending(path: "teste.wav")
        try Data([1, 2]).write(to: audio)
        let inicio = try await sets.importarAudio(audio, em: set.id)
        let faixa = try #require(inicio.library.first)
        let analise = try makeSyntheticAnalysis(file: faixa.relativePath, bpm: 125.456, key: MusicalKey.parse("8A"), lufs: -13.678)
        let resultados = [faixa.id: analise, "removida": analise]

        let importado = try await sets.importarAudio(audio, em: set.id, sourceRemixID: "remix")
        let nova = try #require(importado.library.last)
        let entrada = try TrackEntry(id: "t1", file: faixa.relativePath, bpm: 125, key: "8A", lufs: -12, cueIn: 0, cueOut: 64)
        let plano = MixPlan(tracks: [entrada], transitions: [])
        try await sets.atualizar(set.id) {
            $0.nome = "Renomeado"
            $0.direcao = "Encerrar no pico"
            $0.plan = plano
            $0.library.reverse()
            $0.library[1].remixBrief = "Versão longa"
        }
        try await sets.atualizar(set.id) { $0.aplicarAnalises(resultados) }

        let salvo = try await sets.carregar(set.id)
        #expect(salvo.nome == "Renomeado" && salvo.direcao == "Encerrar no pico")
        #expect(salvo.plan == plano)
        #expect(salvo.library.map(\.id) == [nova.id, faixa.id])
        #expect(salvo.library.first == nova)
        let medida = try #require(salvo.library.last)
        #expect(medida.remixBrief == "Versão longa")
        #expect(medida.bpm == 125.46 && medida.lufs == -13.68)
        #expect(medida.key == "8A" && medida.durationS == analise.duration)
        #expect(medida.analysisRelativePath == "analises/\(faixa.id).analysis.json")
    }

    /// Três faixas importadas e um set montado com elas, na ordem A, B, C.
    private func setMontado(_ sets: RepositorioDeSetsEmDisco, em raiz: URL) async throws -> AutoMixSetProject {
        let id = try await sets.criar(nome: "Três").id
        for nome in ["A", "B", "C"] {
            let audio = raiz.appending(path: "\(nome).wav")
            try Data(nome.utf8).write(to: audio)
            _ = try await sets.importarAudio(audio, em: id)
        }
        let tracks = try ["A", "B", "C"].map {
            try TrackEntry(id: "t\($0)", file: "audio/\($0).wav", bpm: 124, key: "8A", lufs: -12, cueIn: 0, cueOut: 128)
        }
        let transitions = try [("tA", "tB", 32), ("tB", "tC", 16)].map {
            try TransitionSpec(fromID: $0.0, toID: $0.1, style: .crossfade, beats: $0.2, curves: .equalPower(points: 9))
        }
        try await sets.atualizar(id) { $0.plan = MixPlan(tracks: tracks, transitions: transitions) }
        return try await sets.carregar(id)
    }

    @Test("Remover uma faixa do meio refaz só a emenda, manda os arquivos para o Lixo, e o Desfazer devolve tudo")
    func removerEDevolver() async throws {
        let raiz = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let sets = RepositorioDeSetsEmDisco(raiz: raiz)
        let original = try await setMontado(sets, em: raiz)
        let audio = sets.pastaDeAudio(original.id).appending(path: "B.wav")
        let lixo = raiz.appending(path: "Lixo")
        try FileManager.default.createDirectory(at: lixo, withIntermediateDirectories: true)

        var naTela = original
        let calculadas = try naTela.removerFaixas([original.library[1].id])
        // não toca no Lixo do Finder
        let removidas = try await sets.removerFaixas(calculadas, em: original.id, mover: { [lixo] url in
            let destino = lixo.appending(path: url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destino)
            return destino
        })
        let salvo = try await sets.carregar(original.id)
        #expect(salvo.library == naTela.library && salvo.library.map(\.filename) == ["A.wav", "C.wav"])
        let plano = try #require(salvo.plan)
        try plano.validate()
        #expect(plano.tracks == [original.plan!.tracks[0], original.plan!.tracks[2]])
        #expect(plano.transitions.map(\.beats) == [16])
        #expect(removidas.aparecem(em: original.plan!) && !removidas.aparecem(em: plano))
        #expect(!FileManager.default.fileExists(atPath: audio.path))

        // com o nome ocupado por outra importação, o set fica como estava
        try Data([9]).write(to: audio)
        await #expect(throws: ErroDoLixo.self) { try await sets.devolverFaixas(removidas, em: original.id) }
        #expect(try await sets.carregar(original.id).library == salvo.library)
        try FileManager.default.removeItem(at: audio)

        try await sets.devolverFaixas(removidas, em: original.id)
        let devolvido = try await sets.carregar(original.id)
        #expect(devolvido.library == original.library && devolvido.plan == original.plan)
        #expect(try Data(contentsOf: audio) == Data("B".utf8))
    }

    @Test("O Desfazer não passa por cima de um plano editado, e uma faixa fora do plano não mexe nele")
    func planoDepoisDaRemocao() async throws {
        let raiz = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let original = try await setMontado(RepositorioDeSetsEmDisco(raiz: raiz), em: raiz)

        var editado = original
        let removidas = try editado.removerFaixas([original.library[0].id])
        #expect(editado.plan?.transitions == [original.plan!.transitions[1]])
        editado.plan = try MixPlanEditor.editTrack(try #require(editado.plan), index: 0, pitchShiftSemitones: 1)
        let depoisDaEdicao = editado.plan
        editado.devolver(removidas)
        #expect(editado.library == original.library && editado.plan == depoisDaEdicao)

        var vazio = original
        _ = try vazio.removerFaixas(Set(original.library.map(\.id)))
        #expect(vazio.library.isEmpty && vazio.plan == nil)

        var extra = original
        extra.library.append(AutoMixLibraryItem(id: "extra", filename: "D.wav", relativePath: "audio/D.wav"))
        extra.lastRenderRelativePath = "renders/set_latest.wav"
        #expect(try !extra.removerFaixas(["extra"]).mudouOPlano)
        #expect(extra == { var s = original; s.lastRenderRelativePath = "renders/set_latest.wav"; return s }())
    }

    @Test("Depois de apagar o set, nem o cache nem uma gravação tardia ocupam o destino do Desfazer")
    func exclusaoDuranteAnalise() async throws {
        let raiz = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let sets = RepositorioDeSetsEmDisco(raiz: raiz)
        let set = try await sets.criar(nome: "Restaurar")
        let pasta = sets.pasta(de: set.id)
        let cache = sets.pastaDeAnalises(set.id).appending(path: "a.analysis.json")
        let analise = try makeSyntheticAnalysis(file: "a.wav", bpm: 120, key: MusicalKey.parse("8A"))
        try FileManager.default.removeItem(at: sets.pastaDeAnalises(set.id))
        try AnaliseDaBibliotecaDoSet.guardar(analise, em: cache)
        #expect(AnaliseDaBibliotecaDoSet.guardada(cache, separar: false) == analise)

        // Simula o movimento da pasta sem tocar no Lixo do Finder.
        let lixo = raiz.appending(path: "Lixo")
        try FileManager.default.moveItem(at: pasta, to: lixo)
        #expect(throws: (any Error).self) { try AnaliseDaBibliotecaDoSet.guardar(analise, em: cache) }
        await #expect(throws: (any Error).self) { try await sets.atualizar(set.id) { $0.aplicarAnalises(["a": analise]) } }
        await #expect(throws: (any Error).self) { try await sets.salvar(set) }
        #expect(!FileManager.default.fileExists(atPath: pasta.path))
        try await sets.restaurarDoLixo(lixo, id: set.id)
        let restaurado = try await sets.carregar(set.id)
        #expect(restaurado.nome == set.nome)
        #expect(AnaliseDaBibliotecaDoSet.guardada(cache, separar: false) == analise)
    }
}
