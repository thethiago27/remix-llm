import Foundation
import Testing
@testable import RemixCore

// Testes do Pilar 4 (inspirado em MAFlow / MAFlowSkillBridge da Parte 4):
// ConstrutorDeInstrucoes, DeltaDoPlano + RenderizadorDeDeltaDeContexto, AuditoriaDeExecucao e JuizDeResposta + RegistroDeRejeicoes.

@Suite("MAFlow: prompting modular, delta rendering, auditoria e juiz anti-alucinação")
struct MAFlowValidacaoTests {
    @Test("ConstrutorDeInstrucoes mantém paridade byte a byte com Prompts.sistemaV2 no modo padrão e suporta diretrizes e skill pré-carregada")
    func construtorDeInstrucoes() throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let padrao = ConstrutorDeInstrucoes()
        let plano = padrao.planejar(orcamento: .padrao, audio: false, catalogo: catalogo)
        #expect(plano.textoFinal == Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: catalogo))
        #expect(plano.tokensEstimados > 500)
        #expect(plano.secoes.map(\.id) == ["regras_e_ferramentas", "fluxo_do_produtor", "catalogo_de_skills"])

        let comAuditoria = ConstrutorDeInstrucoes(formato: .prosaPrimeiro, diretrizes: .padraoAuditoria)
        let planoAud = comAuditoria.planejar(orcamento: .padrao, audio: true, catalogo: catalogo,
                                             skillPreCarregada: "tensao-e-drop", deltaDeContexto: "Plano: 1 seção editada.")
        #expect(planoAud.secoes.first?.id == "fluxo_do_produtor")
        #expect(planoAud.secoes.contains { $0.id == "skill_pre_carregada:tensao-e-drop" })
        #expect(planoAud.secoes.contains { $0.id == "diretrizes_conversa" })
        #expect(planoAud.secoes.contains { $0.id == "diretrizes_seguranca" })
        #expect(planoAud.secoes.last?.id == "delta_de_contexto")
        #expect(planoAud.tokensEstimados > plano.tokensEstimados)
    }
}
