import CryptoKit
import Foundation

/// Persistência atômica do histórico de revisões (JSON + relatório Markdown).
public final class ReviewStorage: @unchecked Sendable {
    public let directory: URL
    public var historyURL: URL { directory.appendingPathComponent("review_history.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    public func loadHistory() -> [ReviewHistoryEntry] {
        guard let data = try? Data(contentsOf: historyURL),
              let items = try? JSONDecoder().decode([ReviewHistoryEntry].self, from: data) else {
            return []
        }
        return items
    }

    public func record(review: PendingReview, accepted: Bool, markdown: String) throws -> ReviewHistoryEntry {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let mdName = "review_\(review.id.prefix(8)).md"
        let mdURL = directory.appendingPathComponent(mdName)
        try Data(markdown.utf8).write(to: mdURL, options: .atomic)

        let entry = ReviewHistoryEntry(
            id: review.id, timestamp: review.createdAt, provider: review.provider,
            origin: review.origin, accepted: accepted,
            scoreBefore: review.auditBefore.score, scoreAfter: review.auditAfter.score,
            summary: review.summary, markdownPath: mdURL.path
        )
        var list = loadHistory()
        list.insert(entry, at: 0)
        let data = try JSONEncoder().encode(list)
        try data.write(to: historyURL, options: .atomic)
        return entry
    }
}

/// Quem responde às sessões de DJ (montar, revisar e compor o set) e ao chat do editor do remix: a conversa do planejador v2 de cada provedor (o histórico no formato da
/// API e o transporte do remix-llm), com o modelo do catálogo e a chave do Keychain.
public struct ProvedorDJ: Sendable {
    /// `gemini`, `meta`, `claude-code` ou `codex`, no histórico das revisões.
    public let nome: String
    /// O modelo e o nível ou esforço, para o status.
    public let rotulo: String
    let executar: @Sendable (SessaoDJ) async throws -> ReviewReport
    /// Uma mensagem do chat do editor; devolve o último texto do modelo.
    let conversar: @Sendable (SessaoDaConversa) async throws -> String

    init(nome: String, rotulo: String, executar: @escaping @Sendable (SessaoDJ) async throws -> ReviewReport,
         conversar: @escaping @Sendable (SessaoDaConversa) async throws -> String) {
        self.nome = nome
        self.rotulo = rotulo
        self.executar = executar
        self.conversar = conversar
    }

    /// O Gemini pela Interactions API, sem guardar no servidor. `nil` usa o modelo e o nível padrão do catálogo.
    public static func gemini(modelo: String? = nil, nivel: NivelDeRaciocinio? = nil, transporte: any TransporteGemini = TransporteInteractions(),
                              cofre: any CofreDeChaves = CofreDeChavesKeychain()) throws -> ProvedorDJ {
        let resolvido = try CatalogoGemini.resolver(modelo)
        let nivelEnviado = try CatalogoGemini.nivelParaEnviar(solicitado: nivel, para: resolvido)
        let conversa = ConversaGeminiV2(transporte: transporte, modelo: resolvido.id, nivel: nivelEnviado,
                                        historico: HistoricoDaSessao(guardarNoServidor: false))
        return ProvedorDJ(nome: "gemini", rotulo: resolvido.id + (nivelEnviado.map { " [thinking=\($0.rawValue)]" } ?? ""),
                          executar: { try await $0.executar(conversa, chave: try cofre.chaveGemini()) },
                          conversar: { try await $0.executar(conversa, chave: try cofre.chaveGemini()) })
    }

    /// A Meta pela Responses API em modo stateless. `nil` usa o modelo principal padrão do catálogo.
    public static func meta(modelo: String? = nil, esforco: EsforcoMeta? = .high, transporte: any TransporteMeta = TransporteMetaResponses(),
                            cofre: any CofreDeChavesMeta = CofreDeChavesMetaKeychain()) throws -> ProvedorDJ {
        let resolvido = try CatalogoMeta.resolver(modelo, padrao: CatalogoMeta.modeloPadraoPrincipal)
        let esforcoEnviado = try CatalogoMeta.esforcoParaEnviar(solicitado: esforco, para: resolvido)
        func conversa(_ papel: String) -> ConversaMetaV2 {
            ConversaMetaV2(transporte: transporte, modelo: resolvido.id, esforco: esforcoEnviado, papel: papel)
        }
        let (doSet, doChat) = (conversa("sessão DJ"), conversa("chat do remix"))
        return ProvedorDJ(nome: PlanejadorMeta.provedor, rotulo: resolvido.id + (esforcoEnviado.map { " [effort=\($0.rawValue)]" } ?? ""),
                          executar: { try await $0.executar(doSet, chave: try cofre.chaveMeta()) },
                          conversar: { try await $0.executar(doChat, chave: try cofre.chaveMeta()) })
    }

    /// O Claude pelo Claude Code do usuário (a assinatura), sem áudio: as ferramentas de DJ atrás do servidor MCP local do app, com as mesmas
    /// garantias do planejador de remix (a cobrança é a da assinatura, só as ferramentas do app, um único servidor MCP). `conferirAntes` confere o
    /// login antes de abrir a sessão.
    public static func claudeCode(modelo: ModeloDoClaudeCode = .opus, esforco: EsforcoDoClaudeCode? = nil, executavel: URL,
                                  executor: any ExecutorDoClaudeCode = ExecutorDoClaudeCodeReal(),
                                  ambiente: [String: String] = ProcessInfo.processInfo.environment,
                                  conferirAntes: (@Sendable () async throws -> Void)? = nil) -> ProvedorDJ {
        porCLI(ClaudeCodeCLI(modelo: modelo, esforco: esforco), executavel: executavel, executor: executor, ambiente: ambiente, conferirAntes: conferirAntes)
    }

    /// O GPT pelo Codex do usuário (a assinatura do ChatGPT), nas mesmas condições do Claude Code.
    public static func codex(modelo: ModeloDoCodex, esforco: EsforcoDoCodex, executavel: URL,
                             conferirAntes: (@Sendable () async throws -> Void)? = nil) -> ProvedorDJ {
        porCLI(CodexCLI(modelo: modelo, esforco: esforco), executavel: executavel, conferirAntes: conferirAntes)
    }

    static func porCLI(_ cli: any CLIDoModelo, executavel: URL, executor: any ExecutorDoClaudeCode = ExecutorDoClaudeCodeReal(),
                       ambiente: [String: String] = ProcessInfo.processInfo.environment,
                       conferirAntes: (@Sendable () async throws -> Void)? = nil) -> ProvedorDJ {
        let rodada = RodadaDoClaudeCode(cli: cli, executavel: executavel, executor: executor, ambiente: ambiente, inatividade: cli.inatividade)
        let conferir: @Sendable () async throws -> Void = {
            try Task.checkCancellation()
            try await conferirAntes?()
        }
        return ProvedorDJ(nome: cli.provedor, rotulo: cli.rotulo, executar: { sessao in
            try await conferir()
            return try await sessao.executar(rodada: rodada)
        }, conversar: { sessao in
            try await conferir()
            return try await sessao.executar(rodada: rodada)
        })
    }
}

/// O conhecimento de DJ do Revisor e do Compositor: a skill `mixagem-de-set-dj` do catálogo (com os exemplos e os limiares), fatiada pelo
/// mesmo construtor de corpus do planejador de remix e indexada num RAG local em memória, o mesmo motor híbrido (BM25 + vetores).
enum ConhecimentoDJ {
    static let skill = "mixagem-de-set-dj"

    /// Os trechos da skill de DJ no corpus do catálogo; vazio se o bundle não carrega (o teste do bundle cobre isso).
    static func trechos(catalogo: CatalogoDeSkills? = try? CatalogoDeSkills.carregarDoBundle()) -> [TrechoRAG] {
        guard let catalogo, let limiares = try? Limiares.doBundle() else { return [] }
        return ConstrutorDeCorpusRAG.construir(catalogo: catalogo, limiares: limiares).filter { $0.fonte == skill }
    }

    private static let indice = Task<ServicoRAGLocal?, Never> {
        guard let rag = try? ServicoRAGLocal(bancoURL: nil), (try? await rag.inicializar(trechos: trechos())) != nil else { return nil }
        return rag
    }

    /// Os trechos mais próximos da consulta, já no formato do contexto do planejador; sem o índice, todos os trechos.
    static func contexto(para consulta: String, limite: Int = 3) async -> String {
        if let rag = await indice.value, let achados = try? await rag.buscar(consulta, limite: limite), !achados.isEmpty {
            return ServicoRAGLocal.formatarContexto(achados)
        }
        return trechos().map(\.conteudo).joined(separator: "\n\n")
    }
}

/// O que a sessão de DJ faz com o set: montar (a partir do set base das regras), revisar ou compor.
public enum ModoDaSessaoDJ: Sendable, Equatable {
    case montar(direcao: String)
    case revisar(pedido: String)
    case compor(direcao: String)
    /// Um ajudante da montagem, com o pedido já escrito.
    case ajudante(PapelDoAjudante, pedido: String)

    /// A origem no histórico das revisões.
    public var origem: String {
        switch self {
        case .montar: "planejador"
        case .revisar: "reviewer"
        case .compor: "composer"
        case .ajudante(let papel, _): papel.rawValue
        }
    }

    var prompt: String {
        switch self {
        case .montar: "planejador_dj"
        case .revisar, .compor: "revisor_dj"
        case .ajudante(let papel, _): papel.prompt
        }
    }

    /// O pedido do usuário para o modelo: o que fazer, o set e as opções (na montagem) e a nota inicial do auditor.
    func pedido(plano: MixPlan, auditoria: MixAudit, opcoes: PlanOptions) -> String {
        let nota = "Nota inicial do auditor: \(String(format: "%.1f", auditoria.score))/100 (\(auditoria.issues.count) problemas)."
        switch self {
        case .revisar(let pedido):
            return "\(pedido)\n\(nota)"
        case .ajudante(let papel, let pedido):
            return papel == .remixador ? pedido : "\(pedido)\n\(nota)"
        case .compor(let direcao):
            return "Atue como Compositor DJ e reestruture o set seguindo a direção criativa: \(direcao)\n\(nota)"
        case .montar(let direcao):
            let faixas = plano.tracks.enumerated().map { i, t in
                "\(i). \(URL(fileURLWithPath: t.file).lastPathComponent) (\(String(format: "%.1f", t.bpm)) BPM, \(t.key))"
            }
            let sim = { (b: Bool) in b ? "sim" : "não" }
            return """
            Monte o set a partir do set base que as regras montaram.
            Direção: \(direcao.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "nenhuma; use o arco e o modo abaixo" : direcao)
            Opções: arco \(opcoes.energyArc.rawValue), modo \(opcoes.mixMode.rawValue), criatividade \(opcoes.creativity.rawValue), stems \(sim(opcoes.useStems)), \
            loops \(sim(opcoes.allowLoops)), cortes \(sim(opcoes.allowCuts)), mashups \(sim(opcoes.allowMashups)).
            Set base (\(plano.tracks.count) faixas, na ordem):
            \(faixas.joined(separator: "\n"))
            \(nota)
            """
        }
    }
}

/// Uma sessão de DJ: o laço de ferramentas sobre uma cópia do plano, com o orçamento do v2.
struct SessaoDJ: Sendable {
    let plano: MixPlan
    let analises: [String: AutoMixTrackAnalysis]
    let modo: ModoDaSessaoDJ
    /// As opções com que o set foi montado (`nil`: as do master do plano).
    let opcoes: PlanOptions?
    let orcamento: OrcamentoV2
    /// A biblioteca do set e quem cria remixes; vazio, a sessão só tem as ferramentas de DJ.
    var recursos = RecursosDoDJ()
    /// O executor de um ajudante, que quem o criou lê no fim; `nil`, a sessão faz o dela.
    var executorPronto: AutoMixDJToolExecutor?
    var aoChamarModelo: @Sendable () -> Void = {}
    let aoInformar: @Sendable (String) -> Void

    /// Quanto uma ferramenta espera um remix no Claude Code e no Codex antes de devolver "ainda rodando": abaixo dos limites do cliente MCP.
    static let esperaNoClaudeCode: Duration = .seconds(240)

    /// O começo comum às sessões: a cópia do plano nas ferramentas, a nota do auditor, o pedido e a instrução com o conhecimento de DJ.
    private struct Preparo {
        let baseRev: String
        let executor: AutoMixDJToolExecutor
        let auditBefore: MixAudit
        let consulta: String
        let instrucao: String
    }

    private func preparar(esperaMaxima: Duration? = nil) async -> Preparo {
        let executor = executorPronto ?? AutoMixDJToolExecutor(plan: plano, analyses: analises, opcoes: opcoes, recursos: recursos,
                                                               esperaMaxima: esperaMaxima, aoInformar: aoInformar)
        executor.esperaMaxima = esperaMaxima
        let auditBefore = MixAuditor.audit(plan: plano, analyses: executor.analyses)
        let consulta = modo.pedido(plano: plano, auditoria: auditBefore, opcoes: executor.opcoes)
        let conhecimento = await ConhecimentoDJ.contexto(para: consulta + " " + auditBefore.issues.map(\.code).joined(separator: " "))
        var modelo = Prompts.texto(modo.prompt)
        // as instruções dos recursos só entram com as ferramentas deles
        let comAjudantes = recursos.equipe != nil
        let extras = [(recursos.remixador != nil && !recursos.biblioteca.isEmpty, comAjudantes ? "remixes_com_ajudantes_dj" : "remixes_dj"),
                      (recursos.sons != nil, "loops_dj"), (comAjudantes, "ajudantes_dj")]
        for (ligado, nome) in extras where ligado {
            modelo = modelo.replacingOccurrences(of: "\n\nConhecimento de DJ", with: "\n\n" + Prompts.texto(nome) + "\n\nConhecimento de DJ")
        }
        let instrucao = modelo.replacingOccurrences(of: "{conhecimento}", with: conhecimento)
        return Preparo(baseRev: AutoMixPlanRevision.hash(of: plano), executor: executor, auditBefore: auditBefore, consulta: consulta, instrucao: instrucao)
    }

    /// A sessão no Claude Code ou no Codex: o pedido vai pela entrada do processo, a instrução pelo arquivo de sistema, e as ferramentas pelo
    /// servidor MCP local, com o teto de turnos igual ao orçamento de chamadas de modelo.
    func executar(rodada: RodadaDoClaudeCode) async throws -> ReviewReport {
        let p = await preparar(esperaMaxima: Self.esperaNoClaudeCode)
        guard orcamento.chamadasDeModelo > 0 else {
            throw PlanoInvalido(erros: ["O orçamento de chamadas de modelo acabou; o \(rodada.cli.nomeDoModelo) não foi chamado."])
        }
        let token = ServidorMCPLocal.novoToken()
        let (informar, aoChamarModelo) = (aoInformar, self.aoChamarModelo)
        let log: @Sendable (String) -> Void = { informar($0.replacingOccurrences(of: token, with: "[token]")) }
        let (orcamento, executor) = (self.orcamento, p.executor)
        let (sessao, fim) = try await rodada.rodar(sistema: p.instrucao + "\n\n" + rodada.cli.linhaDoPrefixo(exemplo: "propose_plan"),
                                                   prompt: p.consulta, maxTurnos: orcamento.chamadasDeModelo, token: token, log: log) { aoParar, aoAtivar in
            SessaoDJDoClaudeCode(executor: executor, limites: orcamento, aoParar: aoParar, aoAtivar: aoAtivar, aoInformar: informar,
                                 aoChamarModelo: aoChamarModelo)
        }
        _ = try RodadaDoClaudeCode.motivo(de: fim, log: log)
        return Self.relatorio(executor: executor, baseRev: p.baseRev, auditBefore: p.auditBefore, provedor: rodada.cli.provedor, modo: modo,
                              textoFinal: await sessao.textoFinal)
    }

    /// A sessão nos provedores cujo laço roda no app: o laço de ferramentas é o da `SessaoAgenticaV2`, com o executor de DJ sobre a cópia do plano.
    func executar<C: ConversaV2>(_ inicial: C, chave: String) async throws -> ReviewReport {
        let p = await preparar()
        let informar = aoInformar
        let executor = p.executor
        let resultado: SessaoAgenticaV2.ResultadoDaSessaoDeFerramentas
        do {
            resultado = try await SessaoAgenticaV2.conduzirFerramentas(
                inicial, chave: chave, instrucao: p.instrucao, pedido: p.consulta, ferramentas: executor.declaracoes,
                orcamento: orcamento, aoRegistrarLog: informar, aoChamarModelo: aoChamarModelo, terminou: { executor.finalSummary != nil },
                executarFerramenta: { chamada in
                    informar(chamada.nome)
                    return await executor.execute(chamada)
                })
        } catch {
            await executor.encerrarTrabalho()
            throw error
        }
        await executor.encerrarTrabalho()
        return Self.relatorio(executor: executor, baseRev: p.baseRev, auditBefore: p.auditBefore, provedor: inicial.rotulos.provedor, modo: modo,
                              textoFinal: resultado.textoFinal)
    }

    /// A revisão pendente e o relatório do fim da sessão (também usados pela sessão do Claude Code).
    static func relatorio(executor: AutoMixDJToolExecutor, baseRev: String, auditBefore: MixAudit, provedor: String, modo: ModoDaSessaoDJ,
                          textoFinal: String) -> ReviewReport {
        let auditAfter = MixAuditor.audit(plan: executor.workingPlan, analyses: executor.analyses)
        let padrao = if case .montar = modo { "Set montado." } else { "Revisão concluída." }
        let resumo = ([executor.finalSummary ?? (textoFinal.isEmpty ? padrao : textoFinal)] + executor.avisosDosAjudantes).joined(separator: " ")
        let pendente = PendingReview(
            baseRevision: baseRev, proposedPlan: executor.workingPlan, summary: resumo,
            auditBefore: auditBefore, auditAfter: auditAfter, toolCalls: executor.toolCalls,
            provider: provedor, origin: modo.origem
        )
        return ReviewReport(summary: resumo, pendingReview: pendente, markdown: AutoMixReviewerService.renderMarkdown(pendente))
    }
}

/// As sessões de DJ sobre o set: montar (o planejador do set, que refaz o set base das regras), revisar e compor. Todas trabalham numa cópia do
/// plano; a revisão e a composição devolvem uma revisão pendente, que só é aplicada se o plano não mudou.
public struct AutoMixReviewerService: Sendable {
    public let provedor: ProvedorDJ
    public let orcamento: OrcamentoV2

    /// O orçamento padrão: 8 chamadas de modelo e 40 execuções de ferramenta.
    public static let orcamentoPadrao: OrcamentoV2 = {
        var o = OrcamentoV2()
        o.chamadasDeModelo = 8
        return o
    }()

    public init(provedor: ProvedorDJ, orcamento: OrcamentoV2 = AutoMixReviewerService.orcamentoPadrao) {
        self.provedor = provedor
        self.orcamento = orcamento.limitado
    }

    /// Monta o set a partir do set base das regras (`base`), seguindo a Direção; o plano proposto é o set montado.
    public func montar(
        base: MixPlan,
        analyses: [String: AutoMixTrackAnalysis],
        opcoes: PlanOptions,
        direcao: String,
        recursos: RecursosDoDJ = RecursosDoDJ(),
        aoInformar: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ReviewReport {
        try await executar(base, analyses, .montar(direcao: direcao), opcoes, recursos, aoInformar)
    }

    public func review(
        plan: MixPlan,
        analyses: [String: AutoMixTrackAnalysis] = [:],
        userPrompt: String = "Revise este set DJ corrigindo os problemas encontrados pelo auditor.",
        opcoes: PlanOptions? = nil,
        recursos: RecursosDoDJ = RecursosDoDJ(),
        aoInformar: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ReviewReport {
        try await executar(plan, analyses, .revisar(pedido: userPrompt), opcoes, recursos, aoInformar)
    }

    public func compose(
        plan: MixPlan,
        analyses: [String: AutoMixTrackAnalysis] = [:],
        direction: String,
        opcoes: PlanOptions? = nil,
        recursos: RecursosDoDJ = RecursosDoDJ(),
        aoInformar: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ReviewReport {
        try await executar(plan, analyses, .compor(direcao: direction), opcoes, recursos, aoInformar)
    }

    private func executar(_ plano: MixPlan, _ analises: [String: AutoMixTrackAnalysis], _ modo: ModoDaSessaoDJ, _ opcoes: PlanOptions?,
                          _ recursos: RecursosDoDJ, _ aoInformar: @escaping @Sendable (String) -> Void) async throws -> ReviewReport {
        try await provedor.executar(SessaoDJ(plano: plano, analises: analises, modo: modo, opcoes: opcoes, orcamento: orcamento, recursos: recursos,
                                            aoInformar: aoInformar))
    }

    /// Aplica uma revisão pendente **apenas** se o plano atual ainda corresponder à revisão base (evita sobrescrever edições manuais).
    public static func applyPendingReview(_ pending: PendingReview, currentPlan: MixPlan) throws -> MixPlan {
        let currentRev = AutoMixPlanRevision.hash(of: currentPlan)
        guard currentRev == pending.baseRevision else {
            throw PendingReviewError.staleBaseRevision(expected: pending.baseRevision, current: currentRev)
        }
        try pending.proposedPlan.validate()
        return pending.proposedPlan
    }

    public static func renderMarkdown(_ p: PendingReview) -> String {
        var lines = [
            "# Relatório AutoMix (\(p.origin) · \(p.provider))",
            "",
            "- **Nota antes:** \(String(format: "%.1f", p.auditBefore.score))/100 (\(p.auditBefore.issues.count) issues)",
            "- **Nota depois:** \(String(format: "%.1f", p.auditAfter.score))/100 (\(p.auditAfter.issues.count) issues)",
            "- **Delta:** \(String(format: "%+.1f", p.scoreDelta))",
            "- **Revisão base:** `\(p.baseRevision)`",
            "",
            "## Resumo",
            p.summary,
            "",
            "## Ações executadas",
        ]
        for tc in p.toolCalls { lines.append("- `\(tc.name)`: \(tc.summary)") }
        return lines.joined(separator: "\n") + "\n"
    }
}
