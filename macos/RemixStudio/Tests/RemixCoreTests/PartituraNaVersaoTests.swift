import Foundation
import Testing
@testable import RemixCore

// Tarefa 46.2 (design de 08/12/2026, seção 5.1, "Onde fica"): toda versão nova do plano grava a partitura ao lado dele. Sem a do agente, a
// derivada do plano; a versão de antes, sem o campo, abre igual e deriva a partitura na hora; uma falha ao gravar o projeto não deixa órfãos.

private func pastaTemporaria() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "remix-partitura-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private struct DiscoCheio: Error {}

@Suite("Partitura na versão do plano (46.2)")
struct PartituraNaVersaoTests {
    @Test("sem partitura do agente, a versão grava a derivada do plano ao lado dele, e a leitura devolve a mesma")
    func derivadaAoLadoDoPlano() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
        let projeto = try await repo.criar(nome: "Partitura")
        let protocolo: any RepositorioDeProjetos = repo
        let versao = try await protocolo.salvarVersaoDoPlano(PlanosDeLint.base, origem: .regras, em: projeto.id)
        #expect(versao.partitura == "planos/0001-regras.partitura.json")
        let esperada = Partitura.derivar(de: try Plano(json: PlanosDeLint.base))
        let url = try repo.resolverCaminho(try #require(versao.partitura), em: projeto.id)
        #expect(try Data(contentsOf: url) == Data(EscritorJSON.escrever(esperada.paraJSON(), indentacao: 2).utf8))
        #expect(try await repo.carregarPartitura(versao: 1, em: projeto.id) == esperada)
        #expect(try await repo.carregar(projeto.id).versoesDoPlano == [versao])
    }

    @Test("a partitura do agente é gravada como veio, com a origem do agente")
    func doAgente() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
        let projeto = try await repo.criar(nome: "Agente")
        let doAgente = try Partitura(json: PartiturasDeTeste.base, analise: PlanosDeLint.analise(), modo: .agente)
        let versao = try await repo.salvarVersaoDoPlano(PlanosDeLint.base, origem: .geminiV2, planejador: "gemini-v2", partitura: doAgente, em: projeto.id)
        #expect(versao.partitura == "planos/0001-gemini-v2.partitura.json")
        let lida = try await repo.carregarPartitura(versao: 1, em: projeto.id)
        #expect(lida == doAgente && lida.origem == .agente && lida.riscos.count == 2)
    }

    @Test("um plano sem seções ou que não decodifica não ganha partitura gravada")
    func semSecoes() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
        let projeto = try await repo.criar(nome: "Vazio")
        let vazio = try await repo.salvarVersaoDoPlano(["bpm": 124.0, "secoes": []], origem: .edicao, em: projeto.id)
        let quebrado = try await repo.salvarVersaoDoPlano(["bpm": "rápido"], origem: .edicao, em: projeto.id)
        #expect(vazio.partitura == nil && quebrado.partitura == nil)
        let planos = try FileManager.default.contentsOfDirectory(atPath: repo.pastaDePlanos(projeto.id).path(percentEncoded: false)).sorted()
        #expect(planos == ["0001-edicao.json", "0002-edicao.json"])
        await #expect(throws: ErroDePersistencia.self) { _ = try await repo.carregarPartitura(versao: 1, em: projeto.id) }
    }

    @Test("a versão de antes, sem o campo partitura, abre igual e deriva a partitura do plano na hora")
    func versaoAntiga() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repo = RepositorioDeProjetosEmDisco(raiz: raiz)
        let projeto = try await repo.criar(nome: "Antigo")
        _ = try await repo.salvarVersaoDoPlano(PlanosDeLint.base, origem: .gemini, em: projeto.id)
        // o projeto como a versão de antes da 46 o gravava: sem "partitura" na versão e sem o arquivo
        var antigo = try await repo.carregar(projeto.id)
        let caminho = try #require(antigo.versoesDoPlano[0].partitura)
        try FileManager.default.removeItem(at: repo.resolverCaminho(caminho, em: projeto.id))
        antigo.versoesDoPlano[0].partitura = nil
        try await repo.salvar(antigo)
        let texto = try String(contentsOf: repo.pasta(de: projeto.id).appending(path: "projeto.json"), encoding: .utf8)
        #expect(!texto.contains("\"partitura\""))
        let reaberto = try await RepositorioDeProjetosEmDisco(raiz: raiz).carregar(projeto.id)
        #expect(reaberto.versoesDoPlano[0].partitura == nil)
        #expect(try await repo.carregarPartitura(versao: 1, em: projeto.id) == Partitura.derivar(de: try Plano(json: PlanosDeLint.base)))
    }

    @Test("o caminho da partitura passa pela mesma conferência dos outros caminhos do projeto")
    func caminhoConferido() throws {
        var versao = VersaoDoPlano(numero: 1, arquivo: "planos/0001-regras.json", origem: .regras, partitura: "../fora.json", criadoEm: Date())
        var projeto = Projeto(id: UUID(), nome: "Caminho", criadoEm: Date(), atualizadoEm: Date())
        projeto.versoesDoPlano = [versao]
        #expect(throws: (any Error).self) { try projeto.validarCaminhos() }
        versao.partitura = "planos/0001-regras.partitura.json"
        projeto.versoesDoPlano = [versao]
        try projeto.validarCaminhos()
    }

    @Test("a falha ao gravar o projeto apaga o plano e a partitura que acabaram de ser escritos")
    func semOrfaos() async throws {
        let raiz = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: raiz) }
        let projeto = try await RepositorioDeProjetosEmDisco(raiz: raiz).criar(nome: "Falha")
        let repo = RepositorioDeProjetosEmDisco(raiz: raiz) { destino in
            if destino.lastPathComponent == "projeto.json" { throw DiscoCheio() }
        }
        await #expect(throws: ErroDePersistencia.self) { _ = try await repo.salvarVersaoDoPlano(PlanosDeLint.base, origem: .regras, em: projeto.id) }
        let planos = (try? FileManager.default.contentsOfDirectory(atPath: repo.pastaDePlanos(projeto.id).path(percentEncoded: false))) ?? []
        #expect(planos.isEmpty, "\(planos)")
    }
}
