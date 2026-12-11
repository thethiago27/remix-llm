import AppKit
import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Barra de ferramentas: Gerar remix completo, Só analisar, Só planejar, Renderizar, Cancelar e Exportar.
struct BarraDeFerramentas: ToolbarContent {
    @Environment(EstudioStore.self) private var estudio

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            let semProjeto = estudio.projeto == nil
            Button { estudio.executar(.completo) } label: { Label("Gerar remix completo", systemImage: "wand.and.stars") }
                .help("Gerar remix completo (⌘R)").disabled(semProjeto || estudio.ocupado)
            Button { estudio.executar(.analisar) } label: { Label("Só analisar", systemImage: "waveform.badge.magnifyingglass") }
                .help("Só analisar").disabled(semProjeto || estudio.ocupado)
            Button { estudio.executar(.planejar) } label: { Label("Só planejar", systemImage: "list.bullet.rectangle") }
                .help("Só planejar").disabled(semProjeto || estudio.ocupado)
            Button { estudio.executar(.renderizar) } label: { Label("Renderizar", systemImage: "play.rectangle") }
                .help("Renderizar (⌘⇧R)").disabled(semProjeto || estudio.ocupado)
            Button(role: .cancel) { estudio.cancelar() } label: { Label("Cancelar", systemImage: "stop.circle") }
                .help("Cancelar (⌘.)").disabled(!estudio.ocupado)
            Menu {
                MenuDeExportacao()
            } label: {
                Label("Exportar", systemImage: "square.and.arrow.up")
            }
            .disabled(semProjeto)
        }
    }
}

struct MenuDeExportacao: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        Button("Remix WAV…") { estudio.exportarRemix() }
        Button("MIDI…") { estudio.exportarMIDI() }
        Button("Plano JSON…") { estudio.exportarPlano() }
        Button("Stems do remix…") { estudio.exportarStemsDoRemix() }
        Button("Dolby Atmos (ADM BWF)…") { estudio.exportarAtmos() }
    }
}

/// Menu Remix e Arquivo ▸ Abrir música… (os atalhos da GUI web viram atalhos do macOS).
struct ComandosDoEstudio: Commands {
    let estudio: EstudioStore

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Abrir música…") { abrirMusica() }
                .keyboardShortcut("o")
                .disabled(estudio.projeto == nil)
            Menu("Exportar") { MenuDeExportacao().environment(estudio) }
                .disabled(estudio.projeto == nil)
        }
        CommandMenu("Remix") {
            let parado = estudio.projeto == nil || estudio.ocupado
            Button("Gerar remix completo") { estudio.executar(.completo) }.keyboardShortcut("r").disabled(parado)
            Button("Só analisar") { estudio.executar(.analisar) }.disabled(parado)
            Button("Só planejar") { estudio.executar(.planejar) }.disabled(parado)
            Button("Renderizar") { estudio.executar(.renderizar) }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(parado)
            Divider()
            Button("Cancelar") { estudio.cancelar() }.keyboardShortcut(".").disabled(!estudio.ocupado)
        }
    }

    private func abrirMusica() {
        let painel = NSOpenPanel()
        painel.allowedContentTypes = [.audio]
        painel.allowsMultipleSelection = false
        guard painel.runModal() == .OK, let url = painel.url else { return }
        Task { await estudio.abrirMusica(url) }
    }
}
