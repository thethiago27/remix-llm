import AVFoundation
import Foundation

/// Candidato de arquivo descoberto numa Fonte de Sons antes da leitura do cabeçalho.
/// Permite ao Indexador comparar `(tamanho, mtime)` para reler só o que mudou (Requisito 3.3).
public struct ArquivoDescoberto: Sendable, Equatable {
    public let fonte: FonteDeSons
    public let fonteID: String
    public let raiz: URL
    public let caminhoRelativo: String
    public let url: URL
    public let tamanho: Int64
    public let mtime: Double
    public let prioridadeRaiz: Int

    public var chaveNoIndice: String {
        "\(raiz.standardizedFileURL.path)/\(caminhoRelativo)"
    }
}

/// Erro disparado quando um arquivo específico de uma Fonte de Sons não pode ser lido ou tem cabeçalho inválido.
public struct ErroDeLeituraDeSom: Error, Sendable {
    public let motivo: String
    public init(_ motivo: String) { self.motivo = motivo }
}

/// Varredura somente-leitura das Fontes de Sons e extração de metadados (Requisitos 2.1–2.4, 2.8, 4.1–4.7).
public enum FontesDeSons {
    public static let extensoesLoopUsuario: Set<String> = ["wav", "aif", "aiff", "caf"]
    public static let contagensDeTempos = [4, 8, 16, 32]
    public static let faixaBPMInferencia: ClosedRange<Double> = 70.0...180.0
    public static let bpmReferenciaInferencia = 120.0

    // MARK: Cálculos puros de BPM e tom (Requisitos 4.2, 4.4, 4.5, 4.6, 4.7)

    /// Requisito 4.2 (Property 3): BPM = tempos * 60 / duracaoSegundos.
    public static func calcularBPM(beatCount: Int, duracaoSegundos: Double) -> Double? {
        guard beatCount > 0, duracaoSegundos.isFinite, duracaoSegundos > 0 else { return nil }
        let bpm = (Double(beatCount) * 60.0) / duracaoSegundos
        return (bpm.isFinite && bpm > 0) ? bpm : nil
    }

    /// Requisitos 4.6 e 4.7 (Property 4): escolhe em {4, 8, 16, 32} a contagem que dá BPM em [70, 180]
    /// mais próximo de 120, com empate pela menor contagem.
    public static func inferirBPM(duracaoSegundos: Double) -> (bpm: Double, beatCount: Int)? {
        guard duracaoSegundos.isFinite, duracaoSegundos > 0 else { return nil }
        var melhor: (bpm: Double, beatCount: Int, dist: Double)?
        for tempos in contagensDeTempos {
            guard let bpm = calcularBPM(beatCount: tempos, duracaoSegundos: duracaoSegundos),
                  faixaBPMInferencia.contains(bpm) else { continue }
            let dist = abs(bpm - bpmReferenciaInferencia)
            if let atual = melhor {
                if dist < atual.dist - 1e-12 || (abs(dist - atual.dist) <= 1e-12 && tempos < atual.beatCount) {
                    melhor = (bpm, tempos, dist)
                }
            } else {
                melhor = (bpm, tempos, dist)
            }
        }
        return melhor.map { ($0.bpm, $0.beatCount) }
    }

    /// Requisito 4.4: procura no nome um número de 60 a 200 separado por espaço, hífen, sublinhado ou ponto,
    /// seguido ou não de "bpm", aceitando se resultar em 4, 8, 16 ou 32 tempos na duração com tolerância de 2%.
    public static func lerBPMDoNome(_ nomeSemExtensao: String, duracaoSegundos: Double) -> (bpm: Double, beatCount: Int)? {
        guard duracaoSegundos.isFinite, duracaoSegundos > 0 else { return nil }
        let texto = nomeSemExtensao.replacingOccurrences(of: "_", with: " ")
        let pattern = #"(?:^|[\s\-\._])(\d{2,3})(?:\s*bpm)?(?=$|[\s\-\._])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(texto.startIndex..<texto.endIndex, in: texto)
        for match in regex.matches(in: texto, options: [], range: range) {
            guard let g = Range(match.range(at: 1), in: texto),
                  let candidato = Double(texto[g]),
                  candidato >= 60.0, candidato <= 200.0 else { continue }
            let temposReais = (candidato * duracaoSegundos) / 60.0
            for alvo in contagensDeTempos {
                let desvio = abs(temposReais - Double(alvo)) / Double(alvo)
                if desvio <= 0.02 {
                    return (candidato, alvo)
                }
            }
        }
        return nil
    }

    /// Requisito 4.5: extrai tônica e modo do nome (`Am`, `C#min`, `F maj`, `Ebm`, etc.).
    public static func lerTomDoNome(_ nomeSemExtensao: String) -> (tonica: Int, modo: Modo)? {
        let pattern = #"(?:^|[\s\-_\.])([A-G])(#|b)?\s?(maj|major|min|minor|m)?(?=$|[\s\-_\.])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(nomeSemExtensao.startIndex..<nomeSemExtensao.endIndex, in: nomeSemExtensao)
        let notas: [String: Int] = [
            "C": 0, "C#": 1, "DB": 1, "D": 2, "D#": 3, "EB": 3,
            "E": 4, "FB": 4, "E#": 5, "F": 5, "F#": 6, "GB": 6,
            "G": 7, "G#": 8, "AB": 8, "A": 9, "A#": 10, "BB": 10,
            "B": 11, "CB": 11,
        ]
        let palavrasComunsIgnoradas: Set<String> = ["A", "B", "C", "D", "E", "F", "G"]
        for match in regex.matches(in: nomeSemExtensao, options: [], range: range) {
            guard let rNota = Range(match.range(at: 1), in: nomeSemExtensao) else { continue }
            let acidente = Range(match.range(at: 2), in: nomeSemExtensao).map { String(nomeSemExtensao[$0]).uppercased() } ?? ""
            let sufixo = Range(match.range(at: 3), in: nomeSemExtensao).map { String(nomeSemExtensao[$0]).lowercased() } ?? ""
            // Uma letra sozinha sem acidente nem modo ("A", "E") pode ser artigo/palavra em inglês ou português; exige acidente ou modo,
            // ou estar explicitamente acompanhada de `maj`/`min`/`m`.
            if acidente.isEmpty && sufixo.isEmpty && palavrasComunsIgnoradas.contains(String(nomeSemExtensao[rNota])) {
                continue
            }
            let chaveNota = String(nomeSemExtensao[rNota]).uppercased() + acidente
            guard let tonica = notas[chaveNota] else { continue }
            let modo: Modo = switch sufixo {
            case "m", "min", "minor": .menor
            case "maj", "major": .maior
            default: .maior
            }
            return (tonica, modo)
        }
        return nil
    }

    // MARK: Configuração de raízes para varredura

    public struct ConfiguracaoDeFontes: Sendable {
        public var logicCustomizado: URL?
        public var raizesAppleLoops: [URL]?
        /// Pastas das peças de kit do Logic. `nil` usa as da biblioteca instalada, ou nenhuma quando `raizesAppleLoops` foi trocada.
        public var raizesDePatches: [URL]?
        public var pastasDoUsuario: [URL]
        public var fontesLigadas: Set<FonteDeSons>

        public init(
            logicCustomizado: URL? = nil,
            raizesAppleLoops: [URL]? = nil,
            raizesDePatches: [URL]? = nil,
            pastasDoUsuario: [URL] = [],
            fontesLigadas: Set<FonteDeSons> = Set(FonteDeSons.allCases)
        ) {
            self.logicCustomizado = logicCustomizado
            self.raizesAppleLoops = raizesAppleLoops
            self.raizesDePatches = raizesDePatches
            self.pastasDoUsuario = pastasDoUsuario
            self.fontesLigadas = fontesLigadas
        }
    }

    // MARK: Descoberta leve (sem abrir áudio)

    /// Descobre todos os arquivos elegíveis das fontes ligadas, sem ler cabeçalhos de áudio.
    public static func descobrirArquivos(config: ConfiguracaoDeFontes) -> [ArquivoDescoberto] {
        var saida: [ArquivoDescoberto] = []
        let fm = FileManager.default

        if config.fontesLigadas.contains(.appleLoops) {
            let raizes = config.raizesAppleLoops ?? raizesAppleLoopsUnicas(customizada: config.logicCustomizado)
            for (prioridade, raiz) in raizes.enumerated() {
                saida.append(contentsOf: enumerarArquivos(
                    raiz: raiz, fonte: .appleLoops, fonteID: "apple",
                    extensoes: ["caf"], prioridadeRaiz: prioridade, fm: fm
                ))
            }
        }

        if config.fontesLigadas.contains(.pastaDoUsuario) {
            for pasta in config.pastasDoUsuario {
                guard pastaExiste(pasta, fm: fm) else { continue }
                let fid = FormadorDeID.fonteIDUsuario(pasta: pasta)
                saida.append(contentsOf: enumerarArquivos(
                    raiz: pasta, fonte: .pastaDoUsuario, fonteID: fid,
                    extensoes: extensoesLoopUsuario, prioridadeRaiz: 0, fm: fm
                ))
            }
        }

        if config.fontesLigadas.contains(.patchesDoLogic) {
            let raizes = config.raizesDePatches ?? (config.raizesAppleLoops == nil ? raizesDePatches(customizada: config.logicCustomizado) : [])
            for (prioridade, raiz) in raizes.enumerated() {
                saida.append(contentsOf: enumerarPatches(raiz: raiz, prioridadeRaiz: prioridade, fm: fm))
            }
        }

        return saida
    }

    /// Lê um arquivo descoberto em `[RecursoDeSomBruto]` (um item por loop).
    /// Só lê metadados do cabeçalho, sem decodificar o áudio (Requisito 3.7).
    public static func lerRecursos(de arquivo: ArquivoDescoberto) throws -> [RecursoDeSomBruto] {
        switch arquivo.fonte {
        case .appleLoops:
            return [try lerAppleLoopBruto(arquivo)]
        case .pastaDoUsuario:
            return [try lerLoopUsuarioBruto(arquivo)]
        case .patchesDoLogic:
            return try lerBatidaBruta(arquivo).map { [$0] } ?? []
        }
    }

    /// Função de conveniência que varre todas as fontes ligadas de uma vez (útil para testes e índice em memória).
    public static func varrerTodas(config: ConfiguracaoDeFontes) -> (recursos: [RecursoDeSomBruto], ignorados: Int) {
        var brutos: [RecursoDeSomBruto] = []
        var ignorados = 0
        for arquivo in descobrirArquivos(config: config) {
            do {
                brutos.append(contentsOf: try lerRecursos(de: arquivo))
            } catch {
                ignorados += 1
            }
        }
        return (brutos, ignorados)
    }

    // MARK: Leitores individuais

    private static func lerAppleLoopBruto(_ arquivo: ArquivoDescoberto) throws -> RecursoDeSomBruto {
        guard let info = IndiceAppleLoops.lerMetadadosCAF(arquivo.url) else {
            throw ErroDeLeituraDeSom("CAF inválido ou ilegível: \(arquivo.caminhoRelativo)")
        }
        let papel = AtribuidorDePapel.papel(
            categoria: info.categoria, subcategoria: info.subcategoria, descritores: info.descritores
        )
        let compassos = info.beatCount > 0 && info.beatCount % 4 == 0 ? info.beatCount / 4 : 0
        return RecursoDeSomBruto(
            tipo: .loop, fonte: .appleLoops, fonteID: "apple", raiz: arquivo.raiz,
            caminhoRelativo: arquivo.caminhoRelativo, nome: info.nome,
            pacote: pacoteDe(arquivo.caminhoRelativo, fallback: "Apple Loops"),
            categoria: info.categoria, subcategoria: info.subcategoria, genero: info.genero,
            descritores: info.descritores, beatCount: info.beatCount, compassos: compassos,
            bpmOriginal: info.bpmOriginal, tonica: info.tonica, modo: info.modo,
            timeSignature: info.timeSignature, papelPadrao: papel.padrao,
            papeisPermitidos: papel.permitidos, ganhoCalibracaoDB: 0,
            tamanhoArquivo: arquivo.tamanho, mtimeArquivo: arquivo.mtime,
            prioridadeRaiz: arquivo.prioridadeRaiz
        )
    }

    private static func lerLoopUsuarioBruto(_ arquivo: ArquivoDescoberto) throws -> RecursoDeSomBruto {
        let nome = arquivo.url.deletingPathExtension().lastPathComponent
        let ext = arquivo.url.pathExtension.lowercased()

        // Requisito 4.3: se tem chunk de metadados Apple Loop, lê como a Fonte Apple Loops.
        if ext == "caf", let info = IndiceAppleLoops.lerMetadadosCAF(arquivo.url),
           info.beatCount > 0 || !info.timeSignature.isEmpty || !info.categoria.isEmpty {
            let papel = AtribuidorDePapel.papel(
                categoria: info.categoria, subcategoria: info.subcategoria, descritores: info.descritores
            )
            let compassos = info.beatCount > 0 && info.beatCount % 4 == 0 ? info.beatCount / 4 : 0
            return RecursoDeSomBruto(
                tipo: .loop, fonte: .pastaDoUsuario, fonteID: arquivo.fonteID, raiz: arquivo.raiz,
                caminhoRelativo: arquivo.caminhoRelativo, nome: info.nome,
                pacote: pacoteDe(arquivo.caminhoRelativo, fallback: arquivo.raiz.lastPathComponent),
                categoria: info.categoria, subcategoria: info.subcategoria, genero: info.genero,
                descritores: info.descritores, beatCount: info.beatCount, compassos: compassos,
                bpmOriginal: info.bpmOriginal, tonica: info.tonica, modo: info.modo,
                timeSignature: info.timeSignature.isEmpty ? "4/4" : info.timeSignature,
                papelPadrao: papel.padrao, papeisPermitidos: papel.permitidos,
                ganhoCalibracaoDB: 0, tamanhoArquivo: arquivo.tamanho, mtimeArquivo: arquivo.mtime,
                prioridadeRaiz: arquivo.prioridadeRaiz
            )
        }

        // Lê só o cabeçalho via AVAudioFile (Requisito 3.7: sem decodificar o áudio).
        guard let avFile = try? AVAudioFile(forReading: arquivo.url) else {
            throw ErroDeLeituraDeSom("Cabeçalho de áudio inválido: \(arquivo.caminhoRelativo)")
        }
        let sr = avFile.fileFormat.sampleRate
        let frames = avFile.length
        guard sr.isFinite, sr > 0, frames > 0 else {
            throw ErroDeLeituraDeSom("Duração inválida: \(arquivo.caminhoRelativo)")
        }
        let duracaoS = Double(frames) / sr

        // Requisitos 4.4, 4.6, 4.7: BPM pelo nome, senão inferido pela duração.
        let bpmPar = lerBPMDoNome(nome, duracaoSegundos: duracaoS) ?? inferirBPM(duracaoSegundos: duracaoS)
        let tom = lerTomDoNome(nome)
        let tokens = nome
            .split { !$0.isLetter && !$0.isNumber }
            .map { String($0) }
            .filter { $0.count >= 2 }
        let papel = AtribuidorDePapel.papel(categoria: "", subcategoria: "", descritores: tokens)

        return RecursoDeSomBruto(
            tipo: .loop, fonte: .pastaDoUsuario, fonteID: arquivo.fonteID, raiz: arquivo.raiz,
            caminhoRelativo: arquivo.caminhoRelativo, nome: nome,
            pacote: pacoteDe(arquivo.caminhoRelativo, fallback: arquivo.raiz.lastPathComponent),
            categoria: "", subcategoria: "", genero: "", descritores: tokens,
            beatCount: bpmPar?.beatCount ?? 0,
            compassos: (bpmPar?.beatCount ?? 0) / 4,
            bpmOriginal: bpmPar?.bpm,
            tonica: tom?.tonica, modo: tom?.modo,
            timeSignature: "4/4",
            papelPadrao: papel.padrao, papeisPermitidos: papel.permitidos,
            ganhoCalibracaoDB: 0, tamanhoArquivo: arquivo.tamanho, mtimeArquivo: arquivo.mtime,
            prioridadeRaiz: arquivo.prioridadeRaiz
        )
    }

    /// Uma peça de kit do Logic. `nil` quando o patch não serve (tem efeitos, outro instrumento) ou a amostra dele não foi baixada: não é erro.
    private static func lerBatidaBruta(_ arquivo: ArquivoDescoberto) throws -> RecursoDeSomBruto? {
        let lido: LeitorDePatch
        do {
            lido = try LeitorDePatch(patch: arquivo.url)
        } catch LeitorDePatch.Erro.naoSuportado {
            return nil
        } catch {
            throw ErroDeLeituraDeSom("Patch do Logic ilegível: \(arquivo.caminhoRelativo)")
        }
        guard lido.amostra(doPatch: arquivo.url) != nil else { return nil }
        let nome = arquivo.url.deletingPathExtension().lastPathComponent
        // "Kick 2 - Lo-Fi Hype": a peça e o kit
        let kit = nome.range(of: " - ").map { String(nome[$0.upperBound...]) } ?? ""
        let (peca, papel, permitidos) = AtribuidorDePapel.batida(pasta: arquivo.caminhoRelativo.split(separator: "/").first.map(String.init) ?? "")
        let tags = LeitorDePatch.tags(doPatch: arquivo.url)
        return RecursoDeSomBruto(
            tipo: .batida, fonte: .patchesDoLogic, fonteID: arquivo.fonteID, raiz: arquivo.raiz,
            caminhoRelativo: arquivo.caminhoRelativo, nome: nome, pacote: kit,
            categoria: "Drums", subcategoria: peca, genero: tags.genero, descritores: tags.descritores,
            papelPadrao: papel, papeisPermitidos: permitidos,
            ganhoCalibracaoDB: Float(lido.volumeDB), tamanhoArquivo: arquivo.tamanho, mtimeArquivo: arquivo.mtime,
            prioridadeRaiz: arquivo.prioridadeRaiz
        )
    }

    // MARK: Auxiliares

    /// As pastas das peças de kit: a da biblioteca escolhida pelo usuário e a da biblioteca padrão do Logic.
    static func raizesDePatches(customizada: URL?) -> [URL] {
        let padrao = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/Logic Pro Library.bundle", isDirectory: true)
        var vistos = Set<String>()
        return [customizada, padrao].compactMap { $0?.appendingPathComponent(LeitorDePatch.pastaDasPecas, isDirectory: true) }
            .filter { vistos.insert($0.standardizedFileURL.path).inserted }
    }

    /// Os patches são pastas: o tamanho e a data que o índice compara são os do `#Root.cst`.
    private static func enumerarPatches(raiz: URL, prioridadeRaiz: Int, fm: FileManager) -> [ArquivoDescoberto] {
        guard pastaExiste(raiz, fm: fm), let enumerador = fm.enumerator(at: raiz, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        let prefixo = raiz.standardizedFileURL.path
        var saida: [ArquivoDescoberto] = []
        for case let url as URL in enumerador where url.pathExtension.lowercased() == "patch" {
            enumerador.skipDescendants()
            let (tamanho, mtime) = statArquivo(url.appendingPathComponent(LeitorDePatch.nomeDoArquivo), fm: fm)
            guard tamanho > 0 else { continue }
            saida.append(ArquivoDescoberto(
                fonte: .patchesDoLogic, fonteID: RecursoDeSom.fonteIDPadrao(para: .patchesDoLogic), raiz: raiz,
                caminhoRelativo: caminhoRelativo(de: url, em: prefixo), url: url, tamanho: tamanho, mtime: mtime, prioridadeRaiz: prioridadeRaiz
            ))
        }
        return saida.sorted { $0.caminhoRelativo < $1.caminhoRelativo }
    }

    private static func raizesAppleLoopsUnicas(customizada: URL?) -> [URL] {
        var vistos = Set<String>()
        return IndiceAppleLoops.raizesPadrao(customizada: customizada).filter {
            vistos.insert($0.standardizedFileURL.path).inserted
        }
    }

    private static func enumerarArquivos(
        raiz: URL, subpasta: URL? = nil, fonte: FonteDeSons, fonteID: String,
        extensoes: Set<String>, prioridadeRaiz: Int, fm: FileManager
    ) -> [ArquivoDescoberto] {
        let base = subpasta ?? raiz
        guard pastaExiste(base, fm: fm),
              let enumerador = fm.enumerator(
                at: base,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
              ) else { return [] }
        let prefixo = raiz.standardizedFileURL.path
        var saida: [ArquivoDescoberto] = []
        for case let url as URL in enumerador {
            guard extensoes.contains(url.pathExtension.lowercased()) else { continue }
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  vals.isRegularFile == true else { continue }
            let rel = caminhoRelativo(de: url, em: prefixo)
            guard !rel.isEmpty else { continue }
            saida.append(ArquivoDescoberto(
                fonte: fonte, fonteID: fonteID, raiz: raiz,
                caminhoRelativo: rel, url: url,
                tamanho: Int64(vals.fileSize ?? 0),
                mtime: vals.contentModificationDate?.timeIntervalSince1970 ?? 0,
                prioridadeRaiz: prioridadeRaiz
            ))
        }
        return saida.sorted { $0.caminhoRelativo < $1.caminhoRelativo }
    }

    private static func caminhoRelativo(de url: URL, em prefixo: String) -> String {
        let full = url.standardizedFileURL.path
        if full.hasPrefix(prefixo + "/") {
            return String(full.dropFirst(prefixo.count + 1))
        }
        if full.hasPrefix(prefixo) {
            return String(full.dropFirst(prefixo.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return url.lastPathComponent
    }

    private static func pacoteDe(_ caminhoRelativo: String, fallback: String) -> String {
        let partes = caminhoRelativo.split(separator: "/").map(String.init)
        if partes.count >= 2 { return partes[0] }
        return fallback
    }

    private static func pastaExiste(_ url: URL, fm: FileManager) -> Bool {
        var ehDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &ehDir) && ehDir.boolValue
    }

    private static func statArquivo(_ url: URL, fm: FileManager) -> (tamanho: Int64, mtime: Double) {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { return (0, 0) }
        let tam = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return (tam, mtime)
    }
}
