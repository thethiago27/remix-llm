import RemixCore
import SwiftUI
import UniformTypeIdentifiers

enum SelecaoLateral: Hashable {
    case remix(Projeto.ID)
    case set(AutoMixSetProject.ID)
}

/// A janela principal (Componente 7 + fusão AutoMix): barra lateral unificada com projetos Remix (.remix) e Sets / AutoMix (.set).
struct JanelaPrincipalView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(\.openWindow) private var abrirJanela
    @State private var selecionado: SelecaoLateral?

    var body: some View {
        NavigationSplitView {
            ListaDeProjetosView(selecionado: $selecionado)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            switch selecionado {
            case .remix:
                if estudio.projeto != nil {
                    ProjetoView()
                } else {
                    telaVazia
                }
            case .set:
                if autoMix.setAtivo != nil {
                    AutoMixWorkspaceView()
                } else {
                    telaVazia
                }
            case nil:
                if estudio.projeto != nil {
                    ProjetoView()
                } else {
                    telaVazia
                }
            }
        }
        .toolbar { BarraDeFerramentas() }
        .onChange(of: selecionado) { _, novo in
            switch novo {
            case let .remix(id):
                Task { await estudio.abrir(id) }
            case let .set(id):
                Task { await autoMix.abrirSet(id) }
            case nil:
                Task { await estudio.abrir(nil) }
            }
        }
        .onChange(of: estudio.projeto?.id) { _, novo in
            if let novo, case .remix(let cur) = selecionado, cur != novo {
                selecionado = .remix(novo)
            } else if let novo, selecionado == nil {
                selecionado = .remix(novo)
            }
        }
        .onChange(of: autoMix.setAtivo?.id) { _, novo in
            if let novo, selecionado != .set(novo) {
                selecionado = .set(novo)
            }
        }
        .task {
            await estudio.recarregar()
            await autoMix.recarregarSets()
            if CommandLine.arguments.contains("--abrir-ab") { abrirJanela(id: JanelaAB.id) }
        }
        .confirmationDialog(GerenciadorDePesos.perguntaDoDownload,
                            isPresented: Binding(get: { estudio.pedidoDosPesos != nil }, set: { if !$0 { estudio.pedidoDosPesos = nil } })) {
            Button("Baixar") { estudio.confirmarDownloadDosPesos() }
        } message: {
            Text("A separação nativa precisa deles uma vez. Depois tudo roda sem rede. Sem baixar, use stems prontos (Fonte ▸ Separação).")
        }
        .confirmationDialog("Usar o seu Claude Code como planejador?",
                            isPresented: Binding(get: { estudio.pedidoDoAvisoDoClaude != nil }, set: { if !$0 { estudio.pedidoDoAvisoDoClaude = nil } })) {
            Button("Usar o Claude") { estudio.confirmarAvisoDoClaude() }
        } message: {
            Text(AjustesDaQualidade.avisoDoClaude)
        }
        .alert("Remix Studio", isPresented: Binding(get: { estudio.mensagem != nil }, set: { if !$0 { estudio.mensagem = nil } })) {
            Button("OK") { estudio.mensagem = nil }
        } message: {
            Text(estudio.mensagem ?? "")
        }
        .alert("AutoMix", isPresented: Binding(get: { autoMix.mensagem != nil }, set: { if !$0 { autoMix.mensagem = nil } })) {
            Button("OK") { autoMix.mensagem = nil }
        } message: {
            Text(autoMix.mensagem ?? "")
        }
    }

    private var telaVazia: some View {
        ContentUnavailableView {
            Label("Nenhum projeto aberto", systemImage: "waveform")
        } description: {
            Text("Crie um Remix (faixa única), um Set AutoMix (multi-faixa) ou gere a música de teste.")
        } actions: {
            Button("Novo Remix") {
                Task {
                    await estudio.novoProjeto()
                    if let id = estudio.projeto?.id { selecionado = .remix(id) }
                }
            }
            Button("Novo Set / AutoMix") {
                Task {
                    await autoMix.novoSet()
                    if let id = autoMix.setAtivo?.id { selecionado = .set(id) }
                }
            }
            Button("Música de teste") {
                Task {
                    await estudio.criarMusicaDeTeste()
                    if let id = estudio.projeto?.id { selecionado = .remix(id) }
                }
            }
        }
    }
}

/// Barra lateral unificada com projetos Remix e Sets AutoMix.
struct ListaDeProjetosView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Binding var selecionado: SelecaoLateral?
    @State private var renomeando: Projeto?
    @State private var renomeandoSet: AutoMixSetProject?
    @State private var novoNome = ""
    @State private var apagando: Projeto?
    @State private var apagandoSet: AutoMixSetProject?

    var body: some View {
        List(selection: $selecionado) {
            Section("Remixes") {
                ForEach(estudio.projetos) { projeto in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(projeto.nome)
                        Text(projeto.musica.map { URL(fileURLWithPath: $0.arquivo).lastPathComponent } ?? "sem música")
                            .font(Tema.legenda).foregroundStyle(.secondary)
                    }
                    .tag(SelecaoLateral.remix(projeto.id))
                    .contextMenu {
                        Button("Renomear…") { novoNome = projeto.nome; renomeando = projeto }
                        Button("Revelar no Finder") { estudio.revelarNoFinder(projeto.id) }
                        Divider()
                        Button("Apagar…", role: .destructive) { apagando = projeto }
                    }
                }
            }
            Section("Sets / AutoMix") {
                ForEach(autoMix.sets) { set in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(set.nome)
                        Text("\(set.library.count) faixa(s)")
                            .font(Tema.legenda).foregroundStyle(.secondary)
                    }
                    .tag(SelecaoLateral.set(set.id))
                    .contextMenu {
                        Button("Renomear…") { novoNome = set.nome; renomeandoSet = set }
                        Divider()
                        Button("Apagar…", role: .destructive) { apagandoSet = set }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                HStack {
                    Button {
                        Task {
                            await estudio.novoProjeto()
                            if let id = estudio.projeto?.id { selecionado = .remix(id) }
                        }
                    } label: { Label("Remix", systemImage: "plus") }
                    Spacer()
                    Button {
                        Task {
                            await autoMix.novoSet()
                            if let id = autoMix.setAtivo?.id { selecionado = .set(id) }
                        }
                    } label: { Label("Set", systemImage: "hifispeaker.2") }
                    Spacer()
                    Button {
                        Task {
                            await estudio.criarMusicaDeTeste()
                            if let id = estudio.projeto?.id { selecionado = .remix(id) }
                        }
                    } label: { Label("Teste", systemImage: "music.note") }
                }
            }
            .buttonStyle(.borderless)
            .padding(Tema.espaco)
        }
        .alert("Renomear projeto", isPresented: Binding(get: { renomeando != nil }, set: { if !$0 { renomeando = nil } })) {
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
            Button("Apagar projeto", role: .destructive) { if let p = apagando { Task { await estudio.apagar(p.id) } } }
        } message: {
            Text("A pasta do projeto (música copiada, stems, planos e renders) vai para o lixo do disco e não volta.")
        }
        .confirmationDialog("Apagar set “\(apagandoSet?.nome ?? "")”?", isPresented: Binding(get: { apagandoSet != nil }, set: { if !$0 { apagandoSet = nil } })) {
            Button("Apagar set", role: .destructive) { if let s = apagandoSet { Task { await autoMix.apagarSet(s.id) } } }
        } message: {
            Text("Os áudios copiados, análises, revisões e renders deste set serão removidos.")
        }
    }
}

/// O projeto aberto: configuração à esquerda, resultados à direita.
struct ProjetoView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        HSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: Tema.espaco) {
                    FonteView()
                    DirecaoView()
                    PlanejadorView()
                    SaidaView()
                }
                .padding(Tema.margem)
            }
            .frame(minWidth: 320, idealWidth: 380, maxWidth: 460)
            ScrollView {
                VStack(alignment: .leading, spacing: Tema.espaco) {
                    ProgressoView()
                    PlayerView()
                    AnaliseView()
                    LetraView()
                    CriticaView()
                    DiagnosticoView()
                    PlanoView()
                }
                .padding(Tema.margem)
            }
            .frame(minWidth: 480)
        }
        .navigationTitle(estudio.projeto?.nome ?? "Remix Studio")
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.isFileURL else { return false }
            Task { await estudio.abrirMusica(url) }
            return true
        }
    }
}
