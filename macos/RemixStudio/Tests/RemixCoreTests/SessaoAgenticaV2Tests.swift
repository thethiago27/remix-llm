import Foundation
import Testing
@testable import RemixCore

// Caracterização do Algoritmo 8 nos dois provedores que rodam o laço no app (Gemini v2 e Meta), sem rede e sem motor: o que vai em cada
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

    @Test("Gemini v2: turno vazio sem plano lança ErroGemini.semCandidato")
    func geminiTurnoVazio() async throws {
        let bancada = try Bancada()
        let transporte = TransporteRoteirizado(turnos: [TurnoDoModelo(idDaInteracao: "int_1")])
        await #expect(throws: ErroGemini.semCandidato(motivo: nil)) { _ = try await bancada.planejar(try bancada.gemini(transporte)) }
    }
}
