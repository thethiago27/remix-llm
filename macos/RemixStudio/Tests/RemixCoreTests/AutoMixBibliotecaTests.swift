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
