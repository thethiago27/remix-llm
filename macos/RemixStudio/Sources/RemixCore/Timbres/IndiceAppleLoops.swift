import Foundation

/// Metadados extraídos do cabeçalho binário CAF de um Apple Loop local (sem decodificar o áudio).
public struct AppleLoopInfo: Sendable, Equatable {
    public let url: URL
    public let nome: String
    public let categoria: String
    public let subcategoria: String
    public let genero: String
    public let beatCount: Int
    public let compassos: Double
    public let bpmOriginal: Double?
    public let tonica: Int?
    public let modo: Modo?
    public let timeSignature: String
    public let descritores: [String]

    public init(url: URL, nome: String, categoria: String, subcategoria: String, genero: String,
                beatCount: Int, compassos: Double, bpmOriginal: Double?, tonica: Int?, modo: Modo?,
                timeSignature: String, descritores: [String] = []) {
        self.url = url
        self.nome = nome
        self.categoria = categoria
        self.subcategoria = subcategoria
        self.genero = genero
        self.beatCount = beatCount
        self.compassos = compassos
        self.bpmOriginal = bpmOriginal
        self.tonica = tonica
        self.modo = modo
        self.timeSignature = timeSignature
        self.descritores = descritores
    }
}

/// Índice somente-leitura de Apple Loops locais (`~/Music/Logic Pro Library.bundle/Apple Loops`
/// e `/Library/Audio/Apple Loops`). Lê apenas os metadados de chunk CAF (`desc`, `pakt`, `uuid`).
public struct IndiceAppleLoops: Sendable {
    public let raizes: [URL]
    public let loops: [AppleLoopInfo]

    /// UUID padrão do Apple Loop para o dicionário de tags (`category`, `subcategory`, `genre`, `beat count`, `key signature`, `key type`).
    public static let uuidMetadadosAppleLoop: [UInt8] = [
        0x29, 0x81, 0x92, 0x73, 0xb5, 0xbf, 0x4a, 0xef,
        0xb7, 0x8d, 0x62, 0xd1, 0xef, 0x90, 0xbb, 0x2c,
    ]

    private struct ChaveCache: Hashable {
        let caminho: String
        let mtime: Date?
    }

    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var porChave: [ChaveCache: [AppleLoopInfo]] = [:]
    }

    private static let cache = Cache()

    /// Raízes padrão de Apple Loops em ordem de prioridade.
    public static func raizesPadrao(customizada: URL? = nil) -> [URL] {
        var lista: [URL] = []
        if let customizada {
            let sub = customizada.appendingPathComponent("Apple Loops", isDirectory: true)
            lista.append(sub)
            if customizada.lastPathComponent.lowercased() == "apple loops" {
                lista.append(customizada)
            }
        }
        lista.append(
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Music/Logic Pro Library.bundle/Apple Loops", isDirectory: true)
        )
        lista.append(URL(fileURLWithPath: "/Library/Audio/Apple Loops", isDirectory: true))
        return lista
    }

    /// Descobre e indexa os Apple Loops locais válidos (com cache em memória invalidado por `mtime`).
    public static func descobrir(customizada: URL? = nil) -> IndiceAppleLoops? {
        var raizesValidas: [URL] = []
        var todos: [AppleLoopInfo] = []
        var vistos: Set<String> = []
        for raiz in raizesPadrao(customizada: customizada) {
            let padrao = raiz.standardizedFileURL.path
            guard !vistos.contains(padrao) else { continue }
            vistos.insert(padrao)
            guard let achados = indexarPasta(raiz), !achados.isEmpty else { continue }
            raizesValidas.append(raiz)
            todos.append(contentsOf: achados)
        }
        guard !todos.isEmpty else { return nil }
        return IndiceAppleLoops(raizes: raizesValidas, loops: todos)
    }

    /// Indexa todos os `.caf` de uma pasta específica (útil também para testes).
    public static func indexarPasta(_ raiz: URL) -> [AppleLoopInfo]? {
        let fm = FileManager.default
        var ehPasta: ObjCBool = false
        guard fm.fileExists(atPath: raiz.path, isDirectory: &ehPasta), ehPasta.boolValue else { return nil }
        let mtime = (try? fm.attributesOfItem(atPath: raiz.path)[.modificationDate]) as? Date
        let chave = ChaveCache(caminho: raiz.standardizedFileURL.path, mtime: mtime)
        if let salvo = cache.lock.withLock({ cache.porChave[chave] }) { return salvo }

        guard let enumerador = fm.enumerator(
            at: raiz,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        var lista: [AppleLoopInfo] = []
        for case let url as URL in enumerador {
            guard url.pathExtension.lowercased() == "caf" else { continue }
            if let info = lerMetadadosCAF(url) {
                lista.append(info)
            }
        }
        lista.sort { $0.nome.localizedStandardCompare($1.nome) == .orderedAscending }
        cache.lock.withLock { cache.porChave[chave] = lista }
        return lista
    }

    /// Lê apenas os chunks de metadados (`desc`, `pakt`, `uuid`) de um arquivo `.caf` sem carregar o áudio.
    /// Para imediatamente em `csize < 0` (chunk `data` com tamanho `-1` até EOF).
    public static func lerMetadadosCAF(_ url: URL) -> AppleLoopInfo? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }

        guard let header = try? fh.read(upToCount: 8), header.count == 8 else { return nil }
        guard header[0] == 0x63, header[1] == 0x61, header[2] == 0x66, header[3] == 0x66 else { return nil } // "caff"

        var offset: UInt64 = 8
        var sampleRate: Double = 0
        var validFrames: Int64 = 0
        var tags: [String: String] = [:]

        while true {
            do { try fh.seek(toOffset: offset) } catch { break }
            guard let chunkHeader = try? fh.read(upToCount: 12), chunkHeader.count == 12 else { break }
            let tipo = String(bytes: chunkHeader[0..<4], encoding: .ascii) ?? ""
            let csize = lerInt64BE(chunkHeader, em: 4)
            offset &+= 12
            if csize < 0 { break } // chunk até EOF (ex.: `data` com -1)

            if tipo == "desc" && csize >= 8 {
                if let dados = try? fh.read(upToCount: 8), dados.count == 8 {
                    sampleRate = lerDoubleBE(dados, em: 0)
                }
            } else if tipo == "pakt" && csize >= 16 {
                if let dados = try? fh.read(upToCount: 16), dados.count == 16 {
                    validFrames = lerInt64BE(dados, em: 8)
                }
            } else if tipo == "uuid" && csize >= 20 && csize <= 65_536 {
                if let dados = try? fh.read(upToCount: Int(csize)), dados.count == Int(csize) {
                    let ehAppleLoop = zip(dados.prefix(16), uuidMetadadosAppleLoop).allSatisfy { $0 == $1 }
                    if ehAppleLoop {
                        tags = decodificarParesUTF8(dados.subdata(in: 16..<dados.count))
                    }
                }
            }

            if tipo == "data" { break }
            offset &+= UInt64(csize)
        }

        let beatCount = tags["beat count"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 0
        let timeSig = tags["time signature"]?.trimmingCharacters(in: .whitespaces) ?? ""
        let categoria = tags["category"]?.trimmingCharacters(in: .whitespaces) ?? ""
        let subcategoria = tags["subcategory"]?.trimmingCharacters(in: .whitespaces) ?? ""
        let genero = tags["genre"]?.trimmingCharacters(in: .whitespaces) ?? ""
        let descritores = (tags["descriptors"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let bpmOriginal: Double?
        if beatCount > 0 && validFrames > 0 && sampleRate > 0 {
            let duracaoS = Double(validFrames) / sampleRate
            let bpm = (Double(beatCount) * 60.0) / duracaoS
            bpmOriginal = (bpm.isFinite && bpm >= 40.0 && bpm <= 260.0) ? bpm : nil
        } else {
            bpmOriginal = nil
        }

        let tonica = tags["key signature"].flatMap(classeDaNotaAppleLoop)
        let modo: Modo? = switch tags["key type"]?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "major": .maior
        case "minor": .menor
        default: nil
        }

        let compassos = beatCount > 0 ? max(0.5, Double(beatCount) / 4.0) : 0.0
        return AppleLoopInfo(
            url: url,
            nome: url.deletingPathExtension().lastPathComponent,
            categoria: categoria,
            subcategoria: subcategoria,
            genero: genero,
            beatCount: beatCount,
            compassos: compassos,
            bpmOriginal: bpmOriginal,
            tonica: tonica,
            modo: modo,
            timeSignature: timeSig,
            descritores: descritores
        )
    }

    // MARK: Seleção determinística

    /// Seleciona o melhor loop rítmico (prioriza `Percussion`, depois `Drums`) compatível com `kit` e `bpmAlvo`.
    public func selecionarLoopRitmico(kit: String, bpmAlvo: Double) -> AppleLoopInfo? {
        let kitLow = kit.lowercased()
        let candidatos = loops.compactMap { loop -> (info: AppleLoopInfo, score: Double)? in
            guard loop.timeSignature == "4/4" else { return nil }
            guard [4, 8, 16].contains(loop.beatCount), loop.compassos >= 1.0 else { return nil }
            let cat = loop.categoria.lowercased()
            guard cat == "percussion" || cat == "drums" else { return nil }
            if let bpm = loop.bpmOriginal {
                guard bpm >= bpmAlvo * 0.65 && bpm <= bpmAlvo * 1.45 else { return nil }
            }

            var score = 0.0
            // Prioriza percussão (top loop: shaker, tambourine, clave, cowbell) para não brigar com kick/snare.
            if cat == "percussion" {
                score += 40.0
                let sub = loop.subcategoria.lowercased()
                if ["shaker", "tambourine", "clave", "cowbell"].contains(where: { sub.contains($0) }) { score += 12.0 }
            } else {
                let sub = loop.subcategoria.lowercased()
                if kitLow == "rock" && sub.contains("drum kit") { score += 20.0 }
                else if kitLow != "rock" && sub.contains("electronic") { score += 18.0 }
            }

            score += Self.scoreGenero(loop.genero, kit: kitLow)
            if let bpm = loop.bpmOriginal {
                score -= abs(bpm - bpmAlvo) * 0.4
            } else {
                score -= 10.0
            }
            return (loop, score)
        }
        return candidatos
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                return a.info.nome.localizedStandardCompare(b.info.nome) == .orderedAscending
            }
            .first?.info
    }

    /// Seleciona o melhor loop melódico/harmônico (`Keyboards`/`Guitars`) no mesmo modo de `tom`, com transposição `|semitons| <= 4`.
    public func selecionarLoopMelodico(kit: String, bpmAlvo: Double, tom: Tonalidade) -> (loop: AppleLoopInfo, semitons: Int)? {
        let kitLow = kit.lowercased()
        let candidatos = loops.compactMap { loop -> (info: AppleLoopInfo, semitons: Int, score: Double)? in
            guard loop.timeSignature == "4/4" else { return nil }
            guard [8, 16].contains(loop.beatCount), loop.compassos >= 2.0 else { return nil }
            let cat = loop.categoria.lowercased()
            guard cat == "keyboards" || cat == "guitars" else { return nil }
            guard loop.modo == tom.modo, let tonicaLoop = loop.tonica else { return nil }
            guard let bpm = loop.bpmOriginal, bpm >= bpmAlvo * 0.70 && bpm <= bpmAlvo * 1.35 else { return nil }

            let raw = (tom.tonica - tonicaLoop + 12) % 12
            let semitons = raw > 6 ? raw - 12 : raw
            guard abs(semitons) <= 4 else { return nil }

            var score = Self.scoreGenero(loop.genero, kit: kitLow)
            let sub = loop.subcategoria.lowercased()
            switch kitLow {
            case "house":
                if sub.contains("synthesizer") || sub.contains("electric piano") || sub.contains("clavinet") { score += 16.0 }
            case "funk":
                if sub.contains("clavinet") || sub.contains("electric guitar") || sub.contains("electric piano") { score += 18.0 }
            case "rock":
                if sub.contains("electric guitar") || sub.contains("piano") { score += 18.0 }
            default:
                break
            }
            score -= Double(abs(semitons)) * 5.0
            score -= abs(bpm - bpmAlvo) * 0.35
            return (loop, semitons, score)
        }
        return candidatos
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                return a.info.nome.localizedStandardCompare(b.info.nome) == .orderedAscending
            }
            .first
            .map { ($0.info, $0.semitons) }
    }

    // MARK: Auxiliares

    private static func scoreGenero(_ genero: String, kit: String) -> Double {
        let g = genero.lowercased()
        switch kit {
        case "house":
            if g == "house" || g == "tech house" { return 30.0 }
            if g.contains("electronic") || g.contains("techno") { return 20.0 }
            if g.contains("funk") { return 10.0 }
            return 0.0
        case "funk":
            if g == "funk" { return 30.0 }
            if g.contains("rnb") || g.contains("hip hop") { return 18.0 }
            if g.contains("electronic") { return 10.0 }
            return 0.0
        case "rock":
            if g.contains("rock") || g.contains("indie") { return 30.0 }
            if g == "funk" { return 12.0 }
            return 0.0
        default:
            return 0.0
        }
    }

    private static func decodificarParesUTF8(_ data: Data) -> [String: String] {
        guard data.count >= 4 else { return [:] }
        let count = Int(lerUInt32BE(data, em: 0))
        guard count > 0 && count <= 256 else { return [:] }
        let resto = data.subdata(in: 4..<data.count)
        let partes = resto.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var mapa: [String: String] = [:]
        var i = 0
        var pares = 0
        while pares < count && i + 1 < partes.count {
            let chave = partes[i].lowercased()
            let valor = partes[i + 1]
            if !chave.isEmpty { mapa[chave] = valor }
            i += 2
            pares += 1
        }
        return mapa
    }

    private static func classeDaNotaAppleLoop(_ texto: String) -> Int? {
        let mapa: [String: Int] = [
            "C": 0, "C#": 1, "DB": 1, "D": 2, "D#": 3, "EB": 3,
            "E": 4, "FB": 4, "E#": 5, "F": 5, "F#": 6, "GB": 6,
            "G": 7, "G#": 8, "AB": 8, "A": 9, "A#": 10, "BB": 10,
            "B": 11, "CB": 11,
        ]
        return mapa[texto.trimmingCharacters(in: .whitespaces).uppercased()]
    }

    private static func lerUInt32BE(_ data: Data, em offset: Int) -> UInt32 {
        let s = data.startIndex + offset
        return (UInt32(data[s]) << 24) | (UInt32(data[s + 1]) << 16) | (UInt32(data[s + 2]) << 8) | UInt32(data[s + 3])
    }

    private static func lerInt64BE(_ data: Data, em offset: Int) -> Int64 {
        let s = data.startIndex + offset
        var v: UInt64 = 0
        for i in 0..<8 { v = (v << 8) | UInt64(data[s + i]) }
        return Int64(bitPattern: v)
    }

    private static func lerDoubleBE(_ data: Data, em offset: Int) -> Double {
        Double(bitPattern: UInt64(bitPattern: lerInt64BE(data, em: offset)))
    }
}
