import RemixCore
import SwiftUI

/// A área de trabalho de um set: as visões no seletor da barra de ferramentas (Faixas, Mix, Harmonia, Decks, FX, ⌘1 a ⌘5) e as ações do set
/// à direita, com Montar set como ação primária. Um remix aberto a partir de uma faixa aparece no lugar, com a volta para cá
/// (`AreaDeTrabalhoView`).
struct AreaDoSetView: View {
    @Environment(AutoMixStore.self) private var autoMix

    var body: some View {
        Group {
            switch autoMix.activeTab {
            case .library: FaixasDoSetView()
            case .mix: MixDoSetView()
            case .camelot: CamelotWheelView()
            case .console: DJConsoleView()
            case .fxLab: FxLabView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(autoMix.setAtivo?.nome ?? "Set")
        .navigationSubtitle(subtitulo)
        .toolbar { BarraDoSet() }
        .dropDestination(for: URL.self) { urls, _ in
            let arquivos = urls.filter(\.isFileURL)
            guard !arquivos.isEmpty else { return false }
            Task { await autoMix.importarAudios(arquivos) }
            return true
        }
    }

    private var subtitulo: String {
        guard let set = autoMix.setAtivo else { return "" }
        let n = set.library.count
        let analisadas = set.library.filter { autoMix.analyses[$0.id] != nil }.count
        var partes = [n == 1 ? "1 faixa" : "\(n) faixas"]
        if n > 0 { partes.append("\(analisadas) analisada\(analisadas == 1 ? "" : "s")") }
        if let plano = set.plan { partes.append("montado com \(plano.transitions.count) transições") }
        return partes.joined(separator: " · ")
    }
}

private struct BarraDoSet: ToolbarContent {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some ToolbarContent {
        @Bindable var autoMix = autoMix
        let acoes = AcoesDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao)
        let ocupado = acoes.motorOcupado
        ToolbarItem(placement: .principal) {
            Picker("Visão", selection: $autoMix.activeTab) {
                ForEach(AutoMixTab.allCases) { aba in
                    Label(aba.rawValue, systemImage: aba.systemImage).tag(aba)
                }
            }
            .pickerStyle(.segmented)
            .labelStyle(.titleOnly)
            .help("Faixas, Mix, Harmonia, Decks e FX (⌘1 a ⌘5)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { acoes.importarFaixasNoSet() } label: {
                Label("Importar faixas", systemImage: "plus")
            }
            .help("Importar faixas no set (⇧⌘I) ou soltar arquivos na janela")
            Button { autoMix.analisarBiblioteca() } label: {
                Label("Analisar", systemImage: "waveform.badge.magnifyingglass")
            }
            .help("Analisar as faixas: BPM, tom, loudness, estrutura e, se ligado, stems")
            .disabled(ocupado || (autoMix.setAtivo?.library.isEmpty ?? true))
            Button { autoMix.renderizarSet() } label: {
                Label("Renderizar", systemImage: "square.and.arrow.down.on.square")
            }
            .help("Renderizar o set para ouvir no transporte (⇧⌘R)")
            .disabled(ocupado || autoMix.setAtivo?.plan == nil)
            Menu {
                MenuDeExportacaoDoSet()
            } label: {
                Label("Exportar", systemImage: "square.and.arrow.up")
            }
            .help("Exportar o set renderizado ou copiar a tracklist")
            Button { autoMix.planejarSet() } label: {
                Label("Montar set", systemImage: "sparkles")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .help("Monta a ordem, as transições e os cues com \(autoMix.planejador.rotulo) (⌘R)")
            .disabled(ocupado || autoMix.analyses.isEmpty)
        }
        ToolbarItem(placement: .primaryAction) { BotaoDoInspetor() }
    }
}
