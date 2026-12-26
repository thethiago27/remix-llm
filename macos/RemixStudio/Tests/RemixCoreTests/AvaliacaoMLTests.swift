import CryptoKit
import Foundation
import Testing
@testable import RemixCore

// Protocolo comum das frentes de ML (spec de 26/12/2026, "Protocolo comum de teste"): o manifesto local, as partições e o relatório por execução.

private struct SemAnotacoes: Codable, Sendable {}

private struct PastaDeAvaliacao {
    let raiz: URL

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("avaliacao-ml-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz.appendingPathComponent("ensaio"), withIntermediateDirectories: true)
    }

    func apagar() { try? FileManager.default.removeItem(at: raiz) }

    /// Grava o arquivo e devolve a entrada dele no manifesto.
    func arquivo(_ caminho: String, _ conteudo: String) throws -> [String: Any] {
        let dados = Data(conteudo.utf8)
        try dados.write(to: raiz.appendingPathComponent("ensaio/\(caminho)"))
        return ["caminho": caminho, "bytes": dados.count, "taxa": 44100, "canais": 2, "duracao": 1.5,
                "sha256": SHA256.hash(data: dados).map { String(format: "%02x", $0) }.joined()]
    }

    func faixa(_ id: String, grupo: String, particao: String = "desenvolvimento", autorizacao: String = "gravação própria",
               arquivos: [String: Any]) -> [String: Any] {
        ["id": id, "grupo": grupo, "particao": particao, "autorizacao": autorizacao, "arquivos": arquivos, "anotacoes": [String: Any]()]
    }

    func gravar(_ faixas: [[String: Any]], frente: String = "ensaio") throws {
        try JSONSerialization.data(withJSONObject: ["versao": 1, "frente": frente, "faixas": faixas])
            .write(to: raiz.appendingPathComponent("ensaio/manifesto.json"))
    }

    func ler() throws -> ManifestoDeAvaliacao<SemAnotacoes> { try .ler(frente: "ensaio", raiz: raiz) }
}

@Suite("Protocolo comum da avaliação dos modelos de áudio")
struct AvaliacaoMLTests {
    @Test("o manifesto conferido devolve as faixas da partição com os caminhos absolutos e o SHA-256 dele")
    func manifestoValido() throws {
        let pasta = try PastaDeAvaliacao()
        defer { pasta.apagar() }
        try pasta.gravar([
            pasta.faixa("f1", grupo: "obra-1", arquivos: ["mix": try pasta.arquivo("f1.wav", "um")]),
            pasta.faixa("f2", grupo: "obra-2", particao: "teste", arquivos: ["mix": try pasta.arquivo("f2.wav", "dois")]),
        ])
        let manifesto = try pasta.ler()
        #expect(manifesto.faixas(.teste).map(\.id) == ["f2"])
        #expect(manifesto.faixas(.desenvolvimento).map(\.id) == ["f1"])
        #expect(manifesto.url(try #require(manifesto.faixas(.teste).first), "mix")?.lastPathComponent == "f2.wav")
        #expect(manifesto.sha256.count == 64)
    }

    @Test("recusa a mesma origem nas duas partições, uso sem autorização, ID repetido, arquivo trocado e caminho fora da pasta")
    func manifestoRecusado() throws {
        let pasta = try PastaDeAvaliacao()
        defer { pasta.apagar() }
        let mix = try pasta.arquivo("mix.wav", "conteudo")
        func recusa(_ faixas: [[String: Any]]) throws -> ErroDaAvaliacaoML? {
            try pasta.gravar(faixas)
            return #expect(throws: ErroDaAvaliacaoML.self) { _ = try pasta.ler() }
        }
        #expect(try recusa([pasta.faixa("a", grupo: "g", arquivos: ["mix": mix]),
                            pasta.faixa("b", grupo: "g", particao: "teste", arquivos: ["mix": mix])]) == .origemEmDuasParticoes("g"))
        #expect(try recusa([pasta.faixa("a", grupo: "g", autorizacao: " ", arquivos: ["mix": mix])]) == .semAutorizacao("a"))
        #expect(try recusa([pasta.faixa("a", grupo: "g", arquivos: ["mix": mix]),
                            pasta.faixa("a", grupo: "h", arquivos: ["mix": mix])]) == .idRepetido("a"))
        var trocado = mix
        trocado["sha256"] = String(repeating: "0", count: 64)
        #expect(try recusa([pasta.faixa("a", grupo: "g", arquivos: ["mix": trocado])]) == .arquivoNaoConfere("mix.wav"))
        for fora in ["../mix.wav", "/tmp/mix.wav", "x/../../mix.wav"] {
            var escapa = mix
            escapa["caminho"] = fora
            #expect(try recusa([pasta.faixa("a", grupo: "g", arquivos: ["mix": escapa])]) == .caminhoInvalido(fora))
        }
    }

    @Test("o manifesto de outra frente não serve")
    func outraFrente() throws {
        let pasta = try PastaDeAvaliacao()
        defer { pasta.apagar() }
        try pasta.gravar([], frente: "grade")
        #expect(#expect(throws: ErroDaAvaliacaoML.self) { _ = try pasta.ler() } == .frenteErrada("grade"))
    }

    @Test("o resumo usa a mediana, o percentil 90 e o pior caso dos valores que existem e conta a cobertura; sem valores, não há resumo")
    func resumo() throws {
        let r = try #require(ResumoDeMedidas([3, nil, 1, 2, 10], piorEhMaior: true))
        #expect(r.mediana == 2.5 && r.pior == 10 && r.medidos == 4 && r.total == 5)
        // posição 0,9 × 3 = 2,7 entre 3 e 10
        #expect(abs(r.p90 - 7.9) < 1e-12)
        #expect(ResumoDeMedidas([4, -6, 1], piorEhMaior: false)?.pior == -6)
        #expect(ResumoDeMedidas([nil, nil], piorEhMaior: true) == nil)
    }

    @Test("os deltas saem pareados por origem: as faixas da mesma origem viram uma mediana antes do resumo, e par sem um dos lados não conta")
    func deltasPorOrigem() {
        let deltas = ParDeMedida.deltasPorOrigem([
            ParDeMedida(origem: "a", controle: 10, candidata: 12), ParDeMedida(origem: "a", controle: 10, candidata: 16),
            ParDeMedida(origem: "b", controle: 5, candidata: 4), ParDeMedida(origem: "c", controle: nil, candidata: 4),
        ])
        #expect(deltas == ["a": 4, "b": -1])
    }

    @Test("cada execução ganha uma pasta nova, e o relatório recusa número não finito")
    func relatorio() throws {
        let pasta = try PastaDeAvaliacao()
        defer { pasta.apagar() }
        let relatorio = RelatorioDeAvaliacao(frente: "ensaio", execucao: "linha-de-base", modoSolicitado: "pro", modoEfetivo: "pro",
                                             manifestoSHA256: "abc", pesos: ["m": "def"], parametros: [:], recuos: [], erros: [:], faixas: ["f": 1.0])
        let arquivo = try relatorio.gravar(raiz: pasta.raiz)
        #expect(arquivo.path.hasSuffix("ensaio/resultados/linha-de-base/relatorio.json"))
        #expect(#expect(throws: ErroDaAvaliacaoML.self) { _ = try relatorio.gravar(raiz: pasta.raiz) } == .execucaoRepetida("linha-de-base"))
        let invalido = RelatorioDeAvaliacao(frente: "ensaio", execucao: "infinito", modoSolicitado: "pro", modoEfetivo: "pro",
                                            manifestoSHA256: "abc", pesos: [:], parametros: [:], recuos: [], erros: [:], faixas: ["f": Double.infinity])
        #expect(throws: EncodingError.self) { _ = try invalido.gravar(raiz: pasta.raiz) }
    }
}
