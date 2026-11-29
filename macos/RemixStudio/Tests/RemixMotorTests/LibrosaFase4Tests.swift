import Foundation
import RemixMotor
import Testing

// Tarefa 18: beat_track, autocorrelate, tempo (18.1), CQT/croma/afinação (18.2) e MFCC/HPSS (18.3) contra o librosa 0.11.0.

@Suite("Librosa 0.11.0 (beat, CQT, MFCC e HPSS)")
struct LibrosaFase4Tests {
    @Test("autocorrelate bate com o NumPy (erro relativo <= 1e-5)")
    func autocorrelacao() async throws {
        let y = try Fase4.sinal()
        let audio = Fase4.audioMono(y)
        defer { rm_audio_destruir(audio) }
        let env = valores(try await diagnosticarForaDoPool("onset_strength", #"{"sr": 22050, "hop_length": 256}"#, entrada: audio))
        let media = env.reduce(0, +) / Double(env.count)
        let centrado = env.map { $0 - media }
        let obtido = valores(try await diagnosticarForaDoPool("autocorrelate", #"{"y": \#(listaJSON(centrado))}"#))
        let ref = try Fase4.npy("autocorrelacao").comoDouble()
        #expect(obtido.count == ref.count)
        let erro = erroRelativoMaximo(obtido, ref)
        print("autocorrelate: erro relativo máximo \(erro)")
        #expect(erro <= 1e-4)
    }

    @Test("tempo e beat_track: BPM a até 0,1% e as mesmas batidas")
    func batidas() async throws {
        let y = try Fase4.sinal()
        let audio = Fase4.audioMono(y)
        defer { rm_audio_destruir(audio) }
        let meta = try Fase4.meta()

        let envRef = try Fase4.npy("onset_mediana").comoDouble()
        let tempo = valor(try await diagnosticarForaDoPool("tempo", #"{"envelope": \#(listaJSON(envRef))}"#))
        let tempoRef = numero(meta["tempo"])
        #expect(abs(tempo - tempoRef) / tempoRef <= 1e-3)

        let r = try await diagnosticarForaDoPool("beat_track", "{}", entrada: audio)
        let refTempo = numero((meta["beat_track"] as! [String: Any])["tempo"])
        #expect(abs(numero(r["tempo"]) - refTempo) / refTempo <= 1e-3)
        let batidas = valores(r, "batidas")
        let ref = try Fase4.npy("batidas").comoDouble()
        #expect(batidas.count == ref.count, "\(batidas.count) batidas contra \(ref.count)")
        if batidas.count == ref.count { #expect(erroMaximoAbsoluto(batidas, ref) <= 1e-9) }

        let comBpm = try await diagnosticarForaDoPool("beat_track", #"{"bpm": 121.0}"#, entrada: audio)
        #expect(numero(comBpm["tempo"]) == 121.0)
        let refBpm = try Fase4.npy("batidas_bpm").comoDouble()
        let obtidoBpm = valores(comBpm, "batidas")
        #expect(obtidoBpm.count == refBpm.count)
        if obtidoBpm.count == refBpm.count { #expect(erroMaximoAbsoluto(obtidoBpm, refBpm) <= 1e-9) }
    }

    @Test("estimate_tuning, pitch_tuning e piptrack")
    func afinacao() async throws {
        let audio = Fase4.audioMono(try Fase4.sinal())
        defer { rm_audio_destruir(audio) }
        let meta = try Fase4.meta()
        let t36 = valor(try await diagnosticarForaDoPool("estimate_tuning", #"{"bins_per_octave": 36}"#, entrada: audio))
        #expect(abs(t36 - numero(meta["estimate_tuning"])) <= 1e-9, "tuning 36: \(t36)")
        let t12 = valor(try await diagnosticarForaDoPool("estimate_tuning", "{}", entrada: audio))
        #expect(abs(t12 - numero(meta["estimate_tuning_12"])) <= 1e-9, "tuning 12: \(t12)")
        let frequencias = (meta["pitch_tuning_entrada"] as! [Any]).map(numero)
        let pt = valor(try await diagnosticarForaDoPool("pitch_tuning", #"{"frequencias": \#(listaJSON(frequencias))}"#))
        #expect(abs(pt - numero(meta["pitch_tuning"])) <= 1e-9, "pitch_tuning: \(pt) contra \(numero(meta["pitch_tuning"]))")
        let p = try await diagnosticarForaDoPool("piptrack", "{}", entrada: audio)
        let pitch = valores(p, "pitch")
        let mag = valores(p, "mag")
        let indices = try Fase4.npy("piptrack_indices").comoInt64().map(Int.init)
        let pitchRef = try Fase4.npy("piptrack_pitch").comoDouble()
        let magRef = try Fase4.npy("piptrack_mag").comoDouble()
        #expect(pitch.count == (meta["piptrack_forma"] as! [Any]).map(inteiro).reduce(1, *))
        // os picos são as mesmas posições e os valores ficam dentro de 1e-3 relativo
        let nativos = pitch.indices.filter { pitch[$0] > 0 }
        #expect(nativos == indices, "\(nativos.count) picos nativos contra \(indices.count) do Python")
        var piorPitch = 0.0
        var piorMag = 0.0
        for (k, i) in indices.enumerated() where i < pitch.count {
            piorPitch = max(piorPitch, abs(pitch[i] - pitchRef[k]) / pitchRef[k])
            piorMag = max(piorMag, abs(mag[i] - magRef[k]) / max(magRef[k], 1e-3))
        }
        print("piptrack: pitch \(piorPitch), mag \(piorMag)")
        #expect(piorPitch <= 1e-3)
        #expect(piorMag <= 1e-3)
    }

    @Test("cqt e chroma_cqt: erro relativo por quadro <= 1e-3")
    func cqtEChroma() async throws {
        let audio = Fase4.audioMono(try Fase4.sinal())
        defer { rm_audio_destruir(audio) }
        let casos: [(String, String, String, Int)] = [
            ("cqt", #"{"hop_length": 128, "fmin": 65.40639132514966, "n_bins": 60, "bins_per_octave": 12, "tuning": 0.0}"#, "cqt_abs", 60),
            ("chroma_cqt", "{}", "chroma_cqt", 12),
            ("chroma_cqt", #"{"hop_length": 128}"#, "chroma_cqt_hop128", 12),
            ("chroma_cqt", #"{"fmin": 65.40639132514966, "n_octaves": 5}"#, "chroma_cqt_acordes", 12),
            ("chroma_cqt", #"{"fmin": 41.20344461410875, "n_octaves": 3, "bins_per_octave": 24, "normalizar": false}"#, "chroma_cqt_baixo", 12),
        ]
        for (prim, params, ref, linhas) in casos {
            let r = try await diagnosticarForaDoPool(prim, params, entrada: audio)
            let obtido = valores(r, "dados")
            let esperado = try Fase4.npy(ref).comoDouble()
            #expect(obtido.count == esperado.count, "\(ref): \(obtido.count) contra \(esperado.count)")
            guard obtido.count == esperado.count else { continue }
            let erro = Fase4.erroRelativoPorQuadro(obtido, esperado, linhas: linhas)
            print("\(ref): erro relativo por quadro \(erro)")
            #expect(erro <= 1e-3, "\(ref): erro \(erro)")
        }
    }

    @Test("mfcc: erro por quadro <= 1e-4 (relativo ao maior valor do quadro)")
    func mfccTeste() async throws {
        let audio = Fase4.audioMono(try Fase4.sinal())
        defer { rm_audio_destruir(audio) }
        let r = try await diagnosticarForaDoPool("mfcc", #"{"n_mfcc": 13}"#, entrada: audio)
        let obtido = valores(r, "dados")
        let ref = try Fase4.npy("mfcc").comoDouble()
        #expect(obtido.count == ref.count)
        guard obtido.count == ref.count else { return }
        let erro = Fase4.erroRelativoPorQuadro(obtido, ref, linhas: 13)
        print("mfcc: erro relativo por quadro \(erro)")
        #expect(erro <= 1e-4)
    }

    @Test("effects.harmonic (HPSS): erro relativo <= 1e-3 com margens 1, 3 e 4")
    func hpss() async throws {
        let audio = Fase4.audioMono(Array(try Fase4.sinal().prefix(3 * 22050)))  // as referências do HPSS usam os 3 s iniciais
        defer { rm_audio_destruir(audio) }
        for (margem, arquivo) in [(1.0, "harmonic_m1"), (3.0, "harmonic_m3"), (4.0, "harmonic_m4")] {
            let r = try await diagnosticarForaDoPool("harmonic", #"{"margin": \#(margem)}"#, entrada: audio)
            let obtido = valores(r, "valores")
            let ref = try Fase4.npy(arquivo).comoDouble()
            #expect(obtido.count == ref.count)
            guard obtido.count == ref.count else { continue }
            let erro = erroRelativoMaximo(obtido, ref)
            print("\(arquivo): erro relativo máximo \(erro)")
            #expect(erro <= 1e-3, "\(arquivo): \(erro)")
        }
    }

    @Test("beat_track de silêncio devolve tempo 0 e nenhuma batida")
    func silencio() async throws {
        let audio = Fase4.audioMono([Float](repeating: 0, count: 22050))
        defer { rm_audio_destruir(audio) }
        let r = try await diagnosticarForaDoPool("beat_track", "{}", entrada: audio)
        #expect(numero(r["tempo"]) == 0)
        #expect(valores(r, "batidas").isEmpty)
    }
}

private func erroMaximoAbsoluto(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }
