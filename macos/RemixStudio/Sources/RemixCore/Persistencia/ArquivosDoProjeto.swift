import Foundation

/// As cópias e exclusões que a Fonte faz na pasta de um projeto: os stems prontos (`stems/`) e o kit de bateria (`samples/`). Tudo síncrono e
/// em disco: quem chama da tela roda fora da thread principal.
public struct ArquivosDoProjeto: Sendable {
    /// Os nomes do kit de bateria, na ordem em que entram no `projeto.json`.
    public static let kitDeBateria = ["kick", "clap", "hat", "perc"]

    /// A pasta do projeto.
    public let pasta: URL

    public init(pasta: URL) {
        self.pasta = pasta
    }

    public var pastaDosStems: URL { pasta.appendingPathComponent("stems", isDirectory: true) }
    public var pastaDosSamples: URL { pasta.appendingPathComponent("samples", isDirectory: true) }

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

    /// Kit de bateria: `kick`, `clap`, `hat` e `perc` em WAV, copiados para `samples/` (os outros nomes ficam de fora). Devolve os caminhos
    /// para o `projeto.json` de todas as peças que a pasta tem depois da cópia, na ordem do kit.
    public func importarSamples(_ urls: [URL]) throws -> [String] {
        let arquivos = FileManager.default
        try arquivos.createDirectory(at: pastaDosSamples, withIntermediateDirectories: true)
        for url in urls {
            let nome = url.deletingPathExtension().lastPathComponent.lowercased()
            guard Self.kitDeBateria.contains(nome) else { continue }
            let destino = pastaDosSamples.appendingPathComponent("\(nome).wav")
            try apagar(destino)
            try arquivos.copyItem(at: url, to: destino)
        }
        return Self.kitDeBateria.filter { arquivos.fileExists(atPath: pastaDosSamples.appendingPathComponent("\($0).wav").path) }
            .map { "samples/\($0).wav" }
    }

    public func apagarSamples() throws { try apagar(pastaDosSamples) }

    private func apagar(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
