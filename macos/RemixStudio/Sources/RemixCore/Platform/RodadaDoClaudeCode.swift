import Foundation

/// A sessão do app que uma rodada do Claude Code alimenta: as ferramentas atrás do servidor MCP local, os blocos do modelo, as linhas do
/// registro e o fim. O planejador de remix (`SessaoDoClaudeCode`) e as sessões de DJ do AutoMix implementam.
protocol SessaoSupervisionadaDoClaudeCode: Actor, FerramentasDoServidorMCP {
    /// Um bloco `assistant` do modelo. Falso encerra o processo (o orçamento de modelo acabou).
    func bloco(_ b: BlocoDoModeloClaudeCode) async -> Bool
    /// Acrescenta uma linha ao registro da sessão (o início e o fim).
    func anotar(_ linha: JSONValor) async
    /// O fim da sessão: com `cancelar`, interrompe a ferramenta em curso. Nenhuma chamada roda depois.
    func encerrar(cancelar: Bool) async
}

extension SessaoDoClaudeCode: SessaoSupervisionadaDoClaudeCode {}

/// Uma rodada do `claude -p` contra uma sessão do app: o servidor MCP local com o token, a pasta da sessão, o processo e a supervisão de fora, com
/// as garantias de isolamento (a cobrança é a da assinatura, só as ferramentas do app, um único servidor MCP), a inatividade e o cancelamento.
/// Comum ao planejador de remix e às sessões de DJ do AutoMix.
struct RodadaDoClaudeCode: Sendable {
    let executavel: URL
    let executor: any ExecutorDoClaudeCode
    let ambiente: [String: String]
    let inatividade: Duration

    /// O que chega ao supervisor: as linhas do processo, o aviso de parada da sessão, a inatividade e o cancelamento.
    enum Entrada: Sendable {
        case linha(String)
        case fimDaSaida
        case parada(MotivoDaParadaV2)
        case inatividade
        case cancelado
    }

    struct Supervisao: Sendable {
        var inicio: InicioDoClaudeCode?
        var fim: FimDoClaudeCode?
        var motivo: MotivoDaParadaV2?
        var erro: ErroDoClaudeCode?
        var cancelado = false
    }

    /// O fim de uma rodada não cancelada: o que o supervisor viu, o código de saída e as últimas linhas da saída de erro.
    struct Fim: Sendable {
        let supervisao: Supervisao
        let codigo: Int32
        let linhasDeErro: [String]
    }

    /// Roda a sessão criada por `criarSessao` (que recebe o aviso de parada e o de atividade) até o fim do processo. O cancelamento encerra o
    /// processo e lança `CancellationError` depois de fechar a sessão.
    func rodar<S: SessaoSupervisionadaDoClaudeCode>(
        sistema: String, prompt: String, modelo: ModeloDoClaudeCode, esforco: EsforcoDoClaudeCode?, maxTurnos: Int, token: String,
        rotulo: String, log: @escaping @Sendable (String) -> Void,
        criarSessao: (_ aoParar: @escaping @Sendable (MotivoDaParadaV2) -> Void, _ aoAtivar: @escaping @Sendable () -> Void) -> S
    ) async throws -> (sessao: S, fim: Fim) {
        let (entradas, continuacao) = AsyncStream.makeStream(of: Entrada.self, bufferingPolicy: .unbounded)
        let atividade = Protegido(ContinuousClock.now)
        let sessao = criarSessao({ continuacao.yield(.parada($0)) }, { atividade.mudar { $0 = .now } })
        let servidor = ServidorMCPLocal(ferramentas: sessao, token: token)
        let porta = try await servidor.iniciar()
        defer { servidor.parar() }
        let pasta = try PastaDaSessaoDoClaudeCode.criar(sistema: sistema, mcp: ArgumentosDoClaudeCode.configuracaoMCP(porta: porta, token: token))
        defer { pasta.apagar() }
        let argv = ArgumentosDoClaudeCode.argv(modelo: modelo, esforco: esforco, maxTurnos: maxTurnos, sistema: pasta.sistema, mcp: pasta.mcp)
        let processo = try executor.iniciar(ComandoDoClaudeCode(executavel: executavel, argumentos: argv, ambiente: ArgumentosDoClaudeCode.ambiente(ambiente),
                                                                pasta: pasta.trabalho, entrada: prompt))
        defer { processo.encerrar() }
        log("Claude Code: sessão iniciada (\(rotulo), até \(maxTurnos) chamadas de modelo).")

        let leitor = Task {
            for await linha in processo.linhas { continuacao.yield(.linha(linha)) }
            continuacao.yield(.fimDaSaida)
        }
        let inatividade = self.inatividade
        let vigia = Task {
            let passo = min(Duration.seconds(1), inatividade / 5)
            while !Task.isCancelled {
                try? await Task.sleep(for: passo)
                if atividade.mudar({ $0 }).duration(to: .now) > inatividade {
                    continuacao.yield(.inatividade)
                    return
                }
            }
        }
        defer {
            leitor.cancel()
            vigia.cancel()
        }

        let s = await withTaskCancellationHandler {
            await supervisionar(entradas, sessao: sessao, processo: processo, atividade: atividade, log: log)
        } onCancel: {
            processo.encerrar()
            continuacao.yield(.cancelado)
        }
        let cancelado = s.cancelado || Task.isCancelled
        await sessao.encerrar(cancelar: cancelado)
        let (codigo, linhasDeErro) = await processo.esperar()
        if cancelado { throw CancellationError() }
        return (sessao, Fim(supervisao: s, codigo: codigo, linhasDeErro: linhasDeErro))
    }

    /// O motivo da parada de uma rodada, ou o erro dela (registrado antes de lançar): o erro do supervisor, o motivo avisado pela sessão, o fim do
    /// `claude` (teto de turnos, erro ou fim sem chamada) ou a saída sem fim.
    static func motivo(de fim: Fim, log: @Sendable (String) -> Void) throws -> MotivoDaParadaV2 {
        let s = fim.supervisao
        if let erro = s.erro {
            log("Claude Code: \(erro.errorDescription ?? String(describing: erro))")
            throw erro
        }
        if let m = s.motivo { return m }
        guard let fimDoClaude = s.fim else {
            let erro = ErroDoClaudeCode.saida(codigo: fim.codigo, ultimasLinhas: Array(fim.linhasDeErro.suffix(5)))
            log("Claude Code: \(erro.errorDescription ?? "")")
            throw erro
        }
        if fimDoClaude.chegouAoTeto { return .orcamentoDeModelo }
        if fimDoClaude.erro {
            let erro = ErroDoClaudeCode.sessao(fimDoClaude.mensagens.isEmpty ? fimDoClaude.subtipo : fimDoClaude.mensagens.joined(separator: " | "))
            log("Claude Code: \(erro.errorDescription ?? "")")
            throw erro
        }
        return .semChamada
    }

    /// Lê as entradas até o fim da saída do processo (ou o cancelamento). O primeiro motivo de parada e o primeiro erro ficam.
    private func supervisionar<S: SessaoSupervisionadaDoClaudeCode>(_ entradas: AsyncStream<Entrada>, sessao: S, processo: any ProcessoDoClaudeCode,
                               atividade: Protegido<ContinuousClock.Instant>, log: @Sendable (String) -> Void) async -> Supervisao {
        var s = Supervisao()
        var sessaoFechada = false
        func falhar(_ erro: ErroDoClaudeCode) {
            if s.erro == nil, s.motivo == nil { s.erro = erro }
            processo.encerrar()
        }
        laco: for await entrada in entradas {
            switch entrada {
            case .linha(let linha):
                atividade.mudar { $0 = .now }
                guard let evento = LeitorDoStreamJSON.ler(linha) else { continue laco }
                switch evento {
                case .inicio(let inicio):
                    s.inicio = inicio
                    await sessao.anotar(PlanejadorClaudeCode.linhaDoInicio(inicio))
                    if inicio.origemDaChave != "none" {
                        falhar(.foraDaAssinatura("apiKeySource \(inicio.origemDaChave ?? "ausente")"))
                    } else if let estranha = inicio.ferramentas.first(where: { !$0.hasPrefix(SessaoDoClaudeCode.prefixo) }) {
                        falhar(.isolamento("a ferramenta \(estranha)"))
                    } else if let outro = inicio.servidoresMCP.keys.sorted().first(where: { $0 != ArgumentosDoClaudeCode.nomeDoServidor }) {
                        falhar(.isolamento("o servidor MCP \(outro)"))
                    } else {
                        log("Claude Code \(inicio.versao ?? "?"): modelo \(inicio.modelo ?? "?"), \(inicio.ferramentas.count) ferramentas do app, na assinatura.")
                    }
                case .modelo(let bloco):
                    guard s.erro == nil else { continue laco }
                    if !(await sessao.bloco(bloco)) { processo.encerrar() }
                case .limiteDeUso(let status, let tipo, let reinicia):
                    if let status, status != "allowed" {
                        let quando = reinicia.map { " (libera em \(Date(timeIntervalSince1970: TimeInterval($0)).formatted(date: .abbreviated, time: .shortened)))" } ?? ""
                        log("Claude Code: limite da assinatura \(tipo ?? "") \(status)\(quando).")
                    }
                case .fim(let fim):
                    s.fim = fim
                case .resultadoDeFerramenta, .pensando, .outro:
                    break
                }
            case .parada(let motivo):
                if s.motivo == nil, s.erro == nil { s.motivo = motivo }
                processo.encerrar()
            case .inatividade:
                falhar(.inatividade(segundos: Int(inatividade.components.seconds)))
            case .cancelado:
                s.cancelado = true
                processo.encerrar()
                break laco
            case .fimDaSaida:
                break laco
            }
            // com erro, nenhuma ferramenta roda mais (as que já chegaram ao servidor são recusadas)
            if s.erro != nil, !sessaoFechada {
                sessaoFechada = true
                await sessao.encerrar(cancelar: true)
            }
        }
        return s
    }
}
