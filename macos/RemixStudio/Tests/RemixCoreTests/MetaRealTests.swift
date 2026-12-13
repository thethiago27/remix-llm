import Foundation
import Testing
@testable import RemixCore

// Teste real opt-in da Meta Model API (Muse Wonder 1.0 + Muse Ember 1.1).
// Desligado por padrão: consome créditos da API e lê MODEL_API_KEY do Keychain ou ambiente.
// Para rodar:
//   REMIX_TESTE_META=1 swift test --disable-sandbox --filter MetaRealTests

@Suite("Planejador Meta real (opt-in)", .serialized)
struct MetaRealTests {
    @Test("sessão real com Muse Wonder 1.0 + validação de chave, count tokens e chamada com Muse Ember 1.1",
          .enabled(if: ProcessInfo.processInfo.environment["REMIX_TESTE_META"] == "1"))
    func sessaoRealComWonderEEmber() async throws {
        let cofre = CofreDeChavesMetaKeychain()
        let chave = try cofre.chaveMeta()
        let transporte = TransporteMetaResponses()

        // 1. Valida a chave via GET /v1/models
        try await transporte.testarChave(chave)

        // 2. Planejamento real com Muse Wonder 1.0
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let analise = try PlanosDeLint.analise()
        let stemsDisponiveis: Set<String> = ["vocals", "drums", "bass", "other"]
        let ferramentas = FerramentasV2(motor: MotorSimulado(), skills: catalogo, audioExperimental: false)
        let planejador = try PlanejadorMeta(
            modeloPrincipal: "muse-wonder-1.0",
            esforcoPrincipal: .high,
            modeloRevisao: "muse-ember-1.1",
            esforcoRevisao: .medium,
            transporte: transporte,
            cofre: cofre,
            ferramentas: ferramentas,
            aoRegistrarLog: { print("[meta real] \($0)") }
        )

        let r = try await planejador.planejarV2(
            analise,
            detalhes: nil,
            pedido: montarPedido("remix house, 124 BPM, drop forte no refrão", extra: ""),
            stems: stemsDisponiveis,
            flags: [],
            limiares: try Limiares.doBundle()
        )
        let valido = validarPlano(r.plano, analise: analise, stems: stemsDisponiveis)
        #expect(valido.ok, "\(valido.erros)")
        #expect(r.consumo.dentroDosLimites)
        #expect(r.provedor == "meta")
        #expect(!r.jsonl.contains(chave))

        // 3. Verifica contagem de tokens na Meta Responses API
        let instrucao = Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: catalogo)
        let tokensInstrucao = try await transporte.contarTokens(instrucao, modelo: "muse-wonder-1.0", chave: chave)
        #expect(tokensInstrucao > 0)

        // 4. Exercita chamada direta ao Muse Ember 1.1
        let turnoEmber = try await transporte.enviar(
            RequisicaoMeta(
                modelo: "muse-ember-1.1",
                instrucaoDeSistema: "Responda de forma concisa.",
                ferramentas: [],
                esforco: .low,
                entradas: [.entradaUsuarioMeta(texto: "Responda apenas: OK")]
            ),
            chave: chave
        )
        #expect(!turnoEmber.texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        print("META REAL OK: parada=\(r.motivoDaParada.rawValue), chamadas=\(r.consumo.chamadasDeModelo), tokens_instrucao=\(tokensInstrucao), ember='\(turnoEmber.texto)'")
    }
}
