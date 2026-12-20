import Foundation
import Testing
@testable import RemixCore

@Suite("AutoMix Analysis")
struct AutoMixAnalysisTests {
    @Test("estimateKeyFromChroma identifica Dó maior (8B) e Lá menor (8A)")
    func estimativaTonal() throws {
        // C major triad: C(0), E(4), G(7)
        var cMaj = Array(repeating: Array(repeating: Float(0.05), count: 8), count: 12)
        for t in 0..<8 { cMaj[0][t] = 1.0; cMaj[4][t] = 0.7; cMaj[7][t] = 0.85 }
        let (kMaj, confMaj) = estimateKeyFromChroma(cMaj)
        #expect(kMaj.camelot == "8B")
        #expect(confMaj > 0.3)

        // A minor triad: A(9), C(0), E(4)
        var aMin = Array(repeating: Array(repeating: Float(0.05), count: 8), count: 12)
        for t in 0..<8 { aMin[9][t] = 1.0; aMin[0][t] = 0.7; aMin[4][t] = 0.85 }
        let (kMin, confMin) = estimateKeyFromChroma(aMin)
        #expect(kMin.camelot == "8A")
        #expect(confMin > 0.3)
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
            key: try MusicalKey.parse("8A"), keyConfidence: 0.9, lufs: -12.0, truePeakDB: -1.0,
            profile: profile, drop: drops.first, sections: sections,
            cueInCandidates: cueIn, cueOutCandidates: cueOut, loopCandidates: loops, highlights: highlights
        )
        let loopOut = findBestLoopOut(track: analysis, cueOut: cueOut[0], transitionBeats: 16)
        #expect(loopOut != nil)
        _ = findBestLoopIn(track: analysis, cueIn: cueIn[0], transitionBeats: 16)
        voc[0] = 0.0
    }

    @Test("AutoMixTrackAnalyzer analisa áudio sintético ponta a ponta sem Python")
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
        let analysis = try await AutoMixTrackAnalyzer.analisarAudio(
            audio, file: "memoria.wav", motor: motor, bpmForcado: 120.0
        )
        #expect(analysis.grid.count >= 30)
        #expect(!analysis.sections.isEmpty)
        #expect(!analysis.cueInCandidates.isEmpty)
        #expect(!analysis.cueOutCandidates.isEmpty)
        #expect(analysis.lufs.isFinite)
    }
}
