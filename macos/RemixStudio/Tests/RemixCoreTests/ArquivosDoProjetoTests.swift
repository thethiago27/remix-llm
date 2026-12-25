import Foundation
import Testing
@testable import RemixCore

// As cópias da Fonte (stems prontos e kit de bateria) e a leitura dos arquivos de um render, que saíram do `EstudioStore` para rodar fora da
// thread principal: o comportamento é o que a tela tinha.

private func pastaTemporaria() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "arquivos-do-projeto-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func wav(_ nome: String, em pasta: URL, conteudo: String = "RIFF") throws -> URL {
    try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
    let url = pasta.appendingPathComponent(nome)
    try Data(conteudo.utf8).write(to: url)
    return url
}

private func nomes(em pasta: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: pasta.path)) ?? []).sorted()
}

@Suite("Arquivos do projeto e render salvo")
struct ArquivosDoProjetoTests {
    @Test("a exportação para DJ recusa a própria origem, inclusive por outro nome, e preserva o destino se a cópia falha")
    func exportarSemApagar() throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let origem = try wav("remix.wav", em: raiz, conteudo: "RIFFxxxxWAVE")
        let anterior = try Data(contentsOf: origem)
        let outroNome = raiz.appending(path: "outro.wav")
        try FileManager.default.linkItem(at: origem, to: outroNome)
        func exportar(_ de: URL, _ para: URL) throws -> Bool {
            try TagsDoWAV.copiarComTags(de, para: para, titulo: "Mix", bpm: 120, tom: nil)
        }
        for destino in [outroNome, origem] {
            #expect(throws: ErroDePersistencia.self) { try ArquivosDeExportacao.copiar(origem, para: destino) }
            #expect(throws: ErroDePersistencia.self) { try exportar(origem, destino) }
            #expect(try Data(contentsOf: destino) == anterior)
        }
        let alvo = try wav("destino.wav", em: raiz, conteudo: "anterior")
        #expect(throws: ErroDePersistencia.self) { try exportar(raiz.appending(path: "ausente.wav"), alvo) }
        #expect(try Data(contentsOf: alvo) == Data("anterior".utf8))
        #expect(try exportar(origem, alvo))
        #expect(try Data(contentsOf: alvo).count > anterior.count)
        try ArquivosDeExportacao.copiar(origem, para: alvo)
        #expect(try Data(contentsOf: alvo) == anterior)
        #expect(try Data(contentsOf: origem) == anterior)
    }

    @Test("stems prontos de uma pasta: só os nomes do Demucs, em minúsculas, e a lista do projeto em ordem alfabética, sem sobrar a temporária")
    func stemsDeUmaPasta() throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let escolhida = raiz.appendingPathComponent("escolhida", isDirectory: true)
        _ = try wav("vocals.wav", em: escolhida)
        _ = try wav("drums.wav", em: escolhida)
        _ = try wav("leia-me.wav", em: escolhida)
        let projeto = ArquivosDoProjeto(pasta: raiz.appendingPathComponent("projeto", isDirectory: true))
        try FileManager.default.createDirectory(at: projeto.pasta, withIntermediateDirectories: true)

        #expect(try projeto.importarStems([escolhida]) == ["stems/drums.wav", "stems/vocals.wav"])
        #expect(nomes(em: projeto.pastaDosStems) == ["drums.wav", "vocals.wav"])
        #expect(nomes(em: projeto.pasta) == ["stems"])
    }

    @Test("arquivos escolhidos um a um substituem os stems anteriores e entram em minúsculas")
    func stemsSubstituem() throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let projeto = ArquivosDoProjeto(pasta: raiz.appendingPathComponent("projeto", isDirectory: true))
        _ = try wav("bass.wav", em: projeto.pastaDosStems)
        let origem = raiz.appendingPathComponent("origem", isDirectory: true)
        let arquivos = [try wav("vocals.wav", em: origem), try wav("other.wav", em: origem)]

        #expect(try projeto.importarStems(arquivos) == ["stems/other.wav", "stems/vocals.wav"])
        #expect(nomes(em: projeto.pastaDosStems) == ["other.wav", "vocals.wav"])
    }

    @Test("sem vocals.wav o erro aponta a pasta escolhida, não a temporária, e os stems anteriores ficam")
    func semVocals() throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let projeto = ArquivosDoProjeto(pasta: raiz.appendingPathComponent("projeto", isDirectory: true))
        _ = try wav("vocals.wav", em: projeto.pastaDosStems, conteudo: "anterior")
        let escolhida = raiz.appendingPathComponent("sem-voz", isDirectory: true)
        _ = try wav("drums.wav", em: escolhida)
        _ = try wav("bass.wav", em: escolhida)

        #expect(throws: ErroDeStemsProntos(pasta: escolhida)) { try projeto.importarStems([escolhida]) }
        let arquivos = [escolhida.appendingPathComponent("drums.wav"), escolhida.appendingPathComponent("bass.wav")]
        #expect(throws: ErroDeStemsProntos(pasta: escolhida)) { try projeto.importarStems(arquivos) }
        #expect(nomes(em: projeto.pastaDosStems) == ["vocals.wav"])
        #expect(try String(contentsOf: projeto.pastaDosStems.appendingPathComponent("vocals.wav"), encoding: .utf8) == "anterior")
        #expect(nomes(em: projeto.pasta) == ["stems"])
    }

    @Test("limpar apaga a pasta dos stems, e não reclama quando ela não existe")
    func limpar() throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let projeto = ArquivosDoProjeto(pasta: raiz)
        _ = try wav("vocals.wav", em: projeto.pastaDosStems)

        try projeto.apagarStems()
        try projeto.apagarStems()
        #expect(nomes(em: raiz).isEmpty)
    }

    @Test("render salvo: sem os arquivos, crítica e marcos ficam nil (a tela mantém os que tinha) e o resto vazio")
    func renderSemArquivos() throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let salvo = RenderSalvo.ler(pasta: pasta)
        #expect(salvo.relatorio == nil)
        #expect(salvo.marcos == nil)
        #expect(salvo.diagnostico == nil)
        #expect(salvo.relatorioDoVerificador == nil)
        #expect(salvo.lint.isEmpty)
        #expect(salvo.sessoesV2.isEmpty)
    }

    @Test("render salvo: os marcos de render.json e as sessões de sessao-llm.jsonl")
    func renderComArquivos() throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let render = #"{"marcos": [{"nome": "Drop", "inicio_s": 32.5, "compassos": 8, "fonte": "plano", "vocal": "refrão"}]}"#
        try Data(render.utf8).write(to: pasta.appendingPathComponent("render.json"))
        try Data(#"{"tipo": "modelo", "numero": 1}"#.utf8).write(to: pasta.appendingPathComponent("sessao-llm.jsonl"))

        let salvo = RenderSalvo.ler(pasta: pasta)
        #expect(salvo.marcos == [MarcoDoRemix(nome: "Drop", inicioS: 32.5, compassos: 8, fonte: "plano", vocal: "refrão")])
        #expect(salvo.sessoesV2 == ResumoDaSessaoV2.ler(jsonl: #"{"tipo": "modelo", "numero": 1}"#))
        #expect(salvo.relatorio == nil)
    }
}
