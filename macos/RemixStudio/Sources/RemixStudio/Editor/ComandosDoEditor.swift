import RemixCore
import SwiftUI

/// O menu Editor (R1-I6): alternar o modo da janela, ouvir e mexer na seção escolhida, salvar a versão e o rascunho (Requisitos 17.2 e 17.7).
/// Nenhum atalho de letra sem modificador, para não pegar teclas dos campos de texto nem da janela do A/B (Requisito 10.5).
struct ComandosDoEditor: Commands {
    let estudio: EstudioStore
    let navegacao: NavegacaoDoEstudio

    private var editor: EditorDoRemix? { navegacao.noEditor ? navegacao.editor : nil }
    private var podeEditar: Bool { editor.map { $0.motivoDeSoLeitura == nil } ?? false }

    var body: some Commands {
        CommandMenu("Editor") {
            Button(navegacao.noEditor ? "Voltar ao remix" : "Abrir o editor do remix") {
                navegacao.modoDoRemix = navegacao.modoDoRemix == .editor ? .remix : .editor
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(navegacao.contexto != .remix || estudio.projeto == nil)
            Divider()
            Button("Ouvir seção") { editor?.ouvirASecaoEscolhida() }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(editor?.secao == nil || editor?.motivoDeNaoOuvir != nil)
            Button("Duplicar seção") { if let secao = editor?.secaoEscolhida { editor?.aplicar(.duplicarSecao(secao)) } }
                .keyboardShortcut("d")
                .disabled(!podeEditar || editor?.secao.map { $0.compassos > GestosDaTimeline.compassosLivres(editor?.documento.secoes ?? []) } ?? true)
            Button(editor?.loopEscolhido == nil ? "Apagar seção" : "Tirar loop") { editor?.apagarOEscolhido() }
                .disabled(!podeEditar || editor?.secao == nil)
            Divider()
            Button("Salvar versão") { Task { await editor?.salvarVersao() } }
                .keyboardShortcut("s")
                .disabled(!(editor?.podeSalvar ?? false))
            Button("Restaurar edições") { editor?.restaurarEdicoes() }
                .disabled(!(editor?.guarda.oferecendo ?? false) || estudio.ocupado)
            Button("Descartar edições guardadas") { editor?.descartarEdicoes() }
                .disabled(!(editor?.guarda.oferecendo ?? false))
            Divider()
            Button("Conversar com o modelo") { navegacao.mostrarNoInspetor(.chat) }
                .keyboardShortcut("j", modifiers: [.command, .option])
                .disabled(editor == nil)
            Button(navegacao.bibliotecaAberta ? "Ocultar biblioteca de loops" : "Mostrar biblioteca de loops") { navegacao.bibliotecaAberta.toggle() }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(editor == nil)
            Button(navegacao.mixerAberto ? "Ocultar mixer" : "Mostrar mixer") { navegacao.mixerAberto.toggle() }
                .disabled(editor == nil)
        }
    }
}
