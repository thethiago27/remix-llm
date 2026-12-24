import Accelerate
import Foundation

/// Análise de uma faixa do set sobre o que o remix-llm já calcula (`InsumosDaFaixa`): a grade vem do Beat This! (ou dos compassos da
/// análise do motor), o tom e as seções vêm do motor, a atividade de bateria, baixo e "outros" vem dos stems, e o `RemixMotor` extrai o perfil
/// espectral por batida. O que é só do DJ (drops, risers, cues, loops e highlights) sai do perfil.
public enum AutoMixTrackAnalyzer {
    /// Tempos por compasso: o motor e o Beat This! trabalham em 4/4.
    public static let temposPorCompasso = 4

    /// A grade de batidas: os inícios de compasso do Beat This! (quando há) ou os da análise do motor, cada compasso dividido em 4 tempos.
    /// Com andamento constante, os compassos ficam numa reta (`GradeDasBatidas.retificar`).
    /// Os inícios do Beat This! são os da análise deslocados; se o andamento dele discorda deles, a grade sai das batidas do próprio modelo.
    /// Com `bpmForcado`, uma grade regular a partir do primeiro compasso.
    public static func gradeDeBatidas(analise: Analise, grade: GradeNeural?, duracao: Double, bpmForcado: Double? = nil) throws -> BeatGrid {
        let inicios = GradeDasBatidas.retificar((grade?.iniciosCompasso.count ?? 0) >= 2 ? grade!.iniciosCompasso : analise.iniciosCompasso)
        if let bpm = bpmForcado, bpm > 0 {
            let offset = max(0.0, inicios.first ?? 0.0)
            return try BeatGrid.regular(bpm: bpm, count: max(4, Int(((duracao - offset) * bpm / 60.0).rounded())), offset: offset)
        }
        if let grade, grade.discordaDosCompassos, let batidas = grade.batidas,
           let neural = GradeDasBatidas.montar(batidas: batidas, downbeats: grade.downbeats ?? [], duracao: duracao) {
            return neural
        }
        guard inicios.count >= 2 else {
            throw AutoMixDomainError.invalidValue("a análise não tem compassos para montar a grade de batidas")
        }
        var tempos: [Double] = []
        var downbeats: [Int] = []
        for k in 0..<(inicios.count - 1) {
            let (t0, t1) = (inicios[k], inicios[k + 1])
            guard t1 > t0 else { continue }
            downbeats.append(tempos.count)
            for j in 0..<temposPorCompasso { tempos.append(t0 + (t1 - t0) * Double(j) / Double(temposPorCompasso)) }
        }
        if let ultimo = inicios.last { tempos.append(ultimo); downbeats.append(tempos.count - 1) }
        return try BeatGrid(times: tempos, downbeats: downbeats, beatsPerBar: temposPorCompasso)
    }

    /// A batida da grade mais próxima do início de cada seção da análise do motor, sem repetir nem passar do fim.
    static func limitesDasSecoes(_ analise: Analise, grid: BeatGrid) -> [Int] {
        guard !analise.iniciosCompasso.isEmpty, grid.count > 0 else { return [] }
        var limites: [Int] = []
        for secao in analise.secoes {
            let compasso = min(max(0, secao.compassoInicio), analise.iniciosCompasso.count - 1)
            let batida = min(grid.count - 1, max(0, Int(grid.beat(atTime: analise.iniciosCompasso[compasso]).rounded())))
            if batida != limites.last { limites.append(batida) }
        }
        return limites
    }

    /// Analisa a faixa já decodificada com os insumos do `Pipeline.insumosDaFaixaDoSet`.
    public static func analisarAudio(
        _ audio: AudioNativo,
        file: String,
        motor: MotorNativo,
        insumos: InsumosDaFaixa,
        bpmForcado: Double? = nil,
        progresso: @escaping @Sendable (Progresso) -> Void = { _ in }
    ) async throws -> AutoMixTrackAnalysis {
        let grid = try gradeDeBatidas(analise: insumos.analise, grade: insumos.grade, duracao: audio.duracao, bpmForcado: bpmForcado)
        let vocal = try await stem("vocals", de: insumos.stems, taxa: audio.taxa, motor: motor)
        let perfil = try await motor.extrairPerfilDeBatidas(audio, vocal: vocal, grid: grid, progresso: progresso)
        let profile = perfil.profile

        let drumAct = try await atividade("drums", de: insumos.stems, grid: grid, motor: motor)
        let bassAct = try await atividade("bass", de: insumos.stems, grid: grid, motor: motor)
        let otherAct = try await atividade("other", de: insumos.stems, grid: grid, motor: motor)

        // As seções do motor (em compassos da análise do motor) viram limites em batidas da grade pelo tempo de início: a grade pode vir do
        // Beat This!, que não numera os compassos como o motor.
        let limites = limitesDasSecoes(insumos.analise, grid: grid)
        let drops = detectAllDrops(profile, grid: grid)
        let (hits, risers, mainDrop) = detectEvents(profile, grid: grid, drops: drops)
        let sections = segmentStructure(
            profile, grid: grid, dropBeat: mainDrop, drops: drops,
            sectionBoundaries: limites.isEmpty ? nil : limites,
            bassActivity: bassAct.isEmpty ? nil : bassAct,
            drumActivity: drumAct.isEmpty ? nil : drumAct
        )
        let (cueIn, cueOut) = findCueCandidates(profile, sections: sections, grid: grid)
        let loops = findLoopCandidates(profile, sections: sections, grid: grid)
        let highlights = findHighlights(profile, sections: sections, grid: grid, dropBeat: mainDrop, drops: drops)

        return AutoMixTrackAnalysis(
            file: file,
            grid: grid,
            duration: audio.duracao,
            key: MusicalKey(insumos.analise.tonalidade),
            lufs: perfil.lufs,
            truePeakDB: perfil.truePeakDB,
            profile: profile,
            hits: hits,
            risers: risers,
            drop: mainDrop,
            sections: sections,
            cueInCandidates: cueIn,
            cueOutCandidates: cueOut,
            loopCandidates: loops,
            highlights: highlights,
            embedding: perfil.embedding,
            drumActivity: drumAct,
            bassActivity: bassAct,
            otherActivity: otherAct,
            gridCheck: try await motor.conferirGrade(audio, grid: grid)
        )
    }

    /// Um stem decodificado e convertido para a taxa da mixagem, ou `nil` sem ele.
    static func stem(_ nome: String, de stems: StemsEncontrados?, taxa: Double, motor: MotorNativo) async throws -> AudioNativo? {
        guard let stems, stems.disponiveis.contains(nome) else { return nil }
        let bruto = try await motor.decodificar(stems.pasta.appendingPathComponent("\(nome).wav"))
        return try await motor.converter(bruto, taxa: taxa, canais: 2)
    }

    /// A atividade de um stem por batida: o RMS de cada batida dividido pelo percentil 95, em 0...1. Vazia sem o stem.
    static func atividade(_ nome: String, de stems: StemsEncontrados?, grid: BeatGrid, motor: MotorNativo) async throws -> [Double] {
        guard let stems, stems.disponiveis.contains(nome) else { return [] }
        let audio = try await motor.decodificar(stems.pasta.appendingPathComponent("\(nome).wav"))
        return atividadePorBatida(audio, grid: grid)
    }

    static func atividadePorBatida(_ audio: AudioNativo, grid: BeatGrid) -> [Double] {
        let n = audio.amostras
        guard n > 0, audio.canais > 0, grid.count > 0 else { return [] }
        var mono = audio.copiarCanal(0)
        for c in 1..<max(1, audio.canais) { mono = vDSP.add(mono, audio.copiarCanal(c)) }
        if audio.canais > 1 { mono = vDSP.multiply(1.0 / Float(audio.canais), mono) }
        var rms = [Double](repeating: 0, count: grid.count)
        for b in 0..<grid.count {
            let i0 = min(n, max(0, Int((grid.time(atBeat: Double(b)) * audio.taxa).rounded())))
            let i1 = min(n, max(i0, Int((grid.time(atBeat: Double(b + 1)) * audio.taxa).rounded())))
            guard i1 > i0 else { continue }
            rms[b] = Double(mono[i0..<i1].withUnsafeBufferPointer { vDSP.rootMeanSquare($0) })
        }
        let ordenados = rms.sorted()
        let p95 = ordenados[min(ordenados.count - 1, Int(Double(ordenados.count - 1) * 0.95))]
        guard p95 > 1e-8 else { return [Double](repeating: 0, count: grid.count) }
        return rms.map { min(1.0, $0 / p95) }
    }
}
