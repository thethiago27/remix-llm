import AppKit
import RemixCore
import SwiftUI

/// Ferramenta de desenvolvimento: com `REMIX_CAPTURA=<pasta>`, o app passa pelos estados principais da janela e grava um PNG de cada um, pelo
/// próprio processo (não precisa da permissão de Gravação de Tela). Usar junto com `REMIX_ESTUDIO_RAIZ`, para não tocar nos dados de verdade.
/// `REMIX_CAPTURA_APARENCIA=escuro` ou `claro` força a aparência; `REMIX_CAPTURA_FLUXO=1` também abre o remix de uma faixa do set. Nada aqui roda um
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
        if let aparencia = ambiente["REMIX_CAPTURA_APARENCIA"] { NSApp.appearance = NSAppearance(named: aparencia == "escuro" ? .darkAqua : .aqua) }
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
            await capturarEditor(sufixo)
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

    /// O modo Editor: vazio de conversa, com a seção e um loop escolhidos, o plano, o chat com uma proposta e a prévia de uma seção tocando (sem
    /// som: a escuta fica muda na captura). A conversa é de exemplo e só é gravada num estúdio à parte.
    private func capturarEditor(_ sufixo: String) async {
        if ambiente["REMIX_ESTUDIO_RAIZ"] != nil, let pasta = estudio.pastaDoProjeto {
            // o chat vazio, sem seção escolhida: é como o editor abre da primeira vez
            try? FileManager.default.removeItem(at: pasta.appendingPathComponent(ConversaDoEditor.arquivo))
            navegacao.modoDoRemix = .editor
            await esperar(3)
            capturar("05-editor-aberto\(sufixo)")
            janela?.setContentSize(NSSize(width: 1040, height: 712))
            await esperar(1)
            capturar("05-editor-minimo\(sufixo)")
            janela?.setContentSize(NSSize(width: 1440, height: 900))
            navegacao.modoDoRemix = .remix
            await esperar(0.5)
            navegacao.editor?.desligar()
            navegacao.editor = nil
        }
        if ambiente["REMIX_ESTUDIO_RAIZ"] != nil { gravarConversaDeExemplo() }
        let relogio = ContinuousClock(), abriu = relogio.now
        navegacao.modoDoRemix = .editor
        await esperar(3)
        guard let editor = navegacao.editor else { return }
        let preparo = Task {
            for _ in 0..<1200 where !editor.aoVivo.pronta { await esperar(0.05) }
            return relogio.now - abriu
        }
        let bloco = editor.blocos.first
        editor.escolher(secao: bloco?.secao ?? editor.documento.secoes.first?.indice, loop: bloco?.id)
        for (nome, aba) in [("05-editor-chat", AbaDoInspetor.chat), ("06-editor-secao", .secao), ("07-editor-plano", .plano)] {
            navegacao.mostrarNoInspetor(aba)
            await esperar(1.5)
            capturar("\(nome)\(sufixo)")
        }
        editor.ouvirASecaoEscolhida()
        for _ in 0..<60 where !editor.escuta.tocando && editor.mensagem == nil { await esperar(0.5) }
        await esperar(1)
        capturar("08-editor-previa\(sufixo)")
        await capturarAoVivo(editor, preparo: await preparo.value, sufixo)
        navegacao.modoDoRemix = .remix
        navegacao.inspetorAberto = false
        await esperar(1)
    }

    /// A escuta ao vivo: espera ficar pronta e edita com o som tocando. O `ao-vivo.txt` diz quanto cada edição levou para entrar na partitura, em
    /// que estado a escuta passou e se a posição seguiu andando.
    private func capturarAoVivo(_ editor: EditorDoRemix, preparo: Duration, _ sufixo: String) async {
        guard ambiente["REMIX_ESTUDIO_RAIZ"] != nil else { return }
        // as edições guardadas por uma captura anterior deixariam o editor só para leitura
        if editor.guarda.oferecendo { editor.descartarEdicoes() }
        var linhas: [String] = []
        func anotar(_ texto: String) {
            linhas.append(texto + "\n")
            try? linhas.joined().write(to: pasta.appendingPathComponent("ao-vivo.txt"), atomically: true, encoding: .utf8)
        }
        anotar("abrir o editor: a escuta ao vivo ficou pronta em \(preparo)")
        let relogio = ContinuousClock()
        func esperarAssentar(_ nome: String) async {
            let inicio = relogio.now
            var (vistos, parou) = ([editor.aoVivo.estado], false)
            for _ in 0..<1200 where editor.aoVivo.estado != .pronta || !(editor.aoVivo.assentada) {
                if case .falhou = editor.aoVivo.estado { break }
                await esperar(0.05)
                if vistos.last != editor.aoVivo.estado { vistos.append(editor.aoVivo.estado) }
                if editor.escuta.fonte == .aoVivo, !editor.escuta.tocando { parou = true }
            }
            anotar("\(nome): assentou em \(relogio.now - inicio), por \(vistos.map { "\($0)" }.joined(separator: " → "))\(parou ? "; O SOM PAROU" : "")")
        }
        await esperarAssentar("antes de editar")
        editor.escuta.pausar()
        editor.escolherFonte(.aoVivo)
        editor.escuta.repetirSecao = false
        editor.escuta.buscar(editor.escuta.duracao / 3)
        editor.escuta.tocar()
        await esperar(1)
        capturar("09-editor-ao-vivo\(sufixo)")
        guard editor.escuta.tocando, let secao = editor.documento.secoes.dropFirst().first, let fonte = secao.objeto["fonte"],
              let outra = editor.documento.secoes.compactMap({ $0.objeto["fonte"] }).first(where: { $0 != fonte }) else { return }
        var edicoes: [(String, OperacaoDoPlano)] = [
            ("volume da harmonia", .volumeDoCanal(secao: secao.indice, .harmonia, 0.5)), ("mover a seção", .moverSecao(secao.indice, para: 0)),
            ("trocar a fonte", .campoDaSecao(0, .fonte, outra)),
        ]
        if let bloco = editor.blocos.first { edicoes.insert(("volume do loop", .volumeDoLoop(secao: bloco.secao, loop: bloco.loop, 0.5)), at: 0) }
        for (nome, operacao) in edicoes {
            let antes = editor.escuta.posicao
            let tempo = relogio.measure { editor.aplicar(operacao) }
            anotar("\(nome): na partitura em \(tempo), com \(editor.aoVivo.pendentes) seções para o motor")
            await esperar(0.3)
            anotar("\(nome): a posição foi de \(antes) para \(editor.escuta.posicao)")
            if nome == "trocar a fonte" { capturar("10-editor-refazendo\(sufixo)") }
            await esperarAssentar(nome)
        }
        // com o som parado, trocar de fonte e editar não pode mexer na cabeça de leitura
        editor.escuta.pausar()
        editor.escolherFonte(.remix)
        editor.escuta.buscar(20)
        editor.escolherFonte(.aoVivo)
        let parada = editor.escuta.posicao
        editor.aplicar(.volumeDoCanal(secao: nil, .voz, 0.8))
        anotar("parado: a posição era \(parada) e ficou em \(editor.escuta.posicao)")
        if let motivo = editor.motivoDeSoLeitura ?? editor.escuta.erro { anotar("ERRO: \(motivo)") }
    }

    private func gravarConversaDeExemplo() {
        guard let pasta = estudio.pastaDoProjeto else { return }
        let plano = estudio.textoDoPlano
        let documento = DocumentoDoPlano(texto: plano)
        let loops = GestosDaTimeline.blocos(documento.secoes).map(\.recurso)
        guard let secao = documento.secoes.first,
              let editado = try? EdicaoDoPlano.aplicar([.volumeDoCanal(secao: secao.indice, .voz, 1.2)], em: plano) else { return }
        var conversa = ConversaDoEditor()
        conversa.anexar(MensagemDaConversa(autor: .usuario, texto: "Quais loops já tocam no remix? E suba um pouco a voz na \(secao.nome)."))
        conversa.anexar(MensagemDaConversa(autor: .assistente, texto: "Estes são os loops do plano. Na **\(secao.nome)**, proponho a voz 1,6 dB acima.",
                                           proposta: PropostaDoEditor(base: PropostaDoEditor.impressao(plano), plano: editado.texto,
                                                                      mudancas: ["\(secao.nome): voz a +1,6 dB"], avisos: [], secoesTocadas: [secao.indice]),
                                           loops: Array(loops.prefix(3)), modelo: "exemplo"))
        try? conversa.gravar(pastaDoProjeto: pasta)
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
        anotarEstouro(nome, em: conteudo)
        guard let rep = alvo.bitmapImageRepForCachingDisplay(in: alvo.bounds) else { return }
        alvo.cacheDisplay(in: alvo.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: pasta.appendingPathComponent("\(nome).png"))
    }

    /// Uma divisão maior que a janela quer dizer que algum conteúdo pediu mais espaço do que há, e as pontas saem cortadas: vai para o
    /// `estouros.txt`, que só existe quando há algum.
    private func anotarEstouro(_ nome: String, em conteudo: NSView) {
        func divisoes(_ vista: NSView) -> [NSSplitView] { (vista as? NSSplitView).map { [$0] } ?? vista.subviews.flatMap(divisoes) }
        let limite = conteudo.bounds.size
        let maiores = divisoes(conteudo).map(\.frame.size).filter { $0.width > limite.width + 1 || $0.height > limite.height + 1 }
        guard !maiores.isEmpty else { return }
        let arquivo = pasta.appendingPathComponent("estouros.txt")
        let antes = (try? String(contentsOf: arquivo, encoding: .utf8)) ?? ""
        let linhas = maiores.map { "\(nome): \(Int($0.width))x\(Int($0.height)) numa janela de \(Int(limite.width))x\(Int(limite.height))\n" }
        try? (antes + linhas.joined()).write(to: arquivo, atomically: true, encoding: .utf8)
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
