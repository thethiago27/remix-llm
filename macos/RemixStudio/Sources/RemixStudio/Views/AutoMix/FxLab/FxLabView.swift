import RemixCore
import SwiftUI

struct FxLabView: View {
    @Environment(AutoMixStore.self) private var store
    @State private var selectedItemID: String = ""
    @State private var selectedFX: EffectKind = .filterSweep
    @State private var durationBeats: Double = 4.0

    var body: some View {
        let items = store.setAtivo?.library ?? []
        VStack(alignment: .leading, spacing: Tema.espaco) {
            Text("FX Lab (15 Efeitos DJ Beat-Synced)").font(Tema.titulo)

            Cartao(titulo: "Configurar Prévia Nativa (C++20)") {
                if items.isEmpty {
                    Text("Importe uma faixa na aba Biblioteca para testar os efeitos DJ.").foregroundStyle(.secondary)
                } else {
                    Picker("Faixa", selection: $selectedItemID) {
                        ForEach(items) { Text($0.filename).tag($0.id) }
                    }
                    .onAppear {
                        if selectedItemID.isEmpty, let first = items.first { selectedItemID = first.id }
                    }

                    HStack {
                        Text("Duração: \(Int(durationBeats)) batidas").font(.callout.monospacedDigit())
                        Slider(value: $durationBeats, in: 1...16, step: 1)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], spacing: 8) {
                        ForEach(EffectKind.allCases, id: \.self) { kind in
                            Button {
                                selectedFX = kind
                            } label: {
                                Text(kind.rawValue)
                                    .font(.caption.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(selectedFX == kind ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack {
                        Spacer()
                        Button {
                            if let item = items.first(where: { $0.id == selectedItemID }) ?? items.first {
                                store.gerarPreviaFX(item: item, kind: selectedFX, durationBeats: durationBeats)
                            }
                        } label: {
                            Label("Renderizar & Ouvir Prévia", systemImage: "play.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isBusy)
                    }
                }
            }
            Spacer()
        }
        .padding(Tema.margem)
    }
}
