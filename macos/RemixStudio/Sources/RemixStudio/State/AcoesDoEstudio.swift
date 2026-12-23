import AppKit
import Foundation
import RemixCore
import UniformTypeIdentifiers

/// As ações que mais de um lugar dispara (lista lateral, estado vazio, menus, barra de ferramentas, tabela do set), num lugar só, para que a
/// seleção e o vínculo Remix ↔ Set fiquem sempre certos.
@MainActor
struct AcoesDoEstudio {
    let estudio: EstudioStore
    let autoMix: AutoMixStore
    let navegacao: NavegacaoDoEstudio

    var motorOcupado: Bool { estudio.ocupado || autoMix.isBusy }

    // MARK: Criar

    func novoRemix(com musica: URL? = nil) async {
        await estudio.novoProjeto()
        guard let id = estudio.projeto?.id else { return }
        navegacao.remixDentroDoSet = nil
        navegacao.selecao = .remix(id)
        if let musica { await estudio.abrirMusica(musica) }
    }

    /// Soltar arquivos na lista lateral ou na tela vazia (item 4.5 do mapeamento de 22/12): uma música começa um remix; várias começam um set
    /// com todas elas, na ordem em que vieram. Só entram arquivos de áudio.
    func soltar(_ urls: [URL]) async -> Bool {
        let audios = urls.filter { $0.isFileURL && (UTType(filenameExtension: $0.pathExtension)?.conforms(to: .audio) ?? false) }
        switch audios.count {
        case 0: return false
        case 1: await novoRemix(com: audios[0])
        default:
            await novoSet()
            await autoMix.importarAudios(audios)
        }
        return true
    }

    func novoSet() async {
        await autoMix.novoSet()
        guard let id = autoMix.setAtivo?.id else { return }
        navegacao.remixDentroDoSet = nil
        navegacao.selecao = .set(id)
    }

    func musicaDeTeste() async {
        await estudio.criarMusicaDeTeste()
        guard let id = estudio.projeto?.id else { return }
        navegacao.remixDentroDoSet = nil
        navegacao.selecao = .remix(id)
    }

    // MARK: Fluxo integrado Remix ↔ Set

    /// Abre o remix de uma faixa do set dentro do próprio set. Se a faixa já tem remix vinculado, reabre o mesmo; senão cria um projeto com a
    /// música da faixa.
    func remixar(_ item: AutoMixLibraryItem, doSet set: AutoMixSetProject) async {
        if let existente = estudio.projetos.first(where: {
            guard let v = navegacao.vinculos.vinculo(de: $0.id) else { return false }
            return v.setID == set.id && v.itemID == item.id
        }) {
            await estudio.abrir(existente.id)
            navegacao.remixDentroDoSet = existente.id
            return
        }
        await estudio.novoProjeto()
        guard let projeto = estudio.projeto else { return }
        let faixa = (item.filename as NSString).deletingPathExtension
        await estudio.renomear(projeto.id, para: "Remix de \(faixa)")
        navegacao.vinculos.vincular(projeto.id, a: .init(setID: set.id, itemID: item.id, faixa: item.filename))
        navegacao.remixDentroDoSet = projeto.id
        await estudio.abrirMusica(autoMix.repositorio.pasta(de: set.id).appending(path: item.relativePath))
    }

    /// O set de onde veio o remix aberto, se veio de um.
    var setDeOrigem: AutoMixSetProject? {
        guard let id = estudio.projeto?.id, let v = navegacao.vinculos.vinculo(de: id) else { return nil }
        return autoMix.sets.first { $0.id == v.setID }
    }

    /// Põe o remix renderizado na biblioteca do set de origem (como faixa nova, ao lado da original) e volta para o set. BPM e tom ficam para a
    /// análise do set, porque o remix pode ter mudado os dois.
    func devolverAoSet() async {
        guard let set = setDeOrigem else { return }
        await enviar(paraSet: set.id)
        navegacao.remixDentroDoSet = nil
        autoMix.activeTab = .library
        if navegacao.selecao != .set(set.id) { navegacao.selecao = .set(set.id) }
    }

    /// Manda o remix renderizado para um set existente, ou para um set novo quando `setID` é `nil`.
    func enviar(paraSet setID: UUID?) async {
        guard let projeto = estudio.projeto, let wav = estudio.arquivoDoRemixRenderizado else { return }
        var destino = setID
        if destino == nil {
            await autoMix.novoSet(nome: "Set com \(projeto.nome)")
            destino = autoMix.setAtivo?.id
        }
        guard let destino else { return }
        await autoMix.importarRemixNoSet(remixWAV: wav, titulo: projeto.nome, origem: projeto.id.uuidString, bpm: nil, key: nil, setID: destino)
    }

    // MARK: Painéis do sistema

    func escolherMusica() {
        let painel = NSOpenPanel()
        painel.allowedContentTypes = [.audio]
        painel.allowsMultipleSelection = false
        guard painel.runModal() == .OK, let url = painel.url else { return }
        Task { await estudio.abrirMusica(url) }
    }

    /// Arquivo ▸ Remixar várias músicas (item 3.2 do mapeamento de 22/12).
    func remixarEmLote() {
        let painel = NSOpenPanel()
        painel.allowedContentTypes = [.audio]
        painel.allowsMultipleSelection = true
        painel.prompt = "Remixar"
        let estilo = estudio.opcoes.estilo.isEmpty ? "o pedido atual" : "o estilo \(estudio.opcoes.estilo)"
        painel.message = "Cada música vira um remix novo com \(estilo) a \(Int(estudio.opcoes.bpmAlvo)) BPM e entra na fila. Os remixes rodam um de cada vez."
        guard painel.runModal() == .OK, !painel.urls.isEmpty else { return }
        let urls = painel.urls
        Task { await estudio.remixarEmLote(urls) }
    }

    func importarFaixasNoSet() {
        let painel = NSOpenPanel()
        painel.allowedContentTypes = [.audio]
        painel.allowsMultipleSelection = true
        guard painel.runModal() == .OK, !painel.urls.isEmpty else { return }
        let urls = painel.urls
        Task { await autoMix.importarAudios(urls) }
    }

    func exportarSet(_ formato: AutoMixExportFormat) {
        let painel = NSSavePanel()
        painel.nameFieldStringValue = "\(autoMix.setAtivo?.nome ?? "set").\(formato.fileExtension)"
        painel.canCreateDirectories = true
        guard painel.runModal() == .OK, let url = painel.url else { return }
        Task { await autoMix.exportarSet(para: url, formato: formato) }
    }
}

extension AutoMixLibraryItem {
    /// O nome de quem originou a faixa: o projeto de remix (pelo UUID; sets antigos guardavam o nome) ou `nil` para faixa importada.
    @MainActor
    func origem(em projetos: [Projeto]) -> String? {
        if remixOf != nil { return (filename as NSString).deletingPathExtension.components(separatedBy: " (remix ").first }
        guard let src = sourceRemixID else { return nil }
        if let id = UUID(uuidString: src), let projeto = projetos.first(where: { $0.id == id }) { return projeto.nome }
        return UUID(uuidString: src) == nil ? src : "remix apagado"
    }
}
