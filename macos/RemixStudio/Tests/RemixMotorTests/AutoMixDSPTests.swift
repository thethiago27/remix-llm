import Accelerate
import Foundation
import RemixMotor
import Testing
@testable import RemixCore

@Suite("AutoMix DSP (ABI v10)")
struct AutoMixDSPTests {
    private let sr = 44100.0

    private func senoide(freq: Double, duracao: Double = 0.5, amp: Float = 0.5, canais: Int = 2) throws -> AudioNativo {
        let n = Int((duracao * sr).rounded())
        return try AudioNativo.construir(canais: canais, amostras: n, taxa: sr) { _, buf in
            for i in 0..<n {
                buf[i] = amp * sin(Float(2.0 * .pi * freq * Double(i) / sr))
            }
        }
    }

    private func ruidoOuMusicaSintetica(duracao: Double = 1.0) throws -> AudioNativo {
        let n = Int((duracao * sr).rounded())
        return try AudioNativo.construir(canais: 2, amostras: n, taxa: sr) { ch, buf in
            let fase: Double = ch == 0 ? 0.0 : 0.3
            for i in 0..<n {
                let t = Double(i) / sr
                let sub = 0.35 * sin(2.0 * .pi * 65.0 * t)
                let mid = 0.25 * sin(2.0 * .pi * 440.0 * t + fase)
                let high = 0.15 * sin(2.0 * .pi * 5500.0 * t - fase)
                buf[i] = Float(sub + mid + high)
            }
        }
    }

    private func rms(_ audio: AudioNativo) -> Double {
        var soma = 0.0
        var total = 0
        for c in 0..<audio.canais {
            let arr = audio.copiarCanal(c)
            for v in arr { soma += Double(v) * Double(v) }
            total += arr.count
        }
        return total > 0 ? sqrt(soma / Double(total)) : 0.0
    }

    private func todosFinitos(_ audio: AudioNativo) -> Bool {
        for c in 0..<audio.canais {
            if !audio.copiarCanal(c).allSatisfy(\.isFinite) { return false }
        }
        return true
    }

    private func tremDeKicks(bpm: Double, duracao: Double, atrasoMs: Double = 0.0) throws -> AudioNativo {
        let n = Int((duracao * sr).rounded())
        let periodo = (60.0 / bpm) * sr
        let atraso = (atrasoMs * 1e-3) * sr
        return try AudioNativo.construir(canais: 2, amostras: n, taxa: sr) { _, buf in
            for i in 0..<n {
                let pos = Double(i) - atraso
                if pos < 0 { buf[i] = 0; continue }
                let local = pos.truncatingRemainder(dividingBy: periodo)
                let t = local / sr
                if t < 0.12 {
                    let freq = 45.0 + 75.0 * exp(-t / 0.018)
                    let env = (1.0 - exp(-t / 0.002)) * exp(-t / 0.035)
                    buf[i] = Float(0.8 * env * sin(2.0 * .pi * freq * t))
                } else {
                    buf[i] = 0
                }
            }
        }
    }

    @Test("rm_versao_abi está na versão 10")
    func versaoABI() {
        #expect(rm_versao_abi() == 10)
    }

    @Test("Isolador LR4 + All-Pass 3 bandas tem resposta plana (< 0.01 dB) de 20 Hz a 20 kHz")
    func lr4RespostaPlana() throws {
        let n = 8192
        let impulso = try AudioNativo.construir(canais: 1, amostras: n, taxa: sr) { _, buf in
            for i in 0..<n { buf[i] = (i == 0) ? 1.0 : 0.0 }
        }
        let somado = try MotorNativo.aplicarEQ3Bandas(impulso, gLow: [1], gMid: [1], gHigh: [1], lowHz: 250, highHz: 2500)
        var real = somado.copiarCanal(0)
        var imag = Array(repeating: Float(0), count: n)

        let log2n = vDSP_Length(log2(Double(n)))
        let setup = try #require(vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)))
        defer { vDSP_destroy_fftsetup(setup) }

        real.withUnsafeMutableBufferPointer { rBuf in
            imag.withUnsafeMutableBufferPointer { iBuf in
                var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                vDSP_fft_zip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
            }
        }

        var maxErroDB = 0.0
        for k in 0..<(n / 2) {
            let freq = Double(k) * sr / Double(n)
            if freq < 20.0 || freq > 20000.0 { continue }
            let mag = sqrt(Double(real[k] * real[k] + imag[k] * imag[k]))
            let db = 20.0 * log10(max(mag, 1e-12))
            maxErroDB = max(maxErroDB, abs(db))
        }
        #expect(maxErroDB < 0.01, "Erro máximo LR4+APF: \(maxErroDB) dB")
    }

    @Test("Isolador LR4 separa corretamente sub, médio e agudo")
    func lr4SeparacaoPorBanda() throws {
        let s80 = try senoide(freq: 80, duracao: 0.4)
        let s1k = try senoide(freq: 1000, duracao: 0.4)
        let s8k = try senoide(freq: 8000, duracao: 0.4)

        let low80 = try MotorNativo.separarBandaLR4(s80, banda: "low")
        let high80 = try MotorNativo.separarBandaLR4(s80, banda: "high")
        #expect(rms(low80) > rms(high80) * 10.0)

        let mid1k = try MotorNativo.separarBandaLR4(s1k, banda: "mid")
        let low1k = try MotorNativo.separarBandaLR4(s1k, banda: "low")
        #expect(rms(mid1k) > rms(low1k) * 10.0)

        let high8k = try MotorNativo.separarBandaLR4(s8k, banda: "high")
        let low8k = try MotorNativo.separarBandaLR4(s8k, banda: "low")
        #expect(rms(high8k) > rms(low8k) * 10.0)
    }

    @Test("Cytomic TPT-SVF permanece estável sob varredura extrema com Q alto")
    func svfEstabilidade() throws {
        let x = try ruidoOuMusicaSintetica(duracao: 0.5)
        let n = 512
        let cutoff = (0..<n).map { i -> Double in
            let u = Double(i) / Double(n - 1)
            return i % 2 == 0 ? 20.0 + 17980.0 * u : 18000.0 - 17980.0 * u
        }
        let q = Array(repeating: 10.0, count: n)
        for mode in ["lp", "hp", "bp", "notch"] {
            let y = try MotorNativo.aplicarFiltroSVF(x, mode: mode, cutoffHz: cutoff, q: q)
            #expect(y.amostras == x.amostras)
            #expect(todosFinitos(y))
            let peak = max(y.copiarCanal(0).map(abs).max() ?? 0, y.copiarCanal(1).map(abs).max() ?? 0)
            #expect(peak < 50.0, "Explosão numérica no modo \(mode): peak=\(peak)")
        }
    }

    @Test("DJ Color Filter faz bypass exato em 0 e atenua agudos/graves nos extremos")
    func djColorFilter() throws {
        let x = try ruidoOuMusicaSintetica(duracao: 0.5)
        let bypass = try MotorNativo.aplicarDJColorFilter(x, knob: [0.0])
        var maxDiff: Float = 0.0
        let xl = x.copiarCanal(0), bl = bypass.copiarCanal(0)
        for i in 0..<xl.count { maxDiff = max(maxDiff, abs(xl[i] - bl[i])) }
        #expect(maxDiff == 0.0)

        let s8k = try senoide(freq: 8000, duracao: 0.4)
        let lpf = try MotorNativo.aplicarDJColorFilter(s8k, knob: [-0.8])
        #expect(rms(lpf) < rms(s8k) * 0.15)

        let s80 = try senoide(freq: 80, duracao: 0.4)
        let hpf = try MotorNativo.aplicarDJColorFilter(s80, knob: [0.8])
        #expect(rms(hpf) < rms(s80) * 0.15)
    }

    @Test("Todos os 15 efeitos DJ executam sem NaN/Inf e alteram o sinal")
    func todosOs15EfeitosDJ() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let x = try ruidoOuMusicaSintetica(duracao: 1.0)
        for kind in EffectKind.allCases {
            let spec = try EffectSpec(kind: kind, atBeat: 0, durationBeats: 2)
            let y = try await motor.aplicarEfeitoDJ(x, bpm: 124.0, spec: spec)
            #expect(y.canais == 2)
            #expect(y.amostras >= x.amostras, "efeito \(kind.rawValue) encurtou o áudio")
            #expect(todosFinitos(y), "efeito \(kind.rawValue) produziu NaN/Inf")
            // Confere que o efeito realmente modificou o sinal
            let a = x.copiarCanal(0)
            let b = y.copiarCanal(0)
            var diff = 0.0
            for i in 0..<min(a.count, b.count) { diff += Double(abs(a[i] - b[i])) }
            #expect(diff > 1e-3, "efeito \(kind.rawValue) não alterou o sinal")
        }
    }

    @Test("Warp com TempoRamp (constant, linear, s_curve) devolve duração exata")
    func warpTempoRamp() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let x = try ruidoOuMusicaSintetica(duracao: 6.0)
        let grid = try BeatGrid.regular(bpm: 120.0, count: 24)
        for curve in RampCurve.allCases {
            let bpmEnd = (curve == .constant) ? 120.0 : 126.0
            let ramp = try TempoRamp(bpmStart: 120.0, bpmEnd: bpmEnd, beats: 4.0, curve: curve)
            let esperado = Int((ramp.duration * sr).rounded())
            let y = try await motor.warpComTempoRamp(x, grid: grid, startBeat: 0.0, ramp: ramp)
            #expect(y.amostras == esperado, "curve=\(curve.rawValue): \(y.amostras) != \(esperado)")
            #expect(todosFinitos(y))
        }
    }

    @Test("Alinhamento de kick recupera atrasos sintéticos positivos e negativos")
    func alinhamentoDeKick() throws {
        let ref = try tremDeKicks(bpm: 120.0, duracao: 4.0, atrasoMs: 40.0)
        let atrasado = try tremDeKicks(bpm: 120.0, duracao: 4.0, atrasoMs: 52.0)   // +12 ms
        let adiantado = try tremDeKicks(bpm: 120.0, duracao: 4.0, atrasoMs: 22.0)  // -18 ms

        // shift > 0 atrasa B; se B está +12 ms atrasado, o deslocamento corretivo é -12 ms.
        let r1 = try MotorNativo.alinharKick(ref, atrasado, maxShiftMs: 35.0)
        #expect(r1.confianca > 0.5)
        #expect(abs(r1.offsetMs - (-12.0)) <= 2.5, "esperado ~-12 ms, obtido \(r1.offsetMs) ms")

        let r2 = try MotorNativo.alinharKick(ref, adiantado, maxShiftMs: 35.0)
        #expect(r2.confianca > 0.5)
        #expect(abs(r2.offsetMs - 18.0) <= 2.5, "esperado ~+18 ms, obtido \(r2.offsetMs) ms")
    }

    @Test("Waveform RGB retorna exatamente N bins finitos em [0, 1]")
    func waveformRGB() throws {
        let x = try ruidoOuMusicaSintetica(duracao: 1.0)
        let wf = try MotorNativo.calcularWaveformRGB(x, bins: 128)
        #expect(wf.amp.count == 128)
        #expect(wf.low.count == 128)
        #expect(wf.mid.count == 128)
        #expect(wf.high.count == 128)
        #expect(wf.rms.count == 128)
        for arr in [wf.amp, wf.low, wf.mid, wf.high, wf.rms] {
            #expect(arr.allSatisfy { $0.isFinite && $0 >= 0.0 && $0 <= 1.0 })
        }
    }

    @Test("Extração de perfil espectral por batida devolve dimensões exatas e contraste low/high")
    func extrairPerfilDeBatidas() async throws {
        let sr = 44100.0
        let dur = 8.0
        let n = Int(dur * sr)
        let audio = try AudioNativo.construir(canais: 2, amostras: n, taxa: sr) { _, buf in
            for i in 0..<n {
                let t = Double(i) / sr
                // 1ª metade: sub 80 Hz; 2ª metade: agudo 6 kHz
                let s = t < 4.0 ? 0.5 * sin(2.0 * .pi * 80.0 * t) : 0.5 * sin(2.0 * .pi * 6000.0 * t)
                buf[i] = Float(s)
            }
        }
        let grid = try BeatGrid.regular(bpm: 120.0, count: 16)
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let res = try await motor.extrairPerfilDeBatidas(audio, grid: grid)
        #expect(res.profile.count == 16)
        #expect(res.profile.chroma.count == 12)
        #expect(res.profile.mfcc.count == 13)
        #expect(res.lufs.isFinite && res.lufs > -40.0)
        #expect(res.truePeakDB.isFinite)
        // Contraste entre sub (batidas 1..6) e agudo (batidas 9..14)
        #expect(res.profile.lowDB[2] > res.profile.lowDB[10] + 15.0)
        #expect(res.profile.highDB[10] > res.profile.highDB[2] + 15.0)
    }
}
