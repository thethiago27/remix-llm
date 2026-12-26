import Foundation

/// Quem executa as ferramentas de uma sessão, uma chamada de cada vez sobre uma cópia do plano: as de DJ no set e as do chat no editor do remix.
protocol ExecutorDeSessao: AnyObject, Sendable {
    var declaracoes: [DeclaracaoDeFerramenta] { get }
    /// O modelo encerrou a sessão por uma ferramenta; sem isso, ela acaba quando ele responde só com texto.
    var terminou: Bool { get }
    /// O texto do resultado; uma recusa começa com `{"error"`.
    func execute(_ chamada: ChamadaDeFuncao) async -> String
    /// O fim da sessão, com ou sem erro: nada mais roda depois.
    func encerrarTrabalho() async
}

extension AutoMixDJToolExecutor: ExecutorDeSessao {
    var terminou: Bool { finalSummary != nil }
}

/// As ferramentas de uma sessão atrás do servidor MCP local, no Claude Code: uma chamada de cada vez, dentro do orçamento do v2. No set,
/// `propose_plan` fecha a sessão; sem orçamento de modelo, o processo é encerrado.
actor SessaoDJDoClaudeCode: SessaoSupervisionadaDoClaudeCode {
    static let linhaDoPrefixo = linhaDoPrefixo(exemplo: "propose_plan")

    static func linhaDoPrefixo(exemplo: String) -> String {
        "As ferramentas desta sessão aparecem para você com o prefixo \(SessaoDoClaudeCode.prefixo) (por exemplo, "
            + "\(SessaoDoClaudeCode.prefixo)\(exemplo)). Não há outras ferramentas: nada de arquivos, terminal ou web."
    }

    let executor: any ExecutorDeSessao
    private(set) var consumo: ConsumoDoOrcamento
    /// O último texto do modelo, o resumo quando ele termina sem `propose_plan`.
    private(set) var textoFinal = ""
    /// O registro da sessão: o início e o fim do `claude`.
    private(set) var linhas: [JSONValor] = []
    private(set) var parada: MotivoDaParadaV2?
    private let aoParar: @Sendable (MotivoDaParadaV2) -> Void
    private let aoAtivar: @Sendable () -> Void
    private let aoInformar: @Sendable (String) -> Void
    private let aoChamarModelo: @Sendable () -> Void
    private var mensagem: String?
    private var encerrada = false
    private var ferramenta: Task<String, Never>?
    private var ocupada = false
    private var fila: [CheckedContinuation<Void, Never>] = []
    private var semId = 0

    /// De quanto em quanto tempo uma ferramenta em curso conta como atividade: uma prévia ou um remix demoram, e a sessão não está parada.
    private let pulso: Duration

    init(executor: any ExecutorDeSessao, limites: OrcamentoV2, pulso: Duration = .seconds(15), aoParar: @escaping @Sendable (MotivoDaParadaV2) -> Void,
         aoAtivar: @escaping @Sendable () -> Void, aoInformar: @escaping @Sendable (String) -> Void,
         aoChamarModelo: @escaping @Sendable () -> Void = {}) {
        self.executor = executor
        self.pulso = pulso
        self.consumo = ConsumoDoOrcamento(limites: limites)
        self.aoParar = aoParar
        self.aoAtivar = aoAtivar
        self.aoInformar = aoInformar
        self.aoChamarModelo = aoChamarModelo
    }

    // MARK: o servidor MCP

    func listar() -> [DeclaracaoDeFerramenta] { executor.declaracoes }

    func chamar(nome: String, argumentos: JSONValor, idDoUso: String?) async -> ResultadoDaChamadaMCP {
        guard executor.declaracoes.contains(where: { $0.nome == nome }) else { return .desconhecida }
        await entrar()
        defer { sair() }
        if encerrada { return .resultado(texto: "A sessão foi encerrada; nenhuma ferramenta roda mais.", erro: true) }
        if let parada {
            return .resultado(texto: "A sessão já parou (\(parada.rawValue)); nenhuma ferramenta roda mais. Encerre sem chamar ferramentas.", erro: true)
        }
        guard consumo.contarExecucao() else { return .resultado(texto: Self.erro(consumo.motivoDaRecusaDeExecucao), erro: true) }
        aoAtivar()
        aoInformar(nome)
        semId += 1
        let (pulso, ativar) = (self.pulso, aoAtivar)
        let batimento = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: pulso)
                if !Task.isCancelled { ativar() }
            }
        }
        defer { batimento.cancel() }
        let chamada = ChamadaDeFuncao(id: idDoUso ?? "mcp-\(semId)", nome: nome, argumentos: argumentos)
        let tarefa = Task { await executor.execute(chamada) }
        ferramenta = tarefa
        let texto = await withTaskCancellationHandler { await tarefa.value } onCancel: { tarefa.cancel() }
        ferramenta = nil
        aoAtivar()
        if executor.terminou { parar(.verificado) }
        return .resultado(texto: texto, erro: texto.hasPrefix(#"{"error""#))
    }

    // MARK: o supervisor

    /// Um bloco `assistant`. Uma mensagem nova conta uma chamada de modelo; sem orçamento, a sessão para e devolve falso.
    func bloco(_ b: BlocoDoModeloClaudeCode) -> Bool {
        guard parada == nil, !encerrada else { return true }
        if mensagem != b.idDaMensagem {
            guard consumo.podeChamarModelo else {
                parar(.orcamentoDeModelo)
                return false
            }
            _ = consumo.contarModelo()
            aoChamarModelo()
            mensagem = b.idDaMensagem
            aoInformar("chamada \(consumo.chamadasDeModelo) de \(consumo.limites.chamadasDeModelo)")
        }
        if !b.texto.isEmpty { textoFinal = b.texto }
        return true
    }

    func anotar(_ linha: JSONValor) { linhas.append(linha) }

    /// Interrompe a chamada antes de entrar na fila. Só depois que ela devolve é seguro recolher o trabalho e fechar a bancada.
    func encerrar(cancelar: Bool) async {
        encerrada = true
        ferramenta?.cancel()
        await entrar()
        defer { sair() }
        await executor.encerrarTrabalho()
    }

    private func parar(_ motivo: MotivoDaParadaV2) {
        guard parada == nil else { return }
        parada = motivo
        aoParar(motivo)
    }

    private func entrar() async {
        guard ocupada else {
            ocupada = true
            return
        }
        await withCheckedContinuation { fila.append($0) }
    }

    private func sair() {
        if fila.isEmpty { ocupada = false } else { fila.removeFirst().resume() }
    }

    private static func erro(_ motivo: String) -> String {
        let dados = try? JSONSerialization.data(withJSONObject: ["error": motivo])
        return dados.map { String(decoding: $0, as: UTF8.self) } ?? #"{"error":"recusada"}"#
    }
}
