import RemixCore
import SwiftUI

/// Set ▸ FX: renderiza uma prévia curta de um efeito de DJ sincronizado na batida, sobre uma faixa do set, e toca no transporte.
struct FxLabView: View {
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(EstudioStore.self) private var estudio
    @State private var faixa: String = ""
    @State private var efeito: EffectKind = .filterSweep
    @State private var batidas: Double = 4.0

    var body: some View {
        let itens = autoMix.setAtivo?.library ?? []
        if itens.isEmpty {
            ContentUnavailableView {
                Label("Sem faixas para testar", systemImage: "waveform.path")
            } description: {
                Text("Importe uma faixa na visão Faixas para ouvir os efeitos.")
            } actions: {
                Button("Ir para Faixas") { autoMix.activeTab = .library }
            }
        } else {
            Form {
                Section {
                    Picker("Faixa", selection: $faixa) {
                        ForEach(itens) { Text(($0.filename as NSString).deletingPathExtension).tag($0.id) }
                    }
                    LabeledContent("Duração") {
                        HStack {
                            Slider(value: $batidas, in: 1...16, step: 1).frame(maxWidth: 240)
                            Text("\(Int(batidas)) batidas").font(Tema.numero).frame(width: 84, alignment: .trailing)
                        }
                    }
                } header: {
                    Text("Prévia")
                }
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: Tema.micro)], alignment: .leading, spacing: Tema.micro) {
                        ForEach(EffectKind.allCases, id: \.self) { kind in
                            Toggle(isOn: Binding(get: { efeito == kind }, set: { if $0 { efeito = kind } })) {
                                Text(kind.rotulo).lineLimit(1).frame(maxWidth: .infinity)
                            }
                            .toggleStyle(.button)
                            .controlSize(.small)
                        }
                    }
                } header: {
                    Text("Efeito")
                } footer: {
                    HStack {
                        Spacer()
                        Button {
                            if let item = itens.first(where: { $0.id == faixa }) ?? itens.first {
                                autoMix.gerarPreviaFX(item: item, kind: efeito, durationBeats: batidas)
                            }
                        } label: {
                            Label("Renderizar e ouvir", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(autoMix.isBusy || estudio.ocupado)
                    }
                    .padding(.top, Tema.espacoPequeno)
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            .onAppear { if faixa.isEmpty, let primeira = itens.first { faixa = primeira.id } }
        }
    }
}
