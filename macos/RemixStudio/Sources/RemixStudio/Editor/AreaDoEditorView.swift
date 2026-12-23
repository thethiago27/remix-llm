import Combine
import RemixCore
import SwiftUI

/// O projeto aberto como área de trabalho (Requisito 1, E1): o transporte na barra, a timeline do arranjo no centro, o inspector à direita,
/// o painel de baixo com abas na largura toda e a barra de status. Os painéis de hoje entram sem edição, nos lugares da tabela do design.
/// O `.dropDestination` e o `.navigationTitle` são os do `ProjetoView`, repetidos.
/// A janela do editor (22/12/2026): o editor nasceu para o lugar do `ProjetoView` na janela principal, mas a casca unificada ficou com a
/// janela principal, e ele abre ao lado, pelo menu Editor, como o Teste A/B e as Skills. Edita o remix aberto na janela principal.
enum JanelaDoEditor { static let id = "editor" }

struct JanelaDoEditorView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        if estudio.projeto != nil {
            AreaDoEditorView()
        } else {
            ContentUnavailableView {
                Label("Nenhum remix aberto", systemImage: "waveform")
            } description: {
                Text("Abra um remix na janela principal para editar o plano aqui.")
            }
        }
    }
}

struct AreaDoEditorView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        ConteudoDaAreaDeTrabalho()
            .id(estudio.projeto?.id)  // um EditorDoRemix novo a cada projeto aberto
            .navigationTitle(estudio.projeto?.nome ?? "Remix Studio")
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first, url.isFileURL else { return false }
                Task { await estudio.abrirMusica(url) }
                return true
            }
    }
}

private struct ConteudoDaAreaDeTrabalho: View {
    @Environment(EstudioStore.self) private var estudio
    @AppStorage(TemaDoEditor.chave) private var tema = TemaDoEditor.sistema
    /// Só a visibilidade vai para a cena; o tamanho das divisórias não é guardado no nível A (R1-M4).
    @SceneStorage("editor.mostrarInspector") private var mostrarInspector = true
    @SceneStorage("editor.mostrarPainelDeBaixo") private var mostrarPainelDeBaixo = true
    @State private var editor = EditorDoRemix()
    /// O desfazer da janela, o mesmo do `TextEditor` do JSON (avançado); os passos do editor entram nele (Requisito 9.1).
    @Environment(\.undoManager) private var undoManager
    private let relogio = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    var body: some View {
        VSplitView {
            HSplitView {
                TimelineDoArranjoView(editor: editor)
                    .frame(minWidth: 420, maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
                if mostrarInspector {
                    InspectorDoEditorView(editor: editor)
                        .frame(minWidth: 280, idealWidth: 340, maxWidth: 480)
                }
            }
            .frame(minHeight: 220, idealHeight: 330)
            if mostrarPainelDeBaixo {
                PainelDeBaixoView(editor: editor)
                    .frame(maxWidth: .infinity, minHeight: 160, idealHeight: 300)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { BarraDeStatusView(editor: editor) }
        .toolbar {
            TransporteDoEditor(editor: editor)
            ToolbarItemGroup(placement: .primaryAction) {
                Toggle(isOn: $mostrarPainelDeBaixo) { Label("Painel de baixo", systemImage: "rectangle.bottomthird.inset.filled") }
                    .help(mostrarPainelDeBaixo ? "Esconder o painel de baixo" : "Mostrar o painel de baixo")
                Toggle(isOn: $mostrarInspector) { Label("Inspector", systemImage: "sidebar.right") }
                    .help(mostrarInspector ? "Esconder o inspector" : "Mostrar o inspector")
            }
        }
        .tint(tema.acento)
        .modifier(BarraDoEscuroFixo(ligada: tema == .escuroFixo))
        .preferredColorScheme(tema.esquema)  // R1-I6: o tema é posto pela área de trabalho
        .focusedSceneValue(\.editorDoRemix, editor)  // o menu Editor (ComandosDoEditor) age no editor da janela ativa (R1-M7)
        .onAppear {
            editor.textoMudou(estudio.textoDoPlano, analise: estudio.analise, stems: estudio.stemsDisponiveis)
            editor.ligar(estudio: estudio, undoManager: undoManager)
            rendersMudaram()
            editor.lerPlayer(estudio.player)
        }
        .onDisappear { editor.desligar() }
        .onChange(of: undoManager) { _, novo in editor.undoManager = novo }
        .onChange(of: estudio.textoDoPlano) { _, texto in editor.textoDoEstudioMudou(texto) }
        .onChange(of: estudio.projeto?.versaoAtual) { editor.versaoDoEstudioMudou() }
        .onChange(of: estudio.analise) { _, analise in editor.verificar(analise: analise, stems: estudio.stemsDisponiveis) }
        .onChange(of: estudio.stemsDisponiveis) { _, stems in editor.verificar(analise: estudio.analise, stems: stems) }
        .onChange(of: estudio.projeto?.renders) { rendersMudaram() }
        .onChange(of: estudio.renderAtual) { rendersMudaram() }
        .onReceive(relogio) { _ in editor.lerPlayer(estudio.player) }
    }

    private func rendersMudaram() {
        editor.rendersMudaram(estudio.projeto?.renders ?? [], renderAtual: estudio.renderAtual) { estudio.pasta(doRender: $0) }
    }
}

/// A barra opaca com a paleta do editor só no escuro fixo; no "seguir o sistema" a barra fica sem modificador, como no `ProjetoView` de hoje
/// (Requisito 14.4, R5-M1). Trocar o tema troca o ramo, e os `@State` dos painéis voltam ao começo (a aba de baixo, por exemplo); o
/// `EditorDoRemix` fica, porque mora na `ConteudoDaAreaDeTrabalho`.
private struct BarraDoEscuroFixo: ViewModifier {
    let ligada: Bool

    func body(content: Content) -> some View {
        if ligada {
            content
                .toolbarBackground(Tema.Escuro.elevado, for: .windowToolbar)
                .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        } else {
            content
        }
    }
}
