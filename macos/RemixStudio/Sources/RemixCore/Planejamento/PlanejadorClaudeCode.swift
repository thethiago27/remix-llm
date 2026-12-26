import Foundation

// Tarefa 45.5 (design do planejador Claude pelo Claude Code, seções 5.2 a 5.5): o planejador v2 com o Claude no lugar do Gemini. O loop é do
// `claude -p`; o app expõe as 7 ferramentas do v2 (sem `ouvir_previa`) num servidor MCP local e supervisiona o processo de fora, com os critérios de
// parada do Componente 11 na mesma ordem do Gemini v2: o cancelamento; o plano registrado e verificado e a falta de progresso, conferidos depois de
// cada ferramenta; o fim sem chamada de ferramenta (o `result` do `claude`); e o orçamento de modelo (`--max-turns`, mais uma mensagem `assistant`
// nova contada pelo supervisor como segunda proteção). O resultado sai igual ao do Gemini v2: o melhor plano da sessão, o consumo e o registro.

/// As ferramentas do v2 atrás do servidor MCP, o estado e o consumo da sessão. As chamadas rodam uma de cada vez, e os blocos do modelo também
/// passam pela mesma fila, para o estado não se perder entre uma ferramenta e outra. Uma chamada espera o supervisor ter lido o bloco `tool_use`
/// dela (o `_meta` `claudecode/toolUseId`), para a linha do modelo sair antes da linha da ferramenta no registro.
actor SessaoDoClaudeCode: FerramentasDoServidorMCP {
    static let prefixo = "mcp__\(ArgumentosDoClaudeCode.nomeDoServidor)__"

    let contexto: ContextoDaSessaoV2
    let ferramentas: FerramentasV2
    private let esperaPeloBloco: Duration
    private let aoParar: @Sendable (MotivoDaParadaV2) -> Void
    private let aoAtivar: @Sendable () -> Void
    private let log: @Sendable (String) -> Void
    private let aoProgredir: (@Sendable (Double) -> Void)?
    private(set) var estado: EstadoDaSessaoV2
    private(set) var consumo: ConsumoDoOrcamento
    private(set) var parada: MotivoDaParadaV2?
    private var encerrada = false
    private var mensagem: Mensagem?
    private var usosVistos: Set<String> = []
    private var esperandoBloco: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var ocupada = false
    private var fila: [CheckedContinuation<Void, Never>] = []
    private var tarefa: Task<(ResultadoDeFerramenta, EstadoDaSessaoV2, ConsumoDoOrcamento), Error>?
    private var semId = 0

    /// A mensagem do modelo em curso: a linha dela no registro é reescrita a cada bloco novo.
    private struct Mensagem {
        let id: String
        let numero: Int
        let linha: Int
        let inicio: ContinuousClock.Instant
        var texto: [String] = []
        var chamadas: [String] = []
        var uso: JSONValor?
    }

    init(contexto: ContextoDaSessaoV2, ferramentas: FerramentasV2, estado: EstadoDaSessaoV2, consumo: ConsumoDoOrcamento, esperaPeloBloco: Duration,
         aoParar: @escaping @Sendable (MotivoDaParadaV2) -> Void, aoAtivar: @escaping @Sendable () -> Void, log: @escaping @Sendable (String) -> Void,
         aoProgredir: (@Sendable (Double) -> Void)?) {
        self.contexto = contexto
        self.ferramentas = ferramentas
        self.estado = estado
        self.consumo = consumo
        self.esperaPeloBloco = esperaPeloBloco
        self.aoParar = aoParar
        self.aoAtivar = aoAtivar
        self.log = log
        self.aoProgredir = aoProgredir
    }

    // MARK: o servidor MCP

    /// As declarações do v2 sem `ouvir_previa` (o Claude não recebe áudio).
    func listar() async -> [DeclaracaoDeFerramenta] {
        ferramentas.declaracoes(flags: contexto.flags, analise: contexto.analise, estado: estado).filter { $0.nome != FerramentasV2.ouvirPrevia }
    }

    func chamar(nome: String, argumentos: JSONValor, idDoUso: String?) async -> ResultadoDaChamadaMCP {
        guard await listar().contains(where: { $0.nome == nome }) else { return .desconhecida }
        if let idDoUso { await esperarBloco(idDoUso) }
        await entrar()
        defer { sair() }
        if let recusa = recusaDeSessaoParada() { return recusa }
        aoAtivar()
        semId += 1
        let chamada = ChamadaDeFuncao(id: idDoUso ?? "mcp-\(semId)", nome: nome, argumentos: argumentos)
        let (ferramentas, contexto, estadoAntes, consumoAntes) = (self.ferramentas, self.contexto, estado, consumo)
        let t = Task {
            var e = estadoAntes, c = consumoAntes
            let r = try await ferramentas.executar(chamada, contexto: contexto, estado: &e, orcamento: &c)
            return (r, e, c)
        }
        tarefa = t
        let resultado: ResultadoDeFerramenta
        do {
            let saida = try await t.value
            resultado = saida.0
            estado = saida.1
            consumo = saida.2
        } catch {
            tarefa = nil
            return .resultado(texto: "A sessão foi cancelada; a ferramenta não terminou.", erro: true)
        }
        tarefa = nil
        aoAtivar()
        log("Ferramenta \(consumo.execucoesDeFerramenta) (\(nome)): \(resultado.aceita ? "OK" : "recusada")")
        aoProgredir?(consumo.fracaoDoModelo)
        // critérios 2 e 3, depois de cada ferramenta
        if estado.ultimoRegistroValidoEVerificado { parar(.verificado) } else if estado.semProgresso { parar(.semProgresso) }
        return .resultado(texto: resultado.texto, erro: !resultado.aceita)
    }

    private func recusaDeSessaoParada() -> ResultadoDaChamadaMCP? {
        if encerrada { return .resultado(texto: "A sessão foi encerrada; nenhuma ferramenta roda mais.", erro: true) }
        if let parada { return .resultado(texto: "A sessão já parou (\(parada.rawValue)); nenhuma ferramenta roda mais. Encerre sem chamar ferramentas.", erro: true) }
        return nil
    }

    // MARK: os blocos do modelo, do supervisor

    /// Um bloco `assistant`. Uma mensagem nova conta uma chamada de modelo; sem orçamento, a sessão para (`orcamentoDeModelo`) e devolve falso.
    func bloco(_ b: BlocoDoModeloClaudeCode) async -> Bool {
        await entrar()
        defer { sair() }
        defer { for c in b.chamadas { usosVistos.insert(c.id); liberar(c.id) } }
        guard parada == nil, !encerrada else { return true }
        if mensagem?.id != b.idDaMensagem {
            guard consumo.podeChamarModelo else {
                parar(.orcamentoDeModelo)
                return false
            }
            consumo.contarModelo()
            estado.anotar(.nulo)
            mensagem = Mensagem(id: b.idDaMensagem, numero: consumo.chamadasDeModelo, linha: estado.linhas.count - 1, inicio: .now)
            log("Claude chamada \(consumo.chamadasDeModelo) de \(consumo.limites.chamadasDeModelo).")
        }
        guard var m = mensagem else { return true }
        if !b.texto.isEmpty { m.texto.append(b.texto) }
        m.chamadas += b.chamadas.map { $0.nome.hasPrefix(Self.prefixo) ? String($0.nome.dropFirst(Self.prefixo.count)) : $0.nome }
        if let uso = b.uso { m.uso = uso }
        mensagem = m
        estado.linhas[m.linha] = Self.linhaDoModelo(m, duracao: m.inicio.duration(to: .now), limpar: estado.limpar)
        return true
    }

    /// O juiz só recebe o texto da última resposta, sem misturar blocos de ferramentas ou raciocínio.
    var textoFinal: String? {
        guard let mensagem, mensagem.chamadas.isEmpty else { return nil }
        let texto = mensagem.texto.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return texto.isEmpty ? nil : estado.limpar(texto)
    }

    /// O fim da sessão: com `cancelar`, interrompe a ferramenta em curso; sem, espera ela terminar. Nenhuma chamada roda depois.
    func encerrar(cancelar: Bool) async {
        encerrada = true
        if cancelar { tarefa?.cancel() }
        for id in Array(esperandoBloco.keys) { liberar(id) }
        await entrar()
        sair()
    }

    /// Acrescenta uma linha ao registro (o início e o fim da sessão).
    func anotar(_ linha: JSONValor) async {
        await entrar()
        estado.anotar(linha)
        sair()
    }

    private func parar(_ motivo: MotivoDaParadaV2) {
        guard parada == nil else { return }
        parada = motivo
        aoParar(motivo)
    }

    // MARK: a fila e a espera pelo bloco

    private func entrar() async {
        if !ocupada {
            ocupada = true
            return
        }
        await withCheckedContinuation { fila.append($0) }
    }

    private func sair() {
        if fila.isEmpty { ocupada = false } else { fila.removeFirst().resume() }
    }

    private func esperarBloco(_ id: String) async {
        if usosVistos.contains(id) || parada != nil || encerrada { return }
        let espera = esperaPeloBloco
        let vigia = Task { [weak self] in
            try? await Task.sleep(for: espera)
            await self?.liberar(id)
        }
        await withCheckedContinuation { esperandoBloco[id, default: []].append($0) }
        vigia.cancel()
    }

    private func liberar(_ id: String) {
        for c in esperandoBloco.removeValue(forKey: id) ?? [] { c.resume() }
    }

    /// A linha de uma mensagem do modelo no `sessao-llm.jsonl`.
    private static func linhaDoModelo(_ m: Mensagem, duracao: Duration, limpar: (String) -> String) -> JSONValor {
        .objeto(ObjetoJSON([
            ("tipo", "modelo"), ("numero", .inteiro(Int64(m.numero))), ("id_da_mensagem", .texto(limpar(m.id))),
            ("chamadas", .textos(m.chamadas.map(limpar))), ("texto", .texto(FerramentasV2.cortar(limpar(m.texto.joined(separator: "\n"))))),
            ("uso", m.uso ?? .nulo), ("tempo_ms", .inteiro(Int64(duracao.components.seconds * 1000 + duracao.components.attoseconds / 1_000_000_000_000_000))),
        ]))
    }
}

public struct PlanejadorClaudeCode: Sendable {
    public typealias RegistradorDeLog = @Sendable (String) -> Void
    public typealias ObservadorDeProgresso = @Sendable (Double) -> Void
    public typealias Conferencia = @Sendable () async throws -> Void

    public static let provedor = "claude-code"
    /// A linha que vai depois da instrução de sistema do v2: os nomes das ferramentas mudam com o prefixo do servidor MCP.
    public static let linhaDoPrefixo = "As ferramentas deste fluxo aparecem para você com o prefixo \(SessaoDoClaudeCode.prefixo) (por exemplo, "
        + "\(SessaoDoClaudeCode.prefixo)registrar_plano). Não há outras ferramentas: nada de arquivos, terminal ou web."
    public static let semAudio = "o Claude não recebe áudio"

    public let modelo: ModeloDoClaudeCode
    public let esforco: EsforcoDoClaudeCode?
    public let orcamento: OrcamentoV2
    /// As ferramentas do v2, sempre sem o áudio experimental.
    public let ferramentas: FerramentasV2
    public let construtorDeInstrucoes: ConstrutorDeInstrucoes
    public let executavel: URL
    public let executor: any ExecutorDoClaudeCode
    public let juiz: (any JuizDeResposta)?
    public let maxRejeicoesDoJuiz: Int
    let ambiente: [String: String]
    let conferirAntes: Conferencia?
    let inatividade: Duration
    let esperaPeloBloco: Duration
    private let aoRegistrarLog: RegistradorDeLog?
    private let aoProgredir: ObservadorDeProgresso?

    /// `conferirAntes` roda antes de cada sessão (no app, `LocalizadorDoClaudeCode.conferir`: há login e é o da assinatura).
    public init(modelo: ModeloDoClaudeCode = .opus, esforco: EsforcoDoClaudeCode? = nil, orcamento: OrcamentoV2 = .padrao, ferramentas: FerramentasV2,
                construtorDeInstrucoes: ConstrutorDeInstrucoes = ConstrutorDeInstrucoes(),
                executavel: URL, executor: any ExecutorDoClaudeCode = ExecutorDoClaudeCodeReal(),
                juiz: (any JuizDeResposta)? = nil, maxRejeicoesDoJuiz: Int = 1,
                ambiente: [String: String] = ProcessInfo.processInfo.environment, conferirAntes: Conferencia? = nil,
                inatividade: Duration = .seconds(300), esperaPeloBloco: Duration = .seconds(10),
                aoRegistrarLog: RegistradorDeLog? = nil, aoProgredir: ObservadorDeProgresso? = nil) {
        self.modelo = modelo
        self.esforco = esforco
        self.orcamento = orcamento.limitado
        self.ferramentas = ferramentas.semAudioExperimental()
        self.construtorDeInstrucoes = construtorDeInstrucoes
        self.executavel = executavel
        self.executor = executor
        self.juiz = juiz
        self.maxRejeicoesDoJuiz = max(0, maxRejeicoesDoJuiz)
        self.ambiente = ambiente
        self.conferirAntes = conferirAntes
        self.inatividade = inatividade
        self.esperaPeloBloco = esperaPeloBloco
        self.aoRegistrarLog = aoRegistrarLog
        self.aoProgredir = aoProgredir
    }

    public var rotuloDoModelo: String {
        "claude \(modelo.rawValue)\(esforco.map { " [effort=\($0.rawValue)]" } ?? "")"
    }

    /// Planeja com as skills e as ferramentas, como o `PlanejadorGeminiV2.planejarV2`.
    public func planejarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, stems: Set<String>?, flags: Set<FlagDoMotor.ID>,
                           limiares: Limiares) async throws -> ResultadoDoPlanejamentoV2 {
        let retrato = flags.contains(LimitesDoPlano.flagDosSons) ? ferramentas.retratoDeSons : nil
        let contexto = ContextoDaSessaoV2(analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares, retrato: retrato)
        let resumoSons = resumoDeSons(analise: analise, flags: flags, retrato: retrato)
        return try await executarSessao(contexto, prompt: Prompts.planejarV2(analise: analise, pedido: pedido, stems: stems, flags: flags,
                                                                              resumoDaLetra: resumoDaLetra(analise), resumoDeSons: resumoSons),
                                        pedido: pedido, portoes: [], orcamento: orcamento)
    }

    /// A revisão com o relatório do verificador, numa sessão nova com o orçamento que sobrou (`restante`).
    public func revisarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, planoAtual: JSONValor, relatorio: RelatorioDoVerificador,
                          stems: Set<String>?, flags: Set<FlagDoMotor.ID>, limiares: Limiares, restante: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2 {
        let retrato = flags.contains(LimitesDoPlano.flagDosSons) ? ferramentas.retratoDeSons : nil
        let contexto = ContextoDaSessaoV2(analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares, retrato: retrato)
        let resumoSons = resumoDeSons(analise: analise, flags: flags, retrato: retrato)
        let fichaSons: String? = (retrato != nil && flags.contains(LimitesDoPlano.flagDosSons))
            ? (try? Plano(json: planoAtual)).map { FerramentasV2.fichaDeSonsEmTexto(plano: $0, contexto: contexto) }
            : nil
        let prompt = Prompts.revisarV2(analise: analise, pedido: pedido, planoAtual: planoAtual, relatorio: relatorio.paraDict(), stems: stems, flags: flags,
                                       resumoDaLetra: resumoDaLetra(analise), resumoDeSons: resumoSons, fichaDeSons: fichaSons)
        return try await executarSessao(contexto, prompt: prompt, pedido: pedido, portoes: relatorio.portoes.map(\.id), orcamento: restante)
    }

    /// O Resumo da Letra para o pedido, quando há Letra Alinhada no job (feature da Letra, 8.2); `nil` sem letra deixa o pedido byte a byte como hoje.
    private func resumoDaLetra(_ analise: Analise) -> String? {
        ferramentas.letra.map { Prompts.resumoDaLetra($0, analise: analise) }
    }

    private func resumoDeSons(analise: Analise, flags: Set<FlagDoMotor.ID>, retrato: RetratoDoCatalogo?) -> String? {
        guard flags.contains(LimitesDoPlano.flagDosSons), let retrato, !retrato.recursos.isEmpty else { return nil }
        return ResumoDoCatalogo.texto(retrato: retrato, analise: analise)
    }

    func executarSessao(_ contexto: ContextoDaSessaoV2, prompt: String, pedido: String, portoes: [String], orcamento: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2 {
        try Task.checkCancellation()
        try await conferirAntes?()
        let limites = orcamento.limitado
        var estado = EstadoDaSessaoV2()
        if let fluxo = ferramentas.skills.skills.first(where: { $0.id == CatalogoDeSkills.nomeDoFluxo }) { estado.anotarSkillDaInstrucao(fluxo) }
        guard limites.chamadasDeModelo > 0 else {
            throw PlanoInvalido(erros: ["O orçamento de chamadas de modelo acabou; o Claude não foi chamado."])
        }

        var contextoRAG: String?
        if let rag = ferramentas.rag,
           let recuperado = try? await rag.contextoParaSessao(pedido: pedido, analise: contexto.analise, flags: contexto.flags, portoes: portoes) {
            contextoRAG = recuperado.texto
            aoRegistrarLog?("RAG local: \(recuperado.totalResultados) trecho(s) no contexto (\(recuperado.citacoes.joined(separator: ", ")); \(recuperado.totalIndexado) indexados).")
        }
        let comSons = contexto.flags.contains(LimitesDoPlano.flagDosSons) && (ferramentas.retratoDeSons.map { !$0.recursos.isEmpty } ?? false)
        let rodada = RodadaDoClaudeCode(executavel: executavel, executor: executor, ambiente: ambiente, inatividade: inatividade)
        var consumo = ConsumoDoOrcamento(limites: limites)
        var rejeicoes = RegistroDeRejeicoes(maximo: maxRejeicoesDoJuiz)
        var pedidoDaRodada = prompt
        var motivo: MotivoDaParadaV2
        while true {
            try Task.checkCancellation()
            let saldo = limites.restante(depois: consumo)
            let instrucoes = construtorDeInstrucoes.planejar(
                orcamento: saldo, audio: false, catalogo: ferramentas.skills,
                comBuscaRAG: ferramentas.rag != nil, comLetra: ferramentas.letra != nil, comSons: comSons, contextoRAG: contextoRAG
            )
            let sistema = instrucoes.textoFinal + "\n\n" + Self.linhaDoPrefixo
            let token = ServidorMCPLocal.novoToken()
            let limpar: @Sendable (String) -> String = { $0.replacingOccurrences(of: token, with: "[token]") }
            let registrar: @Sendable (String) -> Void = { [aoRegistrarLog] in aoRegistrarLog?(limpar($0)) }
            estado.sanitizador = limpar
            let (sessao, fim) = try await rodada.rodar(sistema: sistema, prompt: pedidoDaRodada, modelo: modelo, esforco: esforco,
                                                       maxTurnos: saldo.chamadasDeModelo, token: token, rotulo: rotuloDoModelo, log: registrar) { aoParar, aoAtivar in
                SessaoDoClaudeCode(contexto: contexto, ferramentas: ferramentas, estado: estado, consumo: consumo, esperaPeloBloco: esperaPeloBloco,
                                   aoParar: aoParar, aoAtivar: aoAtivar, log: registrar, aoProgredir: aoProgredir)
            }
            motivo = try RodadaDoClaudeCode.motivo(de: fim, log: registrar)
            estado = await sessao.estado
            consumo = await sessao.consumo
            estado.anotar(Self.linhaDoFim(motivo: motivo, fim: fim.supervisao.fim))
            guard motivo == .semChamada, fim.codigo == 0, estado.registros.isEmpty,
                  let juiz, rejeicoes.podeRejeitar, consumo.podeChamarModelo, consumo.podeExecutarFerramenta,
                  let texto = await sessao.textoFinal, let rejeicao = try await juiz.motivoDeRejeicao(texto),
                  rejeicoes.registrar(rejeicao) else { break }

            // O `claude -p` não preserva histórico. A nova rodada pode reler as skills e a análise,
            // mas o consumo e o registro continuam sendo os da mesma sessão do remix.
            estado.anotar(rejeicao.linha(rejeicao: rejeicoes.total))
            registrar(rejeicao.aviso)
            estado.itensCarregados.removeAll()
            estado.detectorDeLeitura = DetectorDeLeituraSemAvanco()
            pedidoDaRodada = prompt + "\n\n" + rejeicao.correcao(prefixo: SessaoDoClaudeCode.prefixo)
        }
        try Task.checkCancellation()
        guard let melhor = estado.melhorPlano() else {
            throw PlanoInvalido(erros: estado.ultimosErros.isEmpty ? ["O Claude encerrou sem registrar um plano válido via registrar_plano."] : estado.ultimosErros)
        }
        estado.linhas = estado.linhas.map { $0.comChave("provedor", .texto(Self.provedor)) }
        aoRegistrarLog?("Claude Code: sessão encerrada (\(motivo.rawValue)); plano do registro \(melhor.numero) de \(estado.registros.count).")
        return ResultadoDoPlanejamentoV2(
            plano: melhor.plano, registro: melhor.numero, lint: melhor.lint, verificacao: melhor.verificacao, skills: estado.skillsUsadas, consumo: consumo,
            motivoDaParada: motivo, jsonl: estado.jsonl, idsDasInteracoes: [], vereditosDeAudio: [], audioDesligado: Self.semAudio, registros: estado.registros,
            provedor: Self.provedor)
    }

    static func linhaDoInicio(_ i: InicioDoClaudeCode) -> JSONValor {
        .objeto(ObjetoJSON([
            ("tipo", "inicio"), ("versao", i.versao.map(JSONValor.texto) ?? .nulo), ("modelo", i.modelo.map(JSONValor.texto) ?? .nulo),
            ("origem_da_chave", i.origemDaChave.map(JSONValor.texto) ?? .nulo), ("ferramentas", .textos(i.ferramentas)),
        ]))
    }

    static func linhaDoFim(motivo: MotivoDaParadaV2, fim: FimDoClaudeCode?) -> JSONValor {
        .objeto(ObjetoJSON([
            ("tipo", "fim"), ("motivo_da_parada", .texto(motivo.rawValue)), ("subtipo", fim.map { .texto($0.subtipo) } ?? .nulo),
            ("turnos", fim?.turnos.map { .inteiro(Int64($0)) } ?? .nulo),
            // na assinatura, o custo é o equivalente em API, não uma cobrança
            ("custo_equivalente_usd", fim?.custoUSD.map(JSONValor.real) ?? .nulo), ("uso", fim?.uso ?? .nulo),
        ]))
    }
}
