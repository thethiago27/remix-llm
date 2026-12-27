import Foundation
import Observation

// Componente 6: jobs, estados, opções e a fila com um job do motor por vez (D4, Requisito 28).

public enum AcaoDoJob: String, Codable, Sendable, CaseIterable {
    case completo, analisar, planejar, renderizar, separar, musicaDeTeste
    /// Renders, medições e igualação de uma sessão A/B entre versões de plano (tarefa 31.2, Componente 13).
    case prepararAB
}

public enum EstadoDoJob: String, Codable, Sendable, CaseIterable {
    case naFila, executando, concluido, erro, cancelado

    public var terminal: Bool { self == .concluido || self == .erro || self == .cancelado }
}

/// O planejador do job: automático (Gemini clássico se houver chave, senão regras; o v2 só entra no automático na Q5), Gemini clássico,
/// regras, o Gemini v2 com skills e ferramentas (tarefa 40.5), ou o Claude pelo Claude Code (tarefa 45), o GPT pelo Codex e a Meta, com as mesmas
/// skills e ferramentas do v2.
public enum TipoDePlanejador: String, Codable, Sendable, CaseIterable {
    case automatico, gemini, regras
    case geminiV2 = "gemini-v2"
    case claudeCode = "claude-code"
    case codex
    case meta
}

/// De onde vêm os stems: separação nativa (com os caches antes), a pasta de stems prontos do projeto, a separação pelo HTDemucs em CoreML
/// (tarefa 47.8) ou a separação em 2 estágios HTDemucs + Mel-Band RoFormer em CoreML (Frente 3).
public enum TipoDeSeparador: String, Codable, Sendable, CaseIterable {
    case demucsNativo, stemsProntos, demucsCoreML, demucsCoreMLPro

    /// O nome gravado no `projeto.json`; um nome desconhecido volta à separação nativa.
    public init(salvo: String) {
        switch salvo {
        case "stems-prontos": self = .stemsProntos
        case "htdemucs-coreml": self = .demucsCoreML
        case "htdemucs-roformer": self = .demucsCoreMLPro
        default: self = .demucsNativo
        }
    }

    public var salvo: String {
        switch self {
        case .demucsNativo: "htdemucs-cpp"
        case .stemsProntos: "stems-prontos"
        case .demucsCoreML: "htdemucs-coreml"
        case .demucsCoreMLPro: "htdemucs-roformer"
        }
    }
}

/// As opções de um job, com os campos da paridade com a CLI e a GUI (as flags do motor entram nas fases Q).
public struct OpcoesDoJob: Sendable, Equatable {
    public var planejador: TipoDePlanejador = .automatico
    public var modelo: String?
    public var nivel: NivelDeRaciocinio?
    public var estilo = "house"
    public var bpmAlvo = 124.0
    public var pedido = "remix house, 124 BPM, drop forte no refrão"
    public var promptExtra = ""
    /// Preview parcial: "build,drop" ou "2,3"; vazio renderiza tudo.
    public var secoes = ""
    public var revisar = false
    public var exportarMIDI = true
    public var exportarStems = false
    /// O master Dolby Atmos (ADM BWF) depois do `remix.wav` (tarefa 48.8): pede ao motor os 8 sub-buses espaciais e o `fx`.
    public var exportarAtmos = false
    public var recalcularAnalise = false
    public var separador: TipoDeSeparador = .demucsNativo
    /// "Separar de novo": ignora os stems dos caches e separa com o htdemucs nativo.
    public var separarDeNovo = false
    /// O usuário confirmou "Baixar os pesos do htdemucs, 84 MB, do Hugging Face?" para este job.
    public var permitirDownloadDosPesos = false
    /// Ajustes ▸ Separação: segmentos em paralelo e threads do BLAS.
    public var separacao = OpcoesDaSeparacao()
    /// "Aplicar e renderizar" com o editor: o plano editado, ainda não validado.
    public var planoManual: JSONValor?
    /// Quem escreveu o `planoManual`, quando não foi o usuário no editor: o modelo da sessão do set, com as skills que ele carregou.
    public var origemDoPlanoManual: OrigemDoPlano?
    public var skillsDoPlanoManual: [SkillRegistrada] = []
    /// `renderizar`: o número da versão do plano a renderizar, em vez da versão atual do projeto (o preparo do A/B renderiza as que faltam).
    public var versaoDoPlano: Int?
    /// `prepararAB`: as músicas, as duas versões de plano de cada uma e a semente da sessão.
    public var pedidoAB: PedidoDeVersoesAB?
    /// Saída ▸ Flags do motor (tarefa 33.2): as correções escolhidas. O motor tem um perfil só desde a R9; sem flags, é a linha de base do A/B.
    public var flags: Set<FlagDoMotor.ID> = []
    /// Saída ▸ Verificar o render (tarefa 33.7): os portões do verificador e até 2 rodadas de reparo depois do render inteiro (Algoritmo 10).
    /// Com o planejador v2 o verificador roda sempre: a revisão do v2 parte do relatório dele.
    public var verificar = false
    /// Ajustes ▸ Qualidade (tarefa 40.6), lidos na hora do job: o `store` do Gemini (desligado por padrão), o orçamento do v2 e o áudio
    /// experimental (desligado por padrão; só o usuário liga, depois do aviso).
    public var guardarNoServidor = false
    public var orcamentoV2 = OrcamentoV2.padrao
    public var audioExperimental = false
    /// A Chave da Letra (feature da Letra, R9.4): com ela, a Etapa da Letra do Pipeline transcreve e alinha a letra para o planejador v2. Ligada por padrão.
    public var letraParaOPlanejador = true
    /// Ajustes ▸ Qualidade ▸ Claude Code (tarefa 45): o modelo, o esforço e o caminho do `claude` (vazio: procura no PATH e nos lugares conhecidos).
    public var modeloClaude = ModeloDoClaudeCode.opus
    public var esforcoClaude: EsforcoDoClaudeCode?
    public var caminhoDoClaude: String?
    /// Ajustes ▸ Qualidade ▸ Codex: o modelo, o esforço e o caminho do `codex` (vazio: procura no PATH e nos lugares conhecidos).
    public var modeloCodex = ModeloDoCodex.astra
    public var esforcoCodex = EsforcoDoCodex.high
    public var caminhoDoCodex: String?
    /// Ajustes ▸ Meta: modelo principal (padrão Muse Wonder 1.0) e modelo da revisão pós-verificador (padrão Muse Ember 1.1) com seus esforços.
    public var modeloMeta = CatalogoMeta.idPadraoPrincipal
    public var esforcoMeta: EsforcoMeta? = .high
    public var modeloRevisaoMeta = CatalogoMeta.idPadraoRevisao
    public var esforcoRevisaoMeta: EsforcoMeta? = .high
    /// As fontes de loops do Catálogo de Sons; a GUI copia as de Ajustes ▸ Sons.
    public var timbres = PreferenciaDeSons.padrao

    public init() {}
}

/// As faixas de progresso de cada etapa; o progresso fino do motor anda dentro da faixa da etapa.
public enum FaixaDeProgresso: Sendable, CaseIterable {
    case separacao, analise, planejamento, render, critica, revisao, gravacao

    public var inicio: Double {
        switch self {
        case .separacao: 0.05
        case .analise: 0.35
        case .planejamento: 0.55
        case .render: 0.72
        case .critica: 0.84
        case .revisao: 0.88
        case .gravacao: 0.95
        }
    }

    public var fim: Double {
        switch self {
        case .separacao: 0.35
        case .analise: 0.55
        case .planejamento: 0.72
        case .render: 0.84
        case .critica: 0.88
        case .revisao: 0.95
        case .gravacao: 1.0
        }
    }

    public func fracaoGlobal(_ local: Double) -> Double { inicio + (fim - inicio) * min(1, max(0, local)) }
}

/// O que o pipeline conta à fila durante um job.
public enum EventoDoJob: Sendable, Equatable {
    /// Uma etapa nova: o texto vai para o log e o progresso salta para `fracao`.
    case etapa(String, fracao: Double)
    /// Progresso fino, já na escala do job inteiro.
    case progresso(Double)
    case log(String)

    public static func etapa(_ texto: String, faixa: FaixaDeProgresso) -> EventoDoJob { .etapa(texto, fracao: faixa.inicio) }
}

/// O que um job deixa: a análise, o plano, a crítica e o render gravado no projeto, conforme a ação.
public struct ResultadoDoJob: Sendable {
    public var analise: Analise?
    public var stems: Set<String>?
    public var plano: JSONValor?
    public var versaoDoPlano: Int?
    public var avisos: [String] = []
    public var marcos: [MarcoDoRemix] = []
    public var duracaoS: Double?
    public var relatorio: RelatorioCritica?
    public var render: RenderDoProjeto?
    public var projeto: Projeto?
    /// As métricas v2 do render do job (31.1), as mesmas do `metricas-v2.json` gravado ao lado do `render.json`.
    public var metricasV2: MetricasV2?
    /// Diagnóstico da `F-MASTER-ESTUDIO` v2 quando a flag está efetiva (lido de `render.json`).
    public var masterEstudio: RelatorioMasterEstudio?
    /// `prepararAB`: a sessão A/B preparada no armazém.
    public var sessaoAB: UUID?
    /// Com `verificar`: o relatório do verificador do render entregue, o mesmo do `verificador.json` (tarefa 33.7).
    public var relatorioDoVerificador: RelatorioDoVerificador?
    /// Com o planejador v2 (tarefa 40.5): o lint do plano entregue, a sessão do v2 (e a da revisão, se houve) e as skills fora do catálogo.
    public var lint: [AchadoDoLint] = []
    public var sessaoV2: ResultadoDoPlanejamentoV2?
    public var revisaoV2: ResultadoDoPlanejamentoV2?
    public var skillsForaDoCatalogo: [SkillForaDoCatalogo] = []
    /// A Letra Alinhada que o planejador v2 viu neste job (feature da Letra); `nil` quando o job seguiu sem letra.
    public var letra: LetraAlinhada?
    /// Trava de Sons efetiva do render entregue (`F-SONS-DO-CATALOGO`, Requisito 13.9).
    public var travaDeSons: TravaDeSons?

    public init() {}
}

public struct Job: Identifiable, Sendable {
    public let id: UUID
    public let acao: AcaoDoJob
    public let projeto: UUID
    public let opcoes: OpcoesDoJob
    public internal(set) var estado: EstadoDoJob = .naFila
    public internal(set) var progresso = 0.0
    public internal(set) var etapa = ""
    public internal(set) var logs: [String] = []
    public internal(set) var erro: String?
    public internal(set) var resultado: ResultadoDoJob?
}

/// A fila do estúdio: aceita jobs de qualquer projeto e roda um de cada vez (um job do motor por vez), na ordem de chegada.
/// O executor roda fora do MainActor; cancelar o job em execução cancela a `Task`, e o `MotorNativo.noMotor` liga a flag do motor.
@MainActor @Observable
public final class FilaDeJobs {
    public typealias Executor = @Sendable (Job, AsyncStream<EventoDoJob>.Continuation) async throws -> ResultadoDoJob

    public private(set) var jobs: [Job] = []
    private let executor: Executor
    private var emExecucao: (id: Job.ID, tarefa: Task<Void, Never>)?
    @ObservationIgnored private var aguardando: [Job.ID: [CheckedContinuation<Job, Never>]] = [:]

    public init(executor: @escaping Executor) { self.executor = executor }

    public func job(_ id: Job.ID) -> Job? { jobs.first { $0.id == id } }

    /// O projeto tem um job na fila ou rodando, venha ele da tela, do lote ou do set: os arquivos dele não podem mudar.
    public func ocupa(_ projeto: UUID) -> Bool { jobs.contains { $0.projeto == projeto && !$0.estado.terminal } }

    /// O job que está rodando agora, se houver.
    public var atual: Job? { emExecucao.flatMap { job($0.id) } }

    @discardableResult
    public func enfileirar(_ acao: AcaoDoJob, projeto: UUID, opcoes: OpcoesDoJob) -> Job.ID {
        let novo = Job(id: UUID(), acao: acao, projeto: projeto, opcoes: opcoes)
        jobs.append(novo)
        iniciarProximo()
        return novo.id
    }

    public func cancelar(_ id: Job.ID) {
        if let emExecucao, emExecucao.id == id {
            emExecucao.tarefa.cancel()
            return
        }
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].estado == .naFila else { return }
        jobs[i].estado = .cancelado
        jobs[i].logs.append("Cancelado.")
        notificar(jobs[i])
    }

    /// Espera o job chegar a um estado final (concluído, erro ou cancelado).
    public func aguardar(_ id: Job.ID) async -> Job {
        if let atual = job(id), atual.estado.terminal { return atual }
        return await withCheckedContinuation { aguardando[id, default: []].append($0) }
    }

    private func iniciarProximo() {
        guard emExecucao == nil, let i = jobs.firstIndex(where: { $0.estado == .naFila }) else { return }
        jobs[i].estado = .executando
        let job = jobs[i]
        let executor = self.executor
        let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream(bufferingPolicy: .unbounded)
        let tarefa = Task {
            let consumo = Task { for await evento in fluxo { self.aplicar(evento, em: job.id) } }
            let resultado: Result<ResultadoDoJob, any Error>
            do { resultado = .success(try await executor(job, continuacao)) } catch { resultado = .failure(error) }
            continuacao.finish()
            await consumo.value
            self.terminar(job.id, resultado, cancelado: Task.isCancelled)
        }
        emExecucao = (job.id, tarefa)
    }

    private func aplicar(_ evento: EventoDoJob, em id: Job.ID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        switch evento {
        case .etapa(let texto, let fracao):
            jobs[i].etapa = texto
            jobs[i].logs.append(texto)
            jobs[i].progresso = max(jobs[i].progresso, fracao)
        case .progresso(let fracao):
            jobs[i].progresso = max(jobs[i].progresso, min(1, fracao))
        case .log(let texto):
            jobs[i].logs.append(texto)
        }
    }

    private func terminar(_ id: Job.ID, _ resultado: Result<ResultadoDoJob, any Error>, cancelado: Bool) {
        if let i = jobs.firstIndex(where: { $0.id == id }) {
            switch resultado {
            case .success(let valor):
                jobs[i].estado = .concluido
                jobs[i].resultado = valor
                jobs[i].progresso = 1.0
            case .failure(let erro) where erro is CancellationError || cancelado:
                jobs[i].estado = .cancelado
                jobs[i].logs.append("Cancelado.")
            case .failure(let erro):
                let mensagem = (erro as? LocalizedError)?.errorDescription ?? String(describing: erro)
                jobs[i].estado = .erro
                jobs[i].erro = mensagem
                jobs[i].logs.append("Falha: \(mensagem)")
            }
            notificar(jobs[i])
        }
        emExecucao = nil
        iniciarProximo()
    }

    private func notificar(_ job: Job) {
        for continuacao in aguardando.removeValue(forKey: job.id) ?? [] { continuacao.resume(returning: job) }
    }
}
