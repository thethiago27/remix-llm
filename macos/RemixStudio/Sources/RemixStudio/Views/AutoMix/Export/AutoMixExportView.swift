import AppKit
import RemixCore
import SwiftUI
import UniformTypeIdentifiers

struct AutoMixExportView: View {
    @Environment(AutoMixStore.self) private var store
    @State private var format: AutoMixExportFormat = .wav24

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            HStack {
                Text("Exportar Set & Diagnóstico").font(Tema.titulo)
                Spacer()
                Button("Renderizar Set") { store.renderizarSet() }
                    .disabled(store.isBusy || store.setAtivo?.plan == nil)
                Button("Exportar Arquivo…") { salvarComPainel() }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.setAtivo?.lastRenderRelativePath == nil)
            }

            Cartao(titulo: "Formato de Exportação") {
                Picker("Formato", selection: $format) {
                    ForEach(AutoMixExportFormat.allCases) { fmt in
                        Text(fmt.label).tag(fmt)
                    }
                }
                .pickerStyle(.segmented)
            }

            Cartao(titulo: "Diagnóstico Espectral (Master)") {
                if let set = store.setAtivo, let lufs = set.lastRenderLUFS, let tp = set.lastRenderTruePeakDB {
                    HStack(spacing: 12) {
                        BadgePill(text: String(format: "%.1f LUFS", lufs), color: .green)
                        BadgePill(text: String(format: "%.2f dBTP", tp), color: tp <= -0.8 ? .blue : .orange)
                        BadgePill(text: "\(set.plan?.master.sampleRate ?? 44100) Hz", color: .secondary)
                    }
                    WaveformRGBCanvas(waveform: store.lastWaveformRGB)
                        .frame(height: 90)
                } else {
                    Text("Renderize o set para visualizar loudness, true peak e waveform RGB.").foregroundStyle(.secondary)
                }
            }

            if let plan = store.setAtivo?.plan {
                let offsets = store.setAtivo?.lastRenderTrackOffsetsS ?? []
                let cueText = AutoMixExporter.cueSheetText(plan: plan, offsetsS: offsets, title: store.setAtivo?.nome ?? "AutoMix Set")
                Cartao(titulo: "Tracklist / Cue Sheet") {
                    ScrollView {
                        Text(cueText)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 150)
                }
            }
            Spacer()
        }
        .padding(Tema.margem)
    }

    private func salvarComPainel() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(store.setAtivo?.nome ?? "automix-set").\(format.fileExtension)"
        panel.canCreateDirectories = true
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            Task { await store.exportarSet(para: url, formato: format) }
        }
    }
}
