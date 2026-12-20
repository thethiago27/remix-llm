import RemixCore
import SwiftUI

/// Set ▸ Decks: dois decks e o mixer entre eles, para ensaiar uma passagem à mão. Cada deck é um objeto (caixa nativa); o mixer fica no meio.
struct DJConsoleView: View {
    @Environment(AutoMixStore.self) private var autoMix

    var body: some View {
        let console = autoMix.console
        ScrollView {
            VStack(spacing: Tema.medio) {
                HStack(alignment: .top, spacing: Tema.medio) {
                    DeckView(estado: console.deckA, ehA: true)
                    MixerView()
                        .frame(width: 112)
                    DeckView(estado: console.deckB, ehA: false)
                }
                Painel(titulo: nil) {
                    HStack(spacing: Tema.espaco) {
                        Text("A").font(.callout.weight(.semibold)).foregroundStyle(Tema.faixaA)
                        Slider(value: Binding(get: { console.crossfader }, set: { console.crossfader = $0 }), in: -1...1) {
                            Text("Crossfader")
                        }
                        .labelsHidden()
                        Text("B").font(.callout.weight(.semibold)).foregroundStyle(Tema.faixaB)
                        Divider().frame(height: 20)
                        Text("Master").font(Tema.legenda).foregroundStyle(.secondary)
                        Slider(value: Binding(get: { Double(console.masterVolume) }, set: { console.masterVolume = Float($0) }), in: 0...1) {
                            Text("Volume master")
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }
                }
                if let erro = console.lastError {
                    Aviso(texto: erro)
                }
                if console.deckA.fileURL == nil && console.deckB.fileURL == nil {
                    Ajuda("Carregue faixas nos decks pela visão Faixas: selecione uma faixa e use Deck A ou Deck B.")
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(Tema.margem)
        }
    }
}

private struct MixerView: View {
    @Environment(AutoMixStore.self) private var autoMix

    var body: some View {
        let console = autoMix.console
        VStack(spacing: Tema.espaco) {
            Text("Mixer").font(Tema.secao)
            HStack(spacing: Tema.espaco) {
                VStack(spacing: Tema.micro) {
                    MedidorDeNivel(nivel: console.deckA.level).frame(width: 8, height: 150)
                    Text("A").font(Tema.legenda).foregroundStyle(.secondary)
                }
                VStack(spacing: Tema.micro) {
                    MedidorDeNivel(nivel: console.deckB.level).frame(width: 8, height: 150)
                    Text("B").font(Tema.legenda).foregroundStyle(.secondary)
                }
            }
            Button("Sync A → B") { console.syncBPM(sourceIsA: true) }
                .help("Ajusta o BPM do deck B ao do deck A")
            Button("Sync B → A") { console.syncBPM(sourceIsA: false) }
                .help("Ajusta o BPM do deck A ao do deck B")
        }
        .controlSize(.small)
        .padding(.vertical, Tema.espacoPequeno)
    }
}

private struct DeckView: View {
    @Environment(AutoMixStore.self) private var autoMix
    let estado: DJDeckState
    let ehA: Bool

    var body: some View {
        let console = autoMix.console
        let cor = ehA ? Tema.faixaA : Tema.faixaB
        Painel(titulo: "Deck \(estado.label)") {
            Text(estado.fileURL == nil ? "Vazio" : estado.title)
                .font(.callout.weight(.medium)).lineLimit(1)
                .foregroundStyle(estado.fileURL == nil ? .secondary : .primary)
            HStack(alignment: .center, spacing: Tema.medio) {
                PratoDoDeck(rotulo: estado.label, tocando: estado.isPlaying, cor: cor,
                            progresso: estado.durationS > 0 ? estado.playheadS / estado.durationS : 0) { delta in
                    console.nudge(isDeckA: ehA, deltaSeconds: delta)
                }
                VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                    HStack(spacing: Tema.medio) {
                        Metrica(rotulo: "BPM", valor: String(format: "%.1f", estado.effectiveBPM), destaque: true)
                        Metrica(rotulo: "Tom", valor: estado.key, destaque: true)
                    }
                    Text("\(Formato.tempo(estado.playheadS)) / \(Formato.tempo(estado.durationS))")
                        .font(Tema.numeroPequeno).foregroundStyle(.secondary)
                    HStack(spacing: Tema.micro) {
                        Button { console.togglePlay(isDeckA: ehA) } label: {
                            Image(systemName: estado.isPlaying ? "pause.fill" : "play.fill").frame(width: 18)
                        }
                        .help(estado.isPlaying ? "Pausar" : "Tocar")
                        Button("Cue") { console.cue(isDeckA: ehA) }
                            .help("Volta ao ponto de cue")
                        Button("Marcar cue") { console.setCue(isDeckA: ehA) }
                            .help("Marca o ponto de cue na posição atual")
                    }
                    .controlSize(.small)
                    .disabled(estado.fileURL == nil)
                }
            }
            LabeledContent {
                Slider(value: Binding(get: { estado.pitchPercent },
                                      set: { estado.pitchPercent = $0; console.applyPitchAndEQ(isDeckA: ehA) }), in: -12...12)
            } label: {
                Text("Pitch \(String(format: "%+.1f%%", estado.pitchPercent))").font(Tema.numeroPequeno).frame(width: 84, alignment: .leading)
            }
            HStack(spacing: Tema.medio) {
                eq("Graves", Binding(get: { Double(estado.eqLowDB) }, set: { estado.eqLowDB = Float($0); console.applyPitchAndEQ(isDeckA: ehA) }))
                eq("Médios", Binding(get: { Double(estado.eqMidDB) }, set: { estado.eqMidDB = Float($0); console.applyPitchAndEQ(isDeckA: ehA) }))
                eq("Agudos", Binding(get: { Double(estado.eqHighDB) }, set: { estado.eqHighDB = Float($0); console.applyPitchAndEQ(isDeckA: ehA) }))
            }
        }
        .disabled(false)
    }

    private func eq(_ rotulo: String, _ valor: Binding<Double>) -> some View {
        VStack(spacing: 2) {
            Slider(value: valor, in: -24...6) { Text(rotulo) }.labelsHidden().controlSize(.small)
            Text("\(rotulo) \(String(format: "%+.0f", valor.wrappedValue))").font(Tema.numeroPequeno).foregroundStyle(.secondary)
        }
    }
}

/// O prato do deck: um anel com o progresso na cor do deck; arrastar para os lados dá um empurrão no tempo (nudge).
private struct PratoDoDeck: View {
    let rotulo: String
    let tocando: Bool
    let cor: Color
    let progresso: Double
    let aoEmpurrar: (Double) -> Void

    var body: some View {
        ZStack {
            Circle().fill(.quaternary.opacity(0.5))
            Circle().strokeBorder(.separator, lineWidth: 1)
            Circle()
                .trim(from: 0, to: CGFloat(min(1, max(0, progresso))))
                .stroke(cor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(2)
            VStack(spacing: 0) {
                Text(rotulo).font(.title2.weight(.semibold))
                Text(tocando ? "Tocando" : "Parado").font(Tema.legenda).foregroundStyle(.secondary)
            }
        }
        .frame(width: 104, height: 104)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 4).onChanged { g in aoEmpurrar(Double(g.translation.width) * 0.002) })
        .help("Arraste para os lados para empurrar o tempo")
        .accessibilityLabel("Prato do deck \(rotulo)")
    }
}
