import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefas 11.5 e 11.6 — Property 21: Loop do Gemini clássico, `extrairJSONDoTexto` (23 casos de helpers.json)
// e textos exatos das ferramentas e prompts (prompts.json).

/// Transporte simulado configurável para testar o loop do `PlanejadorGemini` nos dois modos (`store=false` e `store=true`).
private final class TransporteSimulado: TransporteGemini, @unchecked Sendable {
    let tipo: TipoDeTransporte
    private let trava = NSLock()
    private var fila: [TurnoDoModelo]
    private var requisicoesRecebidas: [RequisicaoAoModelo] = []
    private var chavesRecebidas: [String] = []
    private var erroProgramado: (any Error)?

    init(
        tipo: TipoDeTransporte = .interactions,
        turnos: [TurnoDoModelo],
        erro: (any Error)? = nil
    ) {
        self.tipo = tipo
        self.fila = turnos
        self.erroProgramado = erro
    }

    func enviar(_ requisicao: RequisicaoAoModelo, chave: String) async throws -> TurnoDoModelo {
        try Task.checkCancellation()
        return try consumirProximo(requisicao, chave: chave)
    }

    private func consumirProximo(_ requisicao: RequisicaoAoModelo, chave: String) throws -> TurnoDoModelo {
        trava.lock()
        defer { trava.unlock() }
        requisicoesRecebidas.append(requisicao)
        chavesRecebidas.append(chave)
        if let erro = erroProgramado {
            throw erro
        }
        return fila.isEmpty
            ? TurnoDoModelo(
                idDaInteracao: "int_fim_\(requisicoesRecebidas.count)",
                passosBrutos: [["type": "model_output", "content": [["type": "text", "text": "Encerrado."]]]],
                texto: "Encerrado."
            )
            : fila.removeFirst()
    }

    var requisicoes: [RequisicaoAoModelo] {
        trava.lock()
        defer { trava.unlock() }
        return requisicoesRecebidas
    }

    var chaves: [String] {
        trava.lock()
        defer { trava.unlock() }
        return chavesRecebidas
    }
}

private final class Coletor<T>: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [T] = []
    func adicionar(_ item: T) {
        trava.lock()
        itens.append(item)
        trava.unlock()
    }
    var todos: [T] {
        trava.lock()
        defer { trava.unlock() }
        return itens
    }
}

/// `GeradoresDeRespostaGemini` (design.md): gera sequências arbitrárias de turnos da Interactions API
/// misturando pensamentos com assinatura, chamadas válidas/inválidas/malformadas, pedidos de schema,
/// ferramentas desconhecidas, `plano_json` como string ou objeto e texto final.
private enum GeradoresDeRespostaGemini {
    struct Cenario {
        let turnos: [TurnoDoModelo]
        let guardaNoServidor: Bool
        let tipoDeTransporte: TipoDeTransporte
    }

    static func gerar(
        _ g: inout GeradorAleatorio,
        planosValidos: [JSONValor],
        planoInvalido: JSONValor
    ) -> Cenario {
        let guarda = g.sorte(0.5)
        let tipo: TipoDeTransporte = g.sorte(0.8) ? .interactions : .generateContent
        let qtdTurnos = 1 + g.inteiro(11)  // inclui sequências acima do limite de 8 chamadas
        var turnos: [TurnoDoModelo] = []
        var contadorChamadas = 0

        for idxTurno in 1...qtdTurnos {
            let idInteracao = "int_\(idxTurno)_\(g.inteiro(10000))"
            let assinatura = "sig_\(idxTurno)_\(g.proximo())"
            let passoPensamento: JSONValor = [
                "type": "thought",
                "signature": .texto(assinatura),
                "summary": [["type": "text", "text": .texto("Raciocínio do turno \(idxTurno)")]],
            ]
            let uso: JSONValor = [
                "total_input_tokens": .inteiro(Int64(100 + idxTurno * 15)),
                "total_output_tokens": .inteiro(Int64(40 + g.inteiro(120))),
            ]

            let kind = g.inteiro(10)
            let forcarFinal = (idxTurno == qtdTurnos && qtdTurnos < 8)
            if !forcarFinal && kind == 0 {
                // Chamada de função malformada
                turnos.append(TurnoDoModelo(
                    idDaInteracao: idInteracao,
                    passosBrutos: [passoPensamento],
                    chamadas: [],
                    texto: "",
                    motivoDeFim: "MALFORMED_FUNCTION_CALL",
                    uso: uso,
                    chamadaMalformada: true
                ))
            } else if forcarFinal || kind == 1 {
                // Turno só de texto (pode conter JSON válido, inválido ou texto comum)
                let modoTexto = g.inteiro(4)
                let texto: String
                switch modoTexto {
                case 0:
                    let p = g.escolher(planosValidos)
                    texto = "Segue o arranjo:\n```json\n\(EscritorJSON.escrever(p))\n```"
                case 1:
                    texto = "```json\n\(EscritorJSON.escrever(planoInvalido))\n```"
                case 2:
                    texto = "Não consegui gerar um plano."
                default:
                    texto = "Plano concluído."
                }
                let passoSaida: JSONValor = [
                    "type": "model_output",
                    "content": [["type": "text", "text": .texto(texto)]],
                ]
                turnos.append(TurnoDoModelo(
                    idDaInteracao: idInteracao,
                    passosBrutos: [passoPensamento, passoSaida],
                    chamadas: [],
                    texto: texto,
                    uso: uso
                ))
            } else {
                // Turno com 1 a 3 chamadas de ferramenta
                let nCalls = 1 + g.inteiro(3)
                var passos: [JSONValor] = [passoPensamento]
                var chamadas: [ChamadaDeFuncao] = []

                for _ in 0..<nCalls {
                    contadorChamadas += 1
                    let callId = "call_\(idxTurno)_\(contadorChamadas)"
                    let tipoTool = g.inteiro(7)
                    let nome: String
                    let args: JSONValor

                    switch tipoTool {
                    case 0:
                        nome = "obter_schema_plano"
                        args = [:]
                    case 1:
                        // Plano válido como string JSON
                        nome = "registrar_plano"
                        let p = g.escolher(planosValidos)
                        args = ["plano_json": .texto(EscritorJSON.escrever(p, indentacao: nil))]
                    case 2:
                        // Plano válido como objeto direto (aceito como no Python)
                        nome = "registrar_plano"
                        args = ["plano_json": g.escolher(planosValidos)]
                    case 3:
                        // Plano inválido
                        nome = "registrar_plano"
                        args = ["plano_json": .texto(EscritorJSON.escrever(planoInvalido, indentacao: nil))]
                    case 4:
                        // JSON malformado
                        nome = "registrar_plano"
                        args = ["plano_json": .texto("{\"bpm\": erro}")]
                    case 5:
                        // Ferramenta desconhecida
                        nome = "ferramenta_desconhecida_\(g.inteiro(5))"
                        args = ["x": 1]
                    default:
                        // Plano mutado aleatoriamente
                        nome = "registrar_plano"
                        let mutado = GeradoresDePlano.mutar(g.escolher(planosValidos), &g, vezes: 1 + g.inteiro(2))
                        args = ["plano_json": .texto(EscritorJSON.escrever(mutado, indentacao: nil))]
                    }

                    passos.append([
                        "type": "function_call",
                        "id": .texto(callId),
                        "name": .texto(nome),
                        "arguments": args,
                    ])
                    chamadas.append(ChamadaDeFuncao(id: callId, nome: nome, argumentos: args))
                }

                turnos.append(TurnoDoModelo(
                    idDaInteracao: idInteracao,
                    passosBrutos: passos,
                    chamadas: chamadas,
                    texto: "",
                    uso: uso
                ))
            }
        }

        return Cenario(turnos: turnos, guardaNoServidor: guarda, tipoDeTransporte: tipo)
    }
}

@Suite("Loop do planejador Gemini (Property 21)")
struct LoopGeminiTests {
    @Test("extrairJSONDoTexto bate nos 23 casos de planejamento/helpers.json (inclusive NaN e Infinity)")
    func extrairJSONTodosOs23Casos() throws {
        let helpers = try #require(LeitorJSON.ler(Referencias.texto("planejamento/helpers.json")).objeto)
        let casos = try #require(helpers["extrair_json_texto"]?.lista)
        #expect(casos.count == 23)

        for (indice, caso) in casos.enumerated() {
            let obj = try #require(caso.objeto)
            let texto = try #require(obj["texto"]?.texto)
            let esperado = try #require(obj["resultado"])
            let obtido = PlanejadorGemini.extrairJSONDoTexto(texto) ?? .nulo
            // Compara via EscritorJSON para suportar NaN (Double.nan != Double.nan) e ordem de chaves.
            #expect(
                EscritorJSON.escrever(obtido, indentacao: nil) == EscritorJSON.escrever(esperado, indentacao: nil),
                "caso \(indice): texto=\(reprPython(.texto(texto)))"
            )
        }
    }

    @Test("prompts de planejar/revisar e textos exatos das ferramentas batem byte a byte com prompts.json")
    func paridadeComPromptsJson() async throws {
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let raiz = try #require(LeitorJSON.ler(Referencias.texto("planejamento/sintetica/prompts.json")).objeto)
        let casos = try #require(raiz["casos"]?.lista)
        #expect(casos.count == 4)

        // Confere declarações das ferramentas (nomes e docstrings exatas de antigravity.py)
        let primeiroCfg = try #require(casos[0]["config"]?.objeto)
        let docstrings = try #require(primeiroCfg["docstrings"]?.objeto)
        #expect(PlanejadorGemini.ferramentasClassicas.map(\.nome) == ["obter_schema_plano", "registrar_plano"])
        #expect(PlanejadorGemini.ferramentasClassicas[0].descricao == docstrings["obter_schema_plano"]?.texto)
        #expect(PlanejadorGemini.ferramentasClassicas[1].descricao == docstrings["registrar_plano"]?.texto)

        // Executa uma sessão real (com transporte simulado) exercitando TODAS as 5 respostas de ferramenta do caso 0 de prompts.json!
        let caso0 = try #require(casos[0].objeto)
        let stems: Set<String> = ["other", "vocals"]
        let respostasEsperadas = try #require(caso0["ferramentas_respostas"]?.objeto)
        let planoBom = PlanejadorPorRegras(bpmAlvo: 124, estilo: .house).planejar(analise, stems: stems)
        var planoRuimObj = try #require(planoBom.objeto)
        var secoesRuins = try #require(planoRuimObj["secoes"]?.lista)
        secoesRuins[0] = secoesRuins[0].comChave("compassos", .inteiro(5))
        secoesRuins[1] = secoesRuins[1].comChave("bateria_original", .booleano(true))
        planoRuimObj["secoes"] = .lista(secoesRuins)
        let planoRuim = JSONValor.objeto(planoRuimObj)
        let planoComAviso = planoBom.comChave("bpm", .real(139.3))

        let turnos: [TurnoDoModelo] = [
            TurnoDoModelo(
                idDaInteracao: "t1",
                passosBrutos: [
                    ["type": "function_call", "id": "c1", "name": "obter_schema_plano", "arguments": [:]],
                    ["type": "function_call", "id": "c2", "name": "registrar_plano", "arguments": ["plano_json": "{\"bpm\": }"]],
                    ["type": "function_call", "id": "c3", "name": "registrar_plano", "arguments": ["plano_json": .texto(EscritorJSON.escrever(planoRuim, indentacao: nil))]],
                    ["type": "function_call", "id": "c4", "name": "registrar_plano", "arguments": ["plano_json": .texto(EscritorJSON.escrever(planoComAviso, indentacao: nil))]],
                    ["type": "function_call", "id": "c5", "name": "registrar_plano", "arguments": ["plano_json": planoBom]],  // objeto direto!
                    ["type": "function_call", "id": "c6", "name": "nao_existe", "arguments": [:]],
                ],
                chamadas: [
                    ChamadaDeFuncao(id: "c1", nome: "obter_schema_plano", argumentos: [:]),
                    ChamadaDeFuncao(id: "c2", nome: "registrar_plano", argumentos: ["plano_json": "{\"bpm\": }"]),
                    ChamadaDeFuncao(id: "c3", nome: "registrar_plano", argumentos: ["plano_json": .texto(EscritorJSON.escrever(planoRuim, indentacao: nil))]),
                    ChamadaDeFuncao(id: "c4", nome: "registrar_plano", argumentos: ["plano_json": .texto(EscritorJSON.escrever(planoComAviso, indentacao: nil))]),
                    ChamadaDeFuncao(id: "c5", nome: "registrar_plano", argumentos: ["plano_json": planoBom]),
                    ChamadaDeFuncao(id: "c6", nome: "nao_existe", argumentos: [:]),
                ]
            ),
            TurnoDoModelo(
                idDaInteracao: "t2",
                passosBrutos: [["type": "model_output", "content": [["type": "text", "text": "Pronto."]]]],
                texto: "Pronto."
            ),
        ]

        let transporte = TransporteSimulado(turnos: turnos)
        let cofre = CofreDeChavesEmMemoria(chaveInicial: "chave-prompts-test")
        let planejador = try PlanejadorGemini(modelo: nil, nivel: nil, transporte: transporte, cofre: cofre, guardarNoServidor: true)
        let obtido = try await planejador.planejar(analise, pedido: "", stems: stems)
        #expect(obtido == planoBom)

        // Confere prompt inicial e instrução do sistema contra prompts.json
        #expect(transporte.requisicoes.count == 2)
        #expect(transporte.requisicoes[0].instrucaoDeSistema == primeiroCfg["instrucoes_do_sistema"]?.texto)
        let entradaInicial = transporte.requisicoes[0].entradas[0]["content"]?.lista?[0]["text"]?.texto
        #expect(entradaInicial == caso0["prompt"]?.texto)

        // Confere cada uma das 6 respostas de ferramenta enviadas na 2ª requisição
        let resultados = transporte.requisicoes[1].entradas
        #expect(resultados.count == 6)
        func textoDoResultado(_ i: Int) -> String? { resultados[i]["result"]?.lista?[0]["text"]?.texto }

        #expect(textoDoResultado(0) == respostasEsperadas["obter_schema_plano"]?.texto)
        #expect(textoDoResultado(1) == respostasEsperadas["registrar_plano_json_malformado"]?.texto)
        #expect(textoDoResultado(2) == respostasEsperadas["registrar_plano_com_erros"]?.texto)
        #expect(textoDoResultado(3) == respostasEsperadas["registrar_plano_com_aviso"]?.texto)
        #expect(textoDoResultado(4) == respostasEsperadas["registrar_plano_ok"]?.texto)
        #expect(textoDoResultado(5) == "ERRO: ferramenta desconhecida.")

        // Confere também o prompt de `revisar` (caso 3 de prompts.json)
        let casoRevisar = try #require(casos[3].objeto)
        let relatorio: JSONValor = [
            "lufs_integrado": -11.2,
            "lufs_alvo": -10.0,
            "pico_dbfs": -1.0,
            "secoes": [],
            "problemas": ["Seção 2 (verso): exemplo."],
        ]
        let tRev = TransporteSimulado(turnos: [
            TurnoDoModelo(
                idDaInteracao: "r1",
                passosBrutos: [["type": "model_output", "content": [["type": "text", "text": .texto("```json\n\(EscritorJSON.escrever(planoBom))\n```")]]]],
                texto: "```json\n\(EscritorJSON.escrever(planoBom))\n```"
            ),
        ])
        let pRev = try PlanejadorGemini(modelo: nil, nivel: nil, transporte: tRev, cofre: cofre)
        let revisado = try await pRev.revisar(analise, pedido: "house", planoAtual: planoBom, relatorio: relatorio, stems: stems)
        #expect(revisado == planoBom)
        let promptRevisarEnviado = tRev.requisicoes[0].entradas[0]["content"]?.lista?[0]["text"]?.texto
        #expect(promptRevisarEnviado == casoRevisar["prompt"]?.texto)
    }

    @Test("chamada malformada envia lembrete, conta no limite de modelo, e eventos de log registram chamadas, erros e tokens sem a chave")
    func chamadaMalformadaELogs() async throws {
        let analise = try AnalisesDeReferencia.carregar("demo")
        let planoValido = PlanejadorPorRegras(estilo: .brazilianBass).planejar(analise, stems: ["vocals", "other"])
        let chave = "segredo-loop-98765"

        let eventos = Coletor<EventoDoPlanejadorGemini>()
        let logs = Coletor<String>()

        let turnos: [TurnoDoModelo] = [
            TurnoDoModelo(
                idDaInteracao: "m1",
                passosBrutos: [],
                chamadas: [],
                texto: "",
                motivoDeFim: "MALFORMED_FUNCTION_CALL",
                uso: ["total_input_tokens": 50, "total_output_tokens": 10],
                chamadaMalformada: true
            ),
            TurnoDoModelo(
                idDaInteracao: "m2",
                passosBrutos: [["type": "function_call", "id": "call_ok", "name": "registrar_plano", "arguments": ["plano_json": planoValido]]],
                chamadas: [ChamadaDeFuncao(id: "call_ok", nome: "registrar_plano", argumentos: ["plano_json": planoValido])],
                uso: ["total_input_tokens": 90, "total_output_tokens": 45]
            ),
            TurnoDoModelo(
                idDaInteracao: "m3",
                passosBrutos: [["type": "model_output", "content": [["type": "text", "text": "Concluído."]]]],
                texto: "Concluído.",
                uso: ["total_input_tokens": 110, "total_output_tokens": 5]
            ),
        ]

        let transporte = TransporteSimulado(turnos: turnos)
        let cofre = CofreDeChavesEmMemoria(chaveInicial: chave)
        let planejador = try PlanejadorGemini(
            modelo: "gemini-4-neon",
            nivel: .xhigh,
            transporte: transporte,
            cofre: cofre,
            guardarNoServidor: true,
            aoRegistrarEvento: { eventos.adicionar($0) },
            aoRegistrarLog: { logs.adicionar($0) }
        )

        let resultado = try await planejador.executarSessaoDetalhada(
            analise: analise,
            prompt: Prompts.planejar(analise: analise, pedido: "brazilian bass", stems: ["vocals", "other"]),
            stems: ["vocals", "other"]
        )
        #expect(resultado.plano == planoValido)
        #expect(resultado.chamadasDoModelo == 3)
        #expect(resultado.chamadasDeFerramenta == 1)
        #expect(resultado.idsDasInteracoes == ["m1", "m2", "m3"])

        // Na 2ª requisição, deve ter chegado o lembrete pedindo registrar_plano(plano_json=...)
        let lembreteEnviado = transporte.requisicoes[1].entradas[0]["content"]?.lista?[0]["text"]?.texto ?? ""
        #expect(lembreteEnviado.contains("registrar_plano(plano_json=...)"))

        // Confere logs: chamadas, malformada, ferramenta, tokens e nenhuma ocorrência da chave
        let textosLog = logs.todos
        #expect(textosLog.contains { $0.contains("malformada") })
        #expect(textosLog.contains { $0.contains("tokens=") })
        #expect(textosLog.contains { $0.contains("registrar_plano") })
        for linha in textosLog {
            #expect(!linha.contains(chave))
        }
        #expect(eventos.todos.contains { if case .chamadaMalformada(1, _) = $0 { true } else { false } })
    }

    @Test("falha limpa sem chave, sem candidato (bloqueio) e sem plano válido (PlanoInvalido)")
    func falhasLimpas() async throws {
        let analise = try AnalisesDeReferencia.carregar("demo")

        // Sem chave
        let semChave = try PlanejadorGemini(
            transporte: TransporteSimulado(turnos: []),
            cofre: CofreDeChavesEmMemoria()
        )
        await #expect(throws: ErroGemini.semChave) {
            _ = try await semChave.planejar(analise, pedido: "house", stems: nil)
        }

        // Bloqueado sem candidato
        let cofre = CofreDeChavesEmMemoria(chaveInicial: "k")
        let bloqueado = try PlanejadorGemini(
            transporte: TransporteSimulado(turnos: [
                TurnoDoModelo(idDaInteracao: "b1", passosBrutos: [], chamadas: [], texto: "", motivoDeBloqueio: "SAFETY"),
            ]),
            cofre: cofre
        )
        await #expect(throws: ErroGemini.semCandidato(motivo: "SAFETY")) {
            _ = try await bloqueado.planejar(analise, pedido: "house", stems: nil)
        }

        // Encerra sem plano válido -> PlanoInvalido com errorDescription do Python
        let mudo = try PlanejadorGemini(
            transporte: TransporteSimulado(turnos: [
                TurnoDoModelo(
                    idDaInteracao: "m1",
                    passosBrutos: [["type": "model_output", "content": [["type": "text", "text": "não consegui gerar"]]]],
                    texto: "não consegui gerar"
                ),
            ]),
            cofre: cofre
        )
        do {
            _ = try await mudo.planejar(analise, pedido: "house", stems: nil)
            Issue.record("esperava PlanoInvalido")
        } catch let erro as PlanoInvalido {
            #expect(erro.erros == ["O Gemini encerrou sem registrar um plano válido via registrar_plano."])
            #expect(erro.errorDescription?.hasPrefix("O LLM não conseguiu gerar um plano válido:\n- ") == true)
        }
        // Erro vindo do transporte citando a chave é sanitizado no erro lançado e no log
        let segredoErro = "AIza-CHAVE-EM-ERRO-DO-TRANSPORTE"
        let logsErro = Coletor<String>()
        let comErroVazado = try PlanejadorGemini(
            transporte: TransporteSimulado(
                turnos: [],
                erro: ErroGemini.http(status: 500, mensagem: "Falha interna citando \(segredoErro)")
            ),
            cofre: CofreDeChavesEmMemoria(chaveInicial: segredoErro),
            aoRegistrarLog: { logsErro.adicionar($0) }
        )
        do {
            _ = try await comErroVazado.planejar(analise, pedido: "house", stems: nil)
            Issue.record("esperava ErroGemini.http")
        } catch let erro as ErroGemini {
            #expect(!(erro.errorDescription ?? "").contains(segredoErro))
            #expect(!String(describing: erro).contains(segredoErro))
        }
        #expect(!logsErro.todos.isEmpty)
        for linha in logsErro.todos {
            #expect(!linha.contains(segredoErro))
        }
    }

    @Test("Property 21: para toda sequência gerada de turnos (store=false e store=true), respeita limites, histórico, call_id, último plano válido e privacidade da chave")
    func propriedadeLoopDoGemini() async throws {
        let analise = try AnalisesDeReferencia.carregar("demo")
        let stems: Set<String> = ["vocals", "other"]
        let planosValidos = [
            PlanejadorPorRegras(bpmAlvo: 122, estilo: .house).planejar(analise, stems: stems),
            PlanejadorPorRegras(bpmAlvo: 124, estilo: .brazilianBass).planejar(analise, stems: stems),
            PlanejadorPorRegras(bpmAlvo: 126, estilo: .pianoHouse).planejar(analise, stems: stems),
        ]
        let planoInvalido = planosValidos[0].comChave("bpm", .real(500.0))
        let chaveSecreta = "AIza-SEGREDO-PROPRIEDADE-21"
        let serializer = TransporteInteractions()

        await propertyCheck(count: 160, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let cenario = GeradoresDeRespostaGemini.gerar(
                &g,
                planosValidos: planosValidos,
                planoInvalido: planoInvalido
            )

            let transporte = TransporteSimulado(tipo: cenario.tipoDeTransporte, turnos: cenario.turnos)
            let cofre = CofreDeChavesEmMemoria(chaveInicial: chaveSecreta)
            let logs = Coletor<String>()
            let planejador = try! PlanejadorGemini(
                modelo: "gemini-4-hydrogen",
                nivel: nil,
                transporte: transporte,
                cofre: cofre,
                guardarNoServidor: cenario.guardaNoServidor,
                aoRegistrarLog: { logs.adicionar($0) }
            )

            // Simula o oráculo da propriedade para saber qual plano (se algum) deveria vencer.
            var ultimoPlanoValidoEsperado: JSONValor? = nil
            var textoFinalEsperado = ""
            var chamadasModeloSim = 0
            var chamadasToolSim = 0
            var passosAcumulados: [JSONValor] = []
            var turnosConsumidos: [TurnoDoModelo] = []

            sim: for turno in cenario.turnos {
                guard chamadasModeloSim < 8 else { break sim }
                chamadasModeloSim += 1
                turnosConsumidos.append(turno)
                passosAcumulados.append(contentsOf: turno.passosBrutos)
                if turno.chamadaMalformada { continue sim }
                if turno.chamadas.isEmpty {
                    textoFinalEsperado = turno.texto
                    break sim
                }
                for chamada in turno.chamadas {
                    guard chamadasToolSim < 12 else { break sim }
                    chamadasToolSim += 1
                    if chamada.nome == "registrar_plano",
                       case .objeto(let args) = chamada.argumentos,
                       let bruto = args["plano_json"] {
                        let dados: JSONValor?
                        if case .texto(let s) = bruto {
                            dados = try? LeitorJSON.ler(s)
                        } else {
                            dados = bruto
                        }
                        if let dados, validarPlano(dados, analise: analise, stems: stems).ok {
                            ultimoPlanoValidoEsperado = dados
                        }
                    }
                }
            }
            if ultimoPlanoValidoEsperado == nil,
               let cand = PlanejadorGemini.extrairJSONDoTexto(textoFinalEsperado),
               validarPlano(cand, analise: analise, stems: stems).ok {
                ultimoPlanoValidoEsperado = cand
            }

            // Executa o planejador real
            var planoObtido: JSONValor? = nil
            var erroObtido: Error? = nil
            do {
                planoObtido = try await planejador.planejar(analise, pedido: "house", stems: stems)
            } catch {
                erroObtido = error
            }

            let requisicoes = transporte.requisicoes

            // 1. Limite de no máximo 8 chamadas de modelo e 12 de ferramenta
            #expect(requisicoes.count <= 8)
            #expect(requisicoes.count == chamadasModeloSim)
            #expect(chamadasToolSim <= 12)

            // 2. Resultado: devolve o último plano válido registrado ou lança PlanoInvalido
            if let esperado = ultimoPlanoValidoEsperado {
                #expect(planoObtido == esperado)
                #expect(erroObtido == nil)
                if let planoObtido {
                    #expect(validarPlano(planoObtido, analise: analise, stems: stems).ok)
                }
            } else {
                #expect(planoObtido == nil)
                let planoErr = erroObtido as? PlanoInvalido
                #expect(planoErr != nil)
                #expect(!(planoErr?.erros.isEmpty ?? true))
            }

            // 3, 4 e 5. Invariantes de histórico (`store=false` vs `store=true`), `call_id` e envio contínuo de tools/system/nivel
            var passosEsperadosNoCliente: [JSONValor] = []
            for (i, req) in requisicoes.enumerated() {
                #expect(req.instrucaoDeSistema == Prompts.instrucoesDoAgente)
                #expect(req.ferramentas == PlanejadorGemini.ferramentasClassicas)
                #expect(req.nivel == .high)
                #expect(req.guardarNoServidor == cenario.guardaNoServidor)

                // Corpo serializado nunca contém a chave
                let corpoTexto = EscritorJSON.escrever(serializer.montarCorpo(req), indentacao: nil)
                #expect(!corpoTexto.contains(chaveSecreta))

                if cenario.guardaNoServidor {
                    if i == 0 {
                        #expect(req.interacaoAnterior == nil)
                        #expect(req.entradas.count == 1)
                    } else {
                        let anterior = turnosConsumidos[i - 1]
                        #expect(req.interacaoAnterior == anterior.idDaInteracao)
                        // Apenas entradas novas (lembrete ou function_result do turno anterior)
                        if anterior.chamadaMalformada {
                            #expect(req.entradas.count == 1)
                            #expect(req.entradas[0]["type"] == .texto("user_input"))
                        } else {
                            #expect(req.entradas.count == anterior.chamadas.count)
                            for (res, call) in zip(req.entradas, anterior.chamadas) {
                                #expect(res["type"] == .texto("function_result"))
                                #expect(res["call_id"] == .texto(call.id))
                                #expect(res["name"] == .texto(call.nome))
                            }
                        }
                    }
                } else {
                    #expect(req.interacaoAnterior == nil)
                    // Todo passo bruto anterior do modelo (incluindo assinaturas de pensamento!) aparece intacto nas requisições seguintes
                    for passo in passosEsperadosNoCliente {
                        #expect(req.entradas.contains(passo))
                    }
                    if i > 0 {
                        let anterior = turnosConsumidos[i - 1]
                        if !anterior.chamadaMalformada {
                            let resultadosNoFim = Array(req.entradas.suffix(anterior.chamadas.count))
                            for (res, call) in zip(resultadosNoFim, anterior.chamadas) {
                                #expect(res["type"] == .texto("function_result"))
                                #expect(res["call_id"] == .texto(call.id))
                                #expect(res["name"] == .texto(call.nome))
                            }
                        }
                    }
                    passosEsperadosNoCliente.append(contentsOf: turnosConsumidos[i].passosBrutos)
                }
            }

            // 6. Chave nunca aparece em logs ou erros
            for linha in logs.todos {
                #expect(!linha.contains(chaveSecreta))
            }
            if let erroObtido {
                #expect(!erroObtido.localizedDescription.contains(chaveSecreta))
                #expect(!String(describing: erroObtido).contains(chaveSecreta))
            }
        }
    }
}
