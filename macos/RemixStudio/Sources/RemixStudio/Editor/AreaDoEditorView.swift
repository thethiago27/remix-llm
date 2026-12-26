import RemixCore
import SwiftUI

/// O modo Editor do remix aberto: a biblioteca de loops à esquerda, a timeline no centro, o mixer embaixo dela e a barra de status. O chat e os
/// campos da seção e do plano ficam no inspetor; o transporte, na faixa de baixo da janela. O `EditorDoRemix` mora na `NavegacaoDoEstudio`
/// (`LigacaoDoEditor`): trocar de modo não perde as edições nem o desfazer.
struct AreaDoEditorView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        Group {
            if let editor = navegacao.editor {
                if editor.documento.texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { semPlano } else { conteudo(editor) }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            @Bindable var navegacao = navegacao
            ToolbarItemGroup(placement: .secondaryAction) {
                Toggle(isOn: $navegacao.bibliotecaAberta) { Label("Biblioteca de loops", systemImage: "books.vertical") }
                    .help("Mostra ou esconde a biblioteca de loops (⌥⌘B)")
                Toggle(isOn: $navegacao.mixerAberto) { Label("Mixer", systemImage: "slider.vertical.3") }
                    .help("Mostra ou esconde o mixer")
            }
        }
    }

    private func conteudo(_ editor: EditorDoRemix) -> some View {
        VStack(spacing: 0) {
            HSplitView {
                if navegacao.bibliotecaAberta {
                    BibliotecaDeLoopsView(editor: editor)
                        .frame(minWidth: 220, idealWidth: 250, maxWidth: 380, maxHeight: .infinity)
                }
                VSplitView {
                    TimelineDoArranjoView(editor: editor)
                        .frame(minWidth: 340, maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
                    if navegacao.mixerAberto {
                        MixerDoEditorView(editor: editor)
                            .frame(maxWidth: .infinity, minHeight: 130, idealHeight: 210, maxHeight: 360)
                    }
                }
                .layoutPriority(1)
            }
            BarraDeStatusView(editor: editor)
        }
    }

    private var semPlano: some View {
        let parado = estudio.projeto?.musica == nil || estudio.ocupado || autoMix.isBusy
        return ContentUnavailableView {
            Label("Sem plano para editar", systemImage: "slider.horizontal.below.rectangle")
        } description: {
            Text(estudio.projeto?.musica == nil ? "Abra uma música no modo Remix e gere o primeiro remix." : "O editor abre o plano que o planejador escreve. Gere o primeiro, e mude o que quiser aqui.")
        } actions: {
            Button("Gerar remix") { estudio.executar(.completo) }.buttonStyle(.borderedProminent).disabled(parado)
            Button("Só planejar") { estudio.executar(.planejar) }.disabled(parado)
        }
    }
}
