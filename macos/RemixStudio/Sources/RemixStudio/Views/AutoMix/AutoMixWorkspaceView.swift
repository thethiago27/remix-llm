import RemixCore
import SwiftUI

struct AutoMixWorkspaceView: View {
    @Environment(AutoMixStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            // Barra de abas do workspace AutoMix
            HStack(spacing: 6) {
                ForEach(AutoMixTab.allCases) { tab in
                    Button {
                        store.activeTab = tab
                    } label: {
                        Label(tab.rawValue, systemImage: tab.systemImage)
                            .font(.callout.weight(store.activeTab == tab ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(store.activeTab == tab ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if store.isBusy {
                    ProgressView(value: store.progress).frame(width: 90)
                    Button("Cancelar", role: .cancel) { store.cancelarTarefa() }.font(.caption)
                }
            }
            .padding(.horizontal, Tema.margem)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            // Conteúdo da aba ativa
            Group {
                switch store.activeTab {
                case .library: AutoMixLibraryView()
                case .mix: AutoMixMixView()
                case .console: DJConsoleView()
                case .camelot: CamelotWheelView()
                case .fxLab: FxLabView()
                case .roteiro: RoteiroDoSetView()
                case .export: AutoMixExportView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Dock inferior de transporte
            HStack(spacing: 12) {
                Button { store.player.togglePlay() } label: {
                    Image(systemName: store.player.isPlaying ? "pause.fill" : "play.fill")
                }
                .disabled(store.player.currentURL == nil)
                Button { store.player.isLooping.toggle() } label: {
                    Image(systemName: "repeat")
                        .foregroundStyle(store.player.isLooping ? Color.accentColor : .secondary)
                }
                .buttonStyle(.borderless)

                Text(AutoMixExporter.formatTimestamp(store.player.playheadS))
                    .font(.caption.monospacedDigit())
                    .frame(width: 44, alignment: .trailing)

                Slider(
                    value: Binding(
                        get: { store.player.playheadS },
                        set: { store.player.seek(to: $0) }
                    ),
                    in: 0...max(0.1, store.player.durationS)
                )
                .disabled(store.player.durationS <= 0)

                Text(AutoMixExporter.formatTimestamp(store.player.durationS))
                    .font(.caption.monospacedDigit())
                    .frame(width: 44, alignment: .leading)

                VUMeterView(level: max(store.player.levelL, store.player.levelR))
                    .frame(width: 10, height: 24)

                Text(store.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 260, alignment: .trailing)
            }
            .padding(.horizontal, Tema.margem)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .navigationTitle(store.setAtivo?.nome ?? "AutoMix Set")
    }
}
