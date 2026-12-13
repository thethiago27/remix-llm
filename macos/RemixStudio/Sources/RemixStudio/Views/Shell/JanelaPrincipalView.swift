import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// A janela principal (Componente 7): a lista de projetos e o projeto aberto, em duas colunas como na GUI web.
struct JanelaPrincipalView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(\.openWindow) private var abrirJanela
    @State private var selecionado: Projeto.ID?

    var body: some View {
        NavigationSplitView {
            ListaDeProjetosView(selecionado: $selecionado)
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            if estudio.projeto != nil {
                ProjetoView()
            } else {
                ContentUnavailableView {
                    Label("Nenhum projeto aberto", systemImage: "waveform")
                } description: {
                    Text("Crie um projeto e abra a música, ou gere a música de teste.")
                } actions: {
                    Button("Novo projeto") { Task { await estudio.novoProjeto(); selecionado = estudio.projeto?.id } }
                    Button("Música de teste") { Task { await estudio.criarMusicaDeTeste(); selecionado = estudio.projeto?.id } }
                }
            }
        }
        .toolbar { BarraDeFerramentas() }
        .onChange(of: selecionado) { _, novo in Task { await estudio.abrir(novo) } }
        .onChange(of: estudio.projeto?.id) { _, novo in if novo != selecionado { selecionado = novo } }
        .task {
            await estudio.recarregar()
            // `swift run RemixStudio --abrir-ab` já abre o teste A/B (atalho de desenvolvimento)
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
    }
}

/// A barra lateral: projetos, "Novo projeto", "Música de teste" e o menu de contexto (renomear, revelar e apagar com confirmação).
struct ListaDeProjetosView: View {
    @Environment(EstudioStore.self) private var estudio
    @Binding var selecionado: Projeto.ID?
    @State private var renomeando: Projeto?
    @State private var novoNome = ""
    @State private var apagando: Projeto?

    var body: some View {
        List(selection: $selecionado) {
            Section("Projetos") {
                ForEach(estudio.projetos) { projeto in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(projeto.nome)
                        Text(projeto.musica.map { URL(fileURLWithPath: $0.arquivo).lastPathComponent } ?? "sem música")
                            .font(Tema.legenda).foregroundStyle(.secondary)
                    }
                    .tag(projeto.id)
                    .contextMenu {
                        Button("Renomear…") { novoNome = projeto.nome; renomeando = projeto }
                        Button("Revelar no Finder") { estudio.revelarNoFinder(projeto.id) }
                        Divider()
                        Button("Apagar…", role: .destructive) { apagando = projeto }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { Task { await estudio.novoProjeto(); selecionado = estudio.projeto?.id } } label: { Label("Novo projeto", systemImage: "plus") }
                Spacer()
                Button { Task { await estudio.criarMusicaDeTeste(); selecionado = estudio.projeto?.id } } label: {
                    Label("Música de teste", systemImage: "music.note")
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
        .confirmationDialog("Apagar “\(apagando?.nome ?? "")”?", isPresented: Binding(get: { apagando != nil }, set: { if !$0 { apagando = nil } })) {
            Button("Apagar projeto", role: .destructive) { if let p = apagando { Task { await estudio.apagar(p.id) } } }
        } message: {
            Text("A pasta do projeto (música copiada, stems, planos e renders) vai para o lixo do disco e não volta.")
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
