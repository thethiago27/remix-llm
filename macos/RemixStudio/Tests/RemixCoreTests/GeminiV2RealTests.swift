import Foundation
import Testing
@testable import RemixCore

// Tarefa 40.5: uma sessão do planejador v2 com o Gemini real. Desligada por padrão: custa dinheiro e lê a chave do Keychain, então só roda com
// `REMIX_TESTE_GEMINI=1 swift test --disable-sandbox --filter GeminiV2RealTests`, com a autorização explícita do usuário (tarefa 41.1). Confere que o
// plano final é válido, que o orçamento foi respeitado, que o registro tem uma linha por turno e por ferramenta, e mede pela API (countTokens) os
// tokens do resumo do catálogo e do fluxo-do-produtor, que os testes offline estimam por caracteres. O áudio experimental fica desligado.

private let ligado = ProcessInfo.processInfo.environment["REMIX_TESTE_GEMINI"] == "1"

@Suite("Gemini v2 real (REMIX_TESTE_GEMINI=1)", .enabled(if: ligado), .serialized)
struct GeminiV2RealTests {
    @Test("uma sessão do v2 na música de teste: plano final válido, orçamento respeitado, registro completo e os tokens do catálogo pela API")
    func sessaoReal() async throws {
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 256)
        let (_, separados) = try await motor.gerarMusicaDeTeste()
        let stems = StemsDoRender(vocal: try await motor.converter(separados.vocals, taxa: 44100, canais: 2),
                                  bateria: try await motor.converter(separados.drums, taxa: 44100, canais: 2))
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let ferramentas = FerramentasV2(motor: MotorDasFerramentasNativo(motor: motor, analise: analise, stems: stems, flags: [], detalhes: nil,
                                                                         limiteDeMemoriaMB: nil),
                                        skills: catalogo, audioExperimental: false)
        let modelo = "gemini-4-hydrogen"
        let planejador = try PlanejadorGeminiV2(modelo: modelo, ferramentas: ferramentas, aoRegistrarLog: { print("[v2 real] \($0)") })
        let stemsDisponiveis: Set<String> = ["vocals", "drums", "bass", "other"]
        let r = try await planejador.planejarV2(analise, detalhes: nil, pedido: montarPedido("remix house, 124 BPM, drop forte no refrão", extra: ""),
                                                stems: stemsDisponiveis, flags: [], limiares: try Limiares.doBundle())
        let valido = validarPlano(r.plano, analise: analise, stems: stemsDisponiveis)
        #expect(valido.ok, "\(valido.erros)")
        #expect(r.consumo.dentroDosLimites)
        let linhas = r.jsonl.split(separator: "\n").compactMap { try? LeitorJSON.ler(String($0)) }
        #expect(linhas.filter { $0["tipo"] == "modelo" }.count == r.consumo.chamadasDeModelo)
        #expect(linhas.filter { $0["tipo"] == "ferramenta" }.count >= r.consumo.execucoesDeFerramenta)
        #expect(r.skills.first?.nome == CatalogoDeSkills.nomeDoFluxo)

        let chave = try CofreDeChavesKeychain().chaveGemini()
        #expect(!r.jsonl.contains(chave))
        let transporte = TransporteInteractions()
        let tokensDoResumo = try await transporte.contarTokens(catalogo.resumoParaInstrucao(), modelo: modelo, chave: chave)
        let tokensDoFluxo = try await transporte.contarTokens(try catalogo.corpo(CatalogoDeSkills.nomeDoFluxo), modelo: modelo, chave: chave)
        let instrucao = Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: catalogo)
        let tokensDaInstrucao = try await transporte.contarTokens(instrucao, modelo: modelo, chave: chave)
        print("GEMINI V2 REAL: parada \(r.motivoDaParada.rawValue), consumo \(EscritorJSON.escrever(r.consumo.paraDict(), indentacao: nil)); tokens pela API: "
              + "resumo \(tokensDoResumo) (estimado \(OrcamentoDeSkills.estimarTokens(catalogo.resumoParaInstrucao()))), fluxo \(tokensDoFluxo) "
              + "(estimado \(OrcamentoDeSkills.estimarTokens(try catalogo.corpo(CatalogoDeSkills.nomeDoFluxo)))), instrução \(tokensDaInstrucao) "
              + "(estimado \(OrcamentoDeSkills.estimarTokens(instrucao)))")
        #expect(tokensDoResumo <= OrcamentoDeSkills.padrao.catalogo)
        #expect(tokensDoFluxo <= OrcamentoDeSkills.padrao.fluxoDoProdutor)
    }
}
