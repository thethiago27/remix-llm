import SwiftUI

/// Os menus do editor (R1-I6), com uma linha só no `RemixStudioApp.swift`. Por ora, Visualização ▸ Tema (Requisito 14.3); o menu Editor e o
/// `@FocusedValue` do `EditorDoRemix` chegam na task 4.6.
struct ComandosDoEditor: Commands {
    @AppStorage(TemaDoEditor.chave) private var tema = TemaDoEditor.sistema

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Picker("Tema", selection: $tema) {
                ForEach(TemaDoEditor.allCases) { Text($0.nome).tag($0) }
            }
        }
    }
}
