import Foundation
import Testing
@testable import RemixCore

/// A batida e o nível do render do set contra a timeline: os três defeitos medidos no set de 23/12 (solo transposto que derivava, janela
/// adiantada em 46 ms e emendas que iam a zero).
@Suite("Emendas e batida do render do set", .serialized)
struct AutoMixEmendasTests {
    private let taxa = 44100.0
    private let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)

    /// Um estalo curto de 1 kHz por batida.
    private func estalos(bpm: Double, batidas: Int) throws -> AudioNativo {
        let spb = 60 / bpm
        return try AudioNativo.construir(canais: 2, amostras: Int(Double(batidas) * spb * taxa), taxa: taxa) { [taxa] _, canal in
            for i in canal.indices {
                let t = (Double(i) / taxa).truncatingRemainder(dividingBy: spb)
                canal[i] = Float(0.4 * exp(-t * 220) * sin(2 * .pi * 1000 * t))
            }
        }
    }

    private func tom(_ segundos: Double, hz: Double) throws -> AudioNativo {
        try AudioNativo.construir(canais: 2, amostras: Int(segundos * taxa), taxa: taxa) { [taxa] _, canal in
            for i in canal.indices { canal[i] = Float(0.1 * sin(2 * .pi * hz * Double(i) / taxa)) }
        }
    }

    /// O quanto cada estalo sai adiantado (+) ou atrasado (−) em relação ao tempo pedido pela timeline, em ms.
    private func adiantamento(_ canal: [Float], esperados: [Double]) -> [Double] {
        esperados.map { t in
            let centro = Int(t * taxa), raio = Int(0.12 * taxa), passo = 22
            var melhor = (energia: Float(0), inicio: centro)
            for i in stride(from: max(0, centro - raio), to: min(canal.count - 88, centro + raio), by: passo) {
                let e = canal[i..<(i + 88)].reduce(Float(0)) { $0 + $1 * $1 }
                if e > melhor.energia { melhor = (e, i) }
            }
            return (t - Double(melhor.inicio) / taxa) * 1000
        }
    }

    /// O menor nível em blocos de 1 ms ao redor de `t`, em dB abaixo do nível dos 40 ms vizinhos.
    private func buraco(_ canal: [Float], em t: Double) -> Double {
        func rms(_ a: Int, _ b: Int) -> Double {
            let x = canal[max(0, a)..<min(canal.count, b)]
            return sqrt(x.reduce(0) { $0 + Double($1 * $1) } / Double(max(1, x.count)))
        }
        let c = Int(t * taxa)
        let vizinho = max(rms(c - 2646, c - 882), rms(c + 882, c + 2646))
        let minimo = stride(from: c - 882, to: c + 882, by: 11).map { rms($0, $0 + 44) }.min() ?? 0
        return 20 * log10(vizinho / max(minimo, 1e-9))
    }

    @Test("o solo transposto fica na batida do começo ao fim", arguments: [1, -1, 2])
    func soloTransposto(semitons: Int) async throws {
        let a = try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 96, pitchShiftSemitones: semitons)
        let plano = MixPlan(tracks: [a], transitions: [])
        let set = try await motor.renderizarSet(plan: plano, audios: [estalos(bpm: 120, batidas: 100)],
                                                grids: [BeatGrid.regular(bpm: 120, count: 100)], highQuality: true)
        let ms = adiantamento(set.audio.copiarCanal(0), esperados: stride(from: 2, to: 94, by: 4).map { Double($0) * 0.5 })
        #expect(ms.allSatisfy { abs($0) < 6 }, "adiantamento em ms: \(ms.map { ($0 * 10).rounded() / 10 })")
    }

    @Test("os decks saem na batida dentro da janela", arguments: [RampCurve.sCurve, .constant])
    func janelaNaBatida(curva: RampCurve) async throws {
        let a = try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 32)
        let b = try TrackEntry(id: "b", file: "b.wav", bpm: 126, key: "8A", cueIn: 0, cueOut: 32)
        for soA in [true, false] {
            let n = 9
            var fixas = AutomationCurves.bassSwapTemplate(points: n)
            for eq in [\AutomationCurves.eqALow, \.eqAMid, \.eqAHigh, \.eqBLow, \.eqBMid, \.eqBHigh] { fixas[keyPath: eq] = Array(repeating: 1, count: n) }
            for filtro in [\AutomationCurves.filterAKnob, \.filterBKnob] { fixas[keyPath: filtro] = Array(repeating: 0, count: n) }
            fixas.gainA = Array(repeating: soA ? 1 : 0, count: n)
            fixas.gainB = Array(repeating: soA ? 0 : 1, count: n)
            let tr = try TransitionSpec(fromID: "a", toID: "b", style: .crossfade, beats: 16, tempoRamp: curva, curves: fixas)
            let plano = MixPlan(tracks: [a, b], transitions: [tr])
            let grades = [try BeatGrid.regular(bpm: 120, count: 40), try BeatGrid.regular(bpm: 126, count: 40)]
            let set = try await motor.renderizarSet(plan: plano, audios: [estalos(bpm: 120, batidas: 40), estalos(bpm: 126, batidas: 40)],
                                                    grids: grades, highQuality: true)
            let janela = set.timeline.windows[0]
            let ms = adiantamento(set.audio.copiarCanal(0), esperados: (1..<16).map { janela.startS + janela.ramp.time(atBeat: Double($0)) })
            #expect(ms.allSatisfy { abs($0) < 6 }, "deck \(soA ? "A" : "B"), adiantamento em ms: \(ms.map { ($0 * 10).rounded() / 10 })")
        }
    }

    @Test("as repetições do eco em espiral, que sobem de tom, caem na batida até o fim da janela")
    func ecoEmEspiral() async throws {
        let eco = try EffectSpec(kind: .spiralEcho, atBeat: 0, durationBeats: 32, params: ["subdivision": .double(0.5), "dry_fade_start": .double(0.98)])
        let saida = try await motor.aplicarEfeitoDJ(estalos(bpm: 120, batidas: 32), bpm: 120, spec: eco, wetOnly: true)
        // a 1ª repetição cai no contratempo; a 2ª, já transposta duas vezes, na batida
        for atraso in [0.25, 0.5] {
            let ms = adiantamento(saida.copiarCanal(0), esperados: (2..<30).map { Double($0) * 0.5 + atraso })
            #expect(ms.allSatisfy { abs($0) < 6 }, "repetição a \(atraso) s, adiantamento em ms: \(ms.map { ($0 * 10).rounded() / 10 })")
        }
    }

    @Test("nenhuma emenda do set vai a zero", arguments: [0, 1])
    func emendasCheias(semitons: Int) async throws {
        let lp = try LoopSpec(atBeat: 8, lengthBeats: 4, repeats: 2)
        let a = try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 32, pitchShiftSemitones: semitons,
                               loops: [lp], cuts: [BeatCut(startBeat: 16, endBeat: 20)])
        let b = try TrackEntry(id: "b", file: "b.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 24, pitchShiftSemitones: semitons)
        let c = try TrackEntry(id: "c", file: "c.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 24)
        // b não fica sozinha: a segunda janela começa onde a primeira termina
        let tr1 = try TransitionSpec(fromID: "a", toID: "b", style: .crossfade, beats: 8)
        let tr2 = try TransitionSpec(fromID: "b", toID: "c", style: .crossfade, beats: 16)
        let plano = MixPlan(tracks: [a, b, c], transitions: [tr1, tr2])
        let audio = try tom(20, hz: 480)  // período inteiro por batida: os cortes e as voltas caem na mesma fase
        let set = try await motor.renderizarSet(plan: plano, audios: [audio, audio, audio],
                                                grids: TimelineCompiler.regularGrids(for: plano), highQuality: true)
        let canal = set.audio.copiarCanal(0)
        let bordas = Set(set.timeline.decks.flatMap(\.segments).flatMap { [$0.outStartS, $0.outEndS] }.map { ($0 * 1000).rounded() / 1000 })
        for t in bordas.sorted() where t > 0.1 && t < set.durationS - 0.1 {
            #expect(buraco(canal, em: t) < 6, "emenda em \(t) s: \(buraco(canal, em: t)) dB")
        }
    }
}
