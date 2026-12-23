import AppKit
import RemixCore
import SwiftUI

/// Os atalhos de transporte da janela principal (item 4.1 do mapeamento de 22/12), como no Logic e no Música:
/// - Espaço toca e pausa;
/// - ← e → andam 5 segundos;
/// - ⇧← e ⇧→ pulam para a seção anterior ou para a seguinte do remix.
///
/// Num item de menu, uma tecla sem modificador rouba os espaços e as setas dos campos de texto (o pedido, a direção). Por isso um monitor local
/// de teclado trata as teclas, e só quando a janela principal está na frente, sem folha aberta, e o foco não está num campo de texto.
@MainActor
final class AtalhosDoTransporte {
    enum Comando: Equatable {
        case tocarOuPausar
        case andar(segundos: Double)
        case secao(proxima: Bool)
    }

    private var monitor: Any?
    weak var janela: NSWindow?

    /// Instala o monitor (uma vez). `executar` devolve se tratou o comando; o que não tratou segue para a janela.
    func instalar(_ executar: @escaping @MainActor (Comando) -> Bool) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] evento in
            guard let self, let comando = self.comando(de: evento) else { return evento }
            return executar(comando) ? nil : evento
        }
    }

    func remover() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func comando(de evento: NSEvent) -> Comando? {
        guard let janela, evento.window === janela, janela.isKeyWindow, janela.attachedSheet == nil else { return nil }
        // num campo de texto (o editor de campo é um NSText), as teclas são do texto
        if janela.firstResponder is NSText { return nil }
        let modificadores = evento.modifierFlags.intersection([.command, .option, .control, .shift])
        switch evento.keyCode {
        case 49 where modificadores.isEmpty: return .tocarOuPausar          // espaço
        case 123 where modificadores.isEmpty: return .andar(segundos: -5)   // ←
        case 124 where modificadores.isEmpty: return .andar(segundos: 5)    // →
        case 123 where modificadores == .shift: return .secao(proxima: false)
        case 124 where modificadores == .shift: return .secao(proxima: true)
        default: return nil
        }
    }

    /// O início da seção anterior ou da seguinte a `posicao`, entre os inícios dos marcos (em segundos). Perto do começo de uma seção (menos
    /// de 1 s), "anterior" vai para a de antes, como o voltar de faixa de um player.
    static func inicioDaSecao(proxima: Bool, posicao: Double, inicios: [Double]) -> Double? {
        PicosDoRender.inicioDaSecao(proxima: proxima, posicao: posicao, inicios: inicios)
    }
}

/// Entrega a `NSWindow` que hospeda a view (para o monitor de teclado saber qual é a janela principal).
struct AcessoAJanela: NSViewRepresentable {
    let aoEncontrar: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { if let janela = view.window { aoEncontrar(janela) } }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let janela = nsView.window { aoEncontrar(janela) }
    }
}
