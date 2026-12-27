import Foundation
import Testing
@testable import RemixCore

// Caracterização do Algoritmo 8 nos dois provedores que rodam o laço no app (Gemini v2 e Meta) e do juiz compartilhado com o Claude Code: o que vai em cada
// requisição, as linhas do log, as linhas do `sessao-llm.jsonl` e o resultado. O laço da Meta não tinha teste nenhum; estes fixam o
// comportamento antes de os dois planejadores passarem a dividir o mesmo laço. Com `REMIX_CARACTERIZACAO=<pasta>`, cada teste grava o que
// observou (log, jsonl com `tempo_ms` zerado e requisições) para comparar duas versões do código com `diff`.

private func analiseSintetica() throws -> Analise {
    try Analise(json: [
        "bpm": 128.0,
        "tonalidade": ["tonica": 0, "modo": "maior"],
        "inicios_compasso": [0.0, 1.875, 3.75, 5.625, 7.5],
        "secoes": [[
            "id": "S1", "rotulo": "refrao", "compasso_inicio": 0, "compassos": 4, "energia": 0.9, "vocal": 0.8,
        ]],
        "duracao": 7.5,
        "notas_baixo": [0, 0, 0, 0],
        "acordes": [[0, "maior"], [0, "maior"], [0, "maior"], [0, "maior"]],
    ])
}

private final class LogCapturado: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [String] = []
    func anotar(_ linha: String) { trava.withLock { itens.append(linha) } }
    var linhas: [String] { trava.withLock { itens } }
}

/// O transporte simulado da Meta: responde com os turnos dados, em ordem, e guarda as requisições.
private final class TransporteMetaRoteirizado: TransporteMeta, @unchecked Sendable {
    private let trava = NSLock()
    private var recebidas: [RequisicaoMeta] = []
    private let turnos: [TurnoDoModelo]

    init(_ turnos: [TurnoDoModelo]) { self.turnos = turnos }

    func enviar(_ requisicao: RequisicaoMeta, chave: String) async throws -> TurnoDoModelo {
        let n = trava.withLock { recebidas.append(requisicao); return recebidas.count - 1 }
        return n < turnos.count ? turnos[n] : TurnoDoModelo(idDaInteracao: "resp_fim", passosBrutos: [], texto: "Encerrado.")
    }

    func testarChave(_ chave: String) async throws {}
    func contarTokens(_ texto: String, modelo: String, chave: String) async throws -> Int { 0 }

    var requisicoes: [RequisicaoMeta] { trava.withLock { recebidas } }
}

private enum TurnosDaMeta {
    static func raciocinio(_ n: Int) -> JSONValor {
        ["type": "reasoning", "id": .texto("rs_\(n)"), "summary": .lista([]), "encrypted_content": .texto("enc_\(n)")]
    }

    static func chamada(_ nome: String, _ argumentos: JSONValor, numero n: Int) -> TurnoDoModelo {
        let chamada = ChamadaDeFuncao(id: "call_\(n)_1", nome: nome, argumentos: argumentos)
        let passo: JSONValor = ["type": "function_call", "call_id": .texto(chamada.id), "name": .texto(nome),
                                "arguments": .texto(EscritorJSON.escrever(argumentos, indentacao: nil))]
        return TurnoDoModelo(idDaInteracao: "resp_\(n)", passosBrutos: [raciocinio(n), passo], chamadas: [chamada],
                             uso: ["input_tokens": .inteiro(Int64(100 * n)), "output_tokens": 50])
    }

    static func texto(_ t: String, numero n: Int) -> TurnoDoModelo {
        TurnoDoModelo(idDaInteracao: "resp_\(n)",
                      passosBrutos: [raciocinio(n), ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": .texto(t)]]]],
                      texto: t)
    }
}

private struct MotorSemRender: MotorDasFerramentasV2 {
    func previa(_ plano: Plano, id: String, guardarAudio: Bool) async throws -> (metricas: MetricasV2, masterEstudio: RelatorioMasterEstudio?) {
        throw CancellationError()
    }
    func renderInteiro(_ plano: Plano) async throws -> (metricas: MetricasV2, master: SinalDoMaster, masterEstudio: RelatorioMasterEstudio?) {
        throw CancellationError()
    }
    func trecho(daPrevia id: String, inicioS: Double, fimS: Double) async throws -> TrechoParaLLM { throw CancellationError() }
}

private struct Bancada {
    let analise: Analise
    let limiares: Limiares
    let ferramentas: FerramentasV2
    let log = LogCapturado()
    static let chave = "chave-da-caracterizacao"

    init() throws {
        analise = try analiseSintetica()
        limiares = try Limiares.doBundle()
        ferramentas = FerramentasV2(skills: try CatalogoDeSkills.carregarDoBundle())
    }

    /// O plano das regras para a análise sintética, como string JSON para `registrar_plano`.
    func planoJSON() throws -> String {
        EscritorJSON.escrever(try PlanejadorPorRegras(bpmAlvo: 128, estilo: "house").planejar(analise, stems: nil), indentacao: nil)
    }

    func meta(_ transporte: TransporteMetaRoteirizado) throws -> PlanejadorMeta {
        let log = self.log
        return try PlanejadorMeta(transporte: transporte, cofre: CofreDeChavesMetaEmMemoria(chaveInicial: Self.chave), ferramentas: ferramentas,
                                  aoRegistrarLog: { log.anotar($0) })
    }

    func gemini(_ transporte: TransporteRoteirizado, guardarNoServidor: Bool = false) throws -> PlanejadorGeminiV2 {
        let log = self.log
        return try PlanejadorGeminiV2(transporte: transporte, cofre: CofreDeChavesEmMemoria(chaveInicial: Self.chave), guardarNoServidor: guardarNoServidor,
                                      ferramentas: ferramentas, aoRegistrarLog: { log.anotar($0) })
    }

    func planejar(_ planejador: some PlanejadorAgentico) async throws -> ResultadoDoPlanejamentoV2 {
        try await planejador.planejarV2(analise, detalhes: nil, pedido: "um remix house", stems: nil, flags: [], limiares: limiares)
    }
}

/// O jsonl sem o tempo de cada linha (o único campo que muda de uma execução para outra).
private func semTempo(_ jsonl: String) -> String {
    jsonl.replacingOccurrences(of: #""tempo_ms": \d+"#, with: #""tempo_ms": 0"#, options: .regularExpression)
}

private func gravarCaracterizacao(_ nome: String, log: [String], jsonl: String = "", requisicoes: [String]) {
    guard let pasta = ProcessInfo.processInfo.environment["REMIX_CARACTERIZACAO"] else { return }
    let texto = (["# log"] + log + ["# jsonl", semTempo(jsonl), "# requisições"] + requisicoes).joined(separator: "\n")
    try? FileManager.default.createDirectory(atPath: pasta, withIntermediateDirectories: true)
    try? Data(texto.utf8).write(to: URL(fileURLWithPath: pasta).appendingPathComponent("\(nome).txt"))
}

private func descrever(_ r: RequisicaoMeta) -> String {
    "\(r.modelo) esforco=\(r.esforco?.rawValue ?? "-") ferramentas=\(r.ferramentas.map(\.nome)) instrucao=\(r.instrucaoDeSistema.count)c "
        + EscritorJSON.escrever(.lista(r.entradas), indentacao: nil)
}

private func descrever(_ r: RequisicaoAoModelo) -> String {
    "\(r.modelo) nivel=\(r.nivel?.rawValue ?? "-") store=\(r.guardarNoServidor) anterior=\(r.interacaoAnterior ?? "-") ferramentas=\(r.ferramentas.map(\.nome)) "
        + "instrucao=\(r.instrucaoDeSistema.count)c " + EscritorJSON.escrever(.lista(r.entradas), indentacao: nil)
}

@Suite("Caracterização do laço agêntico v2 (Gemini v2 e Meta)", .serialized)
struct SessaoAgenticaV2Tests {
    @Test("O histórico retém o necessário para a próxima interação e preserva os passos brutos locais", arguments: [true, false])
    func historicoPorModo(guardar: Bool) {
        var historico = HistoricoDaSessao(guardarNoServidor: guardar)
        let pedido = JSONValor.entradaDoUsuario(texto: "house")
        historico.anexarEntrada(pedido)
        let turno = Turnos.chamadas([("ouvir_previa", [:])], numero: 1)
        historico.registrarTurno(turno)
        let anteriores = guardar ? [] : [pedido] + turno.passosBrutos
        #expect(historico.entradasParaEnviar() == anteriores)
        let trecho = JSONValor.resultadoDeFuncao(id: "f1_1", nome: "ouvir_previa", texto: "P1", audio: .wav([0.2], taxa: 16000))
        historico.anexarEntrada(trecho)
        #expect(historico.entradasParaEnviar() == anteriores + [trecho])
        historico.removerAudio()
        #expect(historico.entradasParaEnviar() == anteriores + [trecho.semAudio()])
        historico.registrarTurno(Turnos.texto("fim", numero: 2))
        #expect(historico.idsDasInteracoes == (guardar ? ["int_1", "int_2"] : []))
        #expect(historico.entradasParaEnviar().isEmpty == guardar)
    }

    @Test("Após recusa do Gemini a sessão refaz as instruções e as ferramentas sem áudio")
    func recusaDeAudio() async throws {
        let b = try Bancada()
        let plano = try b.planoJSON()
        let transporte = TransporteRoteirizado { _, n in
            if n == 0 { throw ErroGemini.http(status: 400, mensagem: "audio not supported") }
            if n == 1 { return Turnos.chamadas([("registrar_plano", ["plano_json": .texto(plano)])], numero: 2) }
            return Turnos.texto("Pronto", numero: 3)
        }
        var historico = HistoricoDaSessao()
        historico.anexarEntrada(.resultadoDeFuncao(id: "p", nome: "ouvir_previa", texto: "P1", audio: .wav([0, 0.5], taxa: 16000)))
        let conversa = ConversaGeminiV2(transporte: transporte, modelo: "teste", nivel: nil, historico: historico)
        let ferramentas = FerramentasV2(motor: MotorSemRender(), skills: b.ferramentas.skills, audioExperimental: true)
        let sessao = SessaoAgenticaV2(ferramentas: ferramentas, construtorDeInstrucoes: .init(), juiz: nil, maxRejeicoesDoJuiz: 0,
                                      aoRegistrarLog: nil, aoProgredir: nil)
        let resultado = try await sessao.planejar(conversa, chave: Bancada.chave, analise: b.analise, detalhes: nil, pedido: "house",
                                                  stems: nil, flags: [], limiares: b.limiares, orcamento: .init())
        #expect(resultado.audioDesligado == "audio not supported")
        let envios = transporte.requisicoes
        #expect(envios.count == 3)
        for (i, envio) in envios.enumerated() {
            #expect(envio.entradas.contains(where: \.temAudio) == (i == 0))
            #expect(envio.instrucaoDeSistema.contains("ouvir_previa") == (i == 0))
            #expect(envio.ferramentas.contains { $0.nome == "ouvir_previa" } == (i == 0))
        }
    }

    @Test("Instruções e ferramentas ficam estáveis enquanto o histórico avança por 12 turnos")
    func contextoEstavel() async throws {
        let b = try Bancada()
        let plano = try b.planoJSON()
        let transporte = TransporteRoteirizado { _, n in
            if n == 11 { return Turnos.texto("Pronto", numero: 12) }
            if n == 10 { return Turnos.chamadas([("registrar_plano", ["plano_json": .texto(plano)])], numero: 11) }
            return Turnos.chamadas([("inspecionar_analise", ["aspecto": "secoes"])], numero: n + 1)
        }
        let planejador = try b.gemini(transporte)
        let inicio = ContinuousClock.now
        let resultado = try await b.planejar(planejador)
        if ProcessInfo.processInfo.environment["REMIX_MEDIR"] == "1" {
            print("Sessão de 12 turnos simulados em \(inicio.duration(to: .now))")
        }
        let envios = transporte.requisicoes
        let primeiro = try #require(envios.first)
        #expect(envios.count == 12 && resultado.consumo.chamadasDeModelo == 12)
        #expect(envios.allSatisfy { $0.instrucaoDeSistema == primeiro.instrucaoDeSistema && $0.ferramentas == primeiro.ferramentas })
        #expect(zip(envios, envios.dropFirst()).allSatisfy { $0.entradas.count < $1.entradas.count })
    }

    @Test("A Meta não recebe parâmetros de áudio, mesmo quando o motor dispõe de áudio experimental")
    func capacidadeDeAudio() async throws {
        let b = try Bancada()
        let transporte = TransporteMetaRoteirizado([TurnosDaMeta.texto("fim", numero: 1)])
        let ferramentas = FerramentasV2(motor: MotorSemRender(), skills: b.ferramentas.skills, audioExperimental: true)
        let meta = try PlanejadorMeta(transporte: transporte, cofre: CofreDeChavesMetaEmMemoria(chaveInicial: Bancada.chave), ferramentas: ferramentas)
        await #expect(throws: PlanoInvalido.self) { try await b.planejar(meta) }
        let declaracoes = try #require(transporte.requisicoes.first?.ferramentas)
        let previa = try #require(declaracoes.first { $0.nome == "previa_secoes" })
        #expect(previa.parametros?["properties"]?["com_audio"] == nil)
        #expect(!declaracoes.contains { $0.nome == "ouvir_previa" })
    }

    @Test("Meta: turno só de texto sem plano registrado lança PlanoInvalido com o modelo, no modelo principal e com o esforço alto")
    func metaSemPlano() async throws {
        let bancada = try Bancada()
        let transporte = TransporteMetaRoteirizado([TurnosDaMeta.texto("Pronto, sem plano.", numero: 1)])
        var erro: PlanoInvalido?
        do { _ = try await bancada.planejar(try bancada.meta(transporte)) } catch let e as PlanoInvalido { erro = e }
        #expect(erro?.erros == ["O modelo Meta (muse-wonder-1.0) encerrou sem registrar um plano válido via registrar_plano."])
        let requisicoes = transporte.requisicoes
        #expect(requisicoes.count == 1)
        #expect(requisicoes.first?.modelo == "muse-wonder-1.0" && requisicoes.first?.esforco == .high)
        #expect(requisicoes.first?.ferramentas.contains { $0.nome == "ouvir_previa" } == false)
        #expect(requisicoes.first?.entradas.count == 1 && requisicoes.first?.entradas.first?["role"] == "user")
        #expect(bancada.log.linhas.contains("Meta (planejamento) chamada 1: muse-wonder-1.0 [effort=high] (store=false)"))
        #expect(bancada.log.linhas.contains("Meta (planejamento) resposta 1: 0 chamada(s) de ferramenta, id=resp_1"))
        gravarCaracterizacao("meta-sem-plano", log: bancada.log.linhas, requisicoes: requisicoes.map(descrever))
    }

    @Test("Meta: chamada malformada manda o lembrete como mensagem do usuário, sem o raciocínio órfão antes dela")
    func metaMalformada() async throws {
        let bancada = try Bancada()
        let malformado = TurnoDoModelo(idDaInteracao: "resp_1", passosBrutos: [TurnosDaMeta.raciocinio(1)], motivoDeFim: "malformed_function_call",
                                       chamadaMalformada: true)
        let transporte = TransporteMetaRoteirizado([malformado, TurnosDaMeta.texto("Desisto.", numero: 2)])
        await #expect(throws: PlanoInvalido.self) { _ = try await bancada.planejar(try bancada.meta(transporte)) }
        let segunda = try #require(transporte.requisicoes.dropFirst().first)
        #expect(segunda.entradas.count == 2)
        #expect(segunda.entradas.last == .entradaUsuarioMeta(texto: PlanejadorGemini.lembreteDeChamada))
        gravarCaracterizacao("meta-malformada", log: bancada.log.linhas, requisicoes: transporte.requisicoes.map(descrever))
    }

    @Test("Meta: turno vazio sem plano lança ErroMeta.semCandidato")
    func metaTurnoVazio() async throws {
        let bancada = try Bancada()
        let transporte = TransporteMetaRoteirizado([TurnoDoModelo(idDaInteracao: "resp_1")])
        await #expect(throws: ErroMeta.semCandidato(motivo: nil)) { _ = try await bancada.planejar(try bancada.meta(transporte)) }
    }

    @Test("Meta: registrar_plano aceito e fim sem chamada devolvem o plano; o jsonl marca o provedor e o modelo, sem ids nem vereditos")
    func metaComPlano() async throws {
        let bancada = try Bancada()
        let transporte = TransporteMetaRoteirizado([
            TurnosDaMeta.chamada("registrar_plano", ["plano_json": .texto(try bancada.planoJSON())], numero: 1),
            TurnosDaMeta.texto("Plano registrado.", numero: 2),
        ])
        let r = try await bancada.planejar(try bancada.meta(transporte))
        #expect(r.provedor == "meta" && r.motivoDaParada == .semChamada && r.registro == 1)
        #expect(r.idsDasInteracoes.isEmpty && r.vereditosDeAudio.isEmpty && r.audioDesligado == nil)
        let linhasDoModelo = r.jsonl.split(separator: "\n").filter { $0.hasPrefix(#"{"tipo": "modelo""#) }
        #expect(linhasDoModelo.count == 2)
        #expect(linhasDoModelo.first?.hasPrefix(#"{"tipo": "modelo", "provedor": "meta", "modelo": "muse-wonder-1.0", "numero": 1, "#) == true)
        let segunda = try #require(transporte.requisicoes.dropFirst().first)
        #expect(segunda.entradas.last?["type"] == "function_call_output" && segunda.entradas.last?["call_id"] == "call_1_1")
        #expect(bancada.log.linhas.contains("Ferramenta 1 (registrar_plano): OK"))
        #expect(bancada.log.linhas.contains("Meta (planejamento): sessão encerrada (sem_chamada); plano do registro 1 de 1."))
        gravarCaracterizacao("meta-com-plano", log: bancada.log.linhas, jsonl: r.jsonl, requisicoes: transporte.requisicoes.map(descrever))
    }

    @Test("Gemini v2: o mesmo roteiro com store=false; o jsonl não marca o provedor e o resultado não guarda ids")
    func geminiComPlano() async throws {
        let bancada = try Bancada()
        let plano = try bancada.planoJSON()
        let transporte = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("registrar_plano", ["plano_json": .texto(plano)])], numero: 1),
            Turnos.texto("Plano registrado.", numero: 2),
        ])
        let r = try await bancada.planejar(try bancada.gemini(transporte))
        #expect(r.provedor == "gemini" && r.motivoDaParada == .semChamada && r.registro == 1 && r.idsDasInteracoes.isEmpty)
        let linhasDoModelo = r.jsonl.split(separator: "\n").filter { $0.hasPrefix(#"{"tipo": "modelo""#) }
        #expect(linhasDoModelo.first?.hasPrefix(#"{"tipo": "modelo", "numero": 1, "#) == true)
        #expect(bancada.log.linhas.contains { $0.hasPrefix("Gemini v2 chamada 1: ") && $0.hasSuffix(" (store=false)") })
        #expect(bancada.log.linhas.contains("Gemini v2 resposta 1: 1 chamada(s) de ferramenta, id=int_1"))
        #expect(bancada.log.linhas.contains("Gemini v2: sessão encerrada (sem_chamada); plano do registro 1 de 1."))
        let segunda = try #require(transporte.requisicoes.dropFirst().first)
        #expect(segunda.entradas.last?["type"] == "function_result" && segunda.entradas.last?["call_id"] == "f1_1")
        gravarCaracterizacao("gemini-com-plano", log: bancada.log.linhas, jsonl: r.jsonl, requisicoes: transporte.requisicoes.map(descrever))
    }

    @Test("Gemini v2 com store=true: só as entradas novas, o id anterior e os ids das interações no resultado")
    func geminiGuardado() async throws {
        let bancada = try Bancada()
        let transporte = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("registrar_plano", ["plano_json": .texto(try bancada.planoJSON())])], numero: 1),
            Turnos.texto("Plano registrado.", numero: 2),
        ])
        let r = try await bancada.planejar(try bancada.gemini(transporte, guardarNoServidor: true))
        #expect(r.idsDasInteracoes == ["int_1", "int_2"])
        let segunda = try #require(transporte.requisicoes.dropFirst().first)
        #expect(segunda.guardarNoServidor && segunda.interacaoAnterior == "int_1" && segunda.entradas.count == 1)
        #expect(bancada.log.linhas.contains { $0.hasPrefix("Gemini v2 chamada 2: ") && $0.hasSuffix(" (store=true)") })
        gravarCaracterizacao("gemini-guardado", log: bancada.log.linhas, jsonl: r.jsonl, requisicoes: transporte.requisicoes.map(descrever))
    }

    @Test("Gemini e Meta mantêm as correções sem o prefixo MCP e o provedor no formato de cada registro")
    func correcaoPeloJuiz() async throws {
        let bancada = try Bancada()
        let argumentos: JSONValor = ["plano_json": .texto(try bancada.planoJSON())]
        let juiz = JuizDeRespostaHeuristico()
        let gemini = TransporteRoteirizado(turnos: [
            Turnos.texto("Remix pronto.", numero: 1), Turnos.chamadas([("registrar_plano", argumentos)], numero: 2),
            Turnos.texto("Encerrado.", numero: 3),
        ])
        let meta = TransporteMetaRoteirizado([
            TurnosDaMeta.texto("Não tenho ferramentas.", numero: 1), TurnosDaMeta.chamada("registrar_plano", argumentos, numero: 2),
            TurnosDaMeta.texto("Encerrado.", numero: 3),
        ])
        let g = try await bancada.planejar(PlanejadorGeminiV2(transporte: gemini, cofre: CofreDeChavesEmMemoria(chaveInicial: Bancada.chave),
                                                              ferramentas: bancada.ferramentas, juiz: juiz))
        let m = try await bancada.planejar(PlanejadorMeta(transporte: meta, cofre: CofreDeChavesMetaEmMemoria(chaveInicial: Bancada.chave),
                                                          ferramentas: bancada.ferramentas, juiz: juiz))
        func linhaDoJuiz(_ r: ResultadoDoPlanejamentoV2) throws -> JSONValor {
            let linhas = try r.jsonl.split(separator: "\n").map { try LeitorJSON.ler(String($0)) }
            return try #require(linhas.first { $0["tipo"] == "juiz" })
        }
        let linhaGemini = try linhaDoJuiz(g)
        let linhaMeta = try linhaDoJuiz(m)
        #expect(linhaGemini["motivo"] == "conclusao_fantasma" && linhaGemini["provedor"] == nil)
        #expect(linhaMeta["motivo"] == "recusa_falsa" && linhaMeta["provedor"] == "meta")
        for pedido in [gemini.requisicoes.dropFirst().first?.entradas.last, meta.requisicoes.dropFirst().first?.entradas.last] {
            let texto = EscritorJSON.escrever(try #require(pedido), indentacao: nil)
            #expect(texto.contains("registrar_plano") && !texto.contains("mcp__"))
        }
    }

    @Test("Gemini v2: turno vazio sem plano lança ErroGemini.semCandidato")
    func geminiTurnoVazio() async throws {
        let bancada = try Bancada()
        let transporte = TransporteRoteirizado(turnos: [TurnoDoModelo(idDaInteracao: "int_1")])
        await #expect(throws: ErroGemini.semCandidato(motivo: nil)) { _ = try await bancada.planejar(try bancada.gemini(transporte)) }
    }
}

private extension Bancada {
    func claude(_ simulado: ClaudeCodeSimulado, orcamento: OrcamentoV2 = .padrao,
                juiz: (any JuizDeResposta)? = JuizDeRespostaHeuristico()) -> PlanejadorClaudeCode {
        PlanejadorClaudeCode(orcamento: orcamento, ferramentas: ferramentas, executavel: URL(fileURLWithPath: "/usr/bin/false"),
                             executor: simulado, juiz: juiz, aoRegistrarLog: { [log] in log.anotar($0) })
    }

    func registrarPlano() throws -> ClaudeCodeSimulado.Passo {
        .chamadas([("registrar_plano", ["plano_json": .texto(try planoJSON())])])
    }
}

@Suite("Juiz local do Claude Code no planejamento e na revisão do remix", .serialized)
struct JuizDoClaudeCodeTests {
    @Test("Ao alegar conclusão sem plano o Claude recebe o pedido original e uma correção com o saldo da sessão")
    func conclusaoSemPlano() async throws {
        let bancada = try Bancada()
        var limites = OrcamentoV2()
        limites.chamadasDeModelo = 4
        limites.execucoesDeFerramenta = 2
        let sim = ClaudeCodeSimulado(passos: [try bancada.registrarPlano(), .texto("Plano registrado.")],
                                     passosPorSessao: [[.chamadas([("obter_schema_plano", [:])]), .texto("Registrei o plano.")]])
        let r = try await bancada.planejar(bancada.claude(sim, orcamento: limites, juiz: JuizDeRespostaOnDevice()))
        #expect(r.registros.count == 1 && r.motivoDaParada == .semChamada)
        #expect(r.consumo.chamadasDeModelo == 4 && r.consumo.execucoesDeFerramenta == 2)
        #expect(r.consumo.limites == limites)
        let entradas = sim.registro.entradas
        try #require(entradas.count == 2)
        #expect(entradas[1].hasPrefix(entradas[0]) && entradas[1].dropFirst(entradas[0].count).contains("registrar_plano"))
        let argv = sim.registro.argv
        let teto = try #require(argv.firstIndex(of: "--max-turns"))
        #expect(argv[teto + 1] == "2")
        let linhas = try r.jsonl.split(separator: "\n").map { try LeitorJSON.ler(String($0)) }
        #expect(linhas.filter { $0["tipo"] == "modelo" }.compactMap { $0["numero"]?.inteiro } == [1, 2, 3, 4])
        let rejeicoes = linhas.filter { $0["tipo"] == "juiz" }
        try #require(rejeicoes.count == 1)
        #expect(rejeicoes[0]["provedor"] == "claude-code" && rejeicoes[0]["motivo"] == "conclusao_fantasma")
        #expect(rejeicoes[0]["rejeicao"] == 1)
        #expect(!r.jsonl.contains(sim.registro.token))
    }

    @Test("O Codex planeja com as mesmas ferramentas e o mesmo laço do juiz, e o registro diz codex e GPT")
    func planejaPeloCodex() async throws {
        let bancada = try Bancada()
        let registrar: CodexSimulado.Passo = .chamadas([("registrar_plano", ["plano_json": .texto(try bancada.planoJSON())])])
        for noExec in [true, false] {
            let sim = CodexSimulado(passos: [.chamadas([("obter_schema_plano", [:])], noExec: noExec), registrar, .texto("Plano registrado.")])
            let r = try await bancada.planejar(PlanejadorPorCLI(cli: CodexSimulado.cli(), ferramentas: bancada.ferramentas, executavel: URL(fileURLWithPath: "/usr/bin/false"),
                                                                executor: sim, juiz: JuizDeRespostaHeuristico(), aoRegistrarLog: { [log = bancada.log] in log.anotar($0) }))
            #expect(r.registros.count == 1 && r.motivoDaParada == .semChamada && r.provedor == "codex" && r.consumo.chamadasDeModelo == 3)
            #expect(r.audioDesligado == CodexCLI().semAudio && !r.jsonl.contains(sim.registro.token))
            #expect(!sim.registro.ferramentas.contains("ouvir_previa") && sim.registro.sistema.contains("AGENTS.md"))
        }
        #expect(bancada.log.linhas.contains { $0.hasPrefix("GPT chamada 1 de ") } && bancada.log.linhas.contains { $0.hasPrefix("Codex: sessão iniciada (gpt-6.3-astra") })
    }

    @Test("Com o Codex de verdade: o Astra lê as skills, registra um plano e a sessão termina dentro do orçamento", .enabled(if: CodexReal.ligado))
    func planejaPeloCodexReal() async throws {
        let bancada = try Bancada()
        let localizador = LocalizadorDoCodex()
        let executavel = try localizador.localizarOuFalhar()
        try await localizador.conferir(executavel)
        let inicio = ContinuousClock.now
        let r = try await bancada.planejar(PlanejadorPorCLI(codex: .astra, esforco: .low, ferramentas: bancada.ferramentas, executavel: executavel,
                                                            aoRegistrarLog: { [log = bancada.log] in log.anotar($0) }))
        print("CODEX-REAL plano: \(ContinuousClock.now - inicio), \(r.registros.count) registros, \(r.motivoDaParada), "
            + "\(r.consumo.chamadasDeModelo) chamadas de modelo e \(r.consumo.execucoesDeFerramenta) de ferramentas, skills \(r.skills)")
        for linha in bancada.log.linhas { print("CODEX-REAL log: \(linha.prefix(220))") }
        #expect(!r.registros.isEmpty && r.provedor == "codex" && r.consumo.chamadasDeModelo <= r.consumo.limites.chamadasDeModelo)
    }

    @Test("A revisão também corrige recusa falsa e mantém o plano e o relatório no pedido")
    func recusaNaRevisao() async throws {
        let bancada = try Bancada()
        let sim = ClaudeCodeSimulado(passos: [try bancada.registrarPlano()], passosPorSessao: [[.texto("Não tenho ferramentas.")]])
        let r = try await bancada.claude(sim).revisarV2(bancada.analise, detalhes: nil, pedido: "um remix house",
            planoAtual: LeitorJSON.ler(bancada.planoJSON()), relatorio: RelatorioDoVerificador(portoes: []),
            stems: nil, flags: [], limiares: bancada.limiares, restante: .padrao)
        #expect(r.registro == 1 && r.jsonl.contains("recusa_falsa"))
        let entradas = sim.registro.entradas
        try #require(entradas.count == 2)
        #expect(entradas[1].hasPrefix(entradas[0]))
        #expect(entradas[1].dropFirst(entradas[0].count).contains("mcp__remix__registrar_plano"))
    }

    @Test("Duas conclusões sem registro esgotam a única correção e não viram um plano")
    func soUmaCorrecao() async throws {
        let bancada = try Bancada()
        let sim = ClaudeCodeSimulado(passos: [.texto("Remix pronto.")])
        await #expect(throws: PlanoInvalido.self) { _ = try await bancada.planejar(bancada.claude(sim)) }
        #expect(sim.registro.sessoes == 2)
    }

    @Test("Com plano válido o juiz não interfere, mesmo se o texto final parecer recusa")
    func planoRegistrado() async throws {
        let bancada = try Bancada()
        let sim = ClaudeCodeSimulado(passos: [try bancada.registrarPlano(), .texto("Não consigo fazer isso.")])
        let r = try await bancada.planejar(bancada.claude(sim))
        #expect(r.registro == 1 && sim.registro.sessoes == 1)
        #expect(!r.jsonl.contains("recusa_falsa"))
    }

    @Test("Texto neutro, resposta vazia ou juiz desligado mantêm o erro sem nova chamada", arguments: ["Vou analisar.", "  ", "Remix pronto."])
    func semRejeicao(_ texto: String) async throws {
        let bancada = try Bancada()
        let sim = ClaudeCodeSimulado(passos: [.texto(texto)])
        let juiz = texto == "Remix pronto." ? nil : JuizDeRespostaHeuristico()
        await #expect(throws: PlanoInvalido.self) { _ = try await bancada.planejar(bancada.claude(sim, juiz: juiz)) }
        #expect(sim.registro.sessoes == 1)
    }

    @Test("A correção exige saldo para chamar o modelo e registrar o plano", arguments: [true, false])
    func semSaldo(esgotarModelo: Bool) async throws {
        let bancada = try Bancada()
        var limites = OrcamentoV2()
        if esgotarModelo { limites.chamadasDeModelo = 2 } else { limites.execucoesDeFerramenta = 1 }
        let sim = ClaudeCodeSimulado(passos: [.chamadas([("obter_schema_plano", [:])]), .texto("Plano registrado.")])
        await #expect(throws: PlanoInvalido.self) { _ = try await bancada.planejar(bancada.claude(sim, orcamento: limites)) }
        #expect(sim.registro.sessoes == 1)
    }

    @Test("Erro da CLI não é uma recusa do modelo")
    func erroDaCLI() async throws {
        let bancada = try Bancada()
        let sim = ClaudeCodeSimulado(passos: [.erro("Não tenho acesso.")])
        await #expect(throws: ErroDoClaudeCode.sessao("Não tenho acesso.")) { _ = try await bancada.planejar(bancada.claude(sim)) }
        #expect(sim.registro.sessoes == 1)
    }

    @Test("O cancelamento durante o julgamento impede uma nova chamada")
    func cancelarDuranteJulgamento() async throws {
        let bancada = try Bancada()
        let sim = ClaudeCodeSimulado(passos: [.texto("Plano registrado.")])
        let juiz = JuizDeRespostaOnDevice(estaAtivo: {
            withUnsafeCurrentTask { $0?.cancel() }
            return true
        })
        let tarefa = Task { try await bancada.planejar(bancada.claude(sim, juiz: juiz)) }
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
        #expect(sim.registro.sessoes == 1)
        #expect(!bancada.log.linhas.contains { $0.contains("solicitando correção") })
    }

    @Test("O juiz do Pipeline reconhece conclusão fora dos marcadores usando o modelo local da Apple",
          .enabled(if: ProcessInfo.processInfo.environment["REMIX_TESTE_JUIZ_LOCAL"] == "1"))
    func modeloLocalDaApple() async throws {
        let bancada = try Bancada()
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let pipeline = Pipeline(motor: MotorNativo(threads: 1, cacheDeCompassosMB: 16), repositorio: RepositorioDeProjetosEmDisco(raiz: raiz))
        var opcoes = OpcoesDoJob()
        opcoes.caminhoDoClaude = "/usr/bin/false"
        let planejador = try pipeline.fabricaDoClaudeCode(opcoes, bancada.ferramentas, { _ in }, { _ in })
        let juiz = try #require(planejador.juiz)
        let texto = "Já criei e salvei o plano completo do remix no projeto. Todas as seções estão prontas."
        #expect(try await JuizDeRespostaHeuristico().motivoDeRejeicao(texto) == nil)
        let sim = ClaudeCodeSimulado(passos: [try bancada.registrarPlano()], passosPorSessao: [[.texto(texto)]])
        let r = try await bancada.planejar(bancada.claude(sim, juiz: juiz))
        #expect(r.registro == 1 && r.jsonl.contains("conclusao_fantasma"))
    }
}
