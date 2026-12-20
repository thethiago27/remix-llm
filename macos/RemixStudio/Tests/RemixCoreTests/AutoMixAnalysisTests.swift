import Foundation
import Testing
@testable import RemixCore

@Suite("AutoMix Analysis")
struct AutoMixAnalysisTests {
    @Test("MusicalKey usa a Tonalidade do remix-llm: o Camelot bate nas 24 tonalidades e o parse volta à mesma")
    func camelotDaTonalidade() throws {
        for tonica in 0..<12 {
            for modo in [Modo.maior, .menor] {
                let tonalidade = Tonalidade(tonica: tonica, modo: modo)
                let key = MusicalKey(tonalidade)
                #expect(key.camelot == tonalidade.camelot)
                #expect(try MusicalKey.parse(key.camelot) == key)
            }
        }
        #expect(MusicalKey(Tonalidade(tonica: 9, modo: .menor)).camelot == "8A")
        #expect(MusicalKey(Tonalidade(tonica: 0, modo: .maior)).camelot == "8B")
    }

    @Test("A grade de batidas prefere os compassos do Beat This!, divide cada um em 4 tempos e recusa análise sem compassos")
    func gradeDeBatidas() throws {
        let analise = Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: [0, 2, 4], secoes: [], duracao: 6)
        let neural = GradeNeural(modelo: "beat_this", iniciosCompasso: [0.5, 2.5, 4.5, 6.5], bpm: 120, deslocamentoTempos: 0, confiancaDownbeat: 0.9)
        let comNeural = try AutoMixTrackAnalyzer.gradeDeBatidas(analise: analise, grade: neural, duracao: 7)
        #expect(comNeural.count == 13)
        #expect(abs(comNeural.time(atBeat: 0) - 0.5) < 1e-9)
        #expect(abs(comNeural.time(atBeat: 1) - 1.0) < 1e-9)
        let semNeural = try AutoMixTrackAnalyzer.gradeDeBatidas(analise: analise, grade: nil, duracao: 6)
        #expect(semNeural.count == 9)
        #expect(abs(semNeural.bpm - 120) < 1e-6)

        let vazia = Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: [0], secoes: [], duracao: 6)
        #expect(throws: AutoMixDomainError.self) { try AutoMixTrackAnalyzer.gradeDeBatidas(analise: vazia, grade: nil, duracao: 6) }
    }

    @Test("Os limites das seções do motor caem na batida da grade pelo tempo, mesmo com a grade deslocada")
    func limitesDasSecoes() throws {
        let secoes = [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 2, energia: 0.5, vocal: 0),
                      Secao(id: "S2", rotulo: "B", compassoInicio: 2, compassos: 2, energia: 0.8, vocal: 0)]
        let analise = Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: [0, 2, 4, 6, 8], secoes: secoes, duracao: 8)
        // A grade neural começa meio compasso depois: o compasso 2 do motor (4 s) cai na batida 6 dela, não na 8.
        let neural = GradeNeural(modelo: "beat_this", iniciosCompasso: [1, 3, 5, 7], bpm: 120, deslocamentoTempos: 0, confiancaDownbeat: 0.9)
        let grid = try AutoMixTrackAnalyzer.gradeDeBatidas(analise: analise, grade: neural, duracao: 8)
        #expect(AutoMixTrackAnalyzer.limitesDasSecoes(analise, grid: grid) == [0, 6])
    }

    @Test("SSM + Foote detectam fronteira clara na mudança estrutural e detectAllDrops encontra o drop")
    func ssmEDrop() throws {
        let n = 80
        var rms = Array(repeating: Float(0.20), count: n)
        var lowDB = Array(repeating: Float(-22.0), count: n)
        var midDB = Array(repeating: Float(-16.0), count: n)
        var highDB = Array(repeating: Float(-18.0), count: n)
        var perc = Array(repeating: Float(0.25), count: n)
        var voc = Array(repeating: Float(0.0), count: n)
        var chroma = Array(repeating: Array(repeating: Float(0.05), count: n), count: 12)

        for i in 0..<n {
            if i < 32 {
                chroma[0][i] = 1.0
            } else {
                rms[i] = 0.85
                lowDB[i] = -4.0
                midDB[i] = -8.0
                highDB[i] = -10.0
                perc[i] = 0.80
                chroma[7][i] = 1.0
            }
        }
        let profile = try BeatSpectralProfile(
            rms: rms, lowDB: lowDB, midDB: midDB, highDB: highDB,
            peak: rms, centroid: Array(repeating: 1500.0, count: n),
            flatness: Array(repeating: 0.1, count: n), percussiveRatio: perc,
            vocalActivity: voc, chroma: chroma,
            mfcc: Array(repeating: Array(repeating: Float(0.0), count: n), count: 13)
        )
        let feats = (0..<n).map { i -> [Double] in
            [Double(rms[i]), Double(lowDB[i] + 30) / 30.0]
        }
        let ssm = selfSimilarityMatrix(feats)
        let nov = footeNovelty(ssm, halfWidth: 8)
        let peakIdx = nov.enumerated().max { $0.element < $1.element }!.offset
        #expect(abs(peakIdx - 32) <= 2, "pico de novidade esperado perto de 32, obtido \(peakIdx)")

        let grid = try BeatGrid.regular(bpm: 124.0, count: n)
        let drops = detectAllDrops(profile, grid: grid)
        #expect(drops.contains { abs($0 - 32) <= 2 }, "drops encontrados: \(drops)")

        let sections = segmentStructure(profile, grid: grid, drops: drops)
        #expect(sections.count >= 2)
        let (cueIn, cueOut) = findCueCandidates(profile, sections: sections, grid: grid)
        #expect(!cueIn.isEmpty && !cueOut.isEmpty)
        let loops = findLoopCandidates(profile, sections: sections, grid: grid)
        #expect(!loops.isEmpty)
        let highlights = findHighlights(profile, sections: sections, grid: grid, drops: drops)
        #expect(!highlights.isEmpty)

        let analysis = AutoMixTrackAnalysis(
            file: "sintetico.wav", grid: grid, duration: Double(n) * 60.0 / 124.0,
            key: try MusicalKey.parse("8A"), lufs: -12.0, truePeakDB: -1.0,
            profile: profile, drop: drops.first, sections: sections,
            cueInCandidates: cueIn, cueOutCandidates: cueOut, loopCandidates: loops, highlights: highlights
        )
        let loopOut = findBestLoopOut(track: analysis, cueOut: cueOut[0], transitionBeats: 16)
        #expect(loopOut != nil)
        _ = findBestLoopIn(track: analysis, cueIn: cueIn[0], transitionBeats: 16)
        voc[0] = 0.0
    }

    @Test("AutoMixTrackAnalyzer analisa áudio sintético ponta a ponta com os insumos do remix-llm (sem stems)")
    func analisarAudioPontaAPonta() async throws {
        let sr = 44100.0
        let dur = 16.0
        let n = Int(dur * sr)
        let audio = try AudioNativo.construir(canais: 2, amostras: n, taxa: sr) { _, buf in
            for i in 0..<n {
                let t = Double(i) / sr
                let amp: Double = t < 8.0 ? 0.25 : 0.70
                let sig = amp * (0.6 * sin(2.0 * .pi * 110.0 * t) + 0.4 * sin(2.0 * .pi * 440.0 * t))
                buf[i] = Float(sig)
            }
        }
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let secoes = [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 4, energia: 0.3, vocal: 0),
                      Secao(id: "S2", rotulo: "B", compassoInicio: 4, compassos: 4, energia: 0.8, vocal: 0)]
        let analise = Analise(bpm: 120, tonalidade: Tonalidade(tonica: 9, modo: .menor), iniciosCompasso: (0...8).map { Double($0) * 2 },
                              secoes: secoes, duracao: dur)
        let analysis = try await AutoMixTrackAnalyzer.analisarAudio(
            audio, file: "memoria.wav", motor: motor, insumos: InsumosDaFaixa(analise: analise, grade: nil, stems: nil)
        )
        #expect(analysis.key.camelot == "8A")
        #expect(analysis.drumActivity.isEmpty)
        #expect(analysis.grid.count >= 30)
        #expect(!analysis.sections.isEmpty)
        #expect(!analysis.cueInCandidates.isEmpty)
        #expect(!analysis.cueOutCandidates.isEmpty)
        #expect(analysis.lufs.isFinite)
    }
}
