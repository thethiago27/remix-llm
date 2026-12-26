import RemixCore
import SwiftUI

/// A área de trabalho de um remix: o preparo à esquerda (um Form agrupado: música, direção, planejador, saída) e a música à direita (a faixa,
/// a forma de onda do remix com o arranjo, a qualidade, a justificativa e a letra). Aberto a partir de uma faixa de um set, ganha a volta para
/// o set e o "Devolver ao set". No modo Editor (⌥⌘E), o lugar dos dois é da timeline, da biblioteca de loops e do mixer.
struct AreaDoRemixView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        let acoes = AcoesDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao)
        let origem = acoes.setDeOrigem
        Group {
            if navegacao.modoDoRemix == .editor {
                AreaDoEditorView()
            } else {
                HStack(spacing: 0) {
                    PreparoDoRemixView()
                        .frame(width: Tema.colunaDePreparo)
                    Divider()
                    ResultadoDoRemixView()
                        .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .navigationTitle(estudio.projeto?.nome ?? "Remix")
        .navigationSubtitle(origem.map { "Do set \($0.nome)" } ?? subtitulo)
        .toolbar { BarraDoRemix(origem: origem) }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            Task { await estudio.abrirMusica(url) }
            return true
        }
    }

    private var subtitulo: String {
        guard let analise = estudio.analise else { return estudio.projeto?.musica == nil ? "Sem música" : "Sem análise" }
        return String(format: "%.0f BPM · %@", analise.bpm, analise.tonalidade.camelot)
    }
}

/// A barra de ferramentas do remix: a volta para o set (se veio de um), o Devolver, as etapas, a exportação e a ação primária, Gerar remix.
private struct BarraDoRemix: ToolbarContent {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao
    let origem: AutoMixSetProject?

    var body: some ToolbarContent {
        let acoes = AcoesDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao)
        let parado = estudio.projeto?.musica == nil || acoes.motorOcupado
        if let origem, navegacao.remixDentroDoSet != nil {
            ToolbarItem(placement: .navigation) {
                Button { navegacao.remixDentroDoSet = nil } label: {
                    Label("Voltar ao set", systemImage: "chevron.left")
                }
                .help("Voltar ao set \(origem.nome)")
            }
        }
        ToolbarItem(placement: .principal) {
            Picker("Modo", selection: Bindable(navegacao).modoDoRemix) {
                ForEach(ModoDoRemix.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Alterna entre o remix e o editor do arranjo (⌥⌘E)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if let origem {
                Button { Task { await acoes.devolverAoSet() } } label: {
                    Label("Devolver ao set", systemImage: "arrow.uturn.backward.circle")
                }
                .labelStyle(.titleAndIcon)
                .help("Põe o remix renderizado no set \(origem.nome), ao lado da faixa original, e volta para o set")
                .disabled(estudio.arquivoDoRemixRenderizado == nil || acoes.motorOcupado)
            }
            Menu {
                Button("Só analisar") { estudio.executar(.analisar) }
                Button("Só planejar") { estudio.executar(.planejar) }
                Button("Renderizar o plano atual") { estudio.executar(.renderizar) }
            } label: {
                Label("Etapas", systemImage: "list.bullet")
            }
            .help("Rodar uma etapa só")
            .disabled(parado)
            Menu {
                MenuDeExportacao()
                if origem == nil {
                    Divider()
                    Menu("Enviar para um set") {
                        ForEach(autoMix.sets) { set in
                            Button(set.nome) { Task { await acoes.enviar(paraSet: set.id) } }
                        }
                        if !autoMix.sets.isEmpty { Divider() }
                        Button("Novo set com este remix") { Task { await acoes.enviar(paraSet: nil) } }
                    }
                    .disabled(estudio.arquivoDoRemixRenderizado == nil)
                }
            } label: {
                Label("Exportar", systemImage: "square.and.arrow.up")
            }
            .help("Exportar o remix, o MIDI, os stems ou mandar para um set")
            .disabled(estudio.projeto == nil)
            Button { estudio.executar(.completo) } label: {
                Label("Gerar remix", systemImage: "wand.and.stars")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .help("Analisa, planeja e renderiza o remix inteiro (⌘R)")
            .disabled(parado)
        }
        ToolbarItem(placement: .primaryAction) { BotaoDoInspetor() }
    }
}

/// A coluna do preparo: tudo o que o próximo "Gerar remix" usa.
struct PreparoDoRemixView: View {
    var body: some View {
        Form {
            SecaoDaMusica()
            SecaoDaDirecao()
            SecaoDoPlanejador()
            SecaoDaSaida()
        }
        .formStyle(.grouped)
    }
}

/// A coluna da música: o que o DJ ouve e decide.
struct ResultadoDoRemixView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        if estudio.projeto?.musica == nil {
            ContentUnavailableView {
                Label("Solte a música aqui", systemImage: "waveform.badge.plus")
            } description: {
                Text("MP3, WAV ou AIFF. A música é copiada para o projeto; a original fica onde está.")
            } actions: {
                Button("Abrir música…") { AcoesDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao).escolherMusica() }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Tema.grande) {
                    CabecalhoDaFaixa()
                    SecaoDaArea("Remix") {
                        if estudio.renderAtual != nil || !estudio.formaDeOnda.isEmpty {
                            Text(estudio.marcos.isEmpty ? "" : "\(estudio.marcos.count) seções · \(Formato.tempo(estudio.duracaoDoRemix))")
                                .font(Tema.numeroPequeno).foregroundStyle(.secondary)
                        }
                    } conteudo: {
                        OndaDoRemixView()
                        AvisoDePlanoAntigo()
                        ArranjoDoRemixView()
                        ResumoDaQualidadeView()
                    }
                    if let renders = estudio.projeto?.renders, renders.count > 1 {
                        SecaoDaArea("Renders") {
                            Text("\(renders.count)").font(Tema.numeroPequeno).foregroundStyle(.secondary)
                        } conteudo: {
                            HistoricoDeRendersView()
                        }
                    }
                    if !estudio.justificativa.isEmpty {
                        SecaoDaArea("Por que este arranjo") {
                            Text(estudio.justificativa)
                                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                                .frame(maxWidth: 680, alignment: .leading)
                        }
                    }
                    if let analise = estudio.analise, !analise.secoes.isEmpty {
                        SecaoDaArea("Estrutura da original") {
                            EstruturaDaOriginal(analise: analise)
                        }
                    }
                    Divider()
                    LetraView()
                }
                .padding(Tema.margem)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// A forma de onda grande do remix, com os marcos das seções e o cursor do transporte; clicar ou arrastar leva o transporte ao ponto. O zoom
/// (até 4×, pelos botões, pela pinça do trackpad ou ⌘+ e ⌘−) abre a onda numa rolagem horizontal (item 4.7 do mapeamento de 22/12).
struct OndaDoRemixView: View {
    @Environment(EstudioStore.self) private var estudio
    @State private var zoom: CGFloat = 1
    @State private var zoomNoInicioDaPinca: CGFloat?
    static let zoomMaximo: CGFloat = 4

    var body: some View {
        let player = estudio.player
        let duracao = estudio.duracaoDoRemix
        // lida fora do `TimelineView`: com ele parado, é esta leitura que redesenha o cursor numa busca
        let duracaoDoPlayer = player.duracao
        if estudio.formaDeOnda.isEmpty {
            VStack(spacing: Tema.micro) {
                Text("O remix aparece aqui depois de renderizado").font(.callout).foregroundStyle(.secondary)
                Text("Gerar remix (⌘R) analisa, planeja e renderiza.").font(Tema.legenda).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 112 + Tema.espacoPequeno * 2)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Tema.raio))
        } else {
            GeometryReader { geo in
                ScrollView(.horizontal, showsIndicators: zoom > 1) {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !player.tocando)) { _ in
                        RegiaoDeOnda(picos: estudio.formaDeOnda,
                                     marcos: duracao > 0 ? estudio.marcos.map { (nome: $0.nome, fracao: $0.inicioS / duracao) } : [],
                                     progresso: player.faixa == .remix && duracaoDoPlayer > 0 ? player.posicao / duracaoDoPlayer : nil) { fracao in
                            if player.faixa != .remix, player.tem(.remix) { player.alternar(para: .remix) }
                            player.posicao = fracao * player.duracao
                        }
                    }
                    .frame(width: max(1, geo.size.width * zoom), height: geo.size.height)
                }
                .scrollDisabled(zoom <= 1)
            }
            .frame(height: 112)
            .padding(.vertical, Tema.espacoPequeno)
            .padding(.horizontal, Tema.espacoPequeno)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Tema.raio))
            .overlay(alignment: .bottomTrailing) { controlesDoZoom.padding(Tema.micro) }
            .gesture(
                MagnifyGesture()
                    .onChanged { gesto in
                        let base = zoomNoInicioDaPinca ?? zoom
                        zoomNoInicioDaPinca = base
                        zoom = min(Self.zoomMaximo, max(1, base * gesto.magnification))
                    }
                    .onEnded { _ in zoomNoInicioDaPinca = nil }
            )
        }
    }

    private var controlesDoZoom: some View {
        HStack(spacing: 0) {
            Button { withAnimation(.snappy) { zoom = max(1, zoom / 2) } } label: { Image(systemName: "minus.magnifyingglass") }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(zoom <= 1)
                .help("Afastar a forma de onda (⌘−)")
            Button { withAnimation(.snappy) { zoom = min(Self.zoomMaximo, zoom * 2) } } label: { Image(systemName: "plus.magnifyingglass") }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(zoom >= Self.zoomMaximo)
                .help("Aproximar a forma de onda (⌘+)")
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(2)
        .background(.regularMaterial, in: Capsule())
    }
}
