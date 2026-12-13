import CryptoKit
import Foundation
import Testing
@testable import RemixCore

// Feature da Letra (Componente 7, tarefa 8.2): o marcador {letra} nos prompts do v2. Property 12 — sem letra, os bytes são os de antes da feature
// (SHA-256 fixado); com letra, o bloco entra no pedido e a linha de ler_letra entra na instrução de sistema, sem {letra} sobrando.

private func sha8(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }

@Suite("Letra · Prompts do v2 (8.2, Property 12)")
struct LetraPromptsTests {
    @Test("Property 12: sem letra, sistemaV2/planejarV2/revisarV2 e a instrução batem byte a byte com antes da feature")
    func bytesSemLetra() throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let analise = try PlanosDeLint.analise()
        let relatorio: JSONValor = ["aprovado": false, "portoes": []]
        #expect(sha8(Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: catalogo)) == "8308d043d869732c")
        #expect(sha8(Prompts.planejarV2(analise: analise, pedido: "funk 130", stems: ["vocals"], flags: ["F-GRAVE-DUCK"])) == "67d7cca99242834d")
        #expect(sha8(Prompts.revisarV2(analise: analise, pedido: "funk", planoAtual: PlanosDeLint.base, relatorio: relatorio, stems: nil, flags: [])) == "f5bedc76511ef233")
        #expect(sha8(ConstrutorDeInstrucoes().planejar(orcamento: .padrao, audio: false, catalogo: catalogo).textoFinal) == "8308d043d869732c")
    }

    @Test("sem letra, nenhum prompt tem {letra} sobrando nem a palavra ler_letra")
    func semMarcadorSolto() throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let analise = try PlanosDeLint.analise()
        let sistema = Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: catalogo)
        let planejar = Prompts.planejarV2(analise: analise, pedido: "x", stems: nil, flags: [])
        for texto in [sistema, planejar] {
            #expect(!texto.contains("{letra}"))
            #expect(!texto.contains("ler_letra"))
        }
    }

    @Test("com letra: o bloco entra no pedido depois do resumo e antes das flags; a linha de ler_letra entra na instrução")
    func comLetra() throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let analise = try PlanosDeLint.analise()
        let resumo = "origem transcrita, idioma pt-BR\nS1 (A): \"vai\" — 1 linha"
        let planejar = Prompts.planejarV2(analise: analise, pedido: "x", stems: nil, flags: [], resumoDaLetra: resumo)
        #expect(planejar.contains("Letra da música (resumo; o detalhe vem de ler_letra):\n" + resumo))
        // o bloco vem entre o resumo da análise e a linha de flags
        let iResumo = try #require(planejar.range(of: "Letra da música"))
        let iFlags = try #require(planejar.range(of: "Flags do motor"))
        #expect(iResumo.lowerBound < iFlags.lowerBound)
        #expect(!planejar.contains("{letra}"))

        let sistema = Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: catalogo, comLetra: true)
        #expect(sistema.contains("- ler_letra(secoes?):"))
        #expect(sistema.contains("a transcrição pode errar palavras"))
        let iInspecionar = try #require(sistema.range(of: "- inspecionar_analise"))
        let iLer = try #require(sistema.range(of: "- ler_letra"))
        let iLint = try #require(sistema.range(of: "- lint_musical"))
        #expect(iInspecionar.lowerBound < iLer.lowerBound && iLer.lowerBound < iLint.lowerBound)

        // o ConstrutorDeInstrucoes acrescenta a mesma linha com comLetra
        let instr = ConstrutorDeInstrucoes().planejar(orcamento: .padrao, audio: false, catalogo: catalogo, comLetra: true).textoFinal
        #expect(instr.contains("- ler_letra(secoes?):"))
    }
}
