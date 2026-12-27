import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// A janela principal: um estúdio com dois tipos de projeto. A lista de fontes à esquerda (Remixes e Sets); a área de trabalho do projeto no
/// centro, com a barra de ferramentas do contexto; um transporte só embaixo; o inspetor técnico à direita (⌥⌘I), fechado por padrão.
struct JanelaPrincipalView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao
    @Environment(\.openWindow) private var abrirJanela
    @State private var atalhos = AtalhosDoTransporte()

    var body: some View {
        NavigationSplitView {
            ListaLateralView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            AreaDeTrabalhoView()
        }
        .onChange(of: navegacao.selecao) { anterior, nova in
            switch nova {
            case let .remix(id):
                navegacao.remixDentroDoSet = nil
                if estudio.projeto?.id != id { Task { await estudio.abrir(id) } }
            case let .set(id):
                if case .set(let antes) = anterior, antes != id { navegacao.remixDentroDoSet = nil }
                if case .remix = anterior { navegacao.remixDentroDoSet = nil }
                if autoMix.setAtivo?.id != id { Task { await autoMix.abrirSet(id) } }
            case nil:
                navegacao.remixDentroDoSet = nil
            }
        }
        .onChange(of: navegacao.contexto) { anterior, _ in
            // um transporte só: o player do contexto que saiu de cena para de tocar
            if anterior == .remix { estudio.player.pausar() }
            if anterior == .set, autoMix.player.isPlaying { autoMix.player.pause() }
        }
        .onChange(of: estudio.projeto?.id) { _, novo in
            guard let novo, navegacao.remixDentroDoSet == nil else { return }
            switch navegacao.selecao {
            case .remix(let atual) where atual != novo: navegacao.selecao = .remix(novo)
            case nil: navegacao.selecao = .remix(novo)
            default: break
            }
        }
        .onChange(of: autoMix.setAtivo?.id) { _, novo in
            guard let novo else { return }
            if case .set(let atual) = navegacao.selecao, atual == novo { return }
            if case .remix = navegacao.selecao, navegacao.remixDentroDoSet == nil, estudio.projeto != nil {
                // `enviar(paraSet:)` de um remix solto cria o set sem tirar o usuário do remix
                return
            }
            navegacao.selecao = .set(novo)
        }
        .modifier(LigacaoDoEditor())
        .background(AcessoAJanela { atalhos.janela = $0 })
        .onAppear { atalhos.instalar { executar($0) } }
        .onDisappear { atalhos.remover() }
        .task {
            await estudio.recarregar()
            await autoMix.recarregarSets()
            if CommandLine.arguments.contains("--abrir-ab") { abrirJanela(id: JanelaAB.id) }
            if let pasta = ProcessInfo.processInfo.environment["REMIX_CAPTURA"] {
                await CapturaDaJanela(estudio: estudio, autoMix: autoMix, navegacao: navegacao, pasta: URL(fileURLWithPath: pasta)).rodar()
            }
        }
        .confirmationDialog(GerenciadorDePesos.perguntaDoDownload,
                            isPresented: Binding(get: { estudio.pedidoDosPesos != nil }, set: { if !$0 { estudio.pedidoDosPesos = nil } })) {
            Button("Baixar") { estudio.confirmarDownloadDosPesos() }
        } message: {
            Text("A separação nativa precisa deles uma vez. Depois tudo roda sem rede. Sem baixar, use stems prontos (Música ▸ Stems prontos).")
        }
        .confirmationDialog("Usar o seu Claude Code como planejador?",
                            isPresented: Binding(get: { estudio.pedidoDoAvisoDoClaude != nil }, set: { if !$0 { estudio.pedidoDoAvisoDoClaude = nil } })) {
            Button("Usar o Claude") { estudio.confirmarAvisoDoClaude() }
        } message: {
            Text(AjustesDaQualidade.avisoDoClaude)
        }
        .confirmationDialog("Usar o seu Codex como planejador?",
                            isPresented: Binding(get: { estudio.pedidoDoAvisoDoCodex != nil }, set: { if !$0 { estudio.pedidoDoAvisoDoCodex = nil } })) {
            Button("Usar o GPT") { estudio.confirmarAvisoDoCodex() }
        } message: {
            Text(AjustesDaQualidade.avisoDoCodex)
        }
        .alert("Remix", isPresented: Binding(get: { estudio.mensagem != nil }, set: { if !$0 { estudio.mensagem = nil } })) {
            Button("OK") { estudio.mensagem = nil }
        } message: {
            Text(estudio.mensagem ?? "")
        }
        .alert("Set", isPresented: Binding(get: { autoMix.mensagem != nil }, set: { if !$0 { autoMix.mensagem = nil } })) {
            Button("OK") { autoMix.mensagem = nil }
        } message: {
            Text(autoMix.mensagem ?? "")
        }
    }
}

extension JanelaPrincipalView {
    /// Um atalho de transporte no player do contexto da janela; devolve se havia o que tocar.
    private func executar(_ comando: AtalhosDoTransporte.Comando) -> Bool {
        switch navegacao.contexto {
        case .remix where navegacao.noEditor:
            guard let editor = navegacao.editor, editor.escuta.material != nil else { return false }
            switch comando {
            case .tocarOuPausar: editor.escuta.alternarTocar()
            case .andar(let segundos): editor.escuta.buscar(editor.escuta.posicao + segundos)
            case .secao(let proxima): return editor.irParaSecao(proxima: proxima)
            }
            return true
        case .remix:
            let player = estudio.player
            guard player.duracao > 0 else { return false }
            switch comando {
            case .tocarOuPausar: player.alternarTocar()
            case .andar(let segundos): player.avancar(segundos)
            case .secao(let proxima):
                guard player.faixa == .remix,
                      let inicio = AtalhosDoTransporte.inicioDaSecao(proxima: proxima, posicao: player.posicao,
                                                                     inicios: estudio.marcos.map(\.inicioS)) else { return false }
                player.posicao = inicio
            }
            return true
        case .set:
            let player = autoMix.player
            guard player.durationS > 0 else { return false }
            switch comando {
            case .tocarOuPausar: player.togglePlay()
            case .andar(let segundos): player.seek(to: min(player.durationS, max(0, player.playheadS + segundos)))
            case .secao: return false
            }
            return true
        case .nenhum:
            return false
        }
    }
}

/// A coluna de detalhe: a área do contexto, o transporte embaixo e o inspetor à direita.
struct AreaDeTrabalhoView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        @Bindable var navegacao = navegacao
        // o transporte fica embaixo numa pilha, não como inset: HSplitView e Table não repassam a área segura e o fim deles ficaria sob a barra
        VStack(spacing: 0) {
            Group {
                switch navegacao.contexto {
                case .remix where estudio.projeto != nil:
                    AreaDoRemixView()
                case .set where autoMix.setAtivo != nil:
                    AreaDoSetView()
                default:
                    EstadoInicialView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            TransporteView()
        }
        .inspector(isPresented: $navegacao.inspetorAberto) {
            InspetorView()
                .inspectorColumnWidth(min: Tema.inspetor.min, ideal: Tema.inspetor.ideal, max: Tema.inspetor.max)
        }
    }
}

/// O botão do inspetor, sempre o último da barra (como no Xcode e no Logic). Cada contexto o põe no fim do seu grupo de ações.
struct BotaoDoInspetor: View {
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        Button { navegacao.inspetorAberto.toggle() } label: {
            Label("Inspetor", systemImage: "sidebar.right")
        }
        .help(navegacao.inspetorAberto ? "Ocultar o inspetor (⌥⌘I)" : "Mostrar o inspetor (⌥⌘I)")
    }
}

/// Nada aberto: o que dá para começar, e soltar uma música aqui já cria o remix.
struct EstadoInicialView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        let acoes = AcoesDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao)
        ContentUnavailableView {
            Label("Comece um remix ou um set", systemImage: "waveform")
        } description: {
            Text("Um remix transforma uma faixa num estilo novo, com a voz original intacta. Um set encadeia várias faixas com transições. "
                 + "Solte uma música aqui para começar um remix, ou várias para começar um set.")
        } actions: {
            HStack {
                Button("Novo remix") { Task { await acoes.novoRemix() } }
                    .buttonStyle(.borderedProminent)
                Button("Novo set") { Task { await acoes.novoSet() } }
            }
            Button("Gerar a música de teste") { Task { await acoes.musicaDeTeste() } }
                .buttonStyle(.link)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.contains(where: \.isFileURL) else { return false }
            Task { _ = await acoes.soltar(urls) }
            return true
        }
    }
}

/// A lista de fontes: os remixes e os sets, com o "+" do rodapé para criar.
struct ListaLateralView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao
    @State private var renomeando: Projeto?
    @State private var renomeandoSet: AutoMixSetProject?
    @State private var novoNome = ""
    @State private var apagando: Projeto?
    @State private var apagandoSet: AutoMixSetProject?
    @Environment(\.undoManager) private var desfazer
    /// Busca e ordem da lista (item 4.5 do mapeamento de 22/12).
    @State private var busca = ""
    @AppStorage("lateral.ordem") private var ordem = OrdemDaLista.recentes

    var body: some View {
        @Bindable var navegacao = navegacao
        let acoes = AcoesDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao)
        List(selection: $navegacao.selecao) {
            Section("Remixes") {
                let projetos = projetosVisiveis
                if projetos.isEmpty {
                    Text(busca.isEmpty ? "Nenhum remix" : "Nenhum remix com “\(busca)”").foregroundStyle(.tertiary).selectionDisabled()
                }
                ForEach(projetos) { projeto in
                    LinhaLateral(titulo: projeto.nome, subtitulo: subtitulo(de: projeto), simbolo: "waveform",
                                 ocupado: estudio.ocupado(projeto.id))
                        .tag(SelecaoLateral.remix(projeto.id))
                        .contextMenu {
                            Button("Renomear…") { novoNome = projeto.nome; renomeando = projeto }
                            Button("Mostrar no Finder") { estudio.revelarNoFinder(projeto.id) }
                            Divider()
                            Button("Apagar…", role: .destructive) { apagando = projeto }
                        }
                }
            }
            Section("Sets") {
                let sets = setsVisiveis
                if sets.isEmpty {
                    Text(busca.isEmpty ? "Nenhum set" : "Nenhum set com “\(busca)”").foregroundStyle(.tertiary).selectionDisabled()
                }
                ForEach(sets) { set in
                    LinhaLateral(titulo: set.nome, subtitulo: subtitulo(de: set), simbolo: "square.stack.3d.up")
                        .tag(SelecaoLateral.set(set.id))
                        .contextMenu {
                            Button("Renomear…") { novoNome = set.nome; renomeandoSet = set }
                            Divider()
                            Button("Apagar…", role: .destructive) { apagandoSet = set }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $busca, placement: .sidebar, prompt: "Buscar")
        .dropDestination(for: URL.self) { urls, _ in
            // uma música começa um remix; várias, um set (item 4.5 do mapeamento de 22/12)
            guard urls.contains(where: \.isFileURL) else { return false }
            Task { _ = await acoes.soltar(urls) }
            return true
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Menu {
                    Button("Novo remix") { Task { await acoes.novoRemix() } }
                    Button("Novo set") { Task { await acoes.novoSet() } }
                    Button("Remixar várias músicas…") { acoes.remixarEmLote() }.disabled(estudio.lote != nil)
                    Divider()
                    Button("Gerar a música de teste") { Task { await acoes.musicaDeTeste() } }
                } label: {
                    Label("Novo", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Novo remix (⌘N) ou novo set (⇧⌘N)")
                Spacer()
                if let lote = estudio.lote {
                    // item 3.2 do mapeamento de 22/12: o lote roda em segundo plano, um remix de cada vez
                    Label("Lote \(lote.feitos) de \(lote.total)", systemImage: "square.stack")
                        .font(Tema.legenda).foregroundStyle(.secondary)
                        .help("Remixes do lote prontos")
                }
                Menu {
                    Picker("Ordenar por", selection: $ordem) {
                        ForEach(OrdemDaLista.allCases, id: \.self) { Text($0.rotulo).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Ordenar", systemImage: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .labelStyle(.iconOnly)
                .fixedSize()
                .help("Ordenar a lista")
            }
            .padding(.horizontal, Tema.espaco)
            .padding(.vertical, Tema.espacoPequeno)
        }
        .alert("Renomear remix", isPresented: Binding(get: { renomeando != nil }, set: { if !$0 { renomeando = nil } })) {
            TextField("Nome", text: $novoNome)
            Button("Renomear") { if let p = renomeando { Task { await estudio.renomear(p.id, para: novoNome) } } }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("Renomear set", isPresented: Binding(get: { renomeandoSet != nil }, set: { if !$0 { renomeandoSet = nil } })) {
            TextField("Nome", text: $novoNome)
            Button("Renomear") { if let s = renomeandoSet { Task { await autoMix.renomearSet(s.id, para: novoNome) } } }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog("Apagar “\(apagando?.nome ?? "")”?", isPresented: Binding(get: { apagando != nil }, set: { if !$0 { apagando = nil } })) {
            Button("Apagar remix", role: .destructive) {
                if let p = apagando { apagar(p) }
            }
        } message: {
            Text("A pasta do projeto (música copiada, stems, planos e renders) vai para o Lixo. Editar ▸ Desfazer (⌘Z) traz de volta.")
        }
        .confirmationDialog("Apagar set “\(apagandoSet?.nome ?? "")”?", isPresented: Binding(get: { apagandoSet != nil }, set: { if !$0 { apagandoSet = nil } })) {
            Button("Apagar set", role: .destructive) {
                if let s = apagandoSet { apagar(s) }
            }
        } message: {
            Text("Os áudios copiados, análises, revisões e renders deste set vão para o Lixo. Editar ▸ Desfazer (⌘Z) traz de volta.")
        }
    }

    /// Manda o remix para o Lixo e registra o Desfazer, que devolve a pasta e o vínculo com o set (item 4.6 do mapeamento de 22/12).
    private func apagar(_ projeto: Projeto) {
        let vinculo = navegacao.vinculos.vinculo(de: projeto.id)
        navegacao.vinculos.esquecer(projeto: projeto.id)
        Task {
            guard let noLixo = await estudio.apagar(projeto.id) else {
                if let vinculo { navegacao.vinculos.vincular(projeto.id, a: vinculo) }
                return
            }
            desfazer?.registerUndo(withTarget: estudio) { estudio in
                Task { @MainActor in
                    await estudio.restaurar(projeto.id, de: noLixo)
                    if let vinculo { navegacao.vinculos.vincular(projeto.id, a: vinculo) }
                }
            }
            desfazer?.setActionName("Apagar remix")
        }
    }

    /// Manda o set para o Lixo e registra o Desfazer. Os vínculos dos remixes com o set não voltam: eles só servem ao "Devolver ao set".
    private func apagar(_ set: AutoMixSetProject) {
        navegacao.vinculos.esquecer(set: set.id)
        Task {
            guard let noLixo = await autoMix.apagarSet(set.id) else { return }
            desfazer?.registerUndo(withTarget: autoMix) { autoMix in
                Task { @MainActor in await autoMix.restaurarSet(set.id, de: noLixo) }
            }
            desfazer?.setActionName("Apagar set")
        }
    }

    /// Os remixes que casam com a busca (no nome, no arquivo da música ou no tom), na ordem escolhida.
    private var projetosVisiveis: [Projeto] {
        let filtrados = estudio.projetos.filter { projeto in
            casa(projeto.nome) || casa(projeto.musica?.arquivo ?? "") || casa(projeto.resumo?.camelot ?? "")
        }
        switch ordem {
        case .recentes: return filtrados.sorted { $0.atualizadoEm > $1.atualizadoEm }
        case .nome: return filtrados.sorted { $0.nome.localizedStandardCompare($1.nome) == .orderedAscending }
        case .criacao: return filtrados.sorted { $0.criadoEm > $1.criadoEm }
        case .bpm: return filtrados.sorted { ($0.resumo?.bpm ?? .infinity) < ($1.resumo?.bpm ?? .infinity) }
        }
    }

    private var setsVisiveis: [AutoMixSetProject] {
        let filtrados = autoMix.sets.filter { casa($0.nome) }
        switch ordem {
        case .nome: return filtrados.sorted { $0.nome.localizedStandardCompare($1.nome) == .orderedAscending }
        default: return filtrados
        }
    }

    private func casa(_ texto: String) -> Bool {
        let termo = busca.trimmingCharacters(in: .whitespaces)
        return termo.isEmpty || texto.localizedStandardContains(termo)
    }

    private func subtitulo(de projeto: Projeto) -> String {
        if let v = navegacao.vinculos.vinculo(de: projeto.id), let set = autoMix.sets.first(where: { $0.id == v.setID }) {
            return projeto.resumo.map { "Do set \(set.nome) · \($0.rotulo)" } ?? "Do set \(set.nome)"
        }
        if let resumo = projeto.resumo { return resumo.rotulo }
        // o nome do arquivo como gente escreve: sem extensão e sem os sublinhados que alguns downloads põem no lugar dos espaços
        return projeto.musica.map {
            URL(fileURLWithPath: $0.arquivo).deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ")
        } ?? "Sem música"
    }

    private func subtitulo(de set: AutoMixSetProject) -> String {
        let n = set.library.count
        let faixas = n == 1 ? "1 faixa" : "\(n) faixas"
        return set.plan == nil ? faixas : "\(faixas) · montado"
    }
}

/// A ordem da lista lateral (item 4.5 do mapeamento de 22/12). Os sets só seguem a ordem por nome; nas outras, ficam na ordem do disco.
enum OrdemDaLista: String, CaseIterable {
    case recentes, nome, criacao, bpm

    var rotulo: String {
        switch self {
        case .recentes: "Editados por último"
        case .nome: "Nome"
        case .criacao: "Criados por último"
        case .bpm: "BPM"
        }
    }
}

private struct LinhaLateral: View {
    let titulo: String
    let subtitulo: String
    let simbolo: String
    var ocupado = false

    var body: some View {
        Label {
            HStack(spacing: Tema.micro) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(titulo).lineLimit(1)
                    Text(subtitulo).font(Tema.legenda).foregroundStyle(.secondary).lineLimit(1)
                }
                if ocupado {
                    Spacer(minLength: 0)
                    ProgressView().controlSize(.mini).help("Trabalhando neste remix")
                }
            }
        } icon: {
            Image(systemName: simbolo)
        }
        .padding(.vertical, 2)
        .accessibilityValue(ocupado ? "trabalhando" : "")
    }
}
