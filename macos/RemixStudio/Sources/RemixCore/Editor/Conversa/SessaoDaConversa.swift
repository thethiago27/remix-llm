import Foundation

/// O pedido de uma mensagem do chat: o que o usuário escreveu e o que estava na tela.
public struct PedidoDaConversa: Sendable {
    public let texto: String
    public let plano: String
    /// A seção escolhida na timeline (a posição no plano).
    public let secao: Int?
    public let conversa: ConversaDoEditor

    public init(texto: String, plano: String, secao: Int?, conversa: ConversaDoEditor) {
        self.texto = texto
        self.plano = plano
        self.secao = secao
        self.conversa = conversa
    }
}

/// Uma mensagem do chat como sessão curta de ferramentas: a instrução, o pedido com o plano da tela e a cópia em que o modelo mexe.
struct SessaoDaConversa: Sendable {
    let executor: FerramentasDaConversa
    let instrucao: String
    let pedido: String
    let orcamento: OrcamentoV2
    let aoInformar: @Sendable (String) -> Void

    /// Nos provedores cujo laço roda no app (Gemini e Meta).
    func executar<C: ConversaV2>(_ inicial: C, chave: String) async throws -> String {
        let (executor, informar) = (executor, aoInformar)
        return try await SessaoAgenticaV2.conduzirFerramentas(
            inicial, chave: chave, instrucao: instrucao, pedido: pedido, ferramentas: executor.declaracoes, orcamento: orcamento,
            aoChamarModelo: { informar("Pensando…") }, terminou: { false },
            executarFerramenta: { await executor.execute($0) }).textoFinal
    }

    /// No Claude Code do usuário, com as ferramentas atrás do servidor MCP local.
    func executar(rodada: RodadaDoClaudeCode, modelo: ModeloDoClaudeCode, esforco: EsforcoDoClaudeCode?, rotulo: String) async throws -> String {
        let (executor, orcamento, informar) = (executor, orcamento, aoInformar)
        let sistema = instrucao + "\n\n" + SessaoDJDoClaudeCode.linhaDoPrefixo(exemplo: FerramentasDaConversa.editarPlano)
        let (sessao, fim) = try await rodada.rodar(sistema: sistema, prompt: pedido, modelo: modelo, esforco: esforco, maxTurnos: orcamento.chamadasDeModelo,
                                                   token: ServidorMCPLocal.novoToken(), rotulo: rotulo, log: { _ in }) { aoParar, aoAtivar in
            SessaoDJDoClaudeCode(executor: executor, limites: orcamento, aoParar: aoParar, aoAtivar: aoAtivar, aoInformar: { _ in },
                                 aoChamarModelo: { informar("Pensando…") })
        }
        _ = try RodadaDoClaudeCode.motivo(de: fim, log: { _ in })
        return await sessao.textoFinal
    }
}

extension MesaDoEditor {
    /// O que uma mensagem pode gastar: cada uma usa a cota do provedor escolhido.
    public static let orcamentoDaMensagem: OrcamentoV2 = {
        var o = OrcamentoV2()
        o.chamadasDeModelo = 10
        o.execucoesDeFerramenta = 30
        o.previas = 2
        o.verificacoes = 0
        o.trechosDeAudio = 0
        return o
    }()

    /// Responde uma mensagem do chat. O plano da tela não muda: as edições do modelo voltam como proposta na resposta.
    public func responder(_ pedido: PedidoDaConversa, com provedor: ProvedorDJ, orcamento: OrcamentoV2 = orcamentoDaMensagem,
                          aoInformar: @escaping @Sendable (String) -> Void = { _ in }) async throws -> MensagemDaConversa {
        try await SessaoDaConversa.responder(pedido, com: provedor, ferramentas: ferramentas, contexto: contexto, orcamento: orcamento, aoInformar: aoInformar)
    }
}

extension SessaoDaConversa {
    static func responder(_ pedido: PedidoDaConversa, com provedor: ProvedorDJ, ferramentas: FerramentasV2, contexto: ContextoDaSessaoV2,
                          orcamento: OrcamentoV2, aoInformar: @escaping @Sendable (String) -> Void) async throws -> MensagemDaConversa {
        let executor = FerramentasDaConversa(plano: pedido.plano, ferramentas: ferramentas, contexto: contexto, orcamento: orcamento, aoInformar: aoInformar)
        let sessao = SessaoDaConversa(executor: executor, instrucao: Prompts.texto("chat_do_remix"), pedido: texto(pedido, ferramentas, contexto),
                                      orcamento: orcamento, aoInformar: aoInformar)
        let texto = try await provedor.conversar(sessao).trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        let (proposta, loops) = (await executor.proposta(), await executor.loops)
        // sem texto nenhum, o modelo gastou o orçamento nas ferramentas: a proposta e os loops que ele deixou ainda valem
        let resposta = !texto.isEmpty ? texto
            : proposta != nil ? "Montei uma proposta. Confira o que muda antes de aplicar."
            : !loops.isEmpty ? "Separei estes loops." : "Não consegui terminar a resposta. Tente um pedido menor."
        return MensagemDaConversa(autor: .assistente, texto: resposta, proposta: proposta, loops: loops, modelo: provedor.rotulo)
    }

    private static func texto(_ pedido: PedidoDaConversa, _ ferramentas: FerramentasV2, _ contexto: ContextoDaSessaoV2) -> String {
        let documento = DocumentoDoPlano(texto: pedido.plano)
        let escolhida = documento.secoes.first { $0.indice == pedido.secao }
        var partes = ["Pedido do usuário:\n\(pedido.texto)"]
        partes.append(escolhida.map { "Seção escolhida na tela: \($0.indice + 1) (\($0.nome))." } ?? "Nenhuma seção escolhida na tela.")
        let conversa = pedido.conversa.resumo()
        if !conversa.isEmpty { partes.append("Conversa até aqui:\n\(conversa)") }
        partes.append("Plano na tela:\n\(documento.json.map { EscritorJSON.escrever($0, indentacao: nil) } ?? pedido.plano)")
        let numeros = documento.secoes.map { "\($0.indice + 1). \($0.nome), \($0.compassos) compassos" }
        partes.append("Seções, com o número que as ferramentas usam:\n\(numeros.joined(separator: "\n"))")
        partes.append("A música original:\n\(Prompts.resumoEmTexto(contexto.analise, contexto.stems))")
        if let letra = ferramentas.letra { partes.append(Prompts.resumoDaLetra(letra, analise: contexto.analise)) }
        if contexto.sonsAtivos, let retrato = contexto.retrato { partes.append(ResumoDoCatalogo.texto(retrato: retrato, analise: contexto.analise)) }
        return partes.joined(separator: "\n\n")
    }
}
