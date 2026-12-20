import AppKit
import RemixCore
import SwiftUI

/// O roteiro do set: o `MixPlan` em JSON, para ler, copiar ou editar à mão e aplicar (vale como uma edição, com undo).
struct RoteiroDoSetView: View {
    @Environment(AutoMixStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            HStack {
                Text("Roteiro do set (JSON)").font(Tema.titulo)
                Spacer()
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.roteiroJSON, forType: .string)
                    store.statusText = "Roteiro copiado para a área de transferência."
                }
                .disabled(store.roteiroJSON.isEmpty)

                Button("Aplicar roteiro") {
                    Task { await store.aplicarRoteiro(store.roteiroJSON) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.roteiroJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            TextEditor(text: Binding(get: { store.roteiroJSON }, set: { store.roteiroJSON = $0 }))
                .font(.system(.caption, design: .monospaced))
                .padding(8)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: Tema.raio))
        }
        .padding(Tema.margem)
    }
}
