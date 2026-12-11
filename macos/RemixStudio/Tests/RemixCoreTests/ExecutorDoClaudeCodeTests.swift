import Foundation
import Testing
@testable import RemixCore

// Tarefa 45.4: o leitor do `stream-json` com a saída real do spike 45.1 e o processo real com scripts de shell no lugar do `claude` (a entrada
// padrão entregue e fechada, a pasta e o ambiente, as linhas da saída, as últimas da saída de erro, o código de saída, o SIGTERM e o SIGKILL).

@Suite("Executor do Claude Code (45.4)")
struct ExecutorDoClaudeCodeTests {
    static func eventos(_ texto: String) -> [EventoDoClaudeCode] {
        texto.split(separator: "\n").compactMap { LeitorDoStreamJSON.ler(String($0)) }
    }

    @Test("a sessão real do spike: init na assinatura, uma chamada de modelo por message.id, a ferramenta, o limite de uso e o fim com sucesso")
    func sessaoDoSpike() throws {
        let e = Self.eventos(SaidaDoClaudeCode.sessao)
        #expect(e.count == 10)
        guard case .inicio(let inicio) = e[0] else { Issue.record("sem init"); return }
        #expect(inicio.origemDaChave == "none" && inicio.ferramentas == ["mcp__remix__eco"])
        #expect(inicio.servidoresMCP == ["remix": "connected"] && inicio.modoDePermissao == "dontAsk" && inicio.versao == "2.1.337")
        #expect(e[1] == .pensando && e[2] == .pensando)
        let blocos = e.compactMap { if case .modelo(let b) = $0 { b } else { nil } }
        #expect(blocos.count == 4)
        #expect(Set(blocos.map(\.idDaMensagem)).count == 2, "duas chamadas de modelo, uma por message.id")
        #expect(blocos[0].pensamento && blocos[0].chamadas.isEmpty)
        #expect(blocos[2].chamadas == [UsoDeFerramentaDoClaudeCode(id: "toolu_01BWWQmfCLNA7AZHzHJZyB1w", nome: "mcp__remix__eco", entrada: ["texto": "oi"])])
        #expect(blocos[3].texto.hasSuffix("NAO"))
        #expect(e[6] == .limiteDeUso(status: "allowed", tipo: "five_hour", reiniciaEm: 1796523000))
        #expect(e[7] == .resultadoDeFerramenta(idDoUso: "toolu_01BWWQmfCLNA7AZHzHJZyB1w", erro: false))
        guard case .fim(let fim) = e[9] else { Issue.record("sem result"); return }
        #expect(fim.subtipo == "success" && !fim.erro && !fim.chegouAoTeto && fim.turnos == 2 && fim.mensagens.isEmpty)
        #expect(fim.custoUSD == 0.00042378 && fim.motivoTerminal == "completed")
    }

    @Test("o --max-turns 2 do spike: duas mensagens do modelo, as duas ferramentas executadas e o fim no teto, com erro")
    func tetoDoSpike() {
        let e = Self.eventos(SaidaDoClaudeCode.maxTurnos)
        let blocos = e.compactMap { if case .modelo(let b) = $0 { b } else { nil } }
        #expect(Set(blocos.map(\.idDaMensagem)).count == 2)
        #expect(blocos.flatMap(\.chamadas).map { $0.entrada["texto"] } == ["um", "dois"])
        #expect(e.filter { if case .resultadoDeFerramenta = $0 { true } else { false } }.count == 2)
        guard case .fim(let fim)? = e.last else { Issue.record("sem result"); return }
        #expect(fim.subtipo == "error_max_turns" && fim.erro && fim.chegouAoTeto)
        #expect(fim.mensagens == ["Reached maximum number of turns (2)"])
    }

    @Test("linhas que não são eventos e tipos desconhecidos não param o leitor; o result de erro traz a mensagem")
    func linhasEstranhas() {
        #expect(LeitorDoStreamJSON.ler("") == nil)
        #expect(LeitorDoStreamJSON.ler("aviso qualquer") == nil)
        #expect(LeitorDoStreamJSON.ler("{quebrado") == nil)
        #expect(LeitorDoStreamJSON.ler(#"{"type":"stream_event","event":{}}"#) == .outro("stream_event"))
        #expect(LeitorDoStreamJSON.ler(#"{"type":"system","subtype":"status"}"#) == .outro("system/status"))
        let erro = LeitorDoStreamJSON.ler(#"{"type":"result","subtype":"error_during_execution","is_error":true,"result":"limite da assinatura"}"#)
        guard case .fim(let fim)? = erro else { Issue.record("sem fim"); return }
        #expect(fim.erro && fim.mensagens == ["limite da assinatura"] && !fim.chegouAoTeto)
    }

    @Test("o separador de linhas junta pedaços, tira o \\r e devolve o resto sem \\n no fim")
    func separador() {
        var s = SeparadorDeLinhas()
        #expect(s.acrescentar(Data("{\"a\":".utf8)).isEmpty)
        #expect(s.acrescentar(Data("1}\r\n{\"b\":2}\n\n{\"c\"".utf8)) == ["{\"a\":1}", "{\"b\":2}", ""])
        #expect(s.acrescentar(Data(":3}".utf8)).isEmpty)
        #expect(s.terminar() == "{\"c\":3}")
        #expect(s.terminar() == nil)
    }

    // MARK: o processo real, com scripts no lugar do claude

    static func script(_ corpo: String) throws -> (URL, URL) {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("executor-claude-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let url = pasta.appendingPathComponent("claude-falso.sh")
        try ("#!/bin/sh\n" + corpo).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return (url, pasta)
    }

    static func coletar(_ p: any ProcessoDoClaudeCode) async -> [String] {
        var linhas: [String] = []
        for await l in p.linhas { linhas.append(l) }
        return linhas
    }

    static func pidLendo(_ url: URL) async -> pid_t {
        for _ in 0..<100 {
            if let texto = try? String(contentsOf: url, encoding: .utf8),
               let pid = Int32(texto.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 { return pid }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return 0
    }

    /// O arquivo de batimento para de crescer (o filho morreu ou parou de rodar).
    static func batimentoParou(_ url: URL) async -> Bool {
        func tamanho() -> Int { (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0 }
        let inicio = ContinuousClock.now
        while inicio.duration(to: .now) < .seconds(4) {
            let antes = tamanho()
            try? await Task.sleep(for: .milliseconds(300))
            if tamanho() == antes { return true }
        }
        return false
    }

    @Test("o processo real: o pedido pela entrada padrão (fechada), a pasta, o ambiente, as linhas, a linha longa, o erro e o código")
    func processoReal() async throws {
        let (script, pasta) = try Self.script("""
        cat > entrada.txt
        echo "{\\"type\\":\\"system\\",\\"subtype\\":\\"init\\",\\"apiKeySource\\":\\"none\\"}"
        echo "pasta=$(pwd -P)"
        echo "var=$REMIX_TESTE_VAR chave=${ANTHROPIC_API_KEY:-nenhuma}"
        head -c 300000 /dev/zero | tr '\\0' 'x'; echo
        i=0; while [ $i -lt 30 ]; do echo "erro $i" >&2; i=$((i+1)); done
        printf 'sem fim de linha'
        exit 3
        """)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let ambiente = ArgumentosDoClaudeCode.ambiente(["PATH": "/usr/bin:/bin", "REMIX_TESTE_VAR": "ok", "ANTHROPIC_API_KEY": "nao-deve-passar"])
        let p = try ExecutorDoClaudeCodeReal().iniciar(ComandoDoClaudeCode(executavel: script, argumentos: [], ambiente: ambiente, pasta: pasta,
                                                                           entrada: "o pedido\ncom duas linhas"))
        let linhas = await Self.coletar(p)
        let (codigo, erro) = await p.esperar()
        #expect(codigo == 3)
        #expect(linhas.count == 5)
        #expect(LeitorDoStreamJSON.ler(linhas[0]) != nil)
        let real = realpath(pasta.path, nil).map { p in defer { free(p) }; return String(cString: p) }
        #expect(linhas[1] == "pasta=\(real ?? "?")")
        #expect(linhas[2] == "var=ok chave=nenhuma")
        #expect(linhas[3].count == 300000)
        #expect(linhas[4] == "sem fim de linha")
        #expect(erro.count == ProcessoReal.linhasDeErroGuardadas && erro.first == "erro 10" && erro.last == "erro 29")
        #expect(try String(contentsOf: pasta.appendingPathComponent("entrada.txt"), encoding: .utf8) == "o pedido\ncom duas linhas")
    }

    @Test("encerrar: SIGTERM basta para quem sai; quem ignora o SIGTERM leva SIGKILL depois da carência")
    func encerrar() async throws {
        let (educado, pasta1) = try Self.script("trap 'exit 0' TERM\necho pronto\nwhile true; do sleep 0.05; done\n")
        let (teimoso, pasta2) = try Self.script("trap '' TERM\necho pronto\nwhile true; do sleep 0.05; done\n")
        defer { for p in [pasta1, pasta2] { try? FileManager.default.removeItem(at: p) } }
        let executor = ExecutorDoClaudeCodeReal(carencia: .milliseconds(400))
        for (script, pasta, esperado) in [(educado, pasta1, Int32(0)), (teimoso, pasta2, SIGKILL)] {
            let p = try executor.iniciar(ComandoDoClaudeCode(executavel: script, argumentos: [], ambiente: ["PATH": "/usr/bin:/bin"], pasta: pasta,
                                                             entrada: ""))
            var iterador = p.linhas.makeAsyncIterator()
            let primeira = await iterador.next()
            #expect(primeira == "pronto")
            let inicio = ContinuousClock.now
            p.encerrar()
            p.encerrar()
            let (codigo, _) = await p.esperar()
            #expect(codigo == esperado)
            #expect(inicio.duration(to: .now) < .seconds(5))
            let depois = await iterador.next()
            #expect(depois == nil)
        }
    }

    @Test("encerrar e soltar a referência: quem ignorou o SIGTERM ainda leva SIGKILL depois da carência")
    func encerrarSemReferencia() async throws {
        let (script, pasta) = try Self.script("""
        echo $$ > pid.txt
        trap '' TERM
        echo pronto
        while true; do echo x >> batimento.txt; sleep 0.05; done
        """)
        let batimento = pasta.appendingPathComponent("batimento.txt")
        var pid: pid_t = 0
        defer {
            if pid > 0 { kill(pid, SIGKILL) }
            try? FileManager.default.removeItem(at: pasta)
        }
        var p: (any ProcessoDoClaudeCode)? = try ExecutorDoClaudeCodeReal(carencia: .milliseconds(400)).iniciar(
            ComandoDoClaudeCode(executavel: script, argumentos: [], ambiente: ["PATH": "/usr/bin:/bin"], pasta: pasta, entrada: ""))
        var iterador: AsyncStream<String>.AsyncIterator? = p!.linhas.makeAsyncIterator()
        #expect(await iterador!.next() == "pronto")
        pid = await Self.pidLendo(pasta.appendingPathComponent("pid.txt"))
        #expect(pid != 0)
        p?.encerrar()
        p = nil
        iterador = nil
        #expect(await Self.batimentoParou(batimento), "sem a referência, o filho que ignorou o SIGTERM continuou rodando")
    }

    @Test("o comando curto rápido: devolve a saída e o código na hora, sem esperar o tempo limite")
    func comandoCurtoRapido() async throws {
        let (script, pasta) = try Self.script("echo oi\nexit 7\n")
        defer { try? FileManager.default.removeItem(at: pasta) }
        let inicio = ContinuousClock.now
        let r = try await ComandoCurto.rodar(script, [], ambiente: ["PATH": "/usr/bin:/bin"], tempoLimite: .seconds(20))
        #expect(r.codigo == 7 && r.saida == "oi\n")
        #expect(inicio.duration(to: .now) < .seconds(2))
    }

    @Test("o comando curto no tempo limite: quem ignora o SIGTERM leva SIGKILL e a leitura não trava")
    func comandoCurtoLimiteTeimoso() async throws {
        let (script, pasta) = try Self.script("""
        echo $$ > "$1"
        trap '' TERM
        echo pronto
        while true; do echo x >> "$1.batimento"; sleep 0.05; done
        """)
        let pidURL = pasta.appendingPathComponent("pid")
        var pid: pid_t = 0
        defer {
            if pid > 0 { kill(pid, SIGKILL) }
            try? FileManager.default.removeItem(at: pasta)
        }
        let inicio = ContinuousClock.now
        let r = try await ComandoCurto.rodar(script, [pidURL.path], ambiente: ["PATH": "/usr/bin:/bin"], tempoLimite: .milliseconds(300))
        let duracao = inicio.duration(to: .now)
        pid = await Self.pidLendo(pidURL)
        #expect(pid != 0)
        #expect(duracao < .seconds(5), "demorou \(duracao) para matar quem ignorou o SIGTERM")
        #expect(r.codigo == SIGKILL && r.saida.contains("pronto"))
        #expect(await Self.batimentoParou(URL(fileURLWithPath: pidURL.path + ".batimento")))
    }

    @Test("o comando curto cancelado: encerra o filho na hora e sai com CancellationError, sem esperar o tempo limite")
    func comandoCurtoCancelado() async throws {
        let (script, pasta) = try Self.script("""
        echo $$ > "$1"
        trap '' TERM
        echo pronto
        while true; do echo x >> "$1.batimento"; sleep 0.05; done
        """)
        let pidURL = pasta.appendingPathComponent("pid")
        var pid: pid_t = 0
        defer {
            if pid > 0 { kill(pid, SIGKILL) }
            try? FileManager.default.removeItem(at: pasta)
        }
        let tarefa = Task { try await ComandoCurto.rodar(script, [pidURL.path], ambiente: ["PATH": "/usr/bin:/bin"], tempoLimite: .seconds(20)) }
        try await Task.sleep(for: .milliseconds(300))
        pid = await Self.pidLendo(pidURL)
        let inicio = ContinuousClock.now
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
        #expect(inicio.duration(to: .now) < .seconds(5))
        #expect(await Self.batimentoParou(URL(fileURLWithPath: pidURL.path + ".batimento")), "o filho continuou rodando depois do cancelamento")
    }

    @Test("um executável que não existe falha ao iniciar, com o caminho na mensagem")
    func semExecutavel() {
        #expect(throws: ErroDoClaudeCode.self) {
            _ = try ExecutorDoClaudeCodeReal().iniciar(ComandoDoClaudeCode(executavel: URL(fileURLWithPath: "/nao/existe/claude"), argumentos: [],
                                                                           ambiente: [:], pasta: FileManager.default.temporaryDirectory, entrada: ""))
        }
    }
}
