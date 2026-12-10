import Foundation
import Testing
@testable import RemixCore

// Tarefa 45.8: uma sessão do planejador Claude com o `claude` real e a assinatura do usuário. Desligada por padrão: gasta a cota da assinatura, então
// só roda com `REMIX_TESTE_CLAUDE=1 swift test --disable-sandbox --filter ClaudeCodeRealTests`, com a autorização explícita do usuário (a do spike 45.1
// não vale aqui). O modelo vem de `REMIX_TESTE_CLAUDE_MODELO` (opus, sonnet ou fable; o padrão do teste é sonnet, o mais barato). Confere que o plano
// final é válido, que o orçamento foi respeitado, que o registro tem uma linha por chamada de modelo e uma por ferramenta, que a sessão rodou na
// assinatura (`apiKeySource` none) só com as 7 ferramentas do app (nada do Claude Code do usuário) e que nem o e-mail do login nem o token do
// servidor local foram parar no registro. O áudio não existe no Claude.

private let ligado = ProcessInfo.processInfo.environment["REMIX_TESTE_CLAUDE"] == "1"

@Suite("Claude Code real (REMIX_TESTE_CLAUDE=1)", .enabled(if: ligado), .serialized)
struct ClaudeCodeRealTests {
    @Test("uma sessão do Claude na música de teste: plano final válido, orçamento respeitado, registro completo, só as ferramentas do app e sem o e-mail nem o token")
    func sessaoReal() async throws {
        let modelo = ProcessInfo.processInfo.environment["REMIX_TESTE_CLAUDE_MODELO"].flatMap(ModeloDoClaudeCode.init(rawValue:)) ?? .sonnet
        let localizador = LocalizadorDoClaudeCode()
        let executavel = try localizador.localizarOuFalhar()
        let (versao, login) = try await localizador.conferir(executavel)
        print("[claude real] claude \(versao), assinatura \(login.assinatura ?? "?"), plano \(login.plano ?? "?"), modelo \(modelo.rawValue)")

        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 256)
        let (_, separados) = try await motor.gerarMusicaDeTeste()
        let stems = StemsDoRender(vocal: try await motor.converter(separados.vocals, taxa: 44100, canais: 2),
                                  bateria: try await motor.converter(separados.drums, taxa: 44100, canais: 2))
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let limiares = try Limiares.doBundle()
        let rag = try ServicoRAGLocal(bancoURL: nil)
        _ = try await rag.inicializar(catalogo: catalogo, limiares: limiares, flags: try MotorNativo.catalogoDeFlags())
        let ferramentas = FerramentasV2(motor: MotorDasFerramentasNativo(motor: motor, analise: analise, stems: stems, flags: [], detalhes: nil,
                                                                         limiteDeMemoriaMB: nil),
                                        skills: catalogo, audioExperimental: false, rag: rag)
        let planejador = PlanejadorClaudeCode(modelo: modelo, ferramentas: ferramentas, executavel: executavel,
                                              aoRegistrarLog: { print("[claude real] \($0)") })
        let stemsDisponiveis: Set<String> = ["vocals", "drums", "bass", "other"]
        let r = try await planejador.planejarV2(analise, detalhes: nil, pedido: montarPedido("remix house, 124 BPM, drop forte no refrão", extra: ""),
                                                stems: stemsDisponiveis, flags: [], limiares: limiares)

        let valido = validarPlano(r.plano, analise: analise, stems: stemsDisponiveis)
        #expect(valido.ok, "\(valido.erros)")
        #expect(r.consumo.dentroDosLimites)
        #expect(r.skills.first?.nome == CatalogoDeSkills.nomeDoFluxo)
        #expect(r.provedor == "claude-code" && r.audioDesligado == PlanejadorClaudeCode.semAudio)

        let linhas = r.jsonl.split(separator: "\n").compactMap { try? LeitorJSON.ler(String($0)) }
        #expect(linhas.filter { $0["tipo"] == "modelo" }.count == r.consumo.chamadasDeModelo)
        #expect(linhas.filter { $0["tipo"] == "ferramenta" }.count >= r.consumo.execucoesDeFerramenta)
        #expect(linhas.allSatisfy { $0["provedor"] == "claude-code" })
        let inicio = try #require(linhas.first { $0["tipo"] == "inicio" })
        #expect(inicio["origem_da_chave"] == "none", "a sessão tem de rodar na assinatura, não numa chave")
        let nomes = try #require(inicio["ferramentas"]?.lista).compactMap(\.texto)
        #expect(nomes.count == 8 && nomes.allSatisfy { $0.hasPrefix("mcp__remix__") }
                && nomes.contains("mcp__remix__buscar_conhecimento")
                && !nomes.contains("mcp__remix__ouvir_previa"), "\(nomes)")
        let fim = try #require(linhas.last { $0["tipo"] == "fim" })

        // nem o e-mail do login nem o token do servidor local no registro
        let bruto = try await ComandoCurto.rodar(executavel, ["auth", "status"], ambiente: ArgumentosDoClaudeCode.ambiente(ProcessInfo.processInfo.environment)).saida
        if let inicioDoJSON = bruto.firstIndex(of: "{"), case .objeto(let o)? = try? LeitorJSON.ler(String(bruto[inicioDoJSON...])),
           case .texto(let email)? = o["email"], !email.isEmpty {
            #expect(!r.jsonl.contains(email), "o e-mail do login não pode estar no registro")
        }
        #expect(!r.jsonl.contains("Authorization") && !r.jsonl.contains("Bearer"))

        print("CLAUDE REAL: parada \(r.motivoDaParada.rawValue), consumo \(EscritorJSON.escrever(r.consumo.paraDict(), indentacao: nil)); "
              + "fim \(EscritorJSON.escrever(fim, indentacao: nil))")
    }
}
