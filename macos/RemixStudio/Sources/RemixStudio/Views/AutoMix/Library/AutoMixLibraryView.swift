import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Set ▸ Faixas: o preparo do set à esquerda (quem monta, a direção, as regras, a análise) e a biblioteca à direita, numa tabela com o que a
/// análise mediu. Daqui uma faixa vai para um deck, toca no transporte ou vira remix sem sair do set.
struct FaixasDoSetView: View {
    var body: some View {
        HStack(spacing: 0) {
            PreparoDoSetView()
                .frame(width: Tema.colunaDePreparo)
            Divider()
            TabelaDeFaixasView()
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// O preparo do set: tudo o que o próximo "Montar set" e a próxima análise usam. Fica guardado no set.
struct PreparoDoSetView: View {
    @Environment(AutoMixStore.self) private var autoMix

    var body: some View {
        @Bindable var autoMix = autoMix
        Form {
            Section {
                PlanejadorDoSetView()
                TextField("Direção", text: $autoMix.direcao, prompt: Text("Ex.: começar calmo e terminar no pico"), axis: .vertical)
                    .lineLimit(2...5)
            } header: {
                Text("Quem monta")
            }
            Section {
                Picker("Arco de energia", selection: $autoMix.opcoesDoSet.energyArc) {
                    ForEach(EnergyArc.allCases, id: \.self) { Text($0.rotulo).tag($0) }
                }
                Picker("Modo", selection: $autoMix.opcoesDoSet.mixMode) {
                    ForEach(MixMode.allCases, id: \.self) { Text($0.rotulo).tag($0) }
                }
                Picker("Criatividade", selection: $autoMix.opcoesDoSet.creativity) {
                    ForEach(CreativityLevel.allCases, id: \.self) { Text($0.rotulo).tag($0) }
                }
                Toggle("Usar stems quando houver", isOn: $autoMix.opcoesDoSet.useStems)
                Toggle("Permitir loops", isOn: $autoMix.opcoesDoSet.allowLoops)
                Toggle("Permitir cortes internos", isOn: $autoMix.opcoesDoSet.allowCuts)
                Toggle("Permitir mashups vocais", isOn: $autoMix.opcoesDoSet.allowMashups)
            } header: {
                Text("Regras do set base")
            } footer: {
                Ajuda("As regras montam o set base; o modelo escolhido o refaz com as ferramentas de DJ.")
            }
            Section {
                Toggle(isOn: $autoMix.opcoesDoSet.allowRemixes) {
                    Text("Deixar o modelo criar remixes")
                    Text("Ele decide quando uma faixa precisa de um remix, escreve o pedido ou o plano e o põe no set")
                }
            } header: {
                Text("Remixes")
            } footer: {
                Ajuda("Não há limite de quantidade: cada remix leva minutos e gasta a chave ou a assinatura do modelo. A faixa original fica na biblioteca, e cada remix vira um projeto que você pode abrir. Só vale com um modelo montando o set.")
            }
            SecaoDosAjudantes()
            Section {
                Toggle(isOn: $autoMix.separarStems) {
                    Text("Separar stems na análise")
                    Text("Voz, baixo e bateria entram na análise e nas transições com stems")
                }
                Picker("Separador", selection: $autoMix.separador) {
                    Text("HTDemucs nativo").tag(TipoDeSeparador.demucsNativo)
                    Text("HTDemucs CoreML").tag(TipoDeSeparador.demucsCoreML)
                    Text("HTDemucs + RoFormer").tag(TipoDeSeparador.demucsCoreMLPro)
                }
                .disabled(!autoMix.separarStems && !autoMix.opcoesDoSet.allowRemixes)
            } header: {
                Text("Análise")
            } footer: {
                Ajuda("Sem separar, só entram os stems que já estão no cache (de um remix da mesma música). Os remixes do modelo usam o mesmo separador.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Os ajudantes da montagem: a chave e, durante e depois dela, quem trabalhou, em quê e quanto gastou.
struct SecaoDosAjudantes: View {
    @Environment(AutoMixStore.self) private var autoMix

    var body: some View {
        @Bindable var autoMix = autoMix
        Section {
            Toggle(isOn: $autoMix.opcoesDoSet.allowHelpers) {
                Text("Deixar o modelo chamar ajudantes")
                Text("Outras sessões do mesmo modelo planejam remixes, comparam transições e conferem a Direção")
            }
            .disabled(autoMix.isBusy)
            ForEach(autoMix.ajudantes?.ajudantes ?? []) { linha($0) }
        } header: {
            HStack {
                Text("Ajudantes")
                Spacer()
                if let e = autoMix.ajudantes, !e.ajudantes.isEmpty {
                    Text("\(e.chamadas) de \(e.limite) chamadas").font(Tema.legenda).foregroundStyle(.secondary)
                }
            }
        } footer: {
            Ajuda("Gastam mais chamadas da chave ou da assinatura; o limite fica em Ajustes ▸ Qualidade. Só valem em Montar set, com um modelo escolhido.")
        }
    }

    private func linha(_ a: RetratoDoAjudante) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(a.papel.rotulo)
                Text(a.tarefa).font(Tema.legenda).foregroundStyle(.secondary).lineLimit(2)
                Text(situacao(a)).font(Tema.legenda).foregroundStyle(a.estado == .falhou ? .red : .secondary).lineLimit(2).help(a.etapa)
            }
            Spacer()
            if a.estado == .rodando {
                Button("Cancelar este ajudante", systemImage: "xmark.circle") { autoMix.cancelarAjudante(a.id) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Cancelar este ajudante")
            }
        }
    }

    private func situacao(_ a: RetratoDoAjudante) -> String {
        switch a.estado {
        case .rodando: a.etapa.isEmpty ? "Trabalhando…" : a.etapa
        case .pronto: "Pronto"
        case .aplicado: "Pronto, aplicado no set"
        case .falhou: "Falhou: \(a.etapa)"
        case .cancelado: "Cancelado"
        }
    }
}

/// A biblioteca do set numa tabela ordenável, com a barra de ações da faixa selecionada embaixo.
struct TabelaDeFaixasView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao
    @Environment(\.undoManager) private var desfazer
    @State private var selecao: Set<AutoMixLibraryItem.ID> = []
    @State private var ordem = [KeyPathComparator(\AutoMixLibraryItem.addedAt)]

    var body: some View {
        let itens = (autoMix.setAtivo?.library ?? []).sorted(using: ordem)
        VStack(spacing: 0) {
            if itens.isEmpty {
                ContentUnavailableView {
                    Label("Sem faixas no set", systemImage: "music.note.list")
                } description: {
                    Text("Solte arquivos WAV, AIFF, M4A ou MP3 aqui, ou mande um remix pronto para cá pelo menu Exportar do remix.")
                } actions: {
                    Button("Importar faixas…") { acoes.importarFaixasNoSet() }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                Table(itens, selection: $selecao, sortOrder: $ordem) {
                    TableColumn("Faixa", value: \.filename) { item in
                        VStack(alignment: .leading, spacing: 1) {
                            Text((item.filename as NSString).deletingPathExtension).lineLimit(1)
                            if let origem = item.origem(em: estudio.projetos) {
                                Text("Remix de \(origem)").font(Tema.legenda).foregroundStyle(.secondary).lineLimit(1)
                                    .help(item.remixBrief.map { "O pedido do modelo: \($0)" } ?? "")
                            }
                        }
                    }
                    .width(min: 160, ideal: 260)
                    TableColumn("BPM", value: \.bpmParaOrdem) { item in
                        Text(Formato.bpm(item.bpm)).font(Tema.numero).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 52, ideal: 60, max: 80)
                    TableColumn("Tom", value: \.tomParaOrdem) { item in
                        Text(item.key ?? "–").font(Tema.numero)
                    }
                    .width(min: 40, ideal: 48, max: 64)
                    TableColumn("LUFS", value: \.lufsParaOrdem) { item in
                        Text(Formato.numero(item.lufs, 1)).font(Tema.numero).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 48, ideal: 56, max: 72)
                    TableColumn("Duração", value: \.duracaoParaOrdem) { item in
                        Text(item.durationS.map(Formato.tempo) ?? "–").font(Tema.numero).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(min: 56, ideal: 64, max: 80)
                    TableColumn("Estado") { item in
                        if autoMix.analyses[item.id] != nil || item.analysisRelativePath != nil {
                            Estado(tipo: .ok, texto: "Analisada")
                        } else {
                            Estado(tipo: .pendente, texto: "Pendente")
                        }
                    }
                    .width(min: 80, ideal: 92)
                }
                .contextMenu(forSelectionType: AutoMixLibraryItem.ID.self) { ids in
                    if let item = unica(ids) {
                        Button("Tocar") { tocar(item) }
                        Button("Remixar esta faixa") { remixar(item) }
                        if item.remixOf != nil, let projeto = item.sourceRemixID.flatMap(UUID.init(uuidString:)) {
                            Button("Abrir o projeto deste remix") { abrirProjeto(projeto) }
                                .disabled(!estudio.projetos.contains { $0.id == projeto })
                        }
                        Divider()
                        Button("Carregar no deck A") { carregar(item, noDeckA: true) }
                        Button("Carregar no deck B") { carregar(item, noDeckA: false) }
                        Divider()
                    }
                    if !ids.isEmpty {
                        Button(ids.count == 1 ? "Remover do set" : "Remover \(ids.count) faixas do set", role: .destructive) { remover(ids) }
                            .disabled(autoMix.isBusy)
                    }
                } primaryAction: { ids in
                    if let item = unica(ids) { tocar(item) }
                }
                .onDeleteCommand { remover(selecao) }
                Divider()
                barraDeAcoes
            }
        }
    }

    private var acoes: AcoesDoEstudio { AcoesDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao) }

    /// As ações da faixa selecionada, à vista (o menu de contexto e o duplo clique fazem o mesmo).
    private var barraDeAcoes: some View {
        let item = unica(selecao)
        return HStack(spacing: Tema.espacoPequeno) {
            Group {
                Button { if let item { tocar(item) } } label: { Label("Tocar", systemImage: "play.fill") }
                Button { if let item { remixar(item) } } label: { Label("Remixar faixa", systemImage: "wand.and.stars") }
                    .help("Abre um remix desta faixa aqui mesmo; quando renderizar, Devolver ao set põe o remix ao lado da original")
                Divider().frame(height: 16)
                Button("Deck A") { if let item { carregar(item, noDeckA: true) } }
                Button("Deck B") { if let item { carregar(item, noDeckA: false) } }
            }
            .disabled(item == nil)
            Divider().frame(height: 16)
            Button { remover(selecao) } label: { Label("Remover", systemImage: "trash") }
                .help("Tira do set as faixas selecionadas (⌫). Os arquivos copiados vão para o Lixo, e ⌘Z traz de volta")
                .disabled(selecao.isEmpty || autoMix.isBusy)
            Spacer()
            Text(item.map { ($0.filename as NSString).deletingPathExtension }
                ?? (selecao.isEmpty ? "Selecione uma faixa" : "\(selecao.count) faixas selecionadas"))
                .font(Tema.legenda).foregroundStyle(.secondary).lineLimit(1)
        }
        .controlSize(.small)
        .padding(.horizontal, Tema.espaco)
        .padding(.vertical, Tema.espacoPequeno)
        .background(.bar)
    }

    /// A faixa, quando há exatamente uma escolhida: tocar, remixar e carregar num deck valem para uma só.
    private func unica(_ ids: Set<AutoMixLibraryItem.ID>) -> AutoMixLibraryItem? {
        guard ids.count == 1 else { return nil }
        return autoMix.setAtivo?.library.first { ids.contains($0.id) }
    }

    /// Tira as faixas do set e registra o Desfazer, que devolve os arquivos, a biblioteca e o set montado.
    private func remover(_ ids: Set<AutoMixLibraryItem.ID>) {
        guard let set = autoMix.setAtivo?.id, !ids.isEmpty else { return }
        Task {
            guard let removidas = await autoMix.removerFaixas(ids) else { return }
            selecao.subtract(ids)
            desfazer?.registerUndo(withTarget: autoMix) { autoMix in
                Task { @MainActor in await autoMix.devolverFaixas(removidas, em: set) }
            }
            desfazer?.setActionName(removidas.itens.count == 1 ? "Remover faixa" : "Remover faixas")
        }
    }

    private func url(_ item: AutoMixLibraryItem) -> URL? {
        guard let set = autoMix.setAtivo else { return nil }
        return autoMix.repositorio.pasta(de: set.id).appending(path: item.relativePath)
    }

    private func tocar(_ item: AutoMixLibraryItem) {
        guard let url = url(item) else { return }
        autoMix.player.load(url: url, autoPlay: true)
    }

    private func remixar(_ item: AutoMixLibraryItem) {
        guard let set = autoMix.setAtivo else { return }
        autoMix.player.pause()
        Task { await acoes.remixar(item, doSet: set) }
    }

    private func abrirProjeto(_ id: Projeto.ID) {
        autoMix.player.pause()
        Task {
            await estudio.abrir(id)
            navegacao.remixDentroDoSet = id
        }
    }

    private func carregar(_ item: AutoMixLibraryItem, noDeckA: Bool) {
        guard let url = url(item) else { return }
        autoMix.console.load(url: url, onto: noDeckA, bpm: item.bpm ?? 120, key: item.key ?? "8A")
        autoMix.activeTab = .console
    }
}

extension EnergyArc {
    var rotulo: String {
        switch self {
        case .warmupPeakCooldown: "Aquece, pico e esfria"
        case .ascending: "Sempre subindo"
        case .clubPeak: "Pico de pista"
        case .chill: "Tranquilo"
        case .keepOrder: "Manter a ordem"
        }
    }
}

extension MixMode {
    var rotulo: String {
        switch self {
        case .full: "Faixas inteiras"
        case .club: "Pista"
        case .quickMix: "Mix rápido"
        case .festival: "Festival"
        }
    }
}

extension CreativityLevel {
    var rotulo: String {
        switch self {
        case .subtle: "Sutil"
        case .club: "Pista"
        case .festival: "Festival"
        }
    }
}

extension TransitionStyle {
    /// O nome de pista (os DJs falam assim), sem o sublinhado do JSON.
    var rotulo: String { rawValue.replacingOccurrences(of: "_", with: " ").capitalizedPrimeiraLetra }
}

extension EffectKind {
    var rotulo: String { rawValue.replacingOccurrences(of: "_", with: " ").capitalizedPrimeiraLetra }
}

extension String {
    var capitalizedPrimeiraLetra: String { prefix(1).uppercased() + dropFirst() }
}

extension AutoMixLibraryItem {
    var bpmParaOrdem: Double { bpm ?? 0 }
    var tomParaOrdem: String { key ?? "" }
    var lufsParaOrdem: Double { lufs ?? -100 }
    var duracaoParaOrdem: Double { durationS ?? 0 }
}
