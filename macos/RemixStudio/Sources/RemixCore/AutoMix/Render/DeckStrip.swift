import Foundation

/// Operações planares estéreo sobre `AudioNativo` para o renderizador multi-deck `v2`.
public enum DeckAudioOps {
    public static func ensureStereo(_ audio: AudioNativo) throws -> AudioNativo {
        if audio.canais == 2 { return audio }
        let n = audio.amostras
        let src = audio.copiarCanal(0)
        return try AudioNativo.construir(canais: 2, amostras: n, taxa: audio.taxa) { _, buf in
            for i in 0..<n { buf[i] = src[i] }
        }
    }

    public static func slice(_ audio: AudioNativo, startSample: Int, endSample: Int) throws -> AudioNativo {
        let stereo = try ensureStereo(audio)
        let n = stereo.amostras
        let s0 = max(0, min(n, startSample))
        let s1 = max(s0, min(n, endSample))
        let len = s1 - s0
        let left = stereo.copiarCanal(0)
        let right = stereo.copiarCanal(1)
        return try AudioNativo.construir(canais: 2, amostras: len, taxa: stereo.taxa) { c, buf in
            let src = c == 0 ? left : right
            for i in 0..<len { buf[i] = src[s0 + i] }
        }
    }

    public static func slicePadded(_ audio: AudioNativo, startSample: Int, length: Int) throws -> AudioNativo {
        let stereo = try ensureStereo(audio)
        let n = stereo.amostras
        let len = max(0, length)
        let left = stereo.copiarCanal(0)
        let right = stereo.copiarCanal(1)
        return try AudioNativo.construir(canais: 2, amostras: len, taxa: stereo.taxa) { c, buf in
            let src = c == 0 ? left : right
            for i in 0..<len {
                let idx = startSample + i
                buf[i] = (idx >= 0 && idx < n) ? src[idx] : 0.0
            }
        }
    }

    public static func fitLength(_ audio: AudioNativo, targetSamples: Int) throws -> AudioNativo {
        let stereo = try ensureStereo(audio)
        if stereo.amostras == targetSamples { return stereo }
        let left = stereo.copiarCanal(0)
        let right = stereo.copiarCanal(1)
        return try AudioNativo.construir(canais: 2, amostras: max(0, targetSamples), taxa: stereo.taxa) { c, buf in
            let src = c == 0 ? left : right
            let copyCount = min(src.count, buf.count)
            for i in 0..<copyCount { buf[i] = src[i] }
            if copyCount < buf.count {
                for i in copyCount..<buf.count { buf[i] = 0.0 }
            }
        }
    }

    public static func shift(_ audio: AudioNativo, bySamples shift: Int) throws -> AudioNativo {
        let stereo = try ensureStereo(audio)
        let n = stereo.amostras
        if shift == 0 || n == 0 { return stereo }
        let left = stereo.copiarCanal(0)
        let right = stereo.copiarCanal(1)
        return try AudioNativo.construir(canais: 2, amostras: n, taxa: stereo.taxa) { c, buf in
            let src = c == 0 ? left : right
            for i in 0..<n {
                let j = i - shift
                buf[i] = (j >= 0 && j < n) ? src[j] : 0.0
            }
        }
    }

    public static func applyGain(_ audio: AudioNativo, gain: Float) throws -> AudioNativo {
        if abs(gain - 1.0) < 1e-6 { return audio }
        let stereo = try ensureStereo(audio)
        let n = stereo.amostras
        let left = stereo.copiarCanal(0)
        let right = stereo.copiarCanal(1)
        return try AudioNativo.construir(canais: 2, amostras: n, taxa: stereo.taxa) { c, buf in
            let src = c == 0 ? left : right
            for i in 0..<n { buf[i] = src[i] * gain }
        }
    }

    public static func applyEnvelope(_ audio: AudioNativo, curve: [Double]) throws -> AudioNativo {
        guard !curve.isEmpty else { return audio }
        let stereo = try ensureStereo(audio)
        let n = stereo.amostras
        let left = stereo.copiarCanal(0)
        let right = stereo.copiarCanal(1)
        let env = interpolate(curve: curve, length: n)
        return try AudioNativo.construir(canais: 2, amostras: n, taxa: stereo.taxa) { c, buf in
            let src = c == 0 ? left : right
            for i in 0..<n { buf[i] = src[i] * env[i] }
        }
    }

    public static func interpolate(curve: [Double], length: Int) -> [Float] {
        guard length > 0 else { return [] }
        guard !curve.isEmpty else { return [Float](repeating: 1.0, count: length) }
        if curve.count == 1 || length == 1 { return [Float](repeating: Float(curve[0]), count: length) }
        let last = Double(curve.count - 1)
        let denom = Double(length - 1)
        return (0..<length).map { i in
            let pos = (Double(i) / denom) * last
            let lo = min(curve.count - 1, max(0, Int(floor(pos))))
            let hi = min(curve.count - 1, lo + 1)
            let frac = pos - Double(lo)
            return Float(curve[lo] + frac * (curve[hi] - curve[lo]))
        }
    }

    public static func mixInto(dstL: inout [Float], dstR: inout [Float], src: AudioNativo, offset: Int, crossfadeSamples: Int = 0) {
        guard src.amostras > 0, offset < dstL.count else { return }
        let sL = src.copiarCanal(0)
        let sR = src.canais > 1 ? src.copiarCanal(1) : sL
        let n = min(src.amostras, dstL.count - max(0, offset))
        let startI = offset < 0 ? -offset : 0
        let fade = min(crossfadeSamples, n / 2)
        for i in startI..<n {
            let d = offset + i
            guard d >= 0 && d < dstL.count else { continue }
            var w: Float = 1.0
            if fade > 1 {
                if i < fade { w = Float(i) / Float(fade - 1) }
                else if i >= n - fade { w = Float(n - 1 - i) / Float(fade - 1) }
            }
            dstL[d] += sL[i] * w
            dstR[d] += sR[i] * w
        }
    }

    public static func renderLoop(segment: AudioNativo, repeats: Int, crossfadeSamples: Int = 256) throws -> AudioNativo {
        let stereo = try ensureStereo(segment)
        let segLen = stereo.amostras
        let reps = max(1, repeats)
        guard segLen > 0 else { return stereo }
        let total = segLen * reps
        let srcL = stereo.copiarCanal(0)
        let srcR = stereo.copiarCanal(1)
        var outL = [Float](repeating: 0.0, count: total)
        var outR = [Float](repeating: 0.0, count: total)
        let xfade = min(crossfadeSamples, segLen / 4)
        for r in 0..<reps {
            let base = r * segLen
            for i in 0..<segLen {
                var w: Float = 1.0
                if xfade > 1 {
                    if r > 0 && i < xfade { w = Float(i) / Float(xfade - 1) }
                    else if r < reps - 1 && i >= segLen - xfade { w = Float(segLen - 1 - i) / Float(xfade - 1) }
                }
                outL[base + i] += srcL[i] * w
                outR[base + i] += srcR[i] * w
            }
        }
        return try AudioNativo.construir(canais: 2, amostras: total, taxa: stereo.taxa) { c, buf in
            let src = c == 0 ? outL : outR
            for i in 0..<total { buf[i] = src[i] }
        }
    }

    public static func applyDeckStrip(
        audio: AudioNativo,
        gainCurve: [Double],
        eqLow: [Double],
        eqMid: [Double],
        eqHigh: [Double],
        filterKnob: [Double],
        crossoverLowHz: Double = 250.0,
        crossoverHighHz: Double = 2500.0
    ) throws -> AudioNativo {
        var cur = try ensureStereo(audio)
        let hasEQ = eqLow.contains { abs($0 - 1.0) > 1e-3 }
            || eqMid.contains { abs($0 - 1.0) > 1e-3 }
            || eqHigh.contains { abs($0 - 1.0) > 1e-3 }
        if hasEQ {
            cur = try MotorNativo.aplicarEQ3Bandas(
                cur,
                gLow: eqLow.map(Float.init),
                gMid: eqMid.map(Float.init),
                gHigh: eqHigh.map(Float.init),
                lowHz: crossoverLowHz,
                highHz: crossoverHighHz
            )
        }
        if filterKnob.contains(where: { abs($0) > 1e-3 }) {
            cur = try MotorNativo.aplicarDJColorFilter(cur, knob: filterKnob)
        }
        return try applyEnvelope(cur, curve: gainCurve)
    }

    /// Combina stems vocais/instrumentais em uma janela (`vocal_duck_a`, `vocal_bridge_a`, `vocal_mashup_a`).
    public static func blendStems(
        fullAudio: AudioNativo,
        vocals: AudioNativo?,
        instrumental: AudioNativo?,
        mode: StemMode,
        isOutgoingDeckA: Bool,
        swapFraction: Double
    ) throws -> AudioNativo {
        guard mode != .none, let v = vocals, let inst = instrumental else { return fullAudio }
        let n = fullAudio.amostras
        let vFit = try fitLength(v, targetSamples: n)
        let iFit = try fitLength(inst, targetSamples: n)
        let vL = vFit.copiarCanal(0), vR = vFit.copiarCanal(1)
        let iL = iFit.copiarCanal(0), iR = iFit.copiarCanal(1)
        let swapIdx = max(1, min(n - 1, Int(Double(n) * swapFraction)))
        let fade = max(64, min(n / 8, Int(fullAudio.taxa * 0.15)))

        func smooth(_ x: Int, center: Int) -> Float {
            let u = min(1.0, max(0.0, Double(x - (center - fade / 2)) / Double(fade)))
            return Float(0.5 * (1.0 - cos(Double.pi * u)))
        }

        return try AudioNativo.construir(canais: 2, amostras: n, taxa: fullAudio.taxa) { c, buf in
            let vs = c == 0 ? vL : vR
            let ins = c == 0 ? iL : iR
            for i in 0..<n {
                let s = smooth(i, center: swapIdx)
                switch mode {
                case .vocalDuckA:
                    let vGain: Float = isOutgoingDeckA ? (1.0 - 0.85 * s) : s
                    buf[i] = ins[i] + vs[i] * vGain
                case .vocalBridgeA:
                    if isOutgoingDeckA {
                        buf[i] = ins[i] * (1.0 - s) + vs[i] * (1.0 - 0.35 * s)
                    } else {
                        buf[i] = ins[i] + vs[i] * s
                    }
                case .vocalMashupA:
                    buf[i] = isOutgoingDeckA ? vs[i] : ins[i]
                case .drumSwap, .none:
                    buf[i] = ins[i] + vs[i]
                }
            }
        }
    }
}
