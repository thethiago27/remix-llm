import Foundation
import Observation
import RemixCore

/// Ajustes ▸ Armazenamento: as pastas do estúdio e o tamanho e a limpeza dos caches, medidos e apagados fora da thread principal.
@Observable
final class ArmazenamentoDoEstudio {
    let pastaDosProjetos: URL
    private let caches: GerenciadorDeCaches

    init(pastaDosProjetos: URL, caches: GerenciadorDeCaches) {
        self.pastaDosProjetos = pastaDosProjetos
        self.caches = caches
    }

    var pastaDosCaches: URL { caches.raiz }

    func tamanhosDosCaches() async -> [(CategoriaDeCache, UInt64)] {
        let caches = caches
        return await foraDaTela { caches.tamanhoPorCategoria().sorted { $0.key.rawValue < $1.key.rawValue }.map { ($0.key, $0.value) } }
    }

    /// Apaga os stems e as análises guardados; devolve a mensagem de erro, ou nil.
    func limparCaches() async -> String? {
        let caches = caches
        do { try await foraDaTela { try caches.limparTudo() }; return nil } catch { return Pipeline.descrever(error) }
    }
}
