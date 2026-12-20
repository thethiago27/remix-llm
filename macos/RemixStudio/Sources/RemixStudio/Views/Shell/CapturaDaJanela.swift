import AppKit
import RemixCore
import SwiftUI

/// Ferramenta de desenvolvimento: com `REMIX_CAPTURA=<pasta>`, o app passa pelos estados principais da janela e grava um PNG de cada um, pelo
/// próprio processo (não precisa da permissão de Gravação de Tela). Usar junto com `REMIX_ESTUDIO_RAIZ`, para não tocar nos dados de verdade.
/// `REMIX_CAPTURA_APARENCIA=escuro` força o modo escuro; `REMIX_CAPTURA_FLUXO=1` também abre o remix de uma faixa do set. Nada aqui roda um
/// planejador nem um job do motor.
@MainActor
struct CapturaDaJanela {
    let estudio: EstudioStore
    let autoMix: AutoMixStore
    let navegacao: NavegacaoDoEstudio
    let pasta: URL

    private var ambiente: [String: String] { ProcessInfo.processInfo.environment }

    func rodar() async {
        try? FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        if ambiente["REMIX_CAPTURA_APARENCIA"] == "escuro" { NSApp.appearance = NSAppearance(named: .darkAqua) }
        let sufixo = ambiente["REMIX_CAPTURA_APARENCIA"] == "escuro" ? "-escuro" : ""
        await esperar(2.5)
        janela?.setContentSize(NSSize(width: 1440, height: 900))
        await esperar(0.8)
        navegacao.selecao = nil
        await esperar(1)
        capturar("01-inicio\(sufixo)")

        if let projeto = estudio.projetos.first(where: { navegacao.vinculos.vinculo(de: $0.id) == nil }) ?? estudio.projetos.first {
            navegacao.selecao = .remix(projeto.id)
            await esperar(2.5)
            capturar("02-remix\(sufixo)")
            navegacao.mostrarNoInspetor(.plano)
            await esperar(1.2)
            capturar("03-remix-inspetor-plano\(sufixo)")
            navegacao.mostrarNoInspetor(.qualidade)
            await esperar(1.2)
            capturar("04-remix-inspetor-qualidade\(sufixo)")
            navegacao.inspetorAberto = false
        }

        if let set = autoMix.sets.first(where: { !$0.library.isEmpty }) ?? autoMix.sets.first {
            navegacao.selecao = .set(set.id)
            await esperar(2.5)
            for (i, aba) in AutoMixTab.allCases.enumerated() {
                autoMix.activeTab = aba
                await esperar(1.2)
                capturar("1\(i)-set-\(aba.rawValue.lowercased())\(sufixo)")
            }
            autoMix.activeTab = .mix
            navegacao.mostrarNoInspetor(.master)
            await esperar(1.2)
            capturar("16-set-inspetor-master\(sufixo)")
            navegacao.inspetorAberto = false
            autoMix.activeTab = .library

            capturarBarraLateral("17-barra-lateral\(sufixo)")

            if ambiente["REMIX_CAPTURA_FLUXO"] == "1", let item = autoMix.setAtivo?.library.first, let ativo = autoMix.setAtivo {
                await AcoesDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao).remixar(item, doSet: ativo)
                await esperar(2.5)
                capturar("20-fluxo-remix-dentro-do-set\(sufixo)")
                capturarBarraLateral("21-barra-lateral-com-vinculo\(sufixo)")
                navegacao.remixDentroDoSet = nil
                await esperar(1)
            }
        }
        NSApp.terminate(nil)
    }

    private var janela: NSWindow? {
        NSApp.windows.filter { $0.isVisible && $0.contentView != nil && $0.title != "Teste A/B" && $0.title != "Skills" }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    private func esperar(_ segundos: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(segundos * 1000)))
    }

    /// Grava a moldura inteira da janela (barra de título e de ferramentas incluídas).
    private func capturar(_ nome: String) {
        guard let janela, let conteudo = janela.contentView else { return }
        let alvo = conteudo.superview ?? conteudo
        achatarVidro(alvo)
        alvo.layoutSubtreeIfNeeded()
        alvo.display()
        guard let rep = alvo.bitmapImageRepForCachingDisplay(in: alvo.bounds) else { return }
        alvo.cacheDisplay(in: alvo.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: pasta.appendingPathComponent("\(nome).png"))
    }

    /// A barra lateral numa janela comum, só com a lista: dentro da divisão da janela principal ela é vidro do sistema e não sai na captura.
    private func capturarBarraLateral(_ nome: String) {
        let lista = ListaLateralView()
            .listStyle(.inset)
            .environment(estudio).environment(autoMix).environment(navegacao)
            .frame(width: 260, height: 560)
        let janelaAvulsa = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        janelaAvulsa.appearance = NSApp.effectiveAppearance
        janelaAvulsa.contentView = NSHostingView(rootView: lista)
        janelaAvulsa.orderFront(nil)
        defer { janelaAvulsa.orderOut(nil) }
        guard let alvo = janelaAvulsa.contentView else { return }
        alvo.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        guard let rep = alvo.bitmapImageRepForCachingDisplay(in: alvo.bounds) else { return }
        alvo.cacheDisplay(in: alvo.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: pasta.appendingPathComponent("\(nome).png"))
    }

    /// Na captura, o vidro (NSVisualEffectView) da barra lateral e da barra de ferramentas vira um fundo comum dentro da janela: o vidro de
    /// verdade é composto pelo servidor de janelas e sai em branco numa captura feita de dentro do processo, levando junto o texto vibrante.
    private func achatarVidro(_ vista: NSView) {
        if let vidro = vista as? NSVisualEffectView {
            vidro.blendingMode = .withinWindow
            vidro.material = .windowBackground
            vidro.state = .active
        }
        vista.subviews.forEach(achatarVidro)
    }
}
