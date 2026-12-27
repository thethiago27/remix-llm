import Foundation
import Observation
import RemixCore

/// O chat do editor: a conversa do projeto, o provedor escolhido e o pedido em andamento. O modelo edita uma cópia do plano; o que ele propõe só
/// entra com "Aplicar".
@Observable
final class ChatDoEditor {
    /// O provedor escolhido no menu do chat, o mesmo em todos os projetos.
    static let chaveDoProvedor = "editor.chat.provedor"

    private(set) var conversa = ConversaDoEditor()
    /// O texto do campo.
    var texto = ""
    /// O que o modelo está fazendo; `nil` sem pedido em andamento.
    private(set) var etapa: String?
    /// O aviso do Claude ou do Codex está na tela, antes da primeira mensagem a ele.
    var pedindoConfirmacao = false
    @ObservationIgnored private var pedidoEmEspera: String?
    @ObservationIgnored private var tarefa: Task<Void, Never>?
    @ObservationIgnored private var pasta: URL?

    var respondendo: Bool { etapa != nil }

    var provedor = PlanejadorDoSet(rawValue: UserDefaults.standard.string(forKey: chaveDoProvedor) ?? "") ?? .automatico {
        didSet { UserDefaults.standard.set(provedor.rawValue, forKey: Self.chaveDoProvedor) }
    }

    func abrir(pastaDoProjeto: URL?) {
        pasta = pastaDoProjeto
        conversa = pastaDoProjeto.map { ConversaDoEditor.ler(pastaDoProjeto: $0) } ?? ConversaDoEditor()
    }

    /// Manda o texto do campo, ou `pedido`, ao provedor. O modelo recebe o plano da tela, a seção escolhida e o resumo da conversa.
    func enviar(_ pedido: String? = nil, editor: EditorDoRemix) {
        let mensagem = (pedido ?? texto).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mensagem.isEmpty, !respondendo, let estudio = editor.estudio else { return }
        let ajustes = estudio.ajustesDaQualidade
        if (provedor == .claudeCode && !ajustes.claudeConfirmado) || (provedor == .codex && !ajustes.codexConfirmado) {
            pedidoEmEspera = pedido
            pedindoConfirmacao = true
            return
        }
        if pedido == nil { texto = "" }
        // a conversa de antes: o pedido novo já vai por extenso
        let contexto = PedidoDaConversa(texto: mensagem, plano: estudio.textoDoPlano, secao: editor.secaoEscolhida, conversa: conversa)
        anexar(MensagemDaConversa(autor: .usuario, texto: mensagem))
        etapa = "Preparando…"
        let escolhido = provedor
        tarefa = Task { [weak self] in
            do {
                guard let provedor = try estudio.provedor(escolhido, uso: "conversar no editor", modeloGemini: estudio.opcoes.modelo,
                                                          nivelGemini: estudio.opcoes.nivel) else {
                    throw ProvedorIndisponivel("O chat precisa de um modelo: guarde uma chave em Ajustes ▸ Gemini ou Ajustes ▸ Meta, ou escolha o Claude Code ou o Codex no menu do chat.")
                }
                let mesa = try await editor.mesaAberta()
                try Task.checkCancellation()
                let resposta = try await mesa.responder(contexto, com: provedor) { [weak self] etapa in
                    Task { @MainActor in self?.informar(etapa) }
                }
                self?.terminar(resposta)
            } catch {
                let motivo = error is CancellationError || Task.isCancelled ? "Pedido interrompido." : Pipeline.descrever(error)
                self?.terminar(MensagemDaConversa(autor: .assistente, texto: motivo, falhou: true))
            }
        }
    }

    /// O usuário leu o aviso do provedor e aceitou: a mensagem que esperava vai.
    func confirmarProvedor(editor: EditorDoRemix) {
        if provedor == .codex { editor.estudio?.ajustesDaQualidade.confirmarCodex() } else { editor.estudio?.ajustesDaQualidade.confirmarClaude() }
        enviar(pedidoEmEspera, editor: editor)
        pedidoEmEspera = nil
    }

    private func informar(_ nova: String) {
        if etapa != nil { etapa = nova }
    }

    private func terminar(_ resposta: MensagemDaConversa) {
        etapa = nil
        tarefa = nil
        anexar(resposta)
    }

    func cancelar() { tarefa?.cancel() }

    func marcar(_ mensagem: MensagemDaConversa.ID, _ situacao: PropostaDoEditor.Situacao) {
        conversa.marcar(mensagem, situacao)
        gravar()
    }

    /// O pedido que gerou uma resposta, para "Pedir de novo".
    func pedido(da resposta: MensagemDaConversa.ID) -> String? {
        guard let posicao = conversa.mensagens.firstIndex(where: { $0.id == resposta }) else { return nil }
        return conversa.mensagens[..<posicao].last { $0.autor == .usuario }?.texto
    }

    /// "Limpar conversa": apaga as mensagens e o arquivo.
    func limpar() {
        cancelar()
        conversa = ConversaDoEditor()
        if let pasta { ConversaDoEditor.apagar(pastaDoProjeto: pasta) }
    }

    private func anexar(_ mensagem: MensagemDaConversa) {
        conversa.anexar(mensagem)
        gravar()
    }

    /// Uma conversa que não grava não é erro: ela segue na tela até o app fechar.
    private func gravar() {
        if let pasta { try? conversa.gravar(pastaDoProjeto: pasta) }
    }
}
