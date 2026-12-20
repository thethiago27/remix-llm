import Foundation

/// Resumo leve da biblioteca local do Logic Pro detectada no Mac.
public struct ResumoBibliotecaLogic: Sendable, Equatable {
    public let raiz: URL?
    public let totalKitsBateria: Int
    public let totalEXS: Int
    public let totalAppleLoops: Int

    public init(raiz: URL?, totalKitsBateria: Int, totalEXS: Int, totalAppleLoops: Int = 0) {
        self.raiz = raiz
        self.totalKitsBateria = totalKitsBateria
        self.totalEXS = totalEXS
        self.totalAppleLoops = totalAppleLoops
    }

    public var encontrada: Bool { raiz != nil }

    public var descricao: String {
        guard let raiz else { return "Não encontrada (usando Banco Livre)" }
        let loops = totalAppleLoops > 0 ? " · \(totalAppleLoops) Apple Loops" : ""
        return "\(raiz.lastPathComponent) — \(totalKitsBateria) kit(s) de bateria · \(totalEXS) instrumento(s) .exs\(loops)"
    }
}

/// Kit de bateria mapeado para os 4 slots do `RemixMotor` (`kick`, `clap`, `hat`, `perc`).
public struct KitLogicPro: Sendable, Equatable {
    public let nome: String
    public let kick: URL?
    public let clap: URL?
    public let hat: URL?
    public let perc: URL?

    public var slots: [URL?] { [kick, clap, hat, perc] }
}

/// Um instrumento Sampler (`.exs`) encontrado na biblioteca local do Logic Pro.
public struct InstrumentoEXS: Sendable, Equatable {
    public let nome: String
    public let url: URL
    public let caminhoRelativo: String
}

/// Índice somente-leitura da biblioteca local do Logic Pro (`~/Music/Logic Pro Library.bundle`,
/// `/Library/Application Support/Logic` ou pasta customizada).
public struct IndiceLogicPro: Sendable {
    public let raiz: URL
    public let kitsBateria: [KitLogicPro]
    public let instrumentosEXS: [InstrumentoEXS]

    private struct ChaveCache: Hashable {
        let caminho: String
        let mtime: Date?
    }

    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var porChave: [ChaveCache: IndiceLogicPro] = [:]
    }

    private static let cache = Cache()

    /// Raízes padrão verificadas em ordem de prioridade.
    public static func raizesPadrao(customizada: URL? = nil) -> [URL] {
        var lista: [URL] = []
        if let customizada { lista.append(customizada) }
        lista.append(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/Logic Pro Library.bundle", isDirectory: true))
        lista.append(URL(fileURLWithPath: "/Library/Application Support/Logic", isDirectory: true))
        return lista
    }

    /// Descobre e indexa a primeira biblioteca do Logic Pro válida (com cache invalidado por `mtime`).
    public static func descobrir(customizada: URL? = nil) -> IndiceLogicPro? {
        for raiz in raizesPadrao(customizada: customizada) {
            if let indice = indexar(raiz: raiz), (!indice.kitsBateria.isEmpty || !indice.instrumentosEXS.isEmpty) {
                return indice
            }
        }
        return nil
    }

    /// Resumo para UI (Preferências ▸ Timbres).
    public static func resumo(customizada: URL? = nil) -> ResumoBibliotecaLogic {
        let totalLoops = IndiceAppleLoops.descobrir(customizada: customizada)?.loops.count ?? 0
        guard let indice = descobrir(customizada: customizada) else {
            return ResumoBibliotecaLogic(raiz: nil, totalKitsBateria: 0, totalEXS: 0, totalAppleLoops: totalLoops)
        }
        return ResumoBibliotecaLogic(raiz: indice.raiz, totalKitsBateria: indice.kitsBateria.count,
                                     totalEXS: indice.instrumentosEXS.count, totalAppleLoops: totalLoops)
    }

    /// Indexa uma raiz específica (útil também para testes com diretórios temporários).
    public static func indexar(raiz: URL) -> IndiceLogicPro? {
        let fm = FileManager.default
        var ehPasta: ObjCBool = false
        guard fm.fileExists(atPath: raiz.path, isDirectory: &ehPasta), ehPasta.boolValue else { return nil }
        let mtime = (try? fm.attributesOfItem(atPath: raiz.path)[.modificationDate]) as? Date
        let chave = ChaveCache(caminho: raiz.standardizedFileURL.path, mtime: mtime)
        if let salvo = cache.lock.withLock({ cache.porChave[chave] }) { return salvo }

        let kits = escanearKits(em: raiz, fm: fm)
        let exs = escanearEXS(em: raiz, fm: fm)
        let indice = IndiceLogicPro(raiz: raiz, kitsBateria: kits, instrumentosEXS: exs)
        cache.lock.withLock { cache.porChave[chave] = indice }
        return indice
    }

    /// Escolhe o kit mais adequado do Logic para o estilo (`house`, `funk`, `rock`).
    /// Retorna `nil` para `rock` quando só há kits eletrônicos (permitindo cair no kit Power/Rock do Banco Livre).
    public func kit(para estilo: String) -> KitLogicPro? {
        let alvo = estilo.lowercased()
        switch alvo {
        case "house":
            return kitsBateria.first { Self.nomeContem($0.nome, ["lunar bump", "green lights", "phantoms", "house", "club", "tech"]) }
                ?? kitsBateria.first { !Self.ehKitAcustico($0.nome) }
        case "funk":
            return kitsBateria.first { Self.nomeContem($0.nome, ["linndrum", "funk", "groove", "pucker pop", "rose"]) }
                ?? kitsBateria.first { !Self.ehKitAcustico($0.nome) }
        case "rock":
            return kitsBateria.first { Self.ehKitAcustico($0.nome) }
        default:
            return kitsBateria.first
        }
    }

    /// Resolve o arquivo `.exs` mais adequado para um identificador de instrumento ou baixo do `RemixMotor`.
    /// Timbres característicos de síntese (`supersaw`, `acid`, `808`, `reese`, `sintetizado`) só casam por nome exato.
    public func instrumentoEXS(para nomeInstrumento: String) -> InstrumentoEXS? {
        let alvo = nomeInstrumento.lowercased()
        let regras: (incluir: [String], excluir: [String])
        switch alvo {
        case "piano":
            regras = (["acoustic piano", "steinway", "grand piano", "yamaha", "electric piano", "rhodes", "wurlitzer", "suitcase", "upright piano", "piano"],
                      ["warbly", "toy", "broken", "horror", "detuned"])
        case "orgao":
            regras = (["organ", "hammond", "b3", "drawbar", "rotary"], ["toy"])
        case "guitarra":
            regras = (["electric guitar", "acoustic guitar", "guitar", "strat", "tele", "nylon", "steel string"], ["bass", "fx"])
        case "pad":
            regras = (["floating flugels", "worn tape", "warm pad", "pad", "string swell", "swell", "strings"], ["bell", "perc"])
        case "sino":
            regras = (["fm bell", "creepy bells", "bell", "chime", "celesta", "glockenspiel", "vibraphone"], [])
        case "lead":
            regras = (["big horn", "vocal star", "lead"], ["pad", "bass"])
        case "stab":
            regras = (["stab", "brass", "horn", "chord"], ["bass"])
        case "pluck":
            regras = (["pluck", "harp", "marimba", "kalimba", "pizzicato"], [])
        case "baixo_eletrico":
            regras = (["electric bass", "finger bass", "picked bass", "p-bass", "j-bass", "jazz bass", "precision bass"], ["synth", "808", "sub"])
        case "slap":
            regras = (["slap bass", "snappy bass", "slap"], [])
        // Timbres onde a síntese C++20 do motor já é especializada: só usa Logic se houver match explícito.
        case "supersaw":
            regras = (["supersaw", "super saw"], [])
        case "acid":
            regras = (["acid", "tb-303", "303"], [])
        case "808":
            regras = (["808 bass", "tr-808"], [])
        case "reese":
            regras = (["reese"], [])
        case "sintetizado":
            return nil
        default:
            return nil
        }

        // Evita mapear kits de bateria para instrumentos melódicos/baixo.
        let candidatos = instrumentosEXS.filter { item in
            let pathLow = item.caminhoRelativo.lowercased()
            if pathLow.contains("drums & percussion") || pathLow.contains("drum kit") { return false }
            let nomeLow = item.nome.lowercased()
            if regras.excluir.contains(where: { nomeLow.contains($0) || pathLow.contains($0) }) { return false }
            return true
        }
        // Prioridade pela ordem das palavras-chave em `incluir`.
        for palavra in regras.incluir {
            if let achado = candidatos.first(where: { $0.nome.lowercased().contains(palavra) }) {
                return achado
            }
            if let achado = candidatos.first(where: { $0.caminhoRelativo.lowercased().contains(palavra) }) {
                return achado
            }
        }
        return nil
    }

    // MARK: Escaneamento

    private static let extensoesAudio: Set<String> = ["caf", "aif", "aiff", "wav"]

    private static func escanearKits(em raiz: URL, fm: FileManager) -> [KitLogicPro] {
        let pastaSamples = raiz.appendingPathComponent("Samples", isDirectory: true)
        guard let enumerador = fm.enumerator(
            at: pastaSamples,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var arquivosPorPasta: [URL: [URL]] = [:]
        for case let url as URL in enumerador {
            guard extensoesAudio.contains(url.pathExtension.lowercased()) else { continue }
            let rel = url.path.lowercased()
            guard rel.contains("drum") || rel.contains("percussion") || rel.contains("kit") else { continue }
            let pasta = url.deletingLastPathComponent()
            arquivosPorPasta[pasta, default: []].append(url)
        }

        var kits: [KitLogicPro] = []
        for (pasta, arquivos) in arquivosPorPasta.sorted(by: { $0.key.path < $1.key.path }) {
            let ordenados = arquivos.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            let kick = escolherSample(ordenados, preferir: ["kick 1", "kick", "bd", "bass drum"], evitar: ["sub only", "fx", "reverse"])
            let clap = escolherSample(ordenados, preferir: ["clap 1", "clap", "snare 1", "snare", "rim"], evitar: ["fx", "reverse", "roll"])
            let hat = escolherSample(ordenados, preferir: ["hi-hat 1", "hi-hat closed", "closed hat", "hh closed", "hi-hat", "hat"],
                                     evitar: ["open", "pedal", "fx", "crash", "ride"])
            let perc = escolherSample(ordenados, preferir: ["perc 1", "perc", "shaker", "conga", "cowbell", "cabasa", "tambourine", "snap", "rim"],
                                      evitar: ["fx", "reverse"])
            guard kick != nil || clap != nil || hat != nil || perc != nil else { continue }
            let nome = pasta.lastPathComponent
                .replacingOccurrences(of: " Kit", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            kits.append(KitLogicPro(nome: nome, kick: kick, clap: clap, hat: hat, perc: perc))
        }
        return kits
    }

    private static func escanearEXS(em raiz: URL, fm: FileManager) -> [InstrumentoEXS] {
        let base = raiz.appendingPathComponent("Plug-In Settings/Sampler", isDirectory: true)
        let pastaEXS = fm.fileExists(atPath: base.path) ? base : raiz
        guard let enumerador = fm.enumerator(
            at: pastaEXS,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var lista: [InstrumentoEXS] = []
        let prefixo = raiz.standardizedFileURL.path
        for case let url as URL in enumerador {
            guard url.pathExtension.lowercased() == "exs" else { continue }
            let nome = url.deletingPathExtension().lastPathComponent
            let completo = url.standardizedFileURL.path
            let rel = completo.hasPrefix(prefixo) ? String(completo.dropFirst(prefixo.count)) : completo
            lista.append(InstrumentoEXS(nome: nome, url: url, caminhoRelativo: rel))
        }
        return lista.sorted { $0.nome.localizedStandardCompare($1.nome) == .orderedAscending }
    }

    private static func escolherSample(_ arquivos: [URL], preferir: [String], evitar: [String]) -> URL? {
        for palavra in preferir {
            if let achado = arquivos.first(where: { url in
                let n = url.deletingPathExtension().lastPathComponent.lowercased()
                return n.contains(palavra) && !evitar.contains(where: { n.contains($0) })
            }) {
                return achado
            }
        }
        return nil
    }

    private static func nomeContem(_ texto: String, _ termos: [String]) -> Bool {
        let baixo = texto.lowercased()
        return termos.contains { baixo.contains($0) }
    }

    private static func ehKitAcustico(_ nome: String) -> Bool {
        nomeContem(nome, ["acoustic", "rock", "studio", "vintage", "drum kit", "live", "roots", "so cal", "brooklyn", "liverpool", "heavy"])
    }
}
