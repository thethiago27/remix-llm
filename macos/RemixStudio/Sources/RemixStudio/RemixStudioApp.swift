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
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup("Remix Studio") {
            RaizView()
                .environment(store)
                .frame(minWidth: 520, minHeight: 320)
        }
        Window("Teste A/B", id: JanelaAB.id) {
            ABView()
                .environment(store)
                .frame(minWidth: 760, minHeight: 600)
        }
        .defaultSize(width: 880, height: 700)
        Settings {
            AjustesView()
                .environment(store)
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
    }
}
