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

@Suite("Partitura na versão do plano (46.2)")
struct PartituraNaVersaoTests {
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
}
