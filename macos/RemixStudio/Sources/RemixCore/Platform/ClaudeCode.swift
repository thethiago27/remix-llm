import Foundation

// Tarefa 45.2 (design do planejador Claude pelo Claude Code, seção 5.3; spike 45.1 em `docs/spikes-claude-code.md`): onde está o `claude`, a
// versão e o login dele (sem o e-mail nem a organização), e o argv e o ambiente exatos de uma sessão do planejador. A sessão fica isolada do Claude
// Code do usuário (nenhuma ferramenta embutida, nenhum settings, hook, plugin, comando ou MCP dele, nada gravado) e é cobrada na assinatura: as
// variáveis que trocariam o login por uma chave ou por outro provedor saem do ambiente.

/// O valor do `--model`: um apelido, que o `claude` instalado resolve para o modelo atual da família, ou o ID completo de uma versão
/// (`claude-opus-5-5`). Um ID fora do catálogo também vale, para um modelo novo não esperar uma atualização do app. A assinatura e a versão do
/// `claude` decidem quais estão disponíveis; um modelo recusado volta como `ErroDoClaudeCode.sessao`.
public struct ModeloDoClaudeCode: RawRepresentable, Codable, Sendable, Hashable {
    public static let prefixoDoID = "claude-"
    public let rawValue: String

    /// Nulo quando não é um apelido conhecido nem um ID `claude-…` só com minúsculas, números, `-` e `.` (o valor vai no argv).
    public init?(rawValue: String) {
        guard Self.apelidos.contains(where: { $0.rawValue == rawValue }) || Self.pareceID(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    private init(conhecido: String) { rawValue = conhecido }

    static func pareceID(_ texto: String, prefixo: String = prefixoDoID) -> Bool {
        let resto = texto.dropFirst(prefixo.count)
        guard texto.hasPrefix(prefixo), let primeiro = resto.first, let ultimo = resto.last, primeiro != "-", primeiro != ".",
              ultimo != "-", ultimo != "." else { return false }
        return resto.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }
    }

    public static let opus = ModeloDoClaudeCode(conhecido: "opus")
    public static let sonnet = ModeloDoClaudeCode(conhecido: "sonnet")
    public static let haiku = ModeloDoClaudeCode(conhecido: "haiku")
    public static let fable = ModeloDoClaudeCode(conhecido: "fable")

    /// Seguem o modelo mais novo da família que o `claude` instalado conhece.
    public static let apelidos: [ModeloDoClaudeCode] = [.opus, .sonnet, .haiku, .fable]

    /// As versões oferecidas por nome (conferidas em 23/12/2026); as outras entram pelo ID.
    public static let versoes: [ModeloDoClaudeCode] = nomesDasVersoes.map { ModeloDoClaudeCode(conhecido: $0.id) }

    private static let nomesDasVersoes: [(id: String, nome: String)] = [
        ("claude-opus-5-6", "Opus 5.6"), ("claude-opus-5-5", "Opus 5.5"), ("claude-opus-5", "Opus 5"),
        ("claude-sonnet-5-6", "Sonnet 5.6"), ("claude-sonnet-5-5", "Sonnet 5.5"), ("claude-sonnet-5", "Sonnet 5"),
        ("claude-haiku-5-5", "Haiku 5.5"),
        ("claude-fable-5-2", "Fable 5.2"), ("claude-fable-5-1", "Fable 5.1"),
    ]

    public var estaNoCatalogo: Bool { Self.apelidos.contains(self) || Self.versoes.contains(self) }

    /// O nome na tela; o próprio ID quando ele não está no catálogo.
    public var rotulo: String {
        if Self.apelidos.contains(self) { return "\(rawValue.capitalized) (mais recente)" }
        return Self.nomesDasVersoes.first { $0.id == rawValue }?.nome ?? rawValue
    }
}

/// O esforço (`--effort`). `nil` no job deixa o padrão do modelo.
public enum EsforcoDoClaudeCode: String, Codable, Sendable, CaseIterable, Hashable {
    case low, medium, high, xhigh, max
}

public enum ErroDoClaudeCode: Error, Sendable, Equatable, LocalizedError {
    /// Nenhum `claude` executável nos lugares conhecidos.
    case naoEncontrado(procurados: [String])
    /// `claude auth status` diz que não há login.
    case semLogin
    /// O login não é o da assinatura (chave de API, outro provedor): a sessão seria cobrada por uso. `apiKeySource` ou `authMethod`.
    case foraDaAssinatura(String)
    /// A sessão carregou uma ferramenta ou um servidor fora do servidor do app.
    case isolamento(String)
    /// Um comando curto (`--version`, `auth status`) falhou ou passou do tempo.
    case comando(String)
    /// O evento `result` veio com erro (limite da assinatura, modelo indisponível no plano, login expirado...).
    case sessao(String)
    /// O processo saiu com erro sem o evento `result`; as últimas linhas da saída de erro.
    case saida(codigo: Int32, ultimasLinhas: [String])
    /// Nenhum evento do `claude` nesse tempo.
    case inatividade(segundos: Int)
    /// O servidor MCP local não subiu.
    case servidor(String)

    public var errorDescription: String? {
        switch self {
        case .naoEncontrado(let procurados):
            "O Claude Code não foi encontrado (procurei em \(procurados.joined(separator: ", "))). Instale o Claude Code ou indique o caminho do "
                + "`claude` em Ajustes ▸ Qualidade."
        case .semLogin:
            "O Claude Code não está conectado. Abra o Terminal, rode `claude` uma vez e entre com a sua conta."
        case .foraDaAssinatura(let origem):
            "O Claude Code está conectado por \(origem), que cobra por uso. O planejador Claude só roda com o login da assinatura do claude.ai: rode "
                + "`claude` no Terminal, use `/login` e entre com a sua conta."
        case .isolamento(let o):
            "A sessão do Claude Code carregou algo fora do servidor do app (\(o)) e foi encerrada antes de planejar."
        case .comando(let mensagem):
            "O Claude Code não respondeu como esperado: \(mensagem)"
        case .sessao(let mensagem):
            "O Claude Code encerrou a sessão com erro: \(mensagem)"
        case .saida(let codigo, let linhas):
            "O Claude Code saiu com o código \(codigo)\(linhas.isEmpty ? "." : ": \(linhas.joined(separator: " | "))")"
        case .inatividade(let segundos):
            "O Claude Code ficou \(segundos) s sem responder; a sessão foi encerrada."
        case .servidor(let mensagem):
            "O servidor das ferramentas do planejador não subiu: \(mensagem)"
        }
    }
}

/// O que o `claude auth status` diz do login, sem o e-mail, a organização e os ids.
public struct LoginDoClaudeCode: Sendable, Equatable {
    public let conectado: Bool
    /// `authMethod`: `"claude.ai"` no login da assinatura.
    public let metodo: String?
    /// `subscriptionType` (por exemplo, `"pro"` ou `"max"`).
    public let assinatura: String?
    /// `planTier`.
    public let plano: String?
    /// `apiProvider` (`"firstParty"` na Anthropic).
    public let provedor: String?

    public init(conectado: Bool, metodo: String?, assinatura: String?, plano: String?, provedor: String?) {
        self.conectado = conectado
        self.metodo = metodo
        self.assinatura = assinatura
        self.plano = plano
        self.provedor = provedor
    }

    /// O login é o da assinatura do claude.ai: a sessão não é cobrada por uso.
    public var naAssinatura: Bool { conectado && metodo == "claude.ai" }

    /// Lê o JSON do `claude auth status`, guardando só esses campos.
    public static func ler(_ texto: String) throws -> LoginDoClaudeCode {
        guard case .objeto(let o) = try LeitorJSON.ler(texto) else { throw ErroDoClaudeCode.comando("`auth status` não devolveu um objeto JSON.") }
        func valor(_ chave: String) -> String? { if case .texto(let t)? = o[chave], !t.isEmpty { return t } else { return nil } }
        let conectado: Bool
        if case .booleano(let b)? = o["loggedIn"] { conectado = b } else { conectado = false }
        return LoginDoClaudeCode(conectado: conectado, metodo: valor("authMethod"), assinatura: valor("subscriptionType"), plano: valor("planTier"),
                                 provedor: valor("apiProvider"))
    }
}

/// Acha o `claude` e lê a versão e o login. Um app aberto pelo Finder tem um `PATH` curto, então os lugares de instalação conhecidos entram depois
/// do `PATH`.
public struct LocalizadorDoClaudeCode: Sendable {
    public let configurado: String?
    public let ambiente: [String: String]
    public let pastaPessoal: URL

    public init(configurado: String? = nil, ambiente: [String: String] = ProcessInfo.processInfo.environment,
                pastaPessoal: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.configurado = configurado
        self.ambiente = ambiente
        self.pastaPessoal = pastaPessoal
    }

    /// Os caminhos a tentar, na ordem e sem repetição: o dos Ajustes, o `PATH` e os lugares de instalação conhecidos.
    public func candidatos() -> [URL] {
        var caminhos: [String] = []
        if let configurado = configurado?.trimmingCharacters(in: .whitespacesAndNewlines), !configurado.isEmpty {
            caminhos.append((configurado as NSString).expandingTildeInPath)
        }
        for pasta in (ambiente["PATH"] ?? "").split(separator: ":") where !pasta.isEmpty {
            caminhos.append(URL(fileURLWithPath: String(pasta)).appendingPathComponent("claude").path)
        }
        let pessoal = pastaPessoal.path
        caminhos += ["/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(pessoal)/.local/bin/claude", "\(pessoal)/.claude/local/claude"]
        var vistos = Set<String>()
        return caminhos.filter { vistos.insert($0).inserted }.map { URL(fileURLWithPath: $0) }
    }

    public func localizar() -> URL? {
        candidatos().first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public func localizarOuFalhar() throws -> URL {
        guard let achado = localizar() else { throw ErroDoClaudeCode.naoEncontrado(procurados: candidatos().map(\.path)) }
        return achado
    }

    /// "2.1.337 (Claude Code)" → "2.1.337".
    public static func versao(_ saida: String) -> String? {
        let primeira = saida.split(whereSeparator: \.isWhitespace).first.map(String.init)
        guard let primeira, primeira.first?.isNumber == true else { return nil }
        return primeira
    }

    /// A versão e o login, com o mesmo ambiente da sessão (sem as variáveis que trocariam a cobrança).
    public func inspecionar(_ executavel: URL) async throws -> (versao: String, login: LoginDoClaudeCode) {
        let ambienteDaSessao = ArgumentosDoClaudeCode.ambiente(ambiente)
        let v = try await ComandoCurto.rodar(executavel, ["--version"], ambiente: ambienteDaSessao)
        guard v.codigo == 0, let versao = Self.versao(v.saida) else {
            throw ErroDoClaudeCode.comando("`claude --version` saiu com o código \(v.codigo).")
        }
        let a = try await ComandoCurto.rodar(executavel, ["auth", "status"], ambiente: ambienteDaSessao)
        guard let inicio = a.saida.firstIndex(of: "{") else { throw ErroDoClaudeCode.comando("`claude auth status` não devolveu JSON.") }
        return (versao, try LoginDoClaudeCode.ler(String(a.saida[inicio...])))
    }

    /// A conferência antes de uma sessão: o `claude` responde, há login e é o da assinatura (sem cobrança por uso).
    public func conferir(_ executavel: URL) async throws -> (versao: String, login: LoginDoClaudeCode) {
        let r = try await inspecionar(executavel)
        guard r.login.conectado else { throw ErroDoClaudeCode.semLogin }
        guard r.login.naAssinatura else { throw ErroDoClaudeCode.foraDaAssinatura(r.login.metodo ?? "um método desconhecido") }
        return r
    }
}

/// O argv, o ambiente e a configuração MCP de uma sessão do planejador. Cada flag foi conferido no spike 45.1 com o `claude` 2.1.337.
public enum ArgumentosDoClaudeCode {
    /// O nome do servidor MCP do app; as ferramentas chegam ao modelo como `mcp__remix__<nome>`.
    public static let nomeDoServidor = "remix"
    /// Variáveis que trocariam o login da assinatura por uma chave, um token ou outro provedor.
    public static let variaveisRemovidas = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_BEDROCK",
                                            "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"]

    public static func argv(modelo: ModeloDoClaudeCode, esforco: EsforcoDoClaudeCode?, maxTurnos: Int, sistema: URL, mcp: URL) -> [String] {
        var a = ["-p", "--output-format", "stream-json", "--verbose", "--model", modelo.rawValue]
        if let esforco { a += ["--effort", esforco.rawValue] }
        a += ["--max-turns", String(max(1, maxTurnos)),
              "--system-prompt-file", sistema.path,
              "--tools", "",
              "--mcp-config", mcp.path, "--strict-mcp-config",
              "--allowedTools", "mcp__\(nomeDoServidor)",
              "--permission-mode", "dontAsk", "--permission-prompts", "none",
              "--restricted", "--setting-sources", "",
              "--disable-slash-commands", "--no-session-persistence"]
        return a
    }

    /// O ambiente do app sem as variáveis de `variaveisRemovidas` e com a memória automática desligada.
    public static func ambiente(_ base: [String: String]) -> [String: String] {
        var e = base
        for v in variaveisRemovidas { e[v] = nil }
        e["CLAUDE_CODE_DISABLE_AUTO_MEMORY"] = "1"
        return e
    }

    /// O conteúdo do arquivo do `--mcp-config`: só o servidor do app, por HTTP local, com o token da sessão.
    public static func configuracaoMCP(porta: UInt16, token: String) -> String {
        let servidor: JSONValor = ["type": "http", "url": .texto("http://127.0.0.1:\(porta)/mcp"),
                                   "headers": ["Authorization": .texto("Bearer \(token)")]]
        return EscritorJSON.escrever(["mcpServers": .objeto(ObjetoJSON([(nomeDoServidor, servidor)]))], indentacao: nil)
    }
}

/// A pasta temporária de uma sessão: `trabalho/` (vazia, a pasta de trabalho do `claude`), a instrução de sistema e a configuração MCP, com o token.
/// A raiz é 0700 e os arquivos 0600. `apagar` roda em toda saída da sessão. O Codex recebe o servidor MCP pelo argv, sem o arquivo dele.
public struct PastaDaSessaoDoClaudeCode: Sendable {
    public let raiz: URL
    public let trabalho: URL
    public let sistema: URL
    public let mcp: URL

    public static func criar(sistema textoDoSistema: String, mcp textoDoMCP: String?,
                             em base: URL = FileManager.default.temporaryDirectory) throws -> PastaDaSessaoDoClaudeCode {
        let fm = FileManager.default
        let raiz = base.appendingPathComponent("remix-claude-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: raiz, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let pasta = PastaDaSessaoDoClaudeCode(raiz: raiz, trabalho: raiz.appendingPathComponent("trabalho", isDirectory: true),
                                              sistema: raiz.appendingPathComponent("sistema.txt"), mcp: raiz.appendingPathComponent("mcp.json"))
        do {
            try fm.createDirectory(at: pasta.trabalho, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            for (url, texto) in [(pasta.sistema, textoDoSistema), (pasta.mcp, textoDoMCP)] {
                guard let texto else { continue }
                guard fm.createFile(atPath: url.path, contents: Data(texto.utf8), attributes: [.posixPermissions: 0o600]) else {
                    throw ErroDoClaudeCode.comando("não consegui gravar \(url.lastPathComponent) na pasta temporária.")
                }
            }
        } catch {
            pasta.apagar()
            throw error
        }
        return pasta
    }

    public func apagar() {
        try? FileManager.default.removeItem(at: raiz)
    }
}

/// Um comando curto (`--version`, `auth status`), com tempo limite. Com `comErro`, a saída de erro vem junto.
enum ComandoCurto {
    /// A carência entre o SIGTERM e o SIGKILL, no tempo limite e no cancelamento: são comandos de
    /// diagnóstico, então um segundo basta para quem vai sair de verdade.
    static let carenciaDoEncerramento: Duration = .seconds(1)

    static func rodar(_ executavel: URL, _ argumentos: [String], ambiente: [String: String], comErro: Bool = false,
                      tempoLimite: Duration = .seconds(20)) async throws -> (codigo: Int32, saida: String) {
        try Task.checkCancellation()
        let processo = Process()
        processo.executableURL = executavel
        processo.arguments = argumentos
        processo.environment = ambiente
        processo.standardInput = FileHandle.nullDevice
        let saida = Pipe()
        processo.standardOutput = saida
        processo.standardError = comErro ? saida : FileHandle.nullDevice
        let fim = AsyncStream<Int32>.makeStream()
        processo.terminationHandler = { fim.continuation.yield($0.terminationStatus); fim.continuation.finish() }
        do { try processo.run() } catch { throw ErroDoClaudeCode.comando("não consegui rodar \(executavel.path): \(error.localizedDescription)") }
        let pid = processo.processIdentifier
        let carencia = Self.carenciaDoEncerramento
        let leitura = Task.detached { saida.fileHandleForReading.readDataToEndOfFile() }
        // O relógio: no tempo limite, SIGTERM e, se o filho ignorar, SIGKILL depois da carência.
        let relogio = Task {
            try? await Task.sleep(for: tempoLimite)
            guard !Task.isCancelled else { return }
            kill(pid, SIGTERM)
            try? await Task.sleep(for: carencia)
            guard !Task.isCancelled, processo.isRunning else { return }
            kill(pid, SIGKILL)
        }
        let resultado = await withTaskCancellationHandler {
            defer { relogio.cancel() }
            var codigo: Int32 = -1
            for await c in fim.stream { codigo = c }
            let dados = await leitura.value
            return (codigo, String(decoding: dados, as: UTF8.self))
        } onCancel: {
            // O cancelamento encerra o filho na hora, em vez de deixá-lo até o tempo limite: SIGTERM e
            // SIGKILL depois da carência. A tarefa de escalação guarda o pid e o processo, então o
            // SIGKILL sai mesmo depois que `rodar` já devolveu o cancelamento.
            kill(pid, SIGTERM)
            fim.continuation.finish()
            Task {
                try? await Task.sleep(for: carencia)
                if processo.isRunning { kill(pid, SIGKILL) }
            }
        }
        if Task.isCancelled { throw CancellationError() }
        return resultado
    }
}
