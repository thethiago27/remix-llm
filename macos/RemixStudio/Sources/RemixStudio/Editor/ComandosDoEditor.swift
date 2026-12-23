import SwiftUI

extension FocusedValues {
    /// O `EditorDoRemix` da janela ativa, publicado pela `AreaDoEditorView`, para o menu Editor (R1-M7); a 6.3 e a 9.2 usam o mesmo.
    @Entry var editorDoRemix: EditorDoRemix?
}

/// Os menus do editor (R1-I6), com uma linha só no `RemixStudioApp.swift`: Visualização ▸ Tema (Requisito 14.3) e o menu Editor, com
/// "Salvar versão" (⌘S), "Restaurar edições" e "Descartar edições guardadas" (Requisitos 17.2 e 17.7). Nenhum atalho de letra sem
/// modificador, para não pegar teclas da janela do A/B (Requisito 10.5).
struct ComandosDoEditor: Commands {
    @AppStorage(TemaDoEditor.chave) private var tema = TemaDoEditor.sistema
    @FocusedValue(\.editorDoRemix) private var editor
    @Environment(\.openWindow) private var abrirJanela

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Picker("Tema", selection: $tema) {
                ForEach(TemaDoEditor.allCases) { Text($0.nome).tag($0) }
            }
        }
        CommandMenu("Editor") {
            Button("Abrir o editor do remix") { abrirJanela(id: JanelaDoEditor.id) }
                .keyboardShortcut("e", modifiers: [.command, .option])
            Divider()
            Button("Salvar versão") { Task { await editor?.salvarVersao() } }
                .keyboardShortcut("s")
                .disabled(!(editor?.podeSalvar ?? false))
            Divider()
            Button("Restaurar edições") { editor?.restaurarEdicoes() }
                .disabled(!(editor?.guarda.oferecendo ?? false) || editor?.estudio?.ocupado == true)
            Button("Descartar edições guardadas") { editor?.descartarEdicoes() }
                .disabled(!(editor?.guarda.oferecendo ?? false))
        }
    }
}
