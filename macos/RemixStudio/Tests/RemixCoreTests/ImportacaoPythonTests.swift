import Foundation
import Testing
@testable import RemixCore

/// Uma pasta `.stems` do Python em miniatura: arquivos pequenos, só o que a importação lê.
private struct StemsDoPython {
    let raiz: URL

    init(_ base: URL) throws {
        raiz = base.appendingPathComponent(".stems", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
    }

    func arquivo(_ relativo: String, _ conteudo: String) throws {
        let url = raiz.appendingPathComponent(relativo)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(conteudo.utf8).write(to: url)
    }

    func pasta(_ relativo: String) throws {
        try FileManager.default.createDirectory(at: raiz.appendingPathComponent(relativo, isDirectory: true), withIntermediateDirectories: true)
    }
}

private final class Chamadas: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [String] = []
    func anotar(_ item: String) { trava.lock(); itens.append(item); trava.unlock() }
    var todas: [String] { trava.lock(); defer { trava.unlock() }; return itens }
}

private func planoValido() throws -> JSONValor {
    guard case .objeto(let o) = try LeitorJSON.ler(try Referencias.texto("render/sintetica/regras_house.json")), let plano = o["plano"] else {
        throw ErroDeModelo("fixture sem plano")
    }
    return plano
}

@Suite("Importação dos dados do Python (Requisito 34)", .serialized)
struct ImportacaoPythonTests {
    @Test("copia os stems, cria um projeto por música das sessões, traz os planos como 'importado' e os remix.wav como linha de base, e lista o que pulou")
    func importacao() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("importacao-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let python = try StemsDoPython(base)
        for nome in ["vocals", "drums", "bass", "other"] { try python.arquivo("htdemucs/Musica_A_0a1b2c3d/\(nome).wav", "stem \(nome) A") }
        try python.arquivo("htdemucs/Incompleta_99999999/vocals.wav", "só a voz")
        try python.arquivo("analises/Musica_A_0a1b2c3d_v2.json", "{}")
        try python.arquivo("gui/sessoes/s1/Musica_A.mp3", "áudio da música A")
        try python.pasta("gui/sessoes/s2")
        try python.arquivo("gui/sessoes/s3/Musica_A.mp3", "áudio da música A")  // a mesma música em outra sessão: o mesmo projeto
        try python.arquivo("gui/sessoes/s3/Musica_B.mp3", "áudio da música B")
        let plano = EscritorJSON.escrever(try planoValido(), indentacao: 2)
        try python.arquivo("gui/jobs/aaaaaaaaaaaaaaaa/plano.json", plano)
        try python.arquivo("gui/jobs/aaaaaaaaaaaaaaaa/remix.wav", "remix do job a")
        try python.arquivo("gui/jobs/aaaaaaaaaaaaaaaa/arranjo.mid", "midi do job a")
        try python.arquivo("gui/jobs/bbbbbbbbbbbbbbbb/remix.wav", "sem plano")
        try python.arquivo("gui/jobs/cccccccccccccccc/plano.json", plano)
        try python.arquivo("gui/jobs/cccccccccccccccc/remix.wav", "remix do job c")
        try python.arquivo("gui/jobs/dddddddddddddddd/plano.json", #"{"bpm": 124, "secoes": []}"#)
        try python.arquivo("gui/jobs/dddddddddddddddd/remix.wav", "remix do job d")

        let repositorio = RepositorioDeProjetosEmDisco(raiz: base.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: base.appendingPathComponent("Caches", isDirectory: true))
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let analisadas = Chamadas()
        let comparadas = Chamadas()
        let chaveA = try chaveDaMusica(python.raiz.appendingPathComponent("gui/sessoes/s1/Musica_A.mp3"))
        let chaveB = try chaveDaMusica(python.raiz.appendingPathComponent("gui/sessoes/s3/Musica_B.mp3"))
        let importacao = ImportacaoPython(
            stemsDoPython: python.raiz, repositorio: repositorio, caches: caches,
            jobsConhecidos: ["aaaaaaaaaaaaaaaa": chaveA, "dddddddddddddddd": chaveA],
            analisar: { projeto in
                analisadas.anotar(projeto.nome)
                return (analise, ["vocals", "drums", "bass", "other"])
            },
            compararTrecho: { job, projeto in
                comparadas.anotar("\(job) \(projeto.nome)")
                return projeto.musica?.chave == chaveB ? 0.97 : 0.12
            })

        let r = try await importacao.importar()
        #expect(r.stemsCopiados == ["Musica_A_0a1b2c3d"])
        for nome in ["vocals", "drums", "bass", "other"] {
            #expect(FileManager.default.fileExists(atPath: caches.pastaStemsImportados(chave: "Musica_A_0a1b2c3d").appendingPathComponent("\(nome).wav").path))
        }
        #expect(!FileManager.default.fileExists(atPath: caches.pastaDeAnalises.path), "as análises do Python não podem ser reaproveitadas")

        let projetos = try await repositorio.listar()
        #expect(Set(projetos.map(\.nome)) == ["Musica A", "Musica B"])
        let a = try #require(projetos.first { $0.musica?.chave == chaveA })
        #expect(a.versoesDoPlano.map(\.origem) == [.importado] && a.versoesDoPlano.first?.planejador == "python")
        let linhaDeBase = try #require(a.renders.first)
        #expect(linhaDeBase.job == "aaaaaaaaaaaaaaaa" && linhaDeBase.rotulo == "Python (linha de base)" && linhaDeBase.versaoDoPlano == 1)
        #expect(Set(linhaDeBase.arquivos) == ["remix.wav", "plano.json", "arranjo.mid"])
        let remix = repositorio.pasta(de: a.id).appendingPathComponent("renders/aaaaaaaaaaaaaaaa/remix.wav")
        #expect(try String(contentsOf: remix, encoding: .utf8) == "remix do job a")

        #expect(r.pendentes.map(\.job) == ["cccccccccccccccc"])
        #expect(r.pendentes.first?.candidata == projetos.first { $0.musica?.chave == chaveB }?.id)
        #expect(r.pendentes.first?.semelhanca == 0.97)
        #expect(Set(comparadas.todas) == ["cccccccccccccccc Musica A", "cccccccccccccccc Musica B"])
        #expect(Set(r.pulados) == [
            ItemPulado(item: "stems Incompleta_99999999", motivo: "faltam bass.wav, drums.wav, other.wav"),
            ItemPulado(item: "sessão s2", motivo: "a sessão não tem música"),
            ItemPulado(item: "job bbbbbbbbbbbbbbbb", motivo: "o job não tem plano.json"),
            ItemPulado(item: "job dddddddddddddddd", motivo: "o plano foi reprovado pela análise nativa: " + validarPlano(
                try LeitorJSON.ler(#"{"bpm": 124, "secoes": []}"#), analise: analise, stems: ["vocals", "drums", "bass", "other"]).erros.joined(separator: "; ")),
        ])

        // o usuário confirma a candidata: a importação de novo traz o job, sem duplicar nada
        let b = try #require(r.pendentes.first?.candidata)
        let depois = try await importacao.importar(confirmados: ["cccccccccccccccc": b])
        #expect(depois.pendentes.isEmpty && depois.stemsCopiados.isEmpty)
        let projetosDepois = try await repositorio.listar()
        #expect(projetosDepois.count == 2)
        #expect(try #require(projetosDepois.first { $0.id == b }).renders.map(\.job) == ["cccccccccccccccc"])
        #expect(try #require(projetosDepois.first { $0.id == a.id }).renders.map(\.job) == ["aaaaaaaaaaaaaaaa"])
    }

    @Test("os dois jobs de 27/11 vão para os projetos de Guess e de Hot & Sexy")
    func jobsDe27DeNovembro() {
        #expect(ImportacaoPython.jobsDe27DeNovembro == [
            "5be1a1ff214444f2": "Guess_featuring_billie_eilish_-_Charli_XCX_5cda6c05",
            "e1358f4eed6c4985": "Hot___Sexy_-_Zara_Larsson_47fb2952",
        ])
        #expect(ImportacaoPython.nomeDoProjeto("Hot___Sexy_-_Zara_Larsson.mp3") == "Hot Sexy - Zara Larsson")
        #expect(ImportacaoPython.nomeDoProjeto("Guess_featuring_billie_eilish_-_Charli_XCX.mp3") == "Guess featuring billie eilish - Charli XCX")
    }
}
