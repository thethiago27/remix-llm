import Foundation

/// A retenção dos renders de um remix (itens 2.1 e 2.2 do mapeamento de 22/12). Cada render guarda os 7 stems em WAV de 24 bits (cerca de
/// 350 MB numa música de 3 min) e, com o Atmos, um ADM BWF de cerca de 1 GB; sem retenção, um projeto com 8 renders passava de 4 GB.
///
/// Compactar um render tira só o que pode ser refeito: os stems e o master Atmos. Ficam o `remix.wav`, o MIDI, o plano, as métricas, a crítica,
/// o verificador e o registro do planejador, então o histórico continua ouvível e comparável. O motor é determinístico: renderizar de novo a
/// mesma versão do plano, com as mesmas flags, devolve os mesmos stems.
public enum RetencaoDeRenders {
    /// O que a compactação tira de um render, relativo à pasta dele.
    public static let pastaDosStems = "stems"
    public static var arquivosDoAtmos: [String] { [MasterAtmos.nomeDoWAV, MasterAtmos.nomeDoRelatorio, MasterAtmos.nomeDoSidecar] }

    /// Quantos renders completos cada remix guarda por padrão (os mais novos).
    public static let manterCompletosPadrao = 3

    /// Os renders que a compactação pode tocar: todos menos os `manterCompletos` mais novos e os marcados para manter. A ordem do projeto é a
    /// de criação (o render novo entra no fim).
    public static func compactaveis(_ renders: [RenderDoProjeto], manterCompletos: Int) -> [RenderDoProjeto] {
        let antigos = renders.dropLast(max(0, manterCompletos))
        return antigos.filter { $0.manter != true }
    }

    /// Os bytes que a compactação liberaria nestes renders (os stems e o Atmos que ainda estão no disco).
    public static func bytesCompactaveis(_ renders: [RenderDoProjeto], pastaDoProjeto: URL) -> Int64 {
        renders.reduce(0) { total, render in
            let pasta = pastaDoProjeto.appendingPathComponent(render.pasta, isDirectory: true)
            return total + caminhosCompactaveis(em: pasta).reduce(0) { $0 + tamanho($1) }
        }
    }

    /// Tira os stems e o Atmos da pasta de um render e devolve o registro sem eles, com os bytes liberados. Um arquivo que não sai fica no
    /// registro (não some da lista o que ainda está no disco).
    public static func compactar(_ render: RenderDoProjeto, pastaDoProjeto: URL) -> (render: RenderDoProjeto, liberados: Int64) {
        let pasta = pastaDoProjeto.appendingPathComponent(render.pasta, isDirectory: true)
        var liberados: Int64 = 0
        var removidos = Set<String>()
        for caminho in caminhosCompactaveis(em: pasta) {
            let bytes = tamanho(caminho)
            guard (try? FileManager.default.removeItem(at: caminho)) != nil else { continue }
            liberados += bytes
            removidos.insert(caminho.lastPathComponent)
        }
        var compactado = render
        compactado.arquivos = render.arquivos.filter { arquivo in
            let primeiro = arquivo.split(separator: "/").first.map(String.init) ?? arquivo
            return !removidos.contains(primeiro)
        }
        return (compactado, liberados)
    }

    /// Os stems e os arquivos do Atmos que existem na pasta do render.
    static func caminhosCompactaveis(em pasta: URL) -> [URL] {
        ([pastaDosStems] + arquivosDoAtmos)
            .map { pasta.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// O tamanho em disco de um arquivo ou de uma pasta (somando o conteúdo).
    public static func tamanho(_ url: URL) -> Int64 {
        let chaves: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey]
        guard let valores = try? url.resourceValues(forKeys: chaves) else { return 0 }
        guard valores.isDirectory == true else {
            return Int64(valores.totalFileAllocatedSize ?? valores.fileAllocatedSize ?? 0)
        }
        guard let itens = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(chaves)) else { return 0 }
        var total: Int64 = 0
        for case let item as URL in itens {
            let v = try? item.resourceValues(forKeys: chaves)
            if v?.isDirectory != true { total += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0) }
        }
        return total
    }
}

/// O resumo de uma compactação, para a tela.
public struct ResumoDaRetencao: Sendable, Equatable {
    public var rendersCompactados = 0
    public var bytesLiberados: Int64 = 0
    public init() {}
}
