import AppKit
import RemixCore
import SwiftUI

struct MixYamlEditorView: View {
    @Environment(AutoMixStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            HStack {
                Text("Roteiro YAML / JSON (mix.yaml)").font(Tema.titulo)
                Spacer()
                Button("Copiar JSON") {
                    guard let plan = store.setAtivo?.plan else { return }
                    let enc = JSONEncoder()
                    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                    if let data = try? enc.encode(plan), let txt = String(data: data, encoding: .utf8) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(txt, forType: .string)
                        store.statusText = "JSON copiado para a área de transferência."
                    }
                }
                .disabled(store.setAtivo?.plan == nil)

                Button("Aplicar YAML") {
                    Task { await store.aplicarYAML(store.yamlText) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.yamlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            TextEditor(text: Binding(get: { store.yamlText }, set: { store.yamlText = $0 }))
                .font(.system(.caption, design: .monospaced))
                .padding(8)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: Tema.raio))
        }
        .padding(Tema.margem)
    }
}
