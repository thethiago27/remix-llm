import Foundation

/// O Lixo do Finder para as pastas de projetos e sets (item 4.6 do mapeamento de 22/12): apagar pela tela pode ser desfeito, pelo ⌘Z ou
/// tirando a pasta do Lixo.
public enum ErroDoLixo: Error, Equatable, Sendable, LocalizedError {
    case destinoOcupado(String)
    case foraDoLixo(String)

    public var errorDescription: String? {
        switch self {
        case .destinoOcupado(let nome): "Já existe um item com o nome “\(nome)”: o apagado ficou no Lixo. Tire-o de lá pelo Finder."
        case .foraDoLixo(let nome): "“\(nome)” não está mais no Lixo. Se o Lixo foi esvaziado, o item não volta."
        }
    }
}

enum Lixo {
    /// Move para o Lixo e devolve o caminho lá dentro.
    static func mover(_ url: URL) throws -> URL {
        var noLixo: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &noLixo)
        return (noLixo as URL?) ?? url
    }

    /// Traz de volta do Lixo para `destino`, sem sobrescrever nada.
    static func restaurar(_ noLixo: URL, para destino: URL) throws {
        let gerenciador = FileManager.default
        guard gerenciador.fileExists(atPath: noLixo.path) else { throw ErroDoLixo.foraDoLixo(destino.lastPathComponent) }
        guard !gerenciador.fileExists(atPath: destino.path) else { throw ErroDoLixo.destinoOcupado(destino.lastPathComponent) }
        try gerenciador.moveItem(at: noLixo, to: destino)
    }
}
