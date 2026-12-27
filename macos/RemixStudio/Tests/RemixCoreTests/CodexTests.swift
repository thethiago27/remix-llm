import Foundation
import Testing
@testable import RemixCore

// O planejador GPT pelo Codex (26/12/2026): o modelo e o esforço, o argv e o ambiente da sessão isolada, o login sem a chave, a busca do `codex`, o
// leitor do JSONL (com as linhas da sonda do 0.180.0) e os ajustes. Offline: nenhum teste roda o `codex` de verdade.

@Suite("Codex: modelo, argumentos, ambiente, login e busca")
struct CodexTests {
    @Test("o modelo: os do catálogo têm nome, um ID gpt-… novo entra, e o que não é modelo não chega ao argv")
    func modelos() throws {
        #expect(ModeloDoCodex.versoes.first == .astra && ModeloDoCodex.astra.rawValue == "gpt-6.3-astra" && ModeloDoCodex.astra.rotulo == "GPT-6.3 Astra")
        for m in ModeloDoCodex.versoes {
            #expect(ModeloDoCodex(rawValue: m.rawValue) == m && m.estaNoCatalogo && m.rotulo != m.rawValue, "\(m.rawValue)")
        }
        let novo = try #require(ModeloDoCodex(rawValue: "gpt-9-astra"))
        #expect(!novo.estaNoCatalogo && novo.rotulo == "gpt-9-astra")
        for ruim in ["", "gpt-", "astra", "GPT-6", "gpt-6 astra", "--model", "gpt-6\n", "claude-opus-5", "gpt--x"] {
            #expect(ModeloDoCodex(rawValue: ruim) == nil, "\(ruim)")
        }
    }

    @Test("o argv: sessão sem histórico, sem a configuração do usuário, só leitura, só o MCP do app, o token fora do argv e o pedido pela entrada")
    func argv() {
        let sistema = URL(fileURLWithPath: "/tmp/s/com \"aspas\"/sistema.txt"), trabalho = URL(fileURLWithPath: "/tmp/s/trabalho")
        let argv = ArgumentosDoCodex.argv(modelo: .astra, esforco: .xhigh, sistema: sistema, trabalho: trabalho, porta: 54321,
                                          conhecidos: ["shell_tool", "apps", "code_mode_host", "recurso_novo"])
        #expect(Array(argv.prefix(17)) == [
            "exec", "--json", "--ephemeral", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check", "--sandbox", "read-only",
            "--cd", "/tmp/s/trabalho", "--model", "gpt-6.3-astra", "--effort", "xhigh", "--web-search", "disabled", "--no-subagents",
        ])
        #expect(argv.last == "-")
        let ajustes = argv.indices.filter { argv[$0] == "-c" }.map { argv[$0 + 1] }
        #expect(ajustes.contains(#"mcp_servers.remix.url="http://127.0.0.1:54321/mcp""#) && ajustes.contains("mcp_servers.remix.required=true"))
        #expect(ajustes.contains(#"mcp_servers.remix.bearer_token_env_var="REMIX_MCP_TOKEN""#) && ajustes.contains(#"approval_policy="never""#))
        #expect(ajustes.contains(#"model_instructions_file="/tmp/s/com \"aspas\"/sistema.txt""#))
        #expect(ajustes.filter { $0.hasPrefix("mcp_servers.") }.allSatisfy { $0.hasPrefix("mcp_servers.remix.") })
        // o codex recusa um recurso que ele não conhece, e o modo de código fica: o Astra só chama ferramentas por ele
        #expect(argv.indices.filter { argv[$0] == "--disable" }.map { argv[$0 + 1] } == ["shell_tool", "apps"])
        #expect(!argv.contains { $0.contains("dangerously") || $0.contains("forced_login") })
    }

    @Test("sem poder desligar o terminal não há sessão; com ele, a pasta sai sem o arquivo do MCP e o token vai só no ambiente")
    func abertura() async throws {
        let executavel = URL(fileURLWithPath: "/n/v25/bin/codex")
        let abertura = AberturaDaCLI(executavel: executavel, sistema: "instrução", porta: 4000, token: "tok-secreto", maxTurnos: 8,
                                     ambiente: ["PATH": "/usr/bin", "OPENAI_API_KEY": "sk-nao"])
        let semTerminal = CodexCLI(recursosConhecidos: { _, _ in ["apps"] })
        await #expect(throws: ErroDoCodex.self) { _ = try await semTerminal.abrir(abertura) }
        let (pasta, argv, ambiente) = try await CodexSimulado.cli().abrir(abertura)
        defer { pasta.apagar() }
        #expect(try String(contentsOf: pasta.sistema, encoding: .utf8) == "instrução" && !FileManager.default.fileExists(atPath: pasta.mcp.path))
        #expect(!argv.contains { $0.contains("tok-secreto") } && ambiente["REMIX_MCP_TOKEN"] == "tok-secreto")
        #expect(ambiente["OPENAI_API_KEY"] == nil && ambiente["PATH"] == "/n/v25/bin:/usr/bin")
    }

    @Test("o ambiente perde o que trocaria a assinatura por chave ou outro endereço, guarda o resto e acha o node ao lado do codex")
    func ambiente() {
        var base = ["HOME": "/Users/x", "CODEX_HOME": "/Users/x/.codex"]
        for v in ArgumentosDoCodex.variaveisRemovidas { base[v] = "valor" }
        let e = ArgumentosDoCodex.ambiente(base, executavel: URL(fileURLWithPath: "/opt/homebrew/bin/codex"))
        for v in ArgumentosDoCodex.variaveisRemovidas { #expect(e[v] == nil, "\(v) ficou") }
        #expect(e["HOME"] == "/Users/x" && e["CODEX_HOME"] == "/Users/x/.codex" && e["PATH"] == "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    }

    @Test("os recursos: o nome de cada linha do features list, sem os removidos")
    func recursos() {
        let saida = "shell_tool                 stable             true\nundo      removed   false\nmulti_agent_v2   under development  false\n\n"
        #expect(ArgumentosDoCodex.recursos(saida) == ["shell_tool", "multi_agent_v2"])
    }

    @Test("o login diz só o método: a conta do ChatGPT, nenhum, ou uma chave, sem guardar a chave")
    func login() {
        #expect(LoginDoCodex.ler("Logged in using ChatGPT\n", codigo: 0) == .chatGPT)
        #expect(LoginDoCodex.ler("Not logged in\n", codigo: 1) == .nenhum)
        let chave = LoginDoCodex.ler("Logged in using an API key - sk-proj-***ABCDE\n", codigo: 0)
        #expect(chave == .outro("uma chave de API") && !String(describing: chave).contains("ABCDE"))
        #expect(LoginDoCodex.ler("Logged in using ChatGPT", codigo: 1) == nil && LoginDoCodex.ler("erro", codigo: 0) == nil)
    }

    private static func codexFalso(login: String, codigo: Int = 0) throws -> (executavel: URL, pasta: URL) {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("codex-falso-\(UUID().uuidString)", isDirectory: true)
        let bin = pasta.appendingPathComponent(".nvm/versions/node/v25.9.0/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let url = bin.appendingPathComponent("codex")
        try """
        #!/bin/sh
        case "$1" in
          --version) echo "codex-cli 0.180.0" ;;
          login) echo "\(login)" >&2; exit \(codigo) ;;
        esac
        """.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return (url, pasta)
    }

    @Test("a busca: o caminho dos Ajustes, o PATH, os lugares conhecidos e o nvm, do Node mais novo para o mais antigo")
    func busca() throws {
        let (executavel, pasta) = try Self.codexFalso(login: "")
        defer { try? FileManager.default.removeItem(at: pasta) }
        try FileManager.default.createDirectory(at: pasta.appendingPathComponent(".nvm/versions/node/v9.1.0"), withIntermediateDirectories: true)
        let l = LocalizadorDoCodex(configurado: " ~/bin/codex ", ambiente: ["PATH": "/opt/homebrew/bin:/usr/bin:"], pastaPessoal: pasta)
        let caminhos = l.candidatos().map(\.path)
        #expect(Array(caminhos.prefix(3)) == [("~/bin/codex" as NSString).expandingTildeInPath, "/opt/homebrew/bin/codex", "/usr/bin/codex"])
        #expect(caminhos.suffix(2) == [executavel.path, pasta.path + "/.nvm/versions/node/v9.1.0/bin/codex"])
        #expect(Set(caminhos).count == caminhos.count && LocalizadorDoCodex.versao("codex-cli 0.180.0\n") == "0.180.0")
    }

    @Test("verificar lê a versão e o login da saída de erro; só a conta do ChatGPT passa na conferência")
    func conferencia() async throws {
        let (bom, pasta1) = try Self.codexFalso(login: "Logged in using ChatGPT")
        let (chave, pasta2) = try Self.codexFalso(login: "Logged in using an API key - sk-***ABCDE")
        let (sem, pasta3) = try Self.codexFalso(login: "Not logged in", codigo: 1)
        defer { for p in [pasta1, pasta2, pasta3] { try? FileManager.default.removeItem(at: p) } }
        let ambiente = ["PATH": "/usr/bin:/bin"]
        let lido = await SituacaoDoCodex.verificar(caminho: bom.path, ambiente: ambiente)
        #expect(lido.pronto && lido.versao == "0.180.0" && lido.caminho == bom.path && lido.linhaDoLogin == "Conectado na conta do ChatGPT.")
        let comChave = await SituacaoDoCodex.verificar(caminho: chave.path, ambiente: ambiente)
        #expect(!comChave.pronto && comChave.linhaDoLogin.contains("cobra por uso") && !String(describing: comChave).contains("ABCDE"))
        let l = LocalizadorDoCodex(ambiente: ambiente)
        try await l.conferir(bom)
        await #expect(throws: ErroDoCodex(.semLogin)) { try await l.conferir(sem) }
        await #expect(throws: ErroDoCodex(.foraDaAssinatura("uma chave de API"))) { try await l.conferir(chave) }
        #expect(ErroDoCodex(.semLogin).localizedDescription.contains("codex login"))
    }
}

@Suite("Codex: o leitor do JSONL")
struct LeitorDoCodexTests {
    private func ler(_ linhas: [String]) -> [EventoDoClaudeCode] {
        var leitor = LeitorDoCodex(modelo: "gpt-6.3-astra")
        return linhas.compactMap { leitor.ler($0) }
    }

    private func ids(_ eventos: [EventoDoClaudeCode]) -> [String] {
        eventos.compactMap { if case .modelo(let b) = $0 { b.idDaMensagem } else { nil } }
    }

    @Test("as linhas da sonda: cada exec é uma resposta do modelo, as ferramentas dentro dele são da mesma, e o fim traz o uso")
    func sonda() throws {
        let eventos = ler([
            #"{"type":"thread.started","thread_id":"01a2b502-648a-7f52-862c-1b782fc20a15"}"#,
            #"{"type":"turn.started"}"#,
            #"{"type":"item.started","item":{"id":"item_0","type":"tool_call","tool":"exec"}}"#,
            #"{"type":"item.completed","item":{"id":"item_0","type":"tool_call","tool":"exec"}}"#,
            #"{"type":"item.started","item":{"id":"item_1","type":"tool_call","tool":"exec"}}"#,
            #"{"type":"item.started","item":{"id":"item_2","type":"mcp_tool_call","server":"remix","tool":"eco","arguments":{"texto":"um"},"result":null,"error":null,"status":"in_progress"}}"#,
            #"{"type":"item.completed","item":{"id":"item_2","type":"mcp_tool_call","server":"remix","tool":"eco","arguments":{"texto":"um"},"result":{"content":[{"type":"text","text":"eco"}],"structured_content":null},"error":null,"status":"completed"}}"#,
            #"{"type":"item.completed","item":{"id":"item_1","type":"tool_call","tool":"exec"}}"#,
            #"{"type":"item.started","item":{"id":"item_5","type":"tool_call","tool":"exec"}}"#,
            #"{"type":"item.started","item":{"id":"item_6","type":"mcp_tool_call","server":"remix","tool":"recusar","arguments":{},"result":null,"error":null,"status":"in_progress"}}"#,
            #"{"type":"item.completed","item":{"id":"item_6","type":"mcp_tool_call","server":"remix","tool":"recusar","arguments":{},"result":{"content":[{"type":"text","text":"eco: {}"}],"structured_content":null},"error":null,"status":"failed"}}"#,
            #"{"type":"item.completed","item":{"id":"item_5","type":"tool_call","tool":"exec"}}"#,
            #"{"type":"item.completed","item":{"id":"item_7","type":"agent_message","text":"MARCA-REMIX"}}"#,
            #"{"type":"turn.completed","usage":{"input_tokens":34977,"cached_input_tokens":27760,"cache_write_input_tokens":0,"output_tokens":246,"reasoning_output_tokens":0}}"#,
        ])
        guard case .inicio(let inicio)? = eventos.first else { Issue.record("sem início"); return }
        #expect(inicio.modelo == "gpt-6.3-astra")
        #expect(ids(eventos) == ["codex-1", "codex-2", "codex-2", "codex-3", "codex-3", "codex-4"])
        let chamadas = eventos.flatMap { e -> [UsoDeFerramentaDoClaudeCode] in if case .modelo(let b) = e { b.chamadas } else { [] } }
        #expect(chamadas.map(\.nome) == ["mcp__remix__eco", "mcp__remix__recusar"] && chamadas.first?.entrada["texto"] == "um")
        let erros = eventos.compactMap { if case .resultadoDeFerramenta(_, let erro) = $0 { erro } else { nil } }
        #expect(erros == [false, true])
        guard case .fim(let fim)? = eventos.last else { Issue.record("sem fim"); return }
        #expect(!fim.erro && fim.turnos == 4 && fim.uso?["output_tokens"] == 246)
    }

    @Test("o wait conta como uma resposta, e as ferramentas chamadas juntas sem o exec são da mesma")
    func esperaEDiretas() {
        let espera = ler([
            #"{"type":"item.started","item":{"id":"a","type":"tool_call","tool":"exec"}}"#,
            #"{"type":"item.completed","item":{"id":"a","type":"tool_call","tool":"exec"}}"#,
            #"{"type":"item.completed","item":{"id":"b","type":"tool_call","tool":"wait"}}"#,
            #"{"type":"item.completed","item":{"id":"c","type":"tool_call","tool":"wait"}}"#,
        ])
        #expect(ids(espera) == ["codex-1", "codex-2", "codex-3"])
        func mcp(_ fase: String, _ id: String) -> String {
            #"{"type":"item.\#(fase)","item":{"id":"\#(id)","type":"mcp_tool_call","server":"remix","tool":"t","arguments":{},"status":"x"}}"#
        }
        let diretas = ler([mcp("started", "a"), mcp("started", "b"), mcp("completed", "a"), mcp("completed", "b"), mcp("started", "c")])
        #expect(ids(diretas) == ["codex-1", "codex-1", "codex-2"])
    }

    @Test("um comando, um arquivo mudado, uma busca ou um servidor de fora encerram; as listas de recursos do próprio codex, não")
    func isolamento() {
        for item in [#""type":"command_execution","command":"ls""#, #""type":"file_change""#, #""type":"web_search""#, #""type":"collab_tool_call""#,
                     #""type":"mcp_tool_call","server":"outro","tool":"x""#] {
            guard case .foraDoIsolamento? = ler([#"{"type":"item.started","item":{"id":"a",\#(item)}}"#]).first else { Issue.record("passou: \(item)"); continue }
        }
        #expect(ids(ler([#"{"type":"item.started","item":{"id":"a","type":"mcp_tool_call","server":"codex","tool":"list_mcp_resources","arguments":{}}}"#])) == ["codex-1"])
    }

    @Test("o turn.failed é o fim com erro e a mensagem; um error solto, uma linha vazia ou um texto não encerram")
    func falha() {
        let eventos = ler(["", "aviso solto", #"{"type":"error","message":"Reconnecting... 1/5"}"#,
                           #"{"type":"turn.failed","error":{"message":"The 'gpt-nao-existe' model is not supported when using Codex with a ChatGPT account."}}"#])
        #expect(eventos.count == 2)
        guard case .outro? = eventos.first, case .fim(let fim)? = eventos.last else { Issue.record("eventos trocados: \(eventos)"); return }
        #expect(fim.erro && fim.mensagens.first?.contains("not supported") == true)
    }
}

@Suite("Codex nos ajustes, no pedido e no Diagnóstico")
struct AjustesDoCodexTests {
    @Test("nasce no Astra com esforço high; o JSON volta igual, e um ajuste antigo ou estranho abre com os padrões")
    func persistencia() throws {
        let padrao = AjustesDaQualidade()
        #expect(padrao.modeloCodex == .astra && padrao.esforcoCodex == .high && padrao.caminhoDoCodex.isEmpty && !padrao.codexConfirmado && !padrao.codexNoSetConfirmado)
        var mudado = padrao
        mudado.modeloCodex = try #require(ModeloDoCodex(rawValue: "gpt-9-astra"))
        mudado.esforcoCodex = .ultra
        mudado.caminhoDoCodex = "/opt/homebrew/bin/codex"
        mudado.confirmarCodexNoSet()
        #expect(mudado.codexConfirmado && mudado.codexNoSetConfirmado && !mudado.claudeConfirmado)
        #expect(try JSONDecoder().decode(AjustesDaQualidade.self, from: JSONEncoder().encode(mudado)) == mudado)
        for json in [#"{"store": true}"#, #"{"modelo_codex": "opus", "esforco_codex": "enorme"}"#] {
            let lido = try JSONDecoder().decode(AjustesDaQualidade.self, from: Data(json.utf8))
            #expect(lido.modeloCodex == .astra && lido.esforcoCodex == .high && !lido.codexConfirmado)
        }
        var opcoes = OpcoesDoJob()
        mudado.aplicar(em: &opcoes)
        #expect(opcoes.modeloCodex == mudado.modeloCodex && opcoes.esforcoCodex == .ultra && opcoes.caminhoDoCodex == "/opt/homebrew/bin/codex")
        mudado.caminhoDoCodex = "  "
        mudado.aplicar(em: &opcoes)
        #expect(opcoes.caminhoDoCodex == nil)
    }

    @Test("o aviso aparece só quando o Codex vai planejar e some depois do sim; o do Claude não vale para ele")
    func aviso() {
        var ajustes = AjustesDaQualidade()
        ajustes.confirmarClaude()
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .codex
        for acao in AcaoDoJob.allCases {
            #expect(ajustes.precisaDoAvisoDoCodex(acao, opcoes, versaoAtual: 1) == (acao == .completo || acao == .planejar), "ação \(acao)")
        }
        #expect(!ajustes.precisaDoAvisoDoClaude(.completo, opcoes, versaoAtual: nil))
        ajustes.confirmarCodex()
        #expect(!ajustes.precisaDoAvisoDoCodex(.completo, opcoes, versaoAtual: nil))
        #expect(AjustesDaQualidade.avisoDoCodex.contains("OpenAI") && AjustesDaQualidade.avisoDoCodex.contains("cota"))
    }

    @Test("o Codex tem nome no Diagnóstico e origem própria no projeto")
    func nomes() {
        #expect(OrigemDoPlano(rawValue: "codex") == .codex && TipoDePlanejador(rawValue: "codex") == .codex && PlanejadorDoSet(rawValue: "codex") == .codex)
        let cli = CodexCLI()
        #expect(cli.provedor == "codex" && cli.rotulo == "gpt-6.3-astra [effort=high]" && cli.linhaDoPrefixo(exemplo: "registrar_plano").contains("mcp__remix__registrar_plano"))
    }
}
