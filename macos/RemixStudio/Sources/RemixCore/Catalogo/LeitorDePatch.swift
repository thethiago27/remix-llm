import Foundation

/// Lê, só para leitura, uma peça de kit do Logic Pro (`Nome.patch/#Root.cst`) que toca uma amostra no Quick Sampler, sem efeitos.
///
/// O `#Root.cst` é uma sequência de blocos: magia `OCuA` (sempre no primeiro) ou `UCuA`, cabeçalho de 36 bytes e o tamanho do corpo (u32 LE) no
/// offset 28. O bloco de um plug-in traz o nome dele no offset 120 do corpo; o do Quick Sampler embute registros do formato EXS, com a assinatura
/// `TBOS` no offset 16, o tipo no byte 3 (1 zona, 3 amostra), o nome no 20 e os dados a partir do 84.
public struct LeitorDePatch: Sendable, Equatable {
    /// Caminho da amostra relativo à biblioteca do Logic (`Samples/…/Kick.aif`).
    public let amostraRelativa: String
    /// Trecho da amostra que toca, em quadros do arquivo.
    public let trecho: Range<Int>
    /// Afinação fina da zona, em semitons.
    public let semitons: Double
    /// Volume da zona, em dB.
    public let volumeDB: Double

    public static let nomeDoArquivo = "#Root.cst"
    /// As peças avulsas dos kits, dentro da biblioteca do Logic.
    public static let pastaDasPecas = "Patches/Instrument/Drums & Percussion/Electronic Drums/z01 Kit Pieces"

    public enum Erro: Error, Equatable, Sendable {
        case formatoInvalido
        /// O patch é válido, mas não é uma amostra simples: tem efeito, outro instrumento ou nenhuma zona de batida.
        case naoSuportado
    }

    static let cabecalho = 36
    static let offsetDoNome = 120

    public init(dados: Data) throws(Erro) {
        let bytes = [UInt8](dados)
        var pos = 0
        var plugins: [(nome: String, corpo: ArraySlice<UInt8>)] = []
        while pos < bytes.count {
            guard pos + Self.cabecalho <= bytes.count else { throw .formatoInvalido }
            let magia = Array(bytes[pos..<pos + 4])
            guard magia == Array("OCuA".utf8) || (pos > 0 && magia == Array("UCuA".utf8)), let tamanho = Self.u32(bytes, pos + 28) else { throw .formatoInvalido }
            let inicio = pos + Self.cabecalho
            guard tamanho <= bytes.count - inicio else { throw .formatoInvalido }
            let corpo = bytes[inicio..<inicio + tamanho]
            if pos > 0, let nome = Self.nomeDoPlugin(corpo) { plugins.append((nome, corpo)) }
            pos = inicio + tamanho
        }
        guard pos > 0 else { throw .formatoInvalido }
        guard plugins.count == 1, plugins[0].nome == "Q-Sampler" else { throw .naoSuportado }

        let corpo = Array(plugins[0].corpo)
        var amostras: [String?] = []
        var zona: Int?
        for registro in Self.registros(corpo) {
            switch corpo[registro + 3] & 0x0F {
            case 1 where Self.texto(corpo, registro + 20, 64) == "OneShot Zone": zona = zona ?? registro
            case 3: amostras.append(Self.caminhoDaAmostra(corpo, registro))
            default: break
            }
        }
        guard let zona, zona + 180 <= corpo.count,
              let inicio = Self.u32(corpo, zona + 96), let fim = Self.u32(corpo, zona + 100), fim > inicio,
              let indice = Self.u32(corpo, zona + 176), amostras.indices.contains(indice), let amostra = amostras[indice] else { throw .naoSuportado }
        amostraRelativa = amostra
        trecho = inicio..<fim
        semitons = Double(Int8(bitPattern: corpo[zona + 86])) / 100
        volumeDB = Double(Int8(bitPattern: corpo[zona + 88]))
    }

    /// Lê o patch de uma pasta `.patch`.
    public init(patch: URL) throws {
        try self.init(dados: Data(contentsOf: patch.appendingPathComponent(Self.nomeDoArquivo)))
    }

    /// O arquivo da amostra, dentro da biblioteca em que o patch está; `nil` se ela não foi baixada.
    public func amostra(doPatch patch: URL) -> URL? {
        guard let biblioteca = Self.biblioteca(doPatch: patch) else { return nil }
        let url = biblioteca.appendingPathComponent(amostraRelativa)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Decodifica a batida como o patch a toca: o trecho e a afinação da zona. O volume vai no ganho do recurso.
    public static func decodificar(patch: URL) -> AudioNativo? {
        guard let lido = try? LeitorDePatch(patch: patch), let amostra = lido.amostra(doPatch: patch) else { return nil }
        return DecodificadorDeLoops.decodificar(amostra, duracaoMaximaS: 8, forcarEstereo: true, trecho: lido.trecho, semitons: lido.semitons)
    }

    /// A biblioteca do Logic que contém o patch: a pasta acima de `Patches`.
    static func biblioteca(doPatch patch: URL) -> URL? {
        var pasta = patch.standardizedFileURL
        while pasta.pathComponents.count > 1 {
            let nome = pasta.lastPathComponent
            pasta.deleteLastPathComponent()
            if nome == "Patches" { return pasta }
        }
        return nil
    }

    /// As tags da Apple (`com.apple.musicapps.tags.plist`): o primeiro gênero e as características.
    static func tags(doPatch patch: URL) -> (genero: String, descritores: [String]) {
        guard let dados = try? Data(contentsOf: patch.appendingPathComponent("com.apple.musicapps.tags.plist")),
              let raiz = try? PropertyListSerialization.propertyList(from: dados, format: nil) as? [String: Any],
              let grupos = raiz["MASKTagging"] as? [String: Any] else { return ("", []) }
        func rotulos(_ grupo: String) -> [String] {
            (grupos[grupo] as? [[String: Any]] ?? []).compactMap { $0["MASKTagLabel"] as? String }
        }
        return (rotulos("Genres").first ?? "", rotulos("Aesthetic") + rotulos("General Characteristics"))
    }

    // MARK: Bytes

    private static func nomeDoPlugin(_ corpo: ArraySlice<UInt8>) -> String? {
        let b = corpo.startIndex
        guard corpo.count >= offsetDoNome + 32, (1...4).contains(corpo[b + offsetDoNome - 1]),
              (65...90).contains(corpo[b + offsetDoNome]) else { return nil }
        return texto(Array(corpo[(b + offsetDoNome)..<(b + offsetDoNome + 32)]), 0, 32)
    }

    /// Os começos dos registros EXS do bloco.
    private static func registros(_ b: [UInt8]) -> [Int] {
        let assinatura = Array("TBOS".utf8)
        var achados: [Int] = []
        var i = 16
        while i + 68 <= b.count {
            if b[i] == assinatura[0], b[i + 1] == assinatura[1], b[i + 2] == assinatura[2], b[i + 3] == assinatura[3] {
                achados.append(i - 16)
                i += 68
            } else {
                i += 1
            }
        }
        return achados
    }

    /// O caminho gravado é o da instalação da Apple; só a parte a partir de `Samples` vale na biblioteca local.
    private static func caminhoDaAmostra(_ b: [UInt8], _ registro: Int) -> String? {
        guard registro + 676 <= b.count, let pasta = texto(b, registro + 164, 256), let gravado = texto(b, registro + 420, 256) else { return nil }
        let nome = gravado.isEmpty ? (texto(b, registro + 20, 64) ?? "") : gravado
        let partes = pasta.split(separator: "/").map(String.init)
        guard !nome.isEmpty, !nome.contains("/"), let samples = partes.firstIndex(of: "Samples"), !partes.contains("..") else { return nil }
        return (partes[samples...] + [nome]).joined(separator: "/")
    }

    private static func u32(_ b: [UInt8], _ i: Int) -> Int? {
        guard i >= 0, i + 4 <= b.count else { return nil }
        return Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
    }

    private static func texto(_ b: [UInt8], _ i: Int, _ tamanho: Int) -> String? {
        guard i + tamanho <= b.count else { return nil }
        return String(bytes: b[i..<i + tamanho].prefix { $0 != 0 }, encoding: .utf8)
    }
}
