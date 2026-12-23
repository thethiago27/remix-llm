import Foundation
import Observation
import RemixCore

/// Ajustes ▸ Armazenamento: as pastas, os caches e a retenção dos renders dos projetos (itens 2.1 e 2.2 do mapeamento de 22/12).
@Observable
final class ArmazenamentoDoEstudio {
    let repositorio: RepositorioDeProjetosEmDisco
    private let caches: GerenciadorDeCaches

    init(repositorio: RepositorioDeProjetosEmDisco, caches: GerenciadorDeCaches) {
        self.repositorio = repositorio
        self.caches = caches
    }

    var pastaDosProjetos: URL { repositorio.raiz }
    var pastaDosCaches: URL { caches.raiz }
    var pastaDosModelos: URL? { caches.pastaDosModelos }

    func tamanhosDosCaches() async -> [(CategoriaDeCache, UInt64)] {
        let caches = caches
        return await foraDaTela { caches.tamanhoPorCategoria().sorted { $0.key.rawValue < $1.key.rawValue }.map { ($0.key, $0.value) } }
    }

    /// Apaga os stems e as análises guardados; devolve a mensagem de erro, ou nil.
    func limparCaches() async -> String? {
        let caches = caches
        do { try await foraDaTela { try caches.limparTudo() }; return nil } catch { return Pipeline.descrever(error) }
    }

    /// O espaço que os projetos ocupam no disco.
    func tamanhoDosProjetos() async -> Int64 {
        let pasta = pastaDosProjetos
        return await foraDaTela { RetencaoDeRenders.tamanho(pasta) }
    }

    /// O que a compactação liberaria em todos os projetos.
    func bytesCompactaveis(manterCompletos: Int) async -> Int64 {
        await repositorio.bytesCompactaveisEmTodos(manterCompletos: manterCompletos)
    }

    /// Tira os stems e o Atmos dos renders antigos de todos os projetos.
    func compactarRenders(manterCompletos: Int) async -> ResumoDaRetencao {
        await repositorio.compactarRendersEmTodos(manterCompletos: manterCompletos)
    }
}

/// As preferências da retenção dos renders, no `UserDefaults` (a tela as edita com `@AppStorage`).
enum PreferenciasDeRetencao {
    static let chaveManterCompletos = "renders.manterCompletos"
    static let chaveCompactarSozinho = "renders.compactarSozinho"

    /// Quantos renders completos cada remix guarda (os mais novos e os marcados com a estrela ficam sempre completos).
    static var manterCompletos: Int {
        let lido = UserDefaults.standard.object(forKey: chaveManterCompletos) as? Int
        return max(1, lido ?? RetencaoDeRenders.manterCompletosPadrao)
    }

    /// Compactar os renders antigos de um remix sempre que um render novo dele fica pronto. Desligado por padrão: é o usuário quem decide
    /// apagar os stems antigos.
    static var compactarSozinho: Bool { UserDefaults.standard.bool(forKey: chaveCompactarSozinho) }
}
