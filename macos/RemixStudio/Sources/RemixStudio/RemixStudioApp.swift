import AppKit
import RemixCore
import SwiftUI

/// O executável do SwiftPM não vem de um .app: sem isto o processo nasce como "acessório" (sem Dock e sem foco no teclado).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct RemixStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store: AppStore
    @State private var estudio: EstudioStore

    init() {
        let store = AppStore()
        _store = State(initialValue: store)
        _estudio = State(initialValue: EstudioStore(motor: store.motor))  // um motor só: um job do motor por vez no app inteiro
    }

    var body: some Scene {
        WindowGroup("Remix Studio") {
            JanelaPrincipalView()
                .environment(store)
                .environment(estudio)
                .frame(minWidth: 980, minHeight: 640)
        }
        .commands { ComandosDoEstudio(estudio: estudio) }
        Window("Teste A/B", id: JanelaAB.id) {
            ABView()
                .environment(store)
                .frame(minWidth: 760, minHeight: 600)
        }
        .defaultSize(width: 880, height: 700)
        Window("Skills", id: JanelaSkills.id) {
            SkillsView()
                .environment(estudio)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 980, height: 700)
        Settings {
            AjustesView()
                .environment(store)
                .environment(estudio)
        }
        .commands { ComandosDeQualidade() }
    }
}

enum JanelaAB { static let id = "ab" }

struct ComandosDeQualidade: Commands {
    @Environment(\.openWindow) private var abrirJanela

    var body: some Commands {
        CommandMenu("Qualidade") {
            Button("Teste A/B…") { abrirJanela(id: JanelaAB.id) }
                .keyboardShortcut("b", modifiers: [.command, .shift])
        }
        // Ajuda ▸ Skills (tarefa 40.6): o visualizador só de leitura das skills de produção
        CommandGroup(after: .help) {
            Button("Skills…") { abrirJanela(id: JanelaSkills.id) }
        }
    }
}
