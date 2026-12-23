import AppKit
import RemixCore
import SwiftUI

/// O menu de exportação do remix aberto (barra de ferramentas e Arquivo ▸ Exportar).
struct MenuDeExportacao: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        Button("Remix em WAV…") { estudio.exportar(.remix) }
        Button("Remix para DJ (WAV + Rekordbox)…") { estudio.exportarParaDJ() }
            .help("O WAV com BPM e tom nas tags e um XML do Rekordbox com a grade e um cue em cada seção")
        Button("MIDI…") { estudio.exportar(.midi) }
        Button("Stems do remix…") { estudio.exportar(.stems) }
        Button("Dolby Atmos (ADM BWF)…") { estudio.exportar(.atmos) }
        Divider()
        Button("Plano em JSON…") { estudio.exportar(.plano) }
    }
}

/// O menu de exportação do set aberto: o arquivo do set em cada formato e a tracklist.
struct MenuDeExportacaoDoSet: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        let acoes = AcoesDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao)
        let semRender = autoMix.setAtivo?.lastRenderRelativePath == nil
        ForEach(AutoMixExportFormat.allCases) { formato in
            Button("Set em \(formato.label)…") { acoes.exportarSet(formato) }.disabled(semRender)
        }
        Divider()
        Button("Copiar a tracklist") {
            guard let set = autoMix.setAtivo, let plan = set.plan else { return }
            let texto = AutoMixExporter.cueSheetText(plan: plan, offsetsS: set.lastRenderTrackOffsetsS ?? [], title: set.nome)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(texto, forType: .string)
            autoMix.statusText = "Tracklist copiada."
        }
        .disabled(autoMix.setAtivo?.plan == nil)
    }
}

/// Os comandos da barra de menus. Cada item age no contexto que está na tela (o remix ou o set), nunca num projeto escondido.
struct ComandosDoEstudio: Commands {
    let estudio: EstudioStore
    let autoMix: AutoMixStore
    let navegacao: NavegacaoDoEstudio

    private var acoes: AcoesDoEstudio { AcoesDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao) }
    private var noRemix: Bool { navegacao.contexto == .remix && estudio.projeto != nil }
    private var noSet: Bool { navegacao.contexto == .set && autoMix.setAtivo != nil }
    private var tocando: Bool { noSet ? autoMix.player.isPlaying : estudio.player.tocando }

    private func irParaSecao(proxima: Bool) {
        let player = estudio.player
        guard let inicio = AtalhosDoTransporte.inicioDaSecao(proxima: proxima, posicao: player.posicao, inicios: estudio.marcos.map(\.inicioS))
        else { return }
        player.posicao = inicio
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Novo remix") { Task { await acoes.novoRemix() } }
                .keyboardShortcut("n")
            Button("Novo set") { Task { await acoes.novoSet() } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("Abrir música…") { acoes.escolherMusica() }
                .keyboardShortcut("o")
                .disabled(!noRemix)
            Button("Remixar várias músicas…") { acoes.remixarEmLote() }
                .disabled(estudio.lote != nil)
            Button("Importar faixas no set…") { acoes.importarFaixasNoSet() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(!noSet)
            Divider()
            if noSet {
                Menu("Exportar") {
                    MenuDeExportacaoDoSet().environment(estudio).environment(autoMix).environment(navegacao)
                }
            } else {
                Menu("Exportar") { MenuDeExportacao().environment(estudio) }
                    .disabled(!noRemix)
            }
        }
        CommandMenu("Projeto") {
            let parado = acoes.motorOcupado
            if noSet {
                Button("Analisar as faixas") { autoMix.analisarBiblioteca() }
                    .disabled(parado || (autoMix.setAtivo?.library.isEmpty ?? true))
                Button("Montar o set") { autoMix.planejarSet() }
                    .keyboardShortcut("r")
                    .disabled(parado || autoMix.analyses.isEmpty)
                Button("Renderizar o set") { autoMix.renderizarSet() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(parado || autoMix.setAtivo?.plan == nil)
                Button("Revisar com IA") {
                    autoMix.revisarComIA()
                    navegacao.mostrarNoInspetor(.revisor)
                }
                .disabled(parado || autoMix.setAtivo?.plan == nil)
            } else {
                Button("Gerar remix completo") { estudio.executar(.completo) }
                    .keyboardShortcut("r")
                    .disabled(!noRemix || parado)
                Button("Só analisar") { estudio.executar(.analisar) }.disabled(!noRemix || parado)
                Button("Só planejar") { estudio.executar(.planejar) }.disabled(!noRemix || parado)
                Button("Renderizar") { estudio.executar(.renderizar) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(!noRemix || parado)
            }
            Divider()
            Button("Cancelar") { AtividadeDoEstudio(estudio: estudio, autoMix: autoMix).cancelar() }
                .keyboardShortcut(".")
                .disabled(!parado)
        }
        CommandMenu("Reprodução") {
            // Espaço, ← e → (e ⇧← e ⇧→) ficam com o monitor de teclado da janela (`AtalhosDoTransporte`): como tecla de menu, roubariam os
            // espaços e as setas dos campos de texto
            let player = estudio.player
            let temRemix = noRemix && player.duracao > 0
            let temSet = noSet && autoMix.player.durationS > 0
            Button(tocando ? "Pausar  (Espaço)" : "Tocar  (Espaço)") {
                if noSet { autoMix.player.togglePlay() } else { player.alternarTocar() }
            }
            .disabled(!temRemix && !temSet)
            Button(player.faixa == .remix ? "Ouvir a original" : "Ouvir o remix") { player.alternarFaixa() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!temRemix || !player.tem(.remix) || !player.tem(.original))
            Divider()
            Button("Voltar 5 segundos  (←)") {
                if noSet { autoMix.player.seek(to: max(0, autoMix.player.playheadS - 5)) } else { player.avancar(-5) }
            }
            .disabled(!temRemix && !temSet)
            Button("Avançar 5 segundos  (→)") {
                if noSet { autoMix.player.seek(to: min(autoMix.player.durationS, autoMix.player.playheadS + 5)) } else { player.avancar(5) }
            }
            .disabled(!temRemix && !temSet)
            Divider()
            Button("Seção anterior  (⇧←)") { irParaSecao(proxima: false) }
                .disabled(!temRemix || estudio.marcos.isEmpty || player.faixa != .remix)
            Button("Próxima seção  (⇧→)") { irParaSecao(proxima: true) }
                .disabled(!temRemix || estudio.marcos.isEmpty || player.faixa != .remix)
        }
        CommandGroup(after: .sidebar) {
            Button(navegacao.inspetorAberto ? "Ocultar inspetor" : "Mostrar inspetor") { navegacao.inspetorAberto.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(navegacao.contexto == .nenhum)
            if noSet {
                Divider()
                ForEach(Array(AutoMixTab.allCases.enumerated()), id: \.element) { i, aba in
                    Button(aba.rawValue) { autoMix.activeTab = aba }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
            }
        }
    }
}
