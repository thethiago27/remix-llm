import AppKit
@preconcurrency import UserNotifications

/// O aviso de que um job longo terminou enquanto o usuário estava em outro app (item 3.5 do mapeamento de 22/12): o ícone pula no Dock, ganha
/// um selo até o app voltar para a frente e, quando o app roda de um bundle, sai também uma notificação do sistema. O executável do
/// `swift run` não tem bundle, e lá o `UNUserNotificationCenter` derruba o processo: por isso a notificação só vem com o bundle.
@MainActor
enum AvisoDeFimDeJob {
    private static var observando = false
    private static var pendentes = 0

    static func avisar(titulo: String, corpo: String) {
        guard !NSApp.isActive else { return }
        observarAVolta()
        pendentes += 1
        NSApp.dockTile.badgeLabel = "\(pendentes)"
        NSApp.requestUserAttention(.informationalRequest)
        guard Bundle.main.bundleIdentifier != nil else { return }
        let centro = UNUserNotificationCenter.current()
        centro.requestAuthorization(options: [.alert, .sound]) { permitido, _ in
            guard permitido else { return }
            let conteudo = UNMutableNotificationContent()
            conteudo.title = titulo
            conteudo.body = corpo
            conteudo.sound = .default
            centro.add(UNNotificationRequest(identifier: UUID().uuidString, content: conteudo, trigger: nil))
        }
    }

    /// Com o app na frente de novo, o selo some.
    private static func observarAVolta() {
        guard !observando else { return }
        observando = true
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                pendentes = 0
                NSApp.dockTile.badgeLabel = nil
            }
        }
    }
}
