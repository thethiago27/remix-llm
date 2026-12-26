import Foundation
import Observation
import RemixCore

enum SelecaoLateral: Hashable {
    case remix(Projeto.ID)
    case set(AutoMixSetProject.ID)
}

/// O que a janela mostra agora. Decide a barra de ferramentas, o transporte, o inspetor e os comandos do menu, para que nada aja no projeto
/// errado (antes, ⌘R num Set renderizava o remix escondido).
enum ContextoDaJanela: Equatable {
    case nenhum
    case remix
    case set
}

/// As duas visões de um remix: o preparo com o resultado, ou o editor do plano.
enum ModoDoRemix: String, CaseIterable, Identifiable {
    case remix = "Remix"
    case editor = "Editor"

    var id: String { rawValue }
}

/// As abas do inspetor, por contexto.
enum AbaDoInspetor: String, CaseIterable, Identifiable {
    // Remix
    case plano = "Plano"
    case qualidade = "Qualidade"
    case registro = "Registro"
    // Editor do remix
    case chat = "Chat"
    case secao = "Seção"
    // Set
    case roteiro = "Roteiro"
    case master = "Master"
    case revisor = "Revisor"

    var id: String { rawValue }

    static let doRemix: [AbaDoInspetor] = [.plano, .qualidade, .registro]
    static let doEditor: [AbaDoInspetor] = [.chat, .secao, .plano, .qualidade, .registro]
    static let doSet: [AbaDoInspetor] = [.revisor, .master, .roteiro]
}

/// O estado de navegação da janela principal: a seleção da lista lateral, o remix aberto dentro de um Set (fluxo integrado), a visão do Set e o
/// inspetor. Os stores continuam donos dos dados; isto só decide o que aparece.
@MainActor
@Observable
final class NavegacaoDoEstudio {
    var selecao: SelecaoLateral?
    /// Um remix aberto a partir de uma faixa do Set selecionado: a área do remix aparece dentro do Set, com a volta para ele.
    var remixDentroDoSet: Projeto.ID?
    var inspetorAberto = false
    var abaDoInspetorRemix: AbaDoInspetor = .plano
    var abaDoInspetorEditor: AbaDoInspetor = .chat
    var abaDoInspetorSet: AbaDoInspetor = .revisor
    var modoDoRemix = ModoDoRemix.remix
    /// O editor do remix aberto, criado na primeira entrada no modo Editor (`LigacaoDoEditor`).
    var editor: EditorDoRemix?
    var bibliotecaAberta = true
    var mixerAberto = true

    let vinculos: VinculosRemixSet

    init(arquivoDosVinculos: URL) {
        vinculos = VinculosRemixSet(arquivo: arquivoDosVinculos)
    }

    var contexto: ContextoDaJanela {
        switch selecao {
        case .remix: .remix
        case .set: remixDentroDoSet == nil ? .set : .remix
        case nil: .nenhum
        }
    }

    /// O editor está na tela: o transporte, os atalhos e o inspetor são os dele.
    var noEditor: Bool { contexto == .remix && modoDoRemix == .editor }

    /// A menor largura da janela em que as colunas abertas cabem. Num remix com o inspetor aberto, a janela cresce em vez de cortar as pontas.
    var larguraMinima: CGFloat {
        guard contexto == .remix, inspetorAberto else { return 1040 }
        return noEditor ? 1290 : 1330
    }

    var setSelecionado: AutoMixSetProject.ID? {
        if case .set(let id) = selecao { id } else { nil }
    }

    /// Abre o inspetor numa aba do contexto atual.
    func mostrarNoInspetor(_ aba: AbaDoInspetor) {
        if AbaDoInspetor.doSet.contains(aba) {
            abaDoInspetorSet = aba
        } else if noEditor {
            abaDoInspetorEditor = aba
        } else {
            abaDoInspetorRemix = aba
        }
        inspetorAberto = true
    }
}

/// De onde veio um remix feito a partir de uma faixa de um Set: o set e o item da biblioteca. Fica em `UserDefaults`, na camada do app, porque é
/// só navegação (o `Projeto` e o `AutoMixSetProject` do núcleo não mudam de formato).
@MainActor
@Observable
final class VinculosRemixSet {
    struct Vinculo: Codable, Equatable {
        let setID: UUID
        let itemID: String
        let faixa: String
    }

    /// Um JSON ao lado das pastas de projetos e de sets (é dado do estúdio, não preferência: vai junto se a pasta mudar de lugar e respeita
    /// `REMIX_ESTUDIO_RAIZ`).
    private let arquivo: URL
    private var porProjeto: [UUID: Vinculo]

    init(arquivo: URL) {
        self.arquivo = arquivo
        if let dados = try? Data(contentsOf: arquivo), let lidos = try? JSONDecoder().decode([UUID: Vinculo].self, from: dados) {
            porProjeto = lidos
        } else {
            porProjeto = [:]
        }
    }

    func vinculo(de projeto: Projeto.ID) -> Vinculo? { porProjeto[projeto] }

    func vincular(_ projeto: Projeto.ID, a vinculo: Vinculo) {
        porProjeto[projeto] = vinculo
        gravar()
    }

    func esquecer(projeto: Projeto.ID) {
        porProjeto[projeto] = nil
        gravar()
    }

    func esquecer(set: UUID) {
        porProjeto = porProjeto.filter { $0.value.setID != set }
        gravar()
    }

    private func gravar() {
        guard let dados = try? JSONEncoder().encode(porProjeto) else { return }
        try? FileManager.default.createDirectory(at: arquivo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? dados.write(to: arquivo, options: .atomic)
    }
}
