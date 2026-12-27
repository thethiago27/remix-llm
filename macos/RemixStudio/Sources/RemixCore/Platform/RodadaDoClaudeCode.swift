import Foundation

/// A sessão do app que uma rodada do Claude Code ou do Codex alimenta: as ferramentas atrás do servidor MCP local, os blocos do modelo, as linhas do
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

/// Uma rodada do `claude -p` ou do `codex exec` (a `cli`) contra uma sessão do app: o servidor MCP local com o token, a pasta da sessão, o
/// processo e a supervisão de fora, com as garantias de isolamento (a cobrança é a da assinatura, só as ferramentas do app, um único servidor
/// MCP), a inatividade e o cancelamento. Comum ao planejador de remix, às sessões de DJ do AutoMix e ao chat do Editor.
struct RodadaDoClaudeCode: Sendable {
    let cli: any CLIDoModelo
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
        let cli: any CLIDoModelo
        let supervisao: Supervisao
        let codigo: Int32
        let linhasDeErro: [String]
    }

    /// Roda a sessão criada por `criarSessao` (que recebe o aviso de parada e o de atividade) até o fim do processo. O cancelamento encerra o
    /// processo e lança `CancellationError` depois de fechar a sessão.
    func rodar<S: SessaoSupervisionadaDoClaudeCode>(
        sistema: String, prompt: String, maxTurnos: Int, token: String, log: @escaping @Sendable (String) -> Void,
        criarSessao: (_ aoParar: @escaping @Sendable (MotivoDaParadaV2) -> Void, _ aoAtivar: @escaping @Sendable () -> Void) -> S
    ) async throws -> (sessao: S, fim: Fim) {
        let (entradas, continuacao) = AsyncStream.makeStream(of: Entrada.self, bufferingPolicy: .unbounded)
        let atividade = Protegido(ContinuousClock.now)
        let sessao = criarSessao({ continuacao.yield(.parada($0)) }, { atividade.mudar { $0 = .now } })
        let servidor = ServidorMCPLocal(ferramentas: sessao, token: token)
        let porta = try await servidor.iniciar()
        defer { servidor.parar() }
        let (pasta, argv, ambienteDaSessao) = try await cli.abrir(AberturaDaCLI(executavel: executavel, sistema: sistema, porta: porta, token: token,
                                                                                maxTurnos: maxTurnos, ambiente: ambiente))
        defer { pasta.apagar() }
        let processo: any ProcessoDoClaudeCode
        do {
            processo = try executor.iniciar(ComandoDoClaudeCode(executavel: executavel, argumentos: argv, ambiente: ambienteDaSessao, pasta: pasta.trabalho,
                                                                entrada: prompt))
        } catch let causa as ErroDoClaudeCode {
            throw cli.erro(causa)
        }
        defer { processo.encerrar() }
        log("\(cli.nome): sessão iniciada (\(cli.rotulo), até \(maxTurnos) chamadas de modelo).")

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
        return (sessao, Fim(cli: cli, supervisao: s, codigo: codigo, linhasDeErro: linhasDeErro))
    }

    /// O motivo da parada de uma rodada, ou o erro dela (registrado antes de lançar): o erro do supervisor, o motivo avisado pela sessão, o fim do
    /// processo (teto de turnos, erro ou fim sem chamada) ou a saída sem fim.
    static func motivo(de fim: Fim, log: @Sendable (String) -> Void) throws -> MotivoDaParadaV2 {
        let s = fim.supervisao
        func registrado(_ causa: ErroDoClaudeCode) -> any Error {
            let erro = fim.cli.erro(causa)
            log("\(fim.cli.nome): \(erro.errorDescription ?? String(describing: causa))")
            return erro
        }
        if let erro = s.erro { throw registrado(erro) }
        if let m = s.motivo { return m }
        guard let fimDoClaude = s.fim else { throw registrado(.saida(codigo: fim.codigo, ultimasLinhas: Array(fim.linhasDeErro.suffix(5)))) }
        if fimDoClaude.chegouAoTeto { return .orcamentoDeModelo }
        if fimDoClaude.erro {
            throw registrado(.sessao(fimDoClaude.mensagens.isEmpty ? fimDoClaude.subtipo : fimDoClaude.mensagens.joined(separator: " | ")))
        }
        return .semChamada
    }

    /// Lê as entradas até o fim da saída do processo (ou o cancelamento). O primeiro motivo de parada e o primeiro erro ficam.
    private func supervisionar<S: SessaoSupervisionadaDoClaudeCode>(_ entradas: AsyncStream<Entrada>, sessao: S, processo: any ProcessoDoClaudeCode,
                               atividade: Protegido<ContinuousClock.Instant>, log: @Sendable (String) -> Void) async -> Supervisao {
        var s = Supervisao()
        var sessaoFechada = false
        var leitor = cli.novoLeitor()
        func falhar(_ erro: ErroDoClaudeCode) {
            if s.erro == nil, s.motivo == nil { s.erro = erro }
            processo.encerrar()
        }
        laco: for await entrada in entradas {
            switch entrada {
            case .linha(let linha):
                atividade.mudar { $0 = .now }
                guard let evento = leitor.ler(linha) else { continue laco }
                switch evento {
                case .inicio(let inicio):
                    s.inicio = inicio
                    await sessao.anotar(PlanejadorClaudeCode.linhaDoInicio(inicio))
                    if let recusa = cli.recusa(inicio) { falhar(recusa) } else { log(cli.linhaDoLog(inicio)) }
                case .foraDoIsolamento(let o):
                    falhar(.isolamento(o))
                case .modelo(let bloco):
                    guard s.erro == nil else { continue laco }
                    if !(await sessao.bloco(bloco)) { processo.encerrar() }
                case .limiteDeUso(let status, let tipo, let reinicia):
                    if let status, status != "allowed" {
                        let quando = reinicia.map { " (libera em \(Date(timeIntervalSince1970: TimeInterval($0)).formatted(date: .abbreviated, time: .shortened)))" } ?? ""
                        log("\(cli.nome): limite da assinatura \(tipo ?? "") \(status)\(quando).")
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
