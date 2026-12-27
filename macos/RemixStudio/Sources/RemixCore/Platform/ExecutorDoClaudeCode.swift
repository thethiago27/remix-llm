import Foundation

// Tarefa 45.4 (design do planejador Claude pelo Claude Code, seções 5.3 e 5.4; spike 45.1): o processo do `claude` e o leitor do `stream-json`.
// O executor real roda o `Process` com o argv e o ambiente da 45.2, escreve o pedido na entrada padrão e a fecha, lê a saída linha a linha e guarda
// as últimas linhas da saída de erro. `encerrar` manda SIGTERM e, se o processo não sair na carência (5 s), SIGKILL. Os testes trocam o executor por
// um simulado que fala com o servidor MCP de verdade.

/// O que roda: o `claude`, o argv, o ambiente, a pasta de trabalho e o pedido (pela entrada padrão).
public struct ComandoDoClaudeCode: Sendable {
    public let executavel: URL
    public let argumentos: [String]
    public let ambiente: [String: String]
    public let pasta: URL
    public let entrada: String

    public init(executavel: URL, argumentos: [String], ambiente: [String: String], pasta: URL, entrada: String) {
        self.executavel = executavel
        self.argumentos = argumentos
        self.ambiente = ambiente
        self.pasta = pasta
        self.entrada = entrada
    }
}

/// Um processo em curso.
public protocol ProcessoDoClaudeCode: Sendable {
    /// As linhas da saída padrão, na ordem. Termina quando o processo fecha a saída.
    var linhas: AsyncStream<String> { get }
    /// Espera o fim: o código de saída (o número do sinal, se saiu por sinal) e as últimas linhas da saída de erro.
    func esperar() async -> (codigo: Int32, erro: [String])
    /// SIGTERM e, se não sair na carência, SIGKILL. Pode ser chamado mais de uma vez.
    func encerrar()
}

public protocol ExecutorDoClaudeCode: Sendable {
    func iniciar(_ comando: ComandoDoClaudeCode) throws -> any ProcessoDoClaudeCode
}

public struct ExecutorDoClaudeCodeReal: ExecutorDoClaudeCode {
    public let carencia: Duration

    public init(carencia: Duration = .seconds(5)) {
        self.carencia = carencia
    }

    public func iniciar(_ comando: ComandoDoClaudeCode) throws -> any ProcessoDoClaudeCode {
        try ProcessoReal(comando, carencia: carencia)
    }
}

/// Junta os pedaços da saída em linhas (`\n`; um `\r` no fim sai).
struct SeparadorDeLinhas {
    private var resto = Data()

    mutating func acrescentar(_ dados: Data) -> [String] {
        resto.append(dados)
        var linhas: [String] = []
        while let fim = resto.firstIndex(of: 0x0A) {
            linhas.append(Self.texto(resto[resto.startIndex..<fim]))
            resto = Data(resto[resto.index(after: fim)...])
        }
        return linhas
    }

    /// O que sobrou sem `\n` no fim da saída.
    mutating func terminar() -> String? {
        defer { resto = Data() }
        return resto.isEmpty ? nil : Self.texto(resto[...])
    }

    private static func texto(_ dados: Data.SubSequence) -> String {
        var t = String(decoding: dados, as: UTF8.self)
        if t.hasSuffix("\r") { t.removeLast() }
        return t
    }
}

final class ProcessoReal: ProcessoDoClaudeCode, @unchecked Sendable {
    static let linhasDeErroGuardadas = 20

    let linhas: AsyncStream<String>
    private let processo: Process
    private let carencia: Duration
    private let trava = NSLock()
    private let saiu: Protegido<Bool>
    private var encerrando = false
    private var ultimasDeErro: [String] = []
    private let codigo: Task<Int32, Never>
    private let saidaLida: Task<Void, Never>
    private let erroLido: Task<Void, Never>

    init(_ comando: ComandoDoClaudeCode, carencia: Duration) throws {
        self.carencia = carencia
        let saiu = Protegido(false)
        self.saiu = saiu
        let processo = Process()
        self.processo = processo
        processo.executableURL = comando.executavel
        processo.arguments = comando.argumentos
        processo.environment = comando.ambiente
        processo.currentDirectoryURL = comando.pasta
        let entrada = Pipe(), saida = Pipe(), erro = Pipe()
        processo.standardInput = entrada
        processo.standardOutput = saida
        processo.standardError = erro

        let (linhas, continuacao) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .unbounded)
        self.linhas = linhas
        let (fim, fimContinuacao) = AsyncStream.makeStream(of: Int32.self)
        self.codigo = Task { for await c in fim { return c }; return -1 }
        let (saidaFim, saidaFimContinuacao) = AsyncStream.makeStream(of: Void.self)
        self.saidaLida = Task { for await _ in saidaFim {} }
        let (erroFim, erroFimContinuacao) = AsyncStream.makeStream(of: Void.self)
        self.erroLido = Task { for await _ in erroFim {} }

        processo.terminationHandler = { [saiu] p in
            saiu.mudar { $0 = true }
            fimContinuacao.yield(p.terminationStatus)
            fimContinuacao.finish()
        }

        // a saída padrão, linha a linha
        let separador = Protegido(SeparadorDeLinhas())
        saida.fileHandleForReading.readabilityHandler = { arquivo in
            let dados = arquivo.availableData
            if dados.isEmpty {
                arquivo.readabilityHandler = nil
                if let ultima = separador.mudar({ $0.terminar() }) { continuacao.yield(ultima) }
                continuacao.finish()
                saidaFimContinuacao.finish()
                return
            }
            for linha in separador.mudar({ $0.acrescentar(dados) }) { continuacao.yield(linha) }
        }
        // a saída de erro: só as últimas linhas, para a mensagem de erro
        let separadorDeErro = Protegido(SeparadorDeLinhas())
        erro.fileHandleForReading.readabilityHandler = { [weak self] arquivo in
            let dados = arquivo.availableData
            let novas: [String]
            if dados.isEmpty {
                arquivo.readabilityHandler = nil
                novas = separadorDeErro.mudar { $0.terminar() }.map { [$0] } ?? []
                erroFimContinuacao.finish()
            } else {
                novas = separadorDeErro.mudar { $0.acrescentar(dados) }
            }
            let limpas = novas.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !limpas.isEmpty { self?.guardarErro(limpas) }
        }

        do {
            try processo.run()
        } catch {
            saida.fileHandleForReading.readabilityHandler = nil
            erro.fileHandleForReading.readabilityHandler = nil
            continuacao.finish()
            saidaFimContinuacao.finish()
            erroFimContinuacao.finish()
            fimContinuacao.finish()
            throw ErroDoClaudeCode.comando("não consegui rodar \(comando.executavel.path): \(error.localizedDescription)")
        }
        // o pedido pela entrada padrão, que fecha em seguida; sem SIGPIPE se o processo já tiver saído
        let escrita = entrada.fileHandleForWriting
        _ = fcntl(escrita.fileDescriptor, F_SETNOSIGPIPE, 1)
        let pedido = Data(comando.entrada.utf8)
        Thread.detachNewThread {
            try? escrita.write(contentsOf: pedido)
            try? escrita.close()
        }
    }

    private func guardarErro(_ novas: [String]) {
        trava.withLock {
            ultimasDeErro.append(contentsOf: novas)
            if ultimasDeErro.count > Self.linhasDeErroGuardadas { ultimasDeErro.removeFirst(ultimasDeErro.count - Self.linhasDeErroGuardadas) }
        }
    }

    func esperar() async -> (codigo: Int32, erro: [String]) {
        let c = await codigo.value
        await saidaLida.value
        await erroLido.value
        return (c, trava.withLock { ultimasDeErro })
    }

    func encerrar() {
        let pid: pid_t? = trava.withLock {
            guard !saiu.mudar({ $0 }), !encerrando else { return nil }
            encerrando = true
            return processo.processIdentifier
        }
        guard let pid, pid > 0 else { return }
        kill(pid, SIGTERM)
        // A escalação captura o pid, o sinal de saída e o `processo`, nunca `self`: quem chamou pode
        // soltar o processo antes da carência, e o filho que ignorou o SIGTERM ainda precisa do SIGKILL.
        // O `processo` vai junto para o `terminationHandler` poder marcar a saída até a decisão.
        let carencia = self.carencia
        let saiu = self.saiu
        let processo = self.processo
        Task { [saiu, pid, carencia, processo] in
            try? await Task.sleep(for: carencia)
            guard !saiu.mudar({ $0 }), processo.isRunning else { return }
            kill(pid, SIGKILL)
        }
    }
}

/// Um valor mutável atrás de uma trava, para os `readabilityHandler`.
final class Protegido<Valor>: @unchecked Sendable {
    private var valor: Valor
    private let trava = NSLock()

    init(_ valor: Valor) { self.valor = valor }

    func mudar<R>(_ corpo: (inout Valor) -> R) -> R { trava.withLock { corpo(&valor) } }
}

// MARK: - Os eventos do stream-json

/// `system/init`: o que o `claude` carregou. O supervisor confere a cobrança (`apiKeySource`) e as ferramentas.
public struct InicioDoClaudeCode: Sendable, Equatable {
    public let modelo: String?
    public let versao: String?
    /// `apiKeySource`: `"none"` no login da assinatura.
    public let origemDaChave: String?
    public let ferramentas: [String]
    /// Nome → `status` de cada servidor MCP.
    public let servidoresMCP: [String: String]
    public let modoDePermissao: String?
}

public struct UsoDeFerramentaDoClaudeCode: Sendable, Equatable {
    public let id: String
    public let nome: String
    public let entrada: JSONValor
}

/// Um evento `assistant`: um bloco de uma mensagem do modelo. Os blocos da mesma mensagem têm o mesmo `id`.
public struct BlocoDoModeloClaudeCode: Sendable, Equatable {
    public let idDaMensagem: String
    public let texto: String
    public let chamadas: [UsoDeFerramentaDoClaudeCode]
    public let pensamento: Bool
    public let uso: JSONValor?
}

/// `result`: o fim da sessão.
public struct FimDoClaudeCode: Sendable, Equatable {
    /// `success`, `error_max_turns`, `error_during_execution`...
    public let subtipo: String
    public let erro: Bool
    public let turnos: Int?
    public let custoUSD: Double?
    public let motivoTerminal: String?
    /// `errors`, ou o texto de `result` quando é erro.
    public let mensagens: [String]
    public let uso: JSONValor?

    public var chegouAoTeto: Bool { subtipo == "error_max_turns" || motivoTerminal == "max_turns" }
}

public enum EventoDoClaudeCode: Sendable, Equatable {
    case inicio(InicioDoClaudeCode)
    case modelo(BlocoDoModeloClaudeCode)
    /// Um `user` com o resultado de uma ferramenta.
    case resultadoDeFerramenta(idDoUso: String, erro: Bool)
    /// `system/thinking_tokens`: o modelo está pensando (conta como atividade).
    case pensando
    /// `rate_limit_event`.
    case limiteDeUso(status: String?, tipo: String?, reiniciaEm: Int64?)
    case fim(FimDoClaudeCode)
    /// A sessão usou algo que não é do app (o Codex, que não diz no início o que carregou).
    case foraDoIsolamento(String)
    /// Outro tipo de evento, só para a atividade.
    case outro(String)
}

public enum LeitorDoStreamJSON {
    /// Um evento por linha; `nil` para linha vazia ou que não é um objeto JSON (o `claude` não as escreve, mas o leitor não para por elas).
    public static func ler(_ linha: String) -> EventoDoClaudeCode? {
        let limpa = linha.trimmingCharacters(in: .whitespacesAndNewlines)
        guard limpa.hasPrefix("{"), let valor = try? LeitorJSON.ler(limpa), case .objeto(let o) = valor else { return nil }
        let tipo = Self.texto(o["type"]) ?? ""
        let subtipo = Self.texto(o["subtype"])
        switch (tipo, subtipo) {
        case ("system", "init"):
            var servidores: [String: String] = [:]
            if case .lista(let lista)? = o["mcp_servers"] {
                for s in lista { if let nome = Self.texto(s.campo("name")) { servidores[nome] = Self.texto(s.campo("status")) ?? "" } }
            }
            return .inicio(InicioDoClaudeCode(modelo: Self.texto(o["model"]), versao: Self.texto(o["claude_code_version"]),
                                              origemDaChave: Self.texto(o["apiKeySource"]), ferramentas: Self.textos(o["tools"]),
                                              servidoresMCP: servidores, modoDePermissao: Self.texto(o["permissionMode"])))
        case ("system", "thinking_tokens"):
            return .pensando
        case ("assistant", _):
            guard let mensagem = o["message"], let id = Self.texto(mensagem.campo("id")) else { return .outro(tipo) }
            var texto: [String] = []
            var chamadas: [UsoDeFerramentaDoClaudeCode] = []
            var pensamento = false
            if case .lista(let blocos)? = mensagem.campo("content") {
                for b in blocos {
                    switch Self.texto(b.campo("type")) {
                    case "text": if let t = Self.texto(b.campo("text")) { texto.append(t) }
                    case "thinking", "redacted_thinking": pensamento = true
                    case "tool_use":
                        if let idDoUso = Self.texto(b.campo("id")), let nome = Self.texto(b.campo("name")) {
                            chamadas.append(UsoDeFerramentaDoClaudeCode(id: idDoUso, nome: nome, entrada: b.campo("input") ?? .objeto(ObjetoJSON())))
                        }
                    default: break
                    }
                }
            }
            return .modelo(BlocoDoModeloClaudeCode(idDaMensagem: id, texto: texto.joined(separator: "\n"), chamadas: chamadas, pensamento: pensamento,
                                                   uso: mensagem.campo("usage")))
        case ("user", _):
            if case .lista(let blocos)? = o["message"]?.campo("content"),
               let resultado = blocos.first(where: { Self.texto($0.campo("type")) == "tool_result" }),
               let id = Self.texto(resultado.campo("tool_use_id")) {
                let erro: Bool = if case .booleano(true)? = resultado.campo("is_error") { true } else { false }
                return .resultadoDeFerramenta(idDoUso: id, erro: erro)
            }
            return .outro(tipo)
        case ("rate_limit_event", _):
            let info = o["rate_limit_info"]
            let reinicia: Int64? = if case .inteiro(let i)? = info?.campo("resetsAt") { i } else { nil }
            return .limiteDeUso(status: Self.texto(info?.campo("status")), tipo: Self.texto(info?.campo("rateLimitType")), reiniciaEm: reinicia)
        case ("result", _):
            let erro: Bool = if case .booleano(true)? = o["is_error"] { true } else { false }
            var mensagens = Self.textos(o["errors"])
            if erro, mensagens.isEmpty, let r = Self.texto(o["result"]), !r.isEmpty { mensagens = [r] }
            let turnos: Int? = if case .inteiro(let i)? = o["num_turns"] { Int(i) } else { nil }
            let custo: Double? = switch o["total_cost_usd"] {
            case .real(let d)?: d
            case .inteiro(let i)?: Double(i)
            default: nil
            }
            return .fim(FimDoClaudeCode(subtipo: subtipo ?? "", erro: erro, turnos: turnos, custoUSD: custo,
                                        motivoTerminal: Self.texto(o["terminal_reason"]), mensagens: mensagens, uso: o["usage"]))
        default:
            return .outro(subtipo.map { "\(tipo)/\($0)" } ?? tipo)
        }
    }

    static func texto(_ valor: JSONValor?) -> String? { if case .texto(let t)? = valor { t } else { nil } }

    static func textos(_ valor: JSONValor?) -> [String] {
        guard case .lista(let l)? = valor else { return [] }
        return l.compactMap { if case .texto(let t) = $0 { t } else { nil } }
    }
}
