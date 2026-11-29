import Foundation
import Testing
@testable import RemixCore

// Tarefa 23.1: sessões com o Gemini real. Desligadas por padrão: cada execução custa dinheiro e lê a chave do Keychain (ou de GEMINI_API_KEY),
// então só rodam com `REMIX_TESTE_GEMINI=1 swift test --disable-sandbox --filter GeminiRealTests`, por decisão do usuário (tarefa 23.3).
// Conferem só que o plano final é válido; as linhas "GEMINI REAL" vão para o registro do checkpoint 24.

private let ligado = ProcessInfo.processInfo.environment["REMIX_TESTE_GEMINI"] == "1"
private let stems: Set<String> = ["vocals", "drums", "bass", "other"]

/// O plano das regras (house) e a crítica que ele recebeu no render da música sintética (não ok): a entrada da sessão de revisão.
private func planoECriticaDeReferencia() throws -> (plano: JSONValor, relatorio: JSONValor) {
    guard case .objeto(let o) = try LeitorJSON.ler(try Referencias.texto("render/sintetica/regras_house.json")),
          let plano = o["plano"], let critica = o["critica"], o["critica_ok"] == .booleano(false) else {
        throw ErroDeModelo("fixture regras_house sem plano ou sem crítica não ok")
    }
    return (plano, critica)
}

private func registrar(_ modelo: String, _ sessao: String, _ resultado: ResultadoDaSessaoGemini, valido: Bool) {
    print("GEMINI REAL \(modelo) \(sessao): plano \(valido ? "válido" : "INVÁLIDO"), \(resultado.chamadasDoModelo) chamadas do modelo, "
          + "\(resultado.chamadasDeFerramenta) de ferramenta")
}

@Suite("Gemini real (REMIX_TESTE_GEMINI=1)", .enabled(if: ligado), .serialized)
struct GeminiRealTests {
    @Test("planejar e revisar dão um plano válido", arguments: ["gemini-4-hydrogen", "gemini-3.8-flash"])
    func planejarERevisar(_ modelo: String) async throws {
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let planejador = try PlanejadorGemini(modelo: modelo, aoRegistrarLog: { print("[\(modelo)] \($0)") })
        let pedido = montarPedido("remix house, 124 BPM, drop forte no refrão", extra: "")

        let planejado = try await planejador.executarSessaoDetalhada(analise: analise, prompt: Prompts.planejar(analise: analise, pedido: pedido, stems: stems),
                                                                     stems: stems)
        let planoValido = validarPlano(planejado.plano, analise: analise, stems: stems)
        registrar(modelo, "planejar", planejado, valido: planoValido.ok)
        #expect(planoValido.ok, "\(planoValido.erros)")

        let (atual, relatorio) = try planoECriticaDeReferencia()
        let revisado = try await planejador.executarSessaoDetalhada(
            analise: analise, prompt: Prompts.revisar(analise: analise, pedido: pedido, planoAtual: atual, relatorio: relatorio, stems: stems), stems: stems)
        let revisaoValida = validarPlano(revisado.plano, analise: analise, stems: stems)
        registrar(modelo, "revisar", revisado, valido: revisaoValida.ok)
        #expect(revisaoValida.ok, "\(revisaoValida.erros)")
    }

    @Test("o gemini-3.7-flash responde pela Interactions API com um plano válido (decide a tarefa 23.4)")
    func gemini37Flash() async throws {
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let planejador = try PlanejadorGemini(modelo: "gemini-3.7-flash", aoRegistrarLog: { print("[gemini-3.7-flash] \($0)") })
        #expect(planejador.transporte.tipo == .interactions)
        let pedido = montarPedido("remix house, 124 BPM, drop forte no refrão", extra: "")
        do {
            let r = try await planejador.executarSessaoDetalhada(analise: analise, prompt: Prompts.planejar(analise: analise, pedido: pedido, stems: stems),
                                                                 stems: stems)
            let valido = validarPlano(r.plano, analise: analise, stems: stems)
            registrar("gemini-3.7-flash", "planejar (Interactions API)", r, valido: valido.ok)
            #expect(valido.ok, "\(valido.erros)")
        } catch {
            print("GEMINI REAL gemini-3.7-flash não respondeu pela Interactions API: \(Pipeline.descrever(error))")
            throw error
        }
    }
}
