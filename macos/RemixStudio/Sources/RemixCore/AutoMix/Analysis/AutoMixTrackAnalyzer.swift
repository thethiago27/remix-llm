import Foundation

/// Pipeline nativo de análise de faixas para AutoMix (100% Swift 6 + C++20, zero Python).
/// Combina a grade do `MotorNativo` (ou `AppleMusicAnalyzer` in-process quando disponível),
/// extração espectral por batida em C++20, estimativa tonal ensemble e análise estrutural SSM/Foote.
public enum AutoMixTrackAnalyzer {
    public struct Opcoes: Sendable, Equatable {
        public var usarAppleMusic: Bool
        public var pastaCache: URL?
        public var taxaPadrao: Double

        public init(usarAppleMusic: Bool = true, pastaCache: URL? = nil, taxaPadrao: Double = 44100.0) {
            self.usarAppleMusic = usarAppleMusic
            self.pastaCache = pastaCache
            self.taxaPadrao = taxaPadrao
        }
    }

    /// Analisa um `AudioNativo` já carregado em memória (sem I/O nem Python).
    public static func analisarAudio(
        _ audio: AudioNativo,
        file: String,
        motor: MotorNativo,
        vocalStem: AudioNativo? = nil,
        bpmForcado: Double? = nil,
        applePayload: AppleMusicAnalysisPayload? = nil,
        progresso: @escaping @Sendable (Progresso) -> Void = { _ in }
    ) async throws -> AutoMixTrackAnalysis {
        let duracao = audio.duracao
        // 1. Constrói BeatGrid (Apple MusicUnderstanding -> MotorNativo -> regular fallback)
        var grid: BeatGrid
        var backend = "native"
        if let apple = applePayload, let rhythm = apple.rhythm, !rhythm.beats.isEmpty {
            let beatTimes = rhythm.beats.filter(\.isFinite).sorted()
            if beatTimes.count >= 2 {
                var dedup: [Double] = [beatTimes[0]]
                for t in beatTimes.dropFirst() where t > dedup.last! + 1e-4 { dedup.append(t) }
                if dedup.count >= 2 {
                    let barTimes = Set(rhythm.bars.map { ($0 * 1000).rounded() })
                    var dbs: [Int] = []
                    for (idx, t) in dedup.enumerated() {
                        if barTimes.contains((t * 1000).rounded()) { dbs.append(idx) }
                    }
                    let fallback = try BeatGrid.regular(bpm: bpmForcado ?? 120.0, count: max(4, Int(duracao * 2.0)))
                    grid = (try? BeatGrid(times: dedup, downbeats: dbs))?.regularized() ?? fallback
                    backend = "apple_music"
                } else {
                    grid = try await inferirGradePeloMotor(audio, motor: motor, bpmForcado: bpmForcado, progresso: progresso)
                }
            } else {
                grid = try await inferirGradePeloMotor(audio, motor: motor, bpmForcado: bpmForcado, progresso: progresso)
            }
        } else {
            grid = try await inferirGradePeloMotor(audio, motor: motor, bpmForcado: bpmForcado, progresso: progresso)
        }

        // 2. Extração espectral por batida + LUFS + True Peak + embedding no RemixMotor (C++20)
        let perfilRes = try await motor.extrairPerfilDeBatidas(audio, vocal: vocalStem, grid: grid, progresso: progresso)
        let profile = perfilRes.profile

        // 3. Tonalidade musical (ensemble Sha'ath + Krumhansl-Schmuckler + Temperley)
        let (keyEst, keyConf) = estimateKeyFromChroma(profile.chroma)

        // 4. Segmentação estrutural (SSM + Foote + drops + risers + hits + cues + loops + highlights)
        let drops = detectAllDrops(profile, grid: grid)
        let (hits, risers, mainDrop) = detectEvents(profile, grid: grid, drops: drops)

        // Projeta séries opcionais da Apple MusicUnderstanding na grade de batidas
        var paceByBeat: [Double] = []
        var drumAct: [Double] = []
        var bassAct: [Double] = []
        var otherAct: [Double] = []
        var phraseBounds: [Int] = []
        var keySegments: [AutoMixKeySegment] = []
        var appleSecBounds: [Int] = []

        if let apple = applePayload {
            if let pace = apple.pace {
                paceByBeat = projectRanged(pace.ranges, onto: grid)
            }
            if let inst = apple.instrumentActivity {
                drumAct = projectTimed(inst.activity["drum"] ?? [], onto: grid)
                bassAct = projectTimed(inst.activity["bass"] ?? [], onto: grid)
                otherAct = projectTimed(inst.activity["other"] ?? [], onto: grid)
            }
            if let st = apple.structure {
                phraseBounds = st.phrases.map { max(0, min(grid.count - 1, Int(grid.beat(atTime: $0.start).rounded()))) }
                appleSecBounds = st.sections.map { max(0, min(grid.count - 1, Int(grid.beat(atTime: $0.start).rounded()))) }
            }
            if let keys = apple.key?.ranges {
                for kr in keys {
                    let s = max(0, min(grid.count - 1, Int(grid.beat(atTime: kr.start).rounded())))
                    let e = max(s + 1, min(grid.count, Int(grid.beat(atTime: kr.end).rounded())))
                    if let parsed = try? MusicalKey.parse("\(kr.tonic) \(kr.mode)") {
                        keySegments.append(try AutoMixKeySegment(startBeat: s, endBeat: e, key: parsed))
                    }
                }
            }
        }

        let sections = segmentStructure(
            profile,
            grid: grid,
            dropBeat: mainDrop,
            drops: drops,
            sectionBoundaries: appleSecBounds.isEmpty ? nil : appleSecBounds,
            paceByBeat: paceByBeat.isEmpty ? nil : paceByBeat,
            bassActivity: bassAct.isEmpty ? nil : bassAct,
            drumActivity: drumAct.isEmpty ? nil : drumAct
        )
        let (cueIn, cueOut) = findCueCandidates(
            profile,
            sections: sections,
            grid: grid,
            phraseBoundaries: phraseBounds.isEmpty ? nil : phraseBounds
        )
        let loopCands = findLoopCandidates(profile, sections: sections, grid: grid)
        let highlights = findHighlights(profile, sections: sections, grid: grid, dropBeat: mainDrop, drops: drops)

        return AutoMixTrackAnalysis(
            file: file,
            grid: grid,
            duration: duracao,
            key: keyEst,
            keyConfidence: keyConf,
            lufs: perfilRes.lufs,
            truePeakDB: perfilRes.truePeakDB,
            profile: profile,
            hits: hits,
            risers: risers,
            drop: mainDrop,
            sections: sections,
            cueInCandidates: cueIn,
            cueOutCandidates: cueOut,
            loopCandidates: loopCands,
            highlights: highlights,
            embedding: perfilRes.embedding,
            analysisBackend: backend,
            keySegments: keySegments,
            phraseBoundaries: phraseBounds,
            paceByBeat: paceByBeat,
            drumActivity: drumAct,
            bassActivity: bassAct,
            otherActivity: otherAct
        )
    }

    /// Analisa um arquivo de áudio no disco usando `Decodificador`, cache JSON opcional e `AppleMusicAnalyzer` in-process.
    public static func analisarArquivo(
        _ url: URL,
        motor: MotorNativo,
        opcoes: Opcoes = Opcoes(),
        progresso: @escaping @Sendable (Progresso) -> Void = { _ in }
    ) async throws -> AutoMixTrackAnalysis {
        if let cacheURL = cacheFileURL(for: url, in: opcoes.pastaCache),
           let cachedData = try? Data(contentsOf: cacheURL),
           let cached = try? JSONDecoder().decode(AutoMixTrackAnalysis.self, from: cachedData) {
            return cached
        }

        let bruto = try await motor.decodificar(url)
        let audio = try await motor.converter(bruto, taxa: opcoes.taxaPadrao, canais: 2)
        var applePayload: AppleMusicAnalysisPayload?
        if opcoes.usarAppleMusic && AppleMusicAnalyzer.isAvailable() {
            applePayload = try? await AppleMusicAnalyzer.analyze(url: url)
        }
        let analysis = try await analisarAudio(
            audio,
            file: url.path,
            motor: motor,
            applePayload: applePayload,
            progresso: progresso
        )
        if let cacheURL = cacheFileURL(for: url, in: opcoes.pastaCache) {
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(analysis) {
                try? data.write(to: cacheURL, options: .atomic)
            }
        }
        return analysis
    }

    private static func inferirGradePeloMotor(
        _ audio: AudioNativo,
        motor: MotorNativo,
        bpmForcado: Double?,
        progresso: @escaping @Sendable (Progresso) -> Void
    ) async throws -> BeatGrid {
        if let bpm = bpmForcado, bpm > 0 {
            let count = max(4, Int((audio.duracao * bpm / 60.0).rounded()))
            return try BeatGrid.regular(bpm: bpm, count: count)
        }
        do {
            let analise = try await motor.analisar(EntradaDaAnalise(mix: audio), progresso: progresso)
            let bpm = max(60.0, min(200.0, analise.bpm))
            let offset = max(0.0, analise.iniciosCompasso.first ?? 0.0)
            let count = max(4, Int(((audio.duracao - offset) * bpm / 60.0).rounded()))
            return try BeatGrid.regular(bpm: bpm, count: count, offset: offset)
        } catch {
            let bpm = 120.0
            let count = max(4, Int((audio.duracao * bpm / 60.0).rounded()))
            return try BeatGrid.regular(bpm: bpm, count: count)
        }
    }

    private static func projectRanged(_ ranges: [AppleRangedValue], onto grid: BeatGrid) -> [Double] {
        guard !ranges.isEmpty else { return [] }
        let n = grid.count
        var out = Array(repeating: 0.0, count: n)
        for b in 0..<n {
            let t0 = grid.time(atBeat: Double(b))
            let t1 = b + 1 < n ? grid.time(atBeat: Double(b + 1)) : (t0 + grid.period)
            var sum = 0.0, wt = 0.0
            for rv in ranges {
                let ov = min(t1, rv.end) - max(t0, rv.start)
                if ov > 0 { sum += rv.value * ov; wt += ov }
            }
            if wt > 0 { out[b] = sum / wt }
        }
        return out
    }

    private static func projectTimed(_ values: [AppleTimedValue], onto grid: BeatGrid) -> [Double] {
        guard !values.isEmpty else { return [] }
        let n = grid.count
        var out = Array(repeating: 0.0, count: n)
        for b in 0..<n {
            let t0 = grid.time(atBeat: Double(b))
            let t1 = b + 1 < n ? grid.time(atBeat: Double(b + 1)) : (t0 + grid.period)
            var sum = 0.0, cnt = 0
            for tv in values where tv.time >= t0 && tv.time < t1 {
                sum += tv.value
                cnt += 1
            }
            if cnt > 0 { out[b] = sum / Double(cnt) }
        }
        return out
    }

    private static func cacheFileURL(for audioURL: URL, in folder: URL?) -> URL? {
        guard let folder else { return nil }
        let attrs = try? FileManager.default.attributesOfItem(atPath: audioURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = Int64(((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1000)
        let key = "\(audioURL.lastPathComponent)-\(size)-\(mtime).automix.json"
        return folder.appendingPathComponent(key)
    }
}
