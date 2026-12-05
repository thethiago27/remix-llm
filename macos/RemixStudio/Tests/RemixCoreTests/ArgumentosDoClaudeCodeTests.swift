import Foundation
import Testing
@testable import RemixCore

// Tarefa 45.2: o argv e o ambiente exatos da sessão do planejador Claude (isolada do Claude Code do usuário e cobrada na assinatura), a configuração
// MCP, a pasta temporária com as permissões, o login sem o e-mail e a ordem de busca do `claude`.

@Suite("Argumentos do Claude Code (45.2)")
struct ArgumentosDoClaudeCodeTests {
    @Test("o argv da sessão: stream-json, o modelo, o teto de turnos, nenhuma ferramenta embutida, só o MCP do app e nenhum settings do usuário")
    func argv() {
        let sistema = URL(fileURLWithPath: "/tmp/s/sistema.txt"), mcp = URL(fileURLWithPath: "/tmp/s/mcp.json")
        #expect(ArgumentosDoClaudeCode.argv(modelo: .opus, esforco: nil, maxTurnos: 16, sistema: sistema, mcp: mcp) == [
            "-p", "--output-format", "stream-json", "--verbose", "--model", "opus",
            "--max-turns", "16",
            "--system-prompt-file", "/tmp/s/sistema.txt",
            "--tools", "",
            "--mcp-config", "/tmp/s/mcp.json", "--strict-mcp-config",
            "--allowedTools", "mcp__remix",
            "--permission-mode", "dontAsk", "--permission-prompts", "none",
            "--restricted", "--setting-sources", "",
            "--disable-slash-commands", "--no-session-persistence",
        ])
        let comEsforco = ArgumentosDoClaudeCode.argv(modelo: .sonnet, esforco: .xhigh, maxTurnos: 0, sistema: sistema, mcp: mcp)
        #expect(comEsforco[4...9] == ["--model", "sonnet", "--effort", "xhigh", "--max-turns", "1"])
        #expect(!comEsforco.contains("--bare") && !comEsforco.contains("--debug-file") && !comEsforco.contains("--dangerously-skip-permissions"))
    }

    @Test("o ambiente perde as variáveis que trocariam a assinatura por chave ou outro provedor, ganha a memória desligada e guarda o resto")
    func ambiente() {
        var base = ["PATH": "/usr/bin:/bin", "HOME": "/Users/x", "LANG": "pt_BR.UTF-8"]
        for v in ArgumentosDoClaudeCode.variaveisRemovidas { base[v] = "valor-\(v)" }
        let e = ArgumentosDoClaudeCode.ambiente(base)
        for v in ArgumentosDoClaudeCode.variaveisRemovidas { #expect(e[v] == nil, "\(v) ficou") }
        #expect(e["ANTHROPIC_API_KEY"] == nil && e["ANTHROPIC_AUTH_TOKEN"] == nil && e["ANTHROPIC_BASE_URL"] == nil)
        #expect(e["CLAUDE_CODE_DISABLE_AUTO_MEMORY"] == "1")
        #expect(e["PATH"] == "/usr/bin:/bin" && e["HOME"] == "/Users/x" && e["LANG"] == "pt_BR.UTF-8")
    }

    @Test("a configuração MCP tem só o servidor remix, por HTTP em 127.0.0.1, com o token no cabeçalho")
    func configuracaoMCP() throws {
        let json = try LeitorJSON.ler(ArgumentosDoClaudeCode.configuracaoMCP(porta: 54321, token: "tok123"))
        guard case .objeto(let servidores)? = json["mcpServers"] else { Issue.record("sem mcpServers"); return }
        #expect(servidores.chaves == ["remix"])
        #expect(json["mcpServers"]?["remix"]?["type"] == "http")
        #expect(json["mcpServers"]?["remix"]?["url"] == "http://127.0.0.1:54321/mcp")
        #expect(json["mcpServers"]?["remix"]?["headers"]?["Authorization"] == "Bearer tok123")
    }

    @Test("a pasta da sessão: raiz 0700, trabalho vazio, arquivos 0600 com o conteúdo, e apagar remove tudo")
    func pasta() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("pasta-claude-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let pasta = try PastaDaSessaoDoClaudeCode.criar(sistema: "instrução", mcp: "{\"mcpServers\":{}}", em: base)
        func permissao(_ url: URL) throws -> Int { (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1 }
        #expect(try permissao(pasta.raiz) == 0o700)
        #expect(try permissao(pasta.sistema) == 0o600 && (try permissao(pasta.mcp)) == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: pasta.trabalho.path).isEmpty)
        #expect(try String(contentsOf: pasta.sistema, encoding: .utf8) == "instrução")
        #expect(pasta.trabalho.deletingLastPathComponent() == pasta.raiz && pasta.mcp.deletingLastPathComponent() == pasta.raiz)
        pasta.apagar()
        #expect(!FileManager.default.fileExists(atPath: pasta.raiz.path))
    }

    @Test("o login guarda o método, a assinatura e o plano, nunca o e-mail nem a organização")
    func login() throws {
        let saida = """
        {"loggedIn": true, "authMethod": "claude.ai", "apiProvider": "firstParty", "email": "pessoa@exemplo.com", "orgId": "org-123",
         "orgName": "Org da Pessoa", "subscriptionType": "pro", "planTier": "pro", "loginExpiresAt": "2027-01-01"}
        """
        let login = try LoginDoClaudeCode.ler(saida)
        #expect(login == LoginDoClaudeCode(conectado: true, metodo: "claude.ai", assinatura: "pro", plano: "pro", provedor: "firstParty"))
        #expect(login.naAssinatura)
        let descricao = String(describing: login)
        #expect(!descricao.contains("pessoa@exemplo.com") && !descricao.contains("org-123") && !descricao.contains("Org da Pessoa"))
        #expect(try !LoginDoClaudeCode.ler("{\"loggedIn\": false}").naAssinatura)
        #expect(try !LoginDoClaudeCode.ler("{\"loggedIn\": true, \"authMethod\": \"api_key\"}").naAssinatura)
        #expect(throws: (any Error).self) { try LoginDoClaudeCode.ler("[]") }
    }

    @Test("a busca do claude: o caminho dos Ajustes, o PATH e os lugares conhecidos, sem repetição; a versão sai da primeira palavra")
    func busca() {
        let l = LocalizadorDoClaudeCode(configurado: " ~/bin/claude ", ambiente: ["PATH": "/opt/homebrew/bin:/usr/bin:"],
                                        pastaPessoal: URL(fileURLWithPath: "/Users/x"))
        let caminhos = l.candidatos().map(\.path)
        #expect(caminhos.first == ("~/bin/claude" as NSString).expandingTildeInPath)
        #expect(Array(caminhos[1...2]) == ["/opt/homebrew/bin/claude", "/usr/bin/claude"])
        #expect(caminhos.suffix(3) == ["/usr/local/bin/claude", "/Users/x/.local/bin/claude", "/Users/x/.claude/local/claude"])
        #expect(Set(caminhos).count == caminhos.count)
        #expect(LocalizadorDoClaudeCode.versao("2.1.337 (Claude Code)\n") == "2.1.337")
        #expect(LocalizadorDoClaudeCode.versao("erro") == nil)
    }
}
