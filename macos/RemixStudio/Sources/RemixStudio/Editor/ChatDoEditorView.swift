import RemixCore
import SwiftUI

/// Inspetor ▸ Chat: a conversa com o modelo sobre o remix aberto. Ele lê o plano, mostra loops e propõe mudanças; nada entra no plano sem
/// "Aplicar".
struct ChatDoEditorView: View {
    @Environment(EstudioStore.self) private var estudio
    let editor: EditorDoRemix
    @State private var confirmarLimpeza = false

    private static let sugestoes = ["Mostre loops de percussão que combinam com esta seção", "Deixe os drops com mais energia",
                                    "Troque os loops do refrão por outros mais calmos", "O que você mudaria neste arranjo?"]

    var body: some View {
        @Bindable var chat = editor.chat
        VStack(spacing: 0) {
            cabecalho
            Divider()
            if chat.conversa.mensagens.isEmpty && !chat.respondendo { vazia } else { mensagens }
            Divider()
            campo
        }
        .confirmationDialog(chat.provedor == .codex ? "Usar o seu Codex no chat?" : "Usar o seu Claude Code no chat?", isPresented: $chat.pedindoConfirmacao) {
            Button(chat.provedor == .codex ? "Usar o GPT" : "Usar o Claude") { chat.confirmarProvedor(editor: editor) }
        } message: {
            Text((chat.provedor == .codex ? AjustesDaQualidade.avisoDoCodex : AjustesDaQualidade.avisoDoClaude) + " No chat, as suas mensagens também vão, e cada uma gasta a cota.")
        }
        .confirmationDialog("Limpar a conversa?", isPresented: $confirmarLimpeza) {
            Button("Limpar", role: .destructive) { chat.limpar() }
        } message: {
            Text("As mensagens e as propostas deste remix são apagadas. O plano fica como está.")
        }
    }

    private var cabecalho: some View {
        @Bindable var chat = editor.chat
        return HStack {
            Picker("Modelo", selection: $chat.provedor) {
                ForEach(PlanejadorDoSet.allCases, id: \.self) { Text($0.rotulo).tag($0) }
            }
            .labelsHidden().fixedSize()
            .help("Quem responde. O modelo e o esforço são os de Ajustes; cada mensagem gasta a cota do provedor")
            Spacer()
            Button { confirmarLimpeza = true } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Limpar conversa")
                .accessibilityLabel("Limpar conversa")
                .disabled(chat.conversa.mensagens.isEmpty || chat.respondendo)
        }
        .controlSize(.small)
        .padding(.horizontal, Tema.espaco)
        .padding(.vertical, Tema.espacoPequeno)
    }

    private var vazia: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                Text("Peça mudanças no remix").font(Tema.secao)
                Ajuda("O modelo vê o plano, a análise e a seção escolhida. Ele propõe, você ouve e decide se aplica.")
                ForEach(Self.sugestoes, id: \.self) { sugestao in
                    Button { editor.chat.enviar(sugestao, editor: editor) } label: {
                        Text(sugestao).multilineTextAlignment(.leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)  // o `.link` centraliza as sugestões de duas linhas
                    .foregroundStyle(.link)
                    .disabled(motivoDeNaoEnviar != nil)
                }
            }
            .padding(Tema.medio)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var mensagens: some View {
        let chat = editor.chat
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Tema.medio) {
                ForEach(chat.conversa.mensagens) { MensagemDoChat(mensagem: $0, editor: editor, podeEnviar: motivoDeNaoEnviar == nil) }
                if let etapa = chat.etapa {
                    HStack(spacing: Tema.espacoPequeno) {
                        ProgressView().controlSize(.small)
                        Text(etapa).font(Tema.legenda).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(Tema.medio)
        }
        .defaultScrollAnchor(.bottom)
    }

    private var campo: some View {
        @Bindable var chat = editor.chat
        return VStack(alignment: .leading, spacing: Tema.micro) {
            HStack(alignment: .bottom, spacing: Tema.espacoPequeno) {
                TextField("Mensagem", text: $chat.texto, prompt: Text("Peça uma mudança ou um loop…"), axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { chat.enviar(editor: editor) }
                    .disabled(motivoDeNaoEnviar != nil)
                if chat.respondendo {
                    Button { chat.cancelar() } label: { Image(systemName: "stop.circle.fill") }
                        .help("Interromper o pedido").accessibilityLabel("Interromper o pedido")
                } else {
                    Button { chat.enviar(editor: editor) } label: { Image(systemName: "arrow.up.circle.fill") }
                        .help("Enviar (Return)").accessibilityLabel("Enviar")
                        .disabled(motivoDeNaoEnviar != nil || chat.texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .buttonStyle(.borderless)
            .font(.title3)
            Ajuda(motivoDeNaoEnviar ?? editor.secao.map { "Sobre a seção \($0.nome). ⌥Return quebra a linha." } ?? "Sobre o remix inteiro. ⌥Return quebra a linha.")
        }
        .font(.body)
        .padding(Tema.espaco)
    }

    private var motivoDeNaoEnviar: String? {
        if estudio.analise == nil { return "Analise a música antes (Etapas ▸ Só analisar)." }
        if editor.motorOcupado() { return "O motor está com outro job: espere ele terminar." }
        return editor.motivoDeSoLeitura
    }
}

/// Uma mensagem: a do usuário recuada, a do modelo na largura toda, com os loops que ele mostrou e a proposta.
private struct MensagemDoChat: View {
    let mensagem: MensagemDaConversa
    let editor: EditorDoRemix
    let podeEnviar: Bool

    var body: some View {
        if mensagem.autor == .usuario {
            Text(mensagem.texto)
                .textSelection(.enabled)
                .padding(.horizontal, Tema.espaco).padding(.vertical, Tema.espacoPequeno)
                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, Tema.grande)
                .accessibilityLabel("Você: \(mensagem.texto)")
        } else {
            VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                if mensagem.falhou {
                    Aviso(texto: mensagem.texto).textSelection(.enabled)
                    pedirDeNovo
                } else {
                    Text(formatado).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if !mensagem.loops.isEmpty { LoopsDaMensagem(ids: mensagem.loops, editor: editor) }
                if let proposta = mensagem.proposta { cartao(proposta) }
                if let modelo = mensagem.modelo { Text(modelo).font(Tema.legenda).foregroundStyle(.tertiary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Negrito, itálico e código da resposta; as quebras de linha ficam como vieram.
    private var formatado: AttributedString {
        (try? AttributedString(markdown: mensagem.texto, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(mensagem.texto)
    }

    private var pedirDeNovo: some View {
        Button("Pedir de novo") {
            if let pedido = editor.chat.pedido(da: mensagem.id) { editor.chat.enviar(pedido, editor: editor) }
        }
        .controlSize(.small)
        .disabled(!podeEnviar || editor.chat.respondendo)
    }

    private func cartao(_ proposta: PropostaDoEditor) -> some View {
        Painel(titulo: "Proposta") {
            VStack(alignment: .leading, spacing: Tema.micro) {
                ForEach(Array(proposta.mudancas.enumerated()), id: \.offset) { _, mudanca in
                    Label(mudanca, systemImage: "pencil").font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(proposta.avisos.enumerated()), id: \.offset) { _, aviso in Aviso(texto: aviso) }
            }
            .textSelection(.enabled)
            switch proposta.situacao {
            case .aplicada: Estado(tipo: .ok, texto: "Aplicada (⌘Z desfaz)")
            case .descartada: Estado(tipo: .neutro, texto: "Descartada")
            case .pendente where proposta.base == editor.impressao:
                HStack {
                    Button("Aplicar") { editor.aplicarProposta(mensagem) }
                        .buttonStyle(.borderedProminent)
                        .disabled(editor.motivoDeSoLeitura != nil)
                    Button("Ouvir") { editor.ouvirProposta(proposta) }
                        .help(editor.motivoDaProposta ?? "Renderiza as seções que mudam e toca, sem mexer no plano")
                        .disabled(editor.motivoDaProposta != nil)
                    Spacer(minLength: 0)
                    Button("Descartar") { editor.chat.marcar(mensagem.id, .descartada) }
                }
                .controlSize(.small)
            case .pendente, .vencida:
                Ajuda("O plano mudou depois deste pedido, então a proposta não vale mais.")
                pedirDeNovo
            }
        }
    }
}

/// Os loops que o modelo mostrou na conversa, com Ouvir e Adicionar: o chat como listagem de loops.
private struct LoopsDaMensagem: View {
    let ids: [String]
    let editor: EditorDoRemix
    @State private var itens: [ItemDaBiblioteca] = []

    var body: some View {
        Painel {
            VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                ForEach(itens) { item in
                    LinhaDeSom(item: item, editor: editor, comAdicionar: true).draggable(item.id)
                }
                if itens.isEmpty, editor.biblioteca.pronta { Ajuda("Estes loops não estão mais no catálogo.") }
            }
        }
        // a combinação muda com a seção e o BPM
        .task(id: Chave(ids: ids, contexto: editor.biblioteca.contexto, pronta: editor.biblioteca.pronta)) { itens = await editor.biblioteca.itens(ids: ids) }
    }

    private struct Chave: Equatable {
        let ids: [String]
        let contexto: ContextoDaBiblioteca
        let pronta: Bool
    }
}
