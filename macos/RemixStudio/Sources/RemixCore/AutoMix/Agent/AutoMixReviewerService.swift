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

/// Quem responde às sessões de DJ (montar, revisar e compor o set): a conversa do planejador v2 de cada provedor (o histórico no formato da
/// API e o transporte do remix-llm), com o modelo do catálogo e a chave do Keychain.
public struct ProvedorDJ: Sendable {
    /// `gemini`, `meta` ou `claude-code`, no histórico das revisões.
    public let nome: String
    /// O modelo e o nível ou esforço, para o status.
    public let rotulo: String
    let executar: @Sendable (SessaoDJ) async throws -> ReviewReport

    init(nome: String, rotulo: String, executar: @escaping @Sendable (SessaoDJ) async throws -> ReviewReport) {
        self.nome = nome
        self.rotulo = rotulo
        self.executar = executar
    }

    /// O Gemini pela Interactions API, sem guardar no servidor. `nil` usa o modelo e o nível padrão do catálogo.
    public static func gemini(modelo: String? = nil, nivel: NivelDeRaciocinio? = nil, transporte: any TransporteGemini = TransporteInteractions(),
                              cofre: any CofreDeChaves = CofreDeChavesKeychain()) throws -> ProvedorDJ {
        let resolvido = try CatalogoGemini.resolver(modelo)
        let nivelEnviado = try CatalogoGemini.nivelParaEnviar(solicitado: nivel, para: resolvido)
        return ProvedorDJ(nome: "gemini", rotulo: resolvido.id + (nivelEnviado.map { " [thinking=\($0.rawValue)]" } ?? "")) { sessao in
            let conversa = ConversaGeminiV2(transporte: transporte, modelo: resolvido.id, nivel: nivelEnviado,
                                            historico: HistoricoDaSessao(guardarNoServidor: false))
            return try await sessao.executar(conversa, chave: try cofre.chaveGemini())
        }
    }

    /// A Meta pela Responses API em modo stateless. `nil` usa o modelo principal padrão do catálogo.
    public static func meta(modelo: String? = nil, esforco: EsforcoMeta? = .high, transporte: any TransporteMeta = TransporteMetaResponses(),
                            cofre: any CofreDeChavesMeta = CofreDeChavesMetaKeychain()) throws -> ProvedorDJ {
        let resolvido = try CatalogoMeta.resolver(modelo, padrao: CatalogoMeta.modeloPadraoPrincipal)
        let esforcoEnviado = try CatalogoMeta.esforcoParaEnviar(solicitado: esforco, para: resolvido)
        return ProvedorDJ(nome: PlanejadorMeta.provedor, rotulo: resolvido.id + (esforcoEnviado.map { " [effort=\($0.rawValue)]" } ?? "")) { sessao in
            let conversa = ConversaMetaV2(transporte: transporte, modelo: resolvido.id, esforco: esforcoEnviado, papel: "sessão DJ")
            return try await sessao.executar(conversa, chave: try cofre.chaveMeta())
        }
    }

    /// O Claude pelo Claude Code do usuário (a assinatura), sem áudio: as ferramentas de DJ atrás do servidor MCP local do app, com as mesmas
    /// garantias do planejador de remix (a cobrança é a da assinatura, só as ferramentas do app, um único servidor MCP). `conferirAntes` confere o
    /// login antes de abrir a sessão.
    public static func claudeCode(modelo: ModeloDoClaudeCode = .opus, esforco: EsforcoDoClaudeCode? = nil, executavel: URL,
                                  executor: any ExecutorDoClaudeCode = ExecutorDoClaudeCodeReal(),
                                  ambiente: [String: String] = ProcessInfo.processInfo.environment, inatividade: Duration = .seconds(300),
                                  conferirAntes: (@Sendable () async throws -> Void)? = nil) -> ProvedorDJ {
        let rotulo = "claude \(modelo.rawValue)\(esforco.map { " [effort=\($0.rawValue)]" } ?? "")"
        let rodada = RodadaDoClaudeCode(executavel: executavel, executor: executor, ambiente: ambiente, inatividade: inatividade)
        return ProvedorDJ(nome: PlanejadorClaudeCode.provedor, rotulo: rotulo) { sessao in
            try Task.checkCancellation()
            try await conferirAntes?()
            return try await sessao.executar(rodada: rodada, modelo: modelo, esforco: esforco, rotulo: rotulo)
        }
    }
}

/// O conhecimento de DJ do Revisor e do Compositor (`Recursos/Prompts/conhecimento_dj.md`), indexado num RAG local em memória: o mesmo
/// motor híbrido (BM25 + vetores) das skills do planejador, mas fora do catálogo dele.
enum ConhecimentoDJ {
    /// Uma seção `## id — título` por trecho; a linha `tags:` logo abaixo do título vira as tags.
    static func trechos(_ texto: String = Prompts.texto("conhecimento_dj", extensao: "md")) -> [TrechoRAG] {
        var trechos: [TrechoRAG] = []
        for bloco in texto.components(separatedBy: "\n## ").dropFirst() {
            var linhas = bloco.components(separatedBy: "\n")
            let cabecalho = linhas.removeFirst().trimmingCharacters(in: .whitespaces)
            let partes = cabecalho.components(separatedBy: " — ")
            let id = partes[0].trimmingCharacters(in: .whitespaces)
            let titulo = partes.count > 1 ? partes[1] : id
            var tags = [id, "dj"]
            if let primeira = linhas.first, primeira.hasPrefix("tags:") {
                tags += primeira.dropFirst(5).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                linhas.removeFirst()
            }
            let corpo = linhas.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let conteudo = "\(titulo)\n\n\(corpo)"
            trechos.append(TrechoRAG(id: "dj:\(id)", tipo: .skill, fonte: "dj", titulo: titulo, ancora: id, conteudo: conteudo,
                                     tags: tags, sha256: SHA256.hash(data: Data(conteudo.utf8)).map { String(format: "%02x", $0) }.joined()))
        }
        return trechos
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

    /// A origem no histórico das revisões.
    public var origem: String {
        switch self {
        case .montar: "planejador"
        case .revisar: "reviewer"
        case .compor: "composer"
        }
    }

    var prompt: String {
        if case .montar = self { return "planejador_dj" }
        return "revisor_dj"
    }

    /// O pedido do usuário para o modelo: o que fazer, o set e as opções (na montagem) e a nota inicial do auditor.
    func pedido(plano: MixPlan, auditoria: MixAudit, opcoes: PlanOptions) -> String {
        let nota = "Nota inicial do auditor: \(String(format: "%.1f", auditoria.score))/100 (\(auditoria.issues.count) problemas)."
        switch self {
        case .revisar(let pedido):
            return "\(pedido)\n\(nota)"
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
    let aoInformar: @Sendable (String) -> Void

    /// O começo comum às sessões: a cópia do plano nas ferramentas, a nota do auditor, o pedido e a instrução com o conhecimento de DJ.
    private struct Preparo {
        let baseRev: String
        let executor: AutoMixDJToolExecutor
        let auditBefore: MixAudit
        let consulta: String
        let instrucao: String
    }

    private func preparar() async -> Preparo {
        let executor = AutoMixDJToolExecutor(plan: plano, analyses: analises, opcoes: opcoes)
        let auditBefore = MixAuditor.audit(plan: plano, analyses: executor.analyses)
        let consulta = modo.pedido(plano: plano, auditoria: auditBefore, opcoes: executor.opcoes)
        let conhecimento = await ConhecimentoDJ.contexto(para: consulta + " " + auditBefore.issues.map(\.code).joined(separator: " "))
        let instrucao = Prompts.texto(modo.prompt).replacingOccurrences(of: "{conhecimento}", with: conhecimento)
        return Preparo(baseRev: AutoMixPlanRevision.hash(of: plano), executor: executor, auditBefore: auditBefore, consulta: consulta, instrucao: instrucao)
    }

    /// A sessão no Claude Code: o pedido vai pela entrada do `claude -p`, a instrução pelo arquivo de sistema, e as ferramentas pelo servidor
    /// MCP local, com o teto de turnos igual ao orçamento de chamadas de modelo.
    func executar(rodada: RodadaDoClaudeCode, modelo: ModeloDoClaudeCode, esforco: EsforcoDoClaudeCode?, rotulo: String) async throws -> ReviewReport {
        let p = await preparar()
        guard orcamento.chamadasDeModelo > 0 else {
            throw PlanoInvalido(erros: ["O orçamento de chamadas de modelo acabou; o Claude não foi chamado."])
        }
        let token = ServidorMCPLocal.novoToken()
        let informar = aoInformar
        let log: @Sendable (String) -> Void = { informar($0.replacingOccurrences(of: token, with: "[token]")) }
        let (orcamento, executor) = (self.orcamento, p.executor)
        let (sessao, fim) = try await rodada.rodar(sistema: p.instrucao + "\n\n" + SessaoDJDoClaudeCode.linhaDoPrefixo, prompt: p.consulta,
                                                   modelo: modelo, esforco: esforco, maxTurnos: orcamento.chamadasDeModelo, token: token,
                                                   rotulo: rotulo, log: log) { aoParar, aoAtivar in
            SessaoDJDoClaudeCode(executor: executor, limites: orcamento, aoParar: aoParar, aoAtivar: aoAtivar, aoInformar: informar)
        }
        _ = try RodadaDoClaudeCode.motivo(de: fim, log: log)
        return Self.relatorio(executor: executor, baseRev: p.baseRev, auditBefore: p.auditBefore, provedor: PlanejadorClaudeCode.provedor, modo: modo,
                              textoFinal: await sessao.textoFinal)
    }

    func executar<C: ConversaV2>(_ inicial: C, chave: String) async throws -> ReviewReport {
        var conversa = inicial
        let p = await preparar()
        let (baseRev, executor, auditBefore, instrucao) = (p.baseRev, p.executor, p.auditBefore, p.instrucao)
        conversa.anexarUsuario(p.consulta)

        var consumo = ConsumoDoOrcamento(limites: orcamento)
        var textoFinal = ""
        laco: while consumo.podeChamarModelo {
            try Task.checkCancellation()
            _ = consumo.contarModelo()
            aoInformar("chamada \(consumo.chamadasDeModelo) de \(consumo.limites.chamadasDeModelo)")
            let turno: TurnoDoModelo
            do {
                turno = try await conversa.enviar(instrucao: instrucao, ferramentas: AutoMixDJToolExecutor.declarations, chave: chave)
            } catch let erro as ErroDoProvedor<C.Provedor> {
                throw erro.sanitizado(chave: chave)
            }
            conversa.registrarTurno(turno)
            if !turno.texto.isEmpty { textoFinal = turno.texto }
            if turno.chamadas.isEmpty { break }
            for chamada in turno.chamadas {
                let texto: String
                if consumo.contarExecucao() {
                    aoInformar(chamada.nome)
                    texto = await executor.execute(chamada)
                } else {
                    let erro = try JSONSerialization.data(withJSONObject: ["error": consumo.motivoDaRecusaDeExecucao])
                    texto = String(decoding: erro, as: UTF8.self)
                }
                conversa.anexarResultado(de: chamada, ResultadoDeFerramenta(texto: texto, aceita: !texto.hasPrefix(#"{"error""#)))
            }
            if executor.finalSummary != nil { break laco }
        }

        return Self.relatorio(executor: executor, baseRev: baseRev, auditBefore: auditBefore, provedor: conversa.rotulos.provedor, modo: modo,
                              textoFinal: textoFinal)
    }

    /// A revisão pendente e o relatório do fim da sessão (também usados pela sessão do Claude Code).
    static func relatorio(executor: AutoMixDJToolExecutor, baseRev: String, auditBefore: MixAudit, provedor: String, modo: ModoDaSessaoDJ,
                          textoFinal: String) -> ReviewReport {
        let auditAfter = MixAuditor.audit(plan: executor.workingPlan, analyses: executor.analyses)
        let padrao = if case .montar = modo { "Set montado." } else { "Revisão concluída." }
        let resumo = executor.finalSummary ?? (textoFinal.isEmpty ? padrao : textoFinal)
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
        aoInformar: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ReviewReport {
        try await executar(base, analyses, .montar(direcao: direcao), opcoes, aoInformar)
    }

    public func review(
        plan: MixPlan,
        analyses: [String: AutoMixTrackAnalysis] = [:],
        userPrompt: String = "Revise este set DJ corrigindo os problemas encontrados pelo auditor.",
        opcoes: PlanOptions? = nil,
        aoInformar: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ReviewReport {
        try await executar(plan, analyses, .revisar(pedido: userPrompt), opcoes, aoInformar)
    }

    public func compose(
        plan: MixPlan,
        analyses: [String: AutoMixTrackAnalysis] = [:],
        direction: String,
        opcoes: PlanOptions? = nil,
        aoInformar: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> ReviewReport {
        try await executar(plan, analyses, .compor(direcao: direction), opcoes, aoInformar)
    }

    private func executar(_ plano: MixPlan, _ analises: [String: AutoMixTrackAnalysis], _ modo: ModoDaSessaoDJ, _ opcoes: PlanOptions?,
                          _ aoInformar: @escaping @Sendable (String) -> Void) async throws -> ReviewReport {
        try await provedor.executar(SessaoDJ(plano: plano, analises: analises, modo: modo, opcoes: opcoes, orcamento: orcamento, aoInformar: aoInformar))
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
