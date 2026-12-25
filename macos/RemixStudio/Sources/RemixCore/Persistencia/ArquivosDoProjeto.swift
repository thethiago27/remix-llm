import Foundation

/// As cópias e exclusões que a Fonte faz na pasta de um projeto: os stems prontos (`stems/`). Tudo síncrono e em
/// disco: quem chama da tela roda fora da thread principal.
public struct ArquivosDoProjeto: Sendable {
    /// A pasta do projeto.
    public let pasta: URL

    public init(pasta: URL) {
        self.pasta = pasta
    }

    public var pastaDosStems: URL { pasta.appendingPathComponent("stems", isDirectory: true) }

    /// Stems prontos: uma pasta ou arquivos com os nomes do Demucs (`vocals.wav` obrigatório), copiados para `stems/` numa pasta temporária
    /// que só substitui a anterior depois de conferida. Devolve os caminhos para o `projeto.json` (`stems/vocals.wav`, em ordem alfabética).
    /// Sem `vocals.wav` lança `ErroDeStemsProntos` com a pasta que o usuário escolheu, não a temporária, e os stems anteriores ficam.
    public func importarStems(_ urls: [URL]) throws -> [String] {
        let arquivos = FileManager.default
        var escolhidos = urls
        if urls.count == 1, (try? urls[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            escolhidos = GerenciadorDeCaches.todosOsStems.map { urls[0].appendingPathComponent("\($0).wav") }
                .filter { arquivos.fileExists(atPath: $0.path) }
        }
        let temporaria = pasta.appendingPathComponent(".stems.\(UUID().uuidString).tmp", isDirectory: true)
        try arquivos.createDirectory(at: temporaria, withIntermediateDirectories: true)
        defer { try? arquivos.removeItem(at: temporaria) }
        let presentes: Set<String>
        do {
            for arquivo in escolhidos where GerenciadorDeCaches.todosOsStems.contains(arquivo.deletingPathExtension().lastPathComponent) {
                try arquivos.copyItem(at: arquivo, to: temporaria.appendingPathComponent(arquivo.lastPathComponent.lowercased()))
            }
            presentes = try StemsProntos.verificar(temporaria)
        } catch is ErroDeStemsProntos {
            let escolhida = escolhidos.count == urls.count ? (urls.first?.deletingLastPathComponent() ?? pastaDosStems) : urls[0]
            throw ErroDeStemsProntos(pasta: escolhida)
        }
        try apagar(pastaDosStems)
        try arquivos.moveItem(at: temporaria, to: pastaDosStems)
        return presentes.sorted().map { "stems/\($0).wav" }
    }

    public func apagarStems() throws { try apagar(pastaDosStems) }

    private func apagar(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
