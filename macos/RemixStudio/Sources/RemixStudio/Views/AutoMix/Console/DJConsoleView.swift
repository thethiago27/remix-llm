import RemixCore
import SwiftUI

struct JogWheelView: View {
    let label: String
    let isPlaying: Bool
    let progress: Double
    let onNudge: (Double) -> Void

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [.secondary.opacity(0.25), .black.opacity(0.7)], center: .center, startRadius: 8, endRadius: 68))
            Circle()
                .stroke(.white.opacity(0.18), lineWidth: 2)
            Circle()
                .trim(from: 0, to: CGFloat(min(1, max(0, progress))))
                .stroke(label == "A" ? Color.cyan : Color.orange, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text(label).font(.title2.bold())
                Text(isPlaying ? "PLAY" : "CUE").font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
        }
        .frame(width: 120, height: 120)
        .gesture(DragGesture(minimumDistance: 4).onChanged { g in
            onNudge(Double(g.translation.width) * 0.002)
        })
    }
}

struct DJConsoleView: View {
    @Environment(AutoMixStore.self) private var store

    var body: some View {
        let console = store.console
        VStack(spacing: Tema.espaco) {
            Text("Console DJ Dual-Deck").font(Tema.titulo).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Tema.espaco) {
                deckCard(state: console.deckA, isA: true, color: .cyan)
                VStack(spacing: 12) {
                    Text("MIXER").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        VUMeterView(level: console.deckA.level, label: "A").frame(width: 18, height: 140)
                        VUMeterView(level: console.deckB.level, label: "B").frame(width: 18, height: 140)
                    }
                    Button("SYNC A→B") { console.syncBPM(sourceIsA: true) }.font(.caption)
                    Button("SYNC B→A") { console.syncBPM(sourceIsA: false) }.font(.caption)
                }
                .padding()
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Tema.raio))
                deckCard(state: console.deckB, isA: false, color: .orange)
            }

            Cartao(titulo: "Crossfader & Master") {
                HStack {
                    Text("A").font(.caption.bold()).foregroundStyle(.cyan)
                    Slider(value: Binding(get: { console.crossfader }, set: { console.crossfader = $0 }), in: -1...1)
                    Text("B").font(.caption.bold()).foregroundStyle(.orange)
                    Divider().frame(height: 20)
                    Text("Master").font(.caption).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { Double(console.masterVolume) }, set: { console.masterVolume = Float($0) }), in: 0...1)
                        .frame(width: 120)
                }
            }
            if let err = console.lastError {
                Text(err).font(.caption).foregroundStyle(.red)
            }
            Spacer()
        }
        .padding(Tema.margem)
    }

    private func deckCard(state: DJDeckState, isA: Bool, color: Color) -> some View {
        Cartao(titulo: "Deck \(state.label) · \(state.title)") {
            HStack(spacing: 16) {
                JogWheelView(
                    label: state.label,
                    isPlaying: state.isPlaying,
                    progress: state.durationS > 0 ? state.playheadS / state.durationS : 0
                ) { delta in
                    store.console.nudge(isDeckA: isA, deltaSeconds: delta)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        BadgePill(text: String(format: "%.1f BPM", state.effectiveBPM), color: color)
                        BadgePill(text: state.key, color: .purple)
                    }
                    HStack {
                        Button { store.console.togglePlay(isDeckA: isA) } label: {
                            Label(state.isPlaying ? "Pausar" : "Play", systemImage: state.isPlaying ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        Button("CUE") { store.console.cue(isDeckA: isA) }
                        Button("Set CUE") { store.console.setCue(isDeckA: isA) }
                    }
                    Slider(value: Binding(
                        get: { state.pitchPercent },
                        set: { state.pitchPercent = $0; store.console.applyPitchAndEQ(isDeckA: isA) }
                    ), in: -12...12) { Text("Pitch") }
                    Text(String(format: "Pitch: %+.1f%% · %.1fs / %.1fs", state.pitchPercent, state.playheadS, state.durationS))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 16) {
                eqSlider("Low", value: Binding(get: { Double(state.eqLowDB) }, set: { state.eqLowDB = Float($0); store.console.applyPitchAndEQ(isDeckA: isA) }))
                eqSlider("Mid", value: Binding(get: { Double(state.eqMidDB) }, set: { state.eqMidDB = Float($0); store.console.applyPitchAndEQ(isDeckA: isA) }))
                eqSlider("High", value: Binding(get: { Double(state.eqHighDB) }, set: { state.eqHighDB = Float($0); store.console.applyPitchAndEQ(isDeckA: isA) }))
            }
        }
    }

    private func eqSlider(_ label: String, value: Binding<Double>) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Slider(value: value, in: -24...6)
            Text(String(format: "%+.0f dB", value.wrappedValue)).font(.caption2.monospacedDigit())
        }
    }
}
