import Foundation
import Testing
@testable import RemixCore

// Feature da Letra (tarefa 7.2): com letra no job, o `ServidorMCPLocal` (via `SessaoDoClaudeCode`) lista `ler_letra` e devolve ao Claude Code a
// mesma resposta que `FerramentasV2.executar`. Sem letra, `ler_letra` não aparece na lista.

@Suite("Letra · MCP de ler_letra (7.2)")
struct LetraMCPTests {
    private func sessao(_ ferramentas: FerramentasV2, _ contexto: ContextoDaSessaoV2) -> SessaoDoClaudeCode {
        SessaoDoClaudeCode(contexto: contexto, ferramentas: ferramentas, estado: EstadoDaSessaoV2(), limites: .padrao,
                           esperaPeloBloco: .milliseconds(0), aoParar: { _ in }, aoAtivar: {}, log: { _ in }, aoProgredir: nil)
    }

    private func letra(_ analise: Analise) -> LetraAlinhada {
        let s0 = analise.secoes[0].id
        return LetraAlinhada(origem: .transcrita, transcritor: "falso", idioma: "pt-BR", comoEscolhido: .unico, semTempos: false,
                             alinhamentoFraco: false, numeroDePalavras: 2, confiancaMedia: 0.8,
                             linhas: [LinhaDaLetra(id: "L1", texto: "vai embora",
                                                   palavras: [PalavraDaLetra(texto: "vai"), PalavraDaLetra(texto: "embora")],
                                                   inicioS: 1, secao: s0, origem: .transcrita)],
                             ganchos: [])
    }

    static func rpc(_ id: Int, _ metodo: String, _ params: JSONValor? = nil) -> String {
        var m: JSONValor = ["jsonrpc": "2.0", "id": .inteiro(Int64(id)), "method": .texto(metodo)]
        if let params { m = m.comChave("params", params) }
        return EscritorJSON.escrever(m, indentacao: nil)
    }

    @Test("sem letra, tools/list não traz ler_letra; com letra, traz, e tools/call devolve a mesma resposta que o executar direto")
    func listaEChamada() async throws {
        let analise = try PlanosDeLint.analise()
        let contexto = try BancadaDeFerramentas.contexto()
        let skills = try CatalogoDeSkills.carregarDoBundle()

        // Sem letra: não aparece.
        let pSem = ProcessadorMCP(ferramentas: sessao(FerramentasV2(skills: skills), contexto))
        let listaSem = try LeitorJSON.ler(try #require(await pSem.processar(Self.rpc(1, "tools/list")).corpo))
        let nomesSem = (listaSem["result"]?["tools"]?.lista ?? []).compactMap { $0["name"]?.texto }
        #expect(!nomesSem.contains("ler_letra"))

        // Com letra: aparece e a resposta bate com o executar direto.
        let ferramentas = FerramentasV2(skills: skills, letra: letra(analise))
        let pCom = ProcessadorMCP(ferramentas: sessao(ferramentas, contexto))
        let listaCom = try LeitorJSON.ler(try #require(await pCom.processar(Self.rpc(2, "tools/list")).corpo))
        let nomesCom = (listaCom["result"]?["tools"]?.lista ?? []).compactMap { $0["name"]?.texto }
        #expect(nomesCom.contains("ler_letra"))

        let chamada = try LeitorJSON.ler(try #require(await pCom.processar(Self.rpc(3, "tools/call", ["name": "ler_letra", "arguments": [:]])).corpo))
        let textoMCP = try #require(chamada["result"]?["content"]?.lista?.first?["text"]?.texto)
        #expect(chamada["result"]?["isError"] == false)

        var estado = EstadoDaSessaoV2()
        var consumo = ConsumoDoOrcamento(limites: .padrao)
        let direto = try await ferramentas.executar(ChamadaDeFuncao(id: "d", nome: "ler_letra", argumentos: [:]),
                                                    contexto: contexto, estado: &estado, orcamento: &consumo)
        #expect(direto.aceita)
        #expect(textoMCP == direto.texto)
    }
}
