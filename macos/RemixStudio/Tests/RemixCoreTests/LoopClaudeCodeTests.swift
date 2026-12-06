import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 45.5: o planejador Claude pelo Claude Code, com o `claude` simulado (`ClaudeCodeSimulado`, na ordem do 2.1.337) e o servidor MCP de
// verdade. A propriedade é o análogo da Propriedade 32 do Gemini v2: as paradas na ordem do Componente 11, os orçamentos, o melhor plano, só
// `registrar_plano` muda o plano, `ouvir_previa` nunca, e o token nunca no registro. Mais: o processo sempre encerrado e a pasta temporária apagada.

enum BancadaDoClaude {
    static func planejador(_ sim: ClaudeCodeSimulado, motor: any MotorDasFerramentasV2 = MotorSimulado(), audio: Bool = false,
                           orcamento: OrcamentoV2 = .padrao, inatividade: Duration = .seconds(300), esperaPeloBloco: Duration = .seconds(5),
                           log: (@Sendable (String) -> Void)? = nil) throws -> PlanejadorClaudeCode {
        PlanejadorClaudeCode(modelo: .sonnet, esforco: .high, orcamento: orcamento,
                             ferramentas: FerramentasV2(motor: motor, skills: try CatalogoDeSkills.carregarDoBundle(), audioExperimental: audio),
                             executavel: URL(fileURLWithPath: "/simulado/claude"), executor: sim,
                             ambiente: ["PATH": "/usr/bin:/bin", "ANTHROPIC_API_KEY": "sk-nao-deve-passar", "ANTHROPIC_BASE_URL": "https://nao.deve.passar"],
                             inatividade: inatividade, esperaPeloBloco: esperaPeloBloco, aoRegistrarLog: log)
    }

    static let stems: Set<String> = ["vocals", "drums", "bass", "other"]

    static func planejar(_ p: PlanejadorClaudeCode) async throws -> ResultadoDoPlanejamentoV2 {
        try await p.planejarV2(try PlanosDeLint.analise(), detalhes: nil, pedido: "remix house com drop forte", stems: stems, flags: [],
                               limiares: try Limiares.doBundle())
    }

    static func linhas(_ r: ResultadoDoPlanejamentoV2) -> [JSONValor] {
        r.jsonl.split(separator: "\n").compactMap { try? LeitorJSON.ler(String($0)) }
    }

    static func tipos(_ r: ResultadoDoPlanejamentoV2) -> [String] { linhas(r).compactMap { $0["tipo"]?.texto } }

    static var registrar: (String, JSONValor) { ("registrar_plano", ["plano_json": BancadaDoV2.base]) }
    static var verificar: (String, JSONValor) { ("verificar_plano", [:]) }
}

/// O que sobra depois de uma sessão, que vale para toda sessão: o processo terminou e a pasta temporária foi apagada.
func conferirEncerramento(_ sim: ClaudeCodeSimulado, arquivo: SourceLocation = #_sourceLocation) {
    #expect(sim.registro.terminouOProcesso, sourceLocation: arquivo)
    if let pasta = sim.registro.pasta {
        #expect(!FileManager.default.fileExists(atPath: pasta.deletingLastPathComponent().path), "a pasta temporária ficou", sourceLocation: arquivo)
    }
}

private final class ColetaDoClaude: @unchecked Sendable {
    private let trava = NSLock()
    private var linhas: [String] = []
    private var motivos: [String: Int] = [:]
    func anotar(_ s: String) { trava.withLock { linhas.append(s) } }
    func anotarMotivo(_ m: String) { trava.withLock { motivos[m, default: 0] += 1 } }
    var todas: [String] { trava.withLock { linhas } }
    var porMotivo: [String: Int] { trava.withLock { motivos } }
}

@Suite("Loop do Claude Code (45.5, análogo da Property 32)", .serialized)
struct LoopClaudeCodeTests {
    struct Cenario {
        let passos: [ClaudeCodeSimulado.Passo]
        let orcamento: OrcamentoV2
        let audio: Bool
    }

    /// Os mesmos sorteios do Gemini v2 (chamadas boas e ruins, nomes que não existem, `ouvir_previa`, a chave no argumento), sem o turno malformado,
    /// que o `claude` resolve sozinho.
    static func cenario(_ g: inout GeradorAleatorio) -> Cenario {
        let audio = g.sorte(0.4)
        var passos: [ClaudeCodeSimulado.Passo] = []
        for _ in 1...(1 + g.inteiro(12)) {
            if g.inteiro(10) == 0 {
                passos.append(.texto(g.sorte(0.5) ? "Terminei, \(GeradoresDeSessaoV2.chave)." : "Pronto."))
            } else {
                passos.append(.chamadas((0..<(1 + g.inteiro(4))).map { _ in GeradoresDeSessaoV2.chamada(&g, audio: audio) }))
            }
        }
        let orcamento = OrcamentoV2(chamadasDeModelo: 1 + g.inteiro(8), execucoesDeFerramenta: 1 + g.inteiro(20), skills: g.inteiro(3), previas: g.inteiro(3),
                                    compassosPorPrevia: g.escolher([16, 24, 32]), verificacoes: g.inteiro(3), trechosDeAudio: g.inteiro(3),
                                    segundosPorTrecho: g.escolher([8.0, 15.0]))
        return Cenario(passos: passos, orcamento: orcamento, audio: audio)
    }

    @Test("propriedade: paradas na ordem, orçamentos, melhor plano, só registrar_plano muda o plano, sem ouvir_previa, sem o token, processo e pasta encerrados")
    func propriedade() async throws {
        let analise = try PlanosDeLint.analise()
        let resumo = ColetaDoClaude()
        await propertyCheck(count: 150, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let c = Self.cenario(&g)
            let sim = ClaudeCodeSimulado(passos: c.passos)
            let motor = MotorSimulado(reprovar: { $0.totalCompassos == 68 })  // o plano com drop de 12 sai com NaN no master
            let log = ColetaDoClaude()
            let planejador = try BancadaDoClaude.planejador(sim, motor: motor, audio: c.audio, orcamento: c.orcamento, log: { log.anotar($0) })
            let limites = c.orcamento.limitado
            let resultado: ResultadoDoPlanejamentoV2
            do {
                resultado = try await BancadaDoClaude.planejar(planejador)
            } catch let erro as PlanoInvalido {
                // sem plano registrado: nenhuma mensagem além do orçamento e nenhum token na mensagem
                #expect(sim.registro.mensagens <= limites.chamadasDeModelo)
                #expect(!erro.erros.joined().contains(sim.registro.token))
                conferirEncerramento(sim)
                resumo.anotarMotivo("sem plano")
                return
            }
            resumo.anotarMotivo(resultado.motivoDaParada.rawValue)
            conferirEncerramento(sim)
            // o teto de modelo vai no argv, e o claude simulado o respeitou
            let argv = sim.registro.argv
            #expect(argv.firstIndex(of: "--max-turns").map { argv[$0 + 1] } == String(limites.chamadasDeModelo))
            #expect(sim.registro.mensagens <= limites.chamadasDeModelo)
            // nenhum limite ultrapassado, e o motor só rodou com orçamento
            #expect(resultado.consumo.dentroDosLimites && resultado.consumo.chamadasDeModelo <= limites.chamadasDeModelo)
            #expect(resultado.consumo.chamadasDeModelo <= sim.registro.mensagens)
            #expect(motor.renders.filter { $0.tipo == "previa" }.count == resultado.consumo.previas)
            #expect(motor.renders.filter { $0.tipo == "inteiro" }.count == resultado.consumo.verificacoes)
            let linhas = BancadaDoClaude.linhas(resultado)
            let ferramentas = linhas.filter { $0["tipo"] == "ferramenta" }
            let modelos = linhas.filter { $0["tipo"] == "modelo" }
            #expect(modelos.count == resultado.consumo.chamadasDeModelo)
            #expect(ferramentas.filter { $0["aceita"] == true }.count <= limites.execucoesDeFerramenta)
            #expect(ferramentas.count >= resultado.consumo.execucoesDeFerramenta)
            // o plano devolvido é válido e, se alguma verificação passou, é um dos verificados aprovados
            #expect(validarPlano(resultado.plano, analise: analise, stems: BancadaDoClaude.stems).ok)
            let devolvido = try #require(resultado.registros.first { $0.numero == resultado.registro })
            #expect(devolvido.plano == resultado.plano)
            if resultado.registros.contains(where: \.verificadoEAprovado) { #expect(devolvido.verificadoEAprovado) }
            else { #expect(resultado.registro == resultado.registros.count) }
            // parada sem progresso: os dois últimos registros iguais, e só então (o verificado tem precedência)
            let ultimosIguais = resultado.registros.count >= 2
                && resultado.registros[resultado.registros.count - 1].impressaoDigital == resultado.registros[resultado.registros.count - 2].impressaoDigital
            if resultado.motivoDaParada != .verificado { #expect((resultado.motivoDaParada == .semProgresso) == ultimosIguais) }
            if resultado.motivoDaParada == .verificado { #expect(resultado.registros.last?.verificadoEAprovado == true) }
            // só registrar_plano muda o plano registrado
            var anterior: JSONValor = .nulo
            for linha in ferramentas {
                if linha["nome"] != "registrar_plano" { #expect(linha["plano_registrado"] == anterior) }
                anterior = linha["plano_registrado"] ?? .nulo
            }
            // ouvir_previa nunca: nem na lista do servidor, nem na instrução, nem executada, nem com áudio guardado
            #expect(!sim.registro.ferramentas.contains("ouvir_previa") && sim.registro.ferramentas.count == 7)
            #expect(!sim.registro.sistema.contains("ouvir_previa") && sim.registro.sistema.contains(PlanejadorClaudeCode.linhaDoPrefixo))
            #expect(!ferramentas.contains { $0["nome"] == "ouvir_previa" } && resultado.consumo.trechosDeAudio == 0 && resultado.vereditosDeAudio.isEmpty)
            #expect(resultado.audioDesligado == PlanejadorClaudeCode.semAudio && resultado.idsDasInteracoes.isEmpty)
            // só as ferramentas anunciadas chegam às `FerramentasV2`
            let anunciadas = Set(sim.registro.ferramentas)
            #expect(ferramentas.allSatisfy { linha in linha["nome"]?.texto.map(anunciadas.contains) == true })
            // o registro: cada linha do Claude, o modelo antes das ferramentas dele, o início e o fim
            #expect(linhas.allSatisfy { $0["provedor"] == "claude-code" })
            #expect(linhas.first?["tipo"] == "inicio" && linhas.last?["tipo"] == "fim" && linhas.last?["motivo_da_parada"]?.texto == resultado.motivoDaParada.rawValue)
            var modeloAtual = 0
            for linha in linhas {
                if linha["tipo"] == "modelo" { modeloAtual = Int(linha["numero"]?.inteiro ?? -1) }
                if linha["tipo"] == "ferramenta", let id = linha["call_id"]?.texto, id.hasPrefix("toolu_sim_") {
                    #expect(Int(id.split(separator: "_")[2]) == modeloAtual, "\(id) saiu antes ou depois da mensagem dela")
                }
            }
            // o token nunca vai ao registro nem ao log; a chave de API nunca vai ao ambiente do processo
            #expect(!resultado.jsonl.contains(sim.registro.token) && !log.todas.contains { $0.contains(sim.registro.token) })
            #expect(sim.registro.ambiente["ANTHROPIC_API_KEY"] == nil && sim.registro.ambiente["ANTHROPIC_BASE_URL"] == nil)
        }
        print("LOOP CLAUDE: motivos de parada \(resumo.porMotivo.sorted { $0.key < $1.key })")
        let motivos = resumo.porMotivo
        for m in ["verificado", "sem_progresso", "sem_chamada", "orcamento_de_modelo", "sem plano"] { #expect((motivos[m] ?? 0) > 0, "\(m) nunca aconteceu") }
    }

    @Test("sessão certa, passo a passo: argv, ambiente, pedido, instrução, o registro em ordem e o verificado")
    func sessaoVerificada() async throws {
        let sim = ClaudeCodeSimulado(passos: [.chamadas([("carregar_skill", ["nome": "tensao-e-drop"]), BancadaDoClaude.registrar]), .chamadas([BancadaDoClaude.verificar])])
        let planejador = try BancadaDoClaude.planejador(sim, audio: true)
        let r = try await BancadaDoClaude.planejar(planejador)
        conferirEncerramento(sim)
        #expect(r.motivoDaParada == .verificado && r.registro == 1 && r.consumo.chamadasDeModelo == 2)
        #expect(BancadaDoClaude.tipos(r) == ["inicio", "modelo", "ferramenta", "ferramenta", "modelo", "ferramenta", "fim"])
        let linhas = BancadaDoClaude.linhas(r)
        #expect(linhas[1]["chamadas"] == ["carregar_skill", "registrar_plano"] && linhas[4]["chamadas"] == ["verificar_plano"])
        #expect(linhas[0]["origem_da_chave"] == "none" && linhas[0]["ferramentas"]?.lista?.count == 7)
        #expect(r.skills.map(\.nome).contains("tensao-e-drop"))
        let argv = sim.registro.argv
        #expect(argv.starts(with: ["-p", "--output-format", "stream-json", "--verbose", "--model", "sonnet", "--effort", "high", "--max-turns", "16"]))
        #expect(argv.contains("--strict-mcp-config") && argv.contains("--no-session-persistence") && !argv.contains("--bare"))
        #expect(sim.registro.ambiente["CLAUDE_CODE_DISABLE_AUTO_MEMORY"] == "1" && sim.registro.ambiente["PATH"] == "/usr/bin:/bin")
        let esperado = Prompts.planejarV2(analise: try PlanosDeLint.analise(), pedido: "remix house com drop forte", stems: BancadaDoClaude.stems, flags: [])
        #expect(sim.registro.entrada == esperado)
        let sistema = sim.registro.sistema
        #expect(sistema.hasSuffix(PlanejadorClaudeCode.linhaDoPrefixo) && !sistema.contains("ouvir_previa"), "áudio ligado no job, mas o Claude não recebe áudio")
        // o que o simulado anotou pode faltar a última (ele é encerrado no meio da resposta da ferramenta que fechou a sessão): vale o registro do app
        #expect(linhas.filter { $0["tipo"] == "ferramenta" }.compactMap { $0["nome"]?.texto } == ["carregar_skill", "registrar_plano", "verificar_plano"])
        #expect(sim.registro.ferramentas == ["obter_schema_plano", "carregar_skill", "inspecionar_analise", "lint_musical", "registrar_plano", "previa_secoes", "verificar_plano"])
        #expect(planejador.rotuloDoModelo == "claude sonnet [effort=high]")
    }

    @Test("o fim sem chamada de ferramenta é semChamada, e o teto do --max-turns é orcamentoDeModelo")
    func semChamadaETeto() async throws {
        let sim = ClaudeCodeSimulado(passos: [.chamadas([BancadaDoClaude.registrar]), .texto("Pronto.")])
        let r = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(sim))
        conferirEncerramento(sim)
        #expect(r.motivoDaParada == .semChamada && r.consumo.chamadasDeModelo == 2 && r.plano == r.registros[0].plano)

        let teto = ClaudeCodeSimulado(passos: [.chamadas([BancadaDoClaude.registrar]), .chamadas([("lint_musical", ["plano_json": BancadaDoV2.base])])])
        var orcamento = OrcamentoV2.padrao
        orcamento.chamadasDeModelo = 2
        let r2 = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(teto, orcamento: orcamento))
        conferirEncerramento(teto)
        #expect(r2.motivoDaParada == .orcamentoDeModelo && r2.consumo.chamadasDeModelo == 2 && teto.registro.mensagens == 2)
        #expect(teto.registro.argv.firstIndex(of: "--max-turns").map { teto.registro.argv[$0 + 1] } == "2")
    }

    @Test("segunda proteção: um claude que ignora o --max-turns é parado pelo supervisor, e a mensagem de fora do orçamento não roda ferramenta")
    func tetoIgnorado() async throws {
        var sim = ClaudeCodeSimulado(passos: [.chamadas([BancadaDoClaude.registrar]),
                                              .chamadas([("registrar_plano", ["plano_json": GeradoresDeSessaoV2.planos[1]])])])
        sim.ignorarTeto = true
        var orcamento = OrcamentoV2.padrao
        orcamento.chamadasDeModelo = 1
        let motor = MotorSimulado()
        let r = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(sim, motor: motor, orcamento: orcamento))
        conferirEncerramento(sim)
        #expect(r.motivoDaParada == .orcamentoDeModelo && r.consumo.chamadasDeModelo == 1 && r.registros.count == 1)
        #expect(sim.registro.chamadas.count <= 2)
    }

    @Test("sem orçamento de modelo, o claude nem é iniciado")
    func orcamentoZero() async throws {
        let sim = ClaudeCodeSimulado(passos: [.chamadas([BancadaDoClaude.registrar])])
        var orcamento = OrcamentoV2.padrao
        orcamento.chamadasDeModelo = 0
        await #expect(throws: PlanoInvalido.self) { _ = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(sim, orcamento: orcamento)) }
        #expect(sim.registro.argv.isEmpty && sim.registro.mensagens == 0)
    }

    @Test("sem nenhum plano registrado a sessão lança PlanoInvalido, mesmo parando por semChamada")
    func semPlano() async throws {
        let sim = ClaudeCodeSimulado(passos: [.texto("Não vou registrar nada.")])
        await #expect(throws: PlanoInvalido.self) { _ = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(sim)) }
        conferirEncerramento(sim)
    }

    // MARK: os erros

    @Test("o login que não é o da assinatura (apiKeySource) para a sessão antes de qualquer ferramenta")
    func foraDaAssinatura() async throws {
        var sim = ClaudeCodeSimulado(passos: [.chamadas([BancadaDoClaude.registrar]), .chamadas([BancadaDoClaude.verificar])])
        sim.origemDaChave = "ANTHROPIC_API_KEY"
        let motor = MotorSimulado()
        await #expect(throws: ErroDoClaudeCode.foraDaAssinatura("apiKeySource ANTHROPIC_API_KEY")) {
            _ = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(sim, motor: motor))
        }
        conferirEncerramento(sim)
        #expect(motor.renders.isEmpty)
        #expect(!sim.registro.chamadas.contains { $0.nome == "verificar_plano" && !$0.resposta.contains("encerrada") })
    }

    @Test("uma ferramenta ou um servidor fora do app no init encerra a sessão com erro de isolamento")
    func isolamento() async throws {
        var comFerramenta = ClaudeCodeSimulado(passos: [.chamadas([BancadaDoClaude.registrar])])
        comFerramenta.ferramentasExtras = ["Bash"]
        await #expect(throws: ErroDoClaudeCode.isolamento("a ferramenta Bash")) {
            _ = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(comFerramenta))
        }
        conferirEncerramento(comFerramenta)
        var comServidor = ClaudeCodeSimulado(passos: [.chamadas([BancadaDoClaude.registrar])])
        comServidor.servidoresExtras = ["github"]
        await #expect(throws: ErroDoClaudeCode.isolamento("o servidor MCP github")) {
            _ = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(comServidor))
        }
        conferirEncerramento(comServidor)
    }

    @Test("o result com erro vira ErroDoClaudeCode.sessao com a mensagem; sair sem result vira saida com o código")
    func errosDoProcesso() async throws {
        let limite = ClaudeCodeSimulado(passos: [.chamadas([BancadaDoClaude.registrar]), .erro("Claude AI usage limit reached")])
        await #expect(throws: ErroDoClaudeCode.sessao("Claude AI usage limit reached")) {
            _ = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(limite))
        }
        conferirEncerramento(limite)
        let saiu = ClaudeCodeSimulado(passos: [.sair(2)])
        await #expect(throws: ErroDoClaudeCode.saida(codigo: 2, ultimasLinhas: [])) {
            _ = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(saiu))
        }
        conferirEncerramento(saiu)
    }

    @Test("a conferência antes da sessão (login) barra o job sem subir servidor nem processo")
    func conferenciaAntes() async throws {
        let sim = ClaudeCodeSimulado(passos: [.chamadas([BancadaDoClaude.registrar])])
        let base = try BancadaDoClaude.planejador(sim)
        let planejador = PlanejadorClaudeCode(ferramentas: base.ferramentas, executavel: base.executavel, executor: sim,
                                              conferirAntes: { throw ErroDoClaudeCode.semLogin })
        await #expect(throws: ErroDoClaudeCode.semLogin) { _ = try await BancadaDoClaude.planejar(planejador) }
        #expect(sim.registro.argv.isEmpty)
    }

    @Test("5 minutos sem evento: erro de inatividade, o processo é encerrado e a pasta apagada")
    func inatividade() async throws {
        let sim = ClaudeCodeSimulado(passos: [.chamadas([BancadaDoClaude.registrar]), .mudo])
        let inicio = ContinuousClock.now
        await #expect(throws: ErroDoClaudeCode.inatividade(segundos: 0)) {
            _ = try await BancadaDoClaude.planejar(try BancadaDoClaude.planejador(sim, inatividade: .milliseconds(600)))
        }
        #expect(inicio.duration(to: .now) < .seconds(20))
        conferirEncerramento(sim)
    }

    @Test("cancelar o job encerra o processo e o servidor e lança CancellationError")
    func cancelamento() async throws {
        let sim = ClaudeCodeSimulado(passos: [.mudo])
        let planejador = try BancadaDoClaude.planejador(sim)
        let tarefa = Task { try await BancadaDoClaude.planejar(planejador) }
        try await Task.sleep(for: .milliseconds(500))
        tarefa.cancel()
        let inicio = ContinuousClock.now
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
        #expect(inicio.duration(to: .now) < .seconds(5))
        conferirEncerramento(sim)
    }
}
