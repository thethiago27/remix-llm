import AppKit
import RemixCore
import SwiftUI

/// O executável do SwiftPM não vem de um .app: sem isto o processo nasce como "acessório" (sem Dock e sem foco no teclado).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct RemixStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store: AppStore
    @State private var estudio: EstudioStore
    @State private var autoMix: AutoMixStore
    @State private var chaves: ChavesDosProvedores
    @State private var modelos: ControladorDeModelos
    @State private var armazenamento: ArmazenamentoDoEstudio
    @State private var navegacao: NavegacaoDoEstudio

    init() {
        let store = AppStore()
        let ambiente = AmbienteDoEstudio()
        _store = State(initialValue: store)
        let estudio = EstudioStore(motor: store.motor, ambiente: ambiente)  // um motor só: um job do motor por vez no app inteiro
        _estudio = State(initialValue: estudio)
        let navegacao = NavegacaoDoEstudio(arquivoDosVinculos: ambiente.arquivoDosVinculos)
        let autoMix = AutoMixStore(motor: store.motor, estudio: estudio, raizSets: ambiente.raizDosSets, cofreGemini: ambiente.cofre,
                                   cofreMeta: ambiente.cofreMeta)
        autoMix.aoCriarRemix = { projeto, set, faixa in
            navegacao.vinculos.vincular(projeto, a: .init(setID: set, itemID: faixa.id, faixa: faixa.filename))
        }
        autoMix.aoApagarRemix = { projeto in navegacao.vinculos.esquecer(projeto: projeto) }
        _autoMix = State(initialValue: autoMix)
        _chaves = State(initialValue: ChavesDosProvedores(cofre: ambiente.cofre, cofreMeta: ambiente.cofreMeta))
        _modelos = State(initialValue: ControladorDeModelos(pesos: ambiente.pesos, pastaDoWhisper: ambiente.caches.pastaDoWhisper))
        _armazenamento = State(initialValue: ArmazenamentoDoEstudio(repositorio: ambiente.repositorio, caches: ambiente.caches))
        _navegacao = State(initialValue: navegacao)
    }

    var body: some Scene {
        WindowGroup("Remix Studio") {
            JanelaPrincipalView()
                .environment(store)
                .environment(estudio)
                .environment(autoMix)
                .environment(chaves)
                .environment(modelos)
                .environment(navegacao)
                .frame(minWidth: 1040, minHeight: 660)
                .task {
                    await estudio.atualizarStatusDoCatalogo()
                    estudio.indexarCatalogoEmSegundoPlano()
                }
        }
        .defaultSize(width: 1360, height: 860)
        .commands { ComandosDoEstudio(estudio: estudio, autoMix: autoMix, navegacao: navegacao) }
        .commands { ComandosDoEditor() }
        Window("Editor do remix", id: JanelaDoEditor.id) {
            JanelaDoEditorView()
                .environment(store)
                .environment(estudio)
                .environment(autoMix)
                .environment(chaves)
                .environment(modelos)
                .environment(navegacao)
                .frame(minWidth: 1040, minHeight: 660)
        }
        .defaultSize(width: 1360, height: 860)
        Window("Teste A/B", id: JanelaAB.id) {
            ABView()
                .environment(store)
                .frame(minWidth: 760, minHeight: 600)
        }
        .defaultSize(width: 880, height: 700)
        Window("Skills", id: JanelaSkills.id) {
            SkillsView()
                .environment(estudio)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 980, height: 700)
        Settings {
            AjustesView()
                .environment(store)
                .environment(estudio)
                .environment(autoMix)
                .environment(chaves)
                .environment(modelos)
                .environment(armazenamento)
        }
        .commands { ComandosDeQualidade() }
    }
}

enum JanelaAB { static let id = "ab" }

struct ComandosDeQualidade: Commands {
    @Environment(\.openWindow) private var abrirJanela

    var body: some Commands {
        CommandMenu("Qualidade") {
            Button("Teste A/B…") { abrirJanela(id: JanelaAB.id) }
                .keyboardShortcut("b", modifiers: [.command, .shift])
        }
        // Ajuda ▸ Skills (tarefa 40.6): o visualizador só de leitura das skills de produção
        CommandGroup(after: .help) {
            Button("Skills…") { abrirJanela(id: JanelaSkills.id) }
        }
    }
}
