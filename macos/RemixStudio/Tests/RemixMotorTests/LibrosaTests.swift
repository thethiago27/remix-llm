import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 14.5: conversões, mel_filterbank, melspectrogram, power_to_db, onset_strength,
// onset_detect/peak_pick, onset_backtrack/match_events e pYIN contra librosa 0.11.0.

/// Cria um RMAudio mono (selado) a partir de um vetor de Float para passar em `rm_diagnostico`.
private func criarAudioMono(_ amostras: [Float], taxa: Double) -> OpaquePointer {
    let audio = rm_audio_criar(1, Int64(amostras.count), taxa)!
    if !amostras.isEmpty {
        let dst = rm_audio_canal_mutavel(audio, 0)!
        amostras.withUnsafeBufferPointer { src in
            dst.update(from: src.baseAddress!, count: amostras.count)
        }
    }
    rm_audio_selar(audio)
    return audio
}

private func erroMaximoAbsoluto(_ a: [Double], _ b: [Double]) -> Double {
    precondition(a.count == b.count, "tamanhos diferentes: \(a.count) vs \(b.count)")
    return zip(a, b).map { abs($0 - $1) }.max() ?? 0
}

@Suite("Librosa 0.11.0 (Mel, Onset e pYIN)")
struct LibrosaTests {
    @Test("Conversões de frames, amostras, tempo, Hz, MIDI, notas e escala mel (Slaney e HTK)")
    func conversoes() throws {
        // frames_to_samples / samples_to_frames (incluindo n_fft e valores negativos)
        let f2s = valores(try diagnosticar("librosa_conversoes", #"{"op": "frames_to_samples", "valores": [0, 1, 5, 10], "hop_length": 256}"#))
        #expect(f2s == [0, 256, 1280, 2560])

        let f2sOff = valores(try diagnosticar("librosa_conversoes", #"{"op": "frames_to_samples", "valores": [0, 2], "hop_length": 512, "n_fft": 2048}"#))
        #expect(f2sOff == [1024, 2048])

        let s2f = valores(try diagnosticar("librosa_conversoes", #"{"op": "samples_to_frames", "valores": [0, 127, 128, 255, 256, -1], "hop_length": 128}"#))
        #expect(s2f == [0, 0, 1, 1, 2, -1])

        let s2fOff = valores(try diagnosticar("librosa_conversoes", #"{"op": "samples_to_frames", "valores": [0, 1024, 1536], "hop_length": 512, "n_fft": 2048}"#))
        #expect(s2fOff == [-2, 0, 1])

        // frames_to_time / time_to_frames
        let f2t = valores(try diagnosticar("librosa_conversoes", #"{"op": "frames_to_time", "valores": [0, 1, 10], "sr": 22050, "hop_length": 512}"#))
        #expect(abs(f2t[0] - 0.0) <= 1e-15)
        #expect(abs(f2t[1] - 512.0 / 22050.0) <= 1e-15)
        #expect(abs(f2t[2] - 5120.0 / 22050.0) <= 1e-15)

        let t2f = valores(try diagnosticar("librosa_conversoes", #"{"op": "time_to_frames", "valores": [0.0, 0.5, 1.0], "sr": 22050, "hop_length": 512}"#))
        #expect(t2f == [0, 21, 43])

        // hz_to_midi / midi_to_hz / note_to_hz
        let midi = valores(try diagnosticar("librosa_conversoes", #"{"op": "hz_to_midi", "valores": [440.0, 220.0, 261.6255653005986]}"#))
        #expect(abs(midi[0] - 69.0) <= 1e-12)
        #expect(abs(midi[1] - 57.0) <= 1e-12)
        #expect(abs(midi[2] - 60.0) <= 1e-12)

        let hz = valores(try diagnosticar("librosa_conversoes", #"{"op": "midi_to_hz", "valores": [28, 36, 60, 69]}"#))
        #expect(abs(hz[0] - 41.20344461410875) <= 1e-12)
        #expect(abs(hz[1] - 65.40639132514966) <= 1e-12)
        #expect(abs(hz[2] - 261.6255653005986) <= 1e-12)
        #expect(abs(hz[3] - 440.0) <= 1e-12)

        let notas = valores(try diagnosticar("librosa_conversoes", #"{"op": "note_to_hz", "notas": ["E1", "C2", "A4", "F#3", "Bb4"]}"#))
        #expect(abs(notas[0] - 41.20344461410875) <= 1e-12)
        #expect(abs(notas[1] - 65.40639132514966) <= 1e-12)
        #expect(abs(notas[2] - 440.0) <= 1e-12)
        #expect(abs(notas[3] - 184.9972113558172) <= 1e-12)
        #expect(abs(notas[4] - 466.1637615180899) <= 1e-12)

        let notaCents = valores(try diagnosticar("librosa_conversoes", #"{"op": "note_to_hz", "notas": ["C2-32"], "round_midi": false}"#))
        #expect(abs(notaCents[0] - 440.0 * pow(2.0, (35.68 - 69.0) / 12.0)) <= 1e-12)

        // fft_frequencies / mel_frequencies (Slaney)
        let fftf = valores(try diagnosticar("librosa_conversoes", #"{"op": "fft_frequencies", "sr": 22050, "n_fft": 16}"#))
        #expect(fftf.count == 9)
        #expect(abs(fftf[0] - 0.0) <= 1e-12 && abs(fftf[1] - 1378.125) <= 1e-12 && abs(fftf[8] - 11025.0) <= 1e-12)

        let melf = valores(try diagnosticar("librosa_conversoes", #"{"op": "mel_frequencies", "n_mels": 40, "fmin": 0.0, "fmax": 11025.0}"#))
        #expect(melf.count == 40)
        #expect(abs(melf.first! - 0.0) <= 1e-12)
        #expect(abs(melf.last! - 11025.0) <= 1e-9)
        #expect(abs(melf[1] - 85.31725552163941) <= 1e-12)
        #expect(abs(melf[12] - 1024.8555458780081) <= 1e-12)
    }

    @Test("mel_filterbank (Slaney), melspectrogram e power_to_db: precisão e invariantes")
    func melEPowerToDb() throws {
        let fb = try diagnosticar("mel_filterbank", #"{"sr": 22050, "n_fft": 2048, "n_mels": 128}"#)
        #expect(inteiro(fb["linhas"]) == 128 && inteiro(fb["colunas"]) == 1025)
        let dados = valores(fb, "dados")
        #expect(dados.allSatisfy { $0 >= 0.0 && $0.isFinite })
        // Todos os filtros mel com sr=22050, n_fft=2048, n_mels=128 têm suporte não vazio
        for m in 0..<128 {
            let linha = dados[(m * 1025)..<((m + 1) * 1025)]
            #expect((linha.max() ?? 0) > 0, "banda mel \(m) vazia")
        }

        // power_to_db: ref=1.0, ref_max=true, amin e top_db
        let p = try diagnosticar("power_to_db", #"{"linhas": 1, "colunas": 4, "dados": [0.0, 1e-12, 1.0, 100.0], "ref_max": true, "amin": 1e-10, "top_db": 80.0}"#)
        let db = valores(p, "dados")
        #expect(abs(db[0] - (-80.0)) <= 1e-5)
        #expect(abs(db[1] - (-80.0)) <= 1e-5)
        #expect(abs(db[2] - (-20.0)) <= 1e-5)
        #expect(abs(db[3] - 0.0) <= 1e-5)

        // melspectrogram sobre ruído de stft/ruido.npy: valida forma e finitude
        let ruido = try ArrayNPY(url: Referencias.versionada("stft/ruido.npy")).comoFloat()
        let audio = criarAudioMono(ruido, taxa: 22050)
        defer { rm_audio_destruir(audio) }
        let m = try diagnosticar("melspectrogram", #"{"sr": 22050, "n_fft": 2048, "hop_length": 512, "n_mels": 128}"#, entrada: audio)
        #expect(inteiro(m["linhas"]) == 128)
        #expect(inteiro(m["colunas"]) == 1 + ruido.count / 512)
        let mDados = valores(m, "dados")
        #expect(mDados.allSatisfy { $0 >= 0.0 && $0.isFinite })
    }

    @Test("onset_strength, onset_detect e onset_backtrack contra fixtures de chops (T1 e T2) <= 1e-4 por quadro")
    func onsetChopsT1eT2() async throws {
        let sinalT1 = try ArrayNPY(url: Referencias.versionada("chops/sintetica/T1/sinal_22050.npy")).comoFloat()
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (_, stems) = try await motor.gerarMusicaDeTeste()
        let analise = try lerJSONExato(Referencias.versionada("analise/sintetica-completa/analise.json")) as! [String: Any]
        let inicios = (analise["inicios_compasso"] as! [Any]).map(numero)
        let vocal44 = stems.vocals.copiarCanal(0)
        let aT2 = Int(inicios[8] * 44100.0)
        let bT2 = Int(inicios[12] * 44100.0)
        let fatiaT2 = Array(vocal44[aT2..<bT2])
        let audioFatiaT2 = try AudioNativo.construir(canais: 1, amostras: fatiaT2.count, taxa: 44100) { _, buf in
            fatiaT2.withUnsafeBufferPointer { src in
                buf.baseAddress?.update(from: src.baseAddress!, count: fatiaT2.count)
            }
        }
        let sinalT2 = try await motor.converter(audioFatiaT2, taxa: 22050, canais: 1).copiarCanal(0)

        for (nome, sinal) in [("T1", sinalT1), ("T2", sinalT2)] {
            let envRef = try ArrayNPY(url: Referencias.versionada("chops/sintetica/\(nome)/envelope.npy")).comoDouble()
            let picosRef = try ArrayNPY(url: Referencias.versionada("chops/sintetica/\(nome)/picos.npy")).comoInt64()
            let ataquesRef = try ArrayNPY(url: Referencias.versionada("chops/sintetica/\(nome)/ataques.npy")).comoInt64()

            let audio = criarAudioMono(sinal, taxa: 22050)
            defer { rm_audio_destruir(audio) }

            let env = valores(try diagnosticar("onset_strength", #"{"sr": 22050, "hop_length": 256}"#, entrada: audio))
            #expect(env.count == envRef.count)
            let errEnv = erroMaximoAbsoluto(env, envRef)
            print("erro máximo absoluto onset_strength \(nome) (hop=256): \(errEnv)")
            #expect(errEnv <= 1e-4, "onset_strength \(nome): erro \(errEnv)")

            let det = try diagnosticar("onset_detect", #"{"envelope": \#(listaJSON(env)), "sr": 22050, "hop_length": 256}"#)
            let picos = (det["picos"] as! [Any]).map { Int64(inteiro($0)) }
            #expect(picos == picosRef, "picos \(nome): \(picos) vs \(picosRef)")

            let bt = try diagnosticar("onset_backtrack", #"{"events": \#(picos), "energy": \#(listaJSON(env))}"#)
            let btEventos = (bt["eventos"] as! [Any]).map { Int64(inteiro($0)) }
            let ataques = btEventos.map { $0 * 256 }
            #expect(ataques == ataquesRef, "ataques \(nome): \(ataques) vs \(ataquesRef)")
        }
    }

    @Test("onset_strength contra todas as 4 fixtures de analise/sintetica-completa (hops 512, 256, 64 e fmax=200/n_mels=32) <= 1e-4")
    func onsetAnaliseSintetica() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, _) = try await motor.gerarMusicaDeTeste()
        let mix22 = try await motor.converter(mix, taxa: 22050, canais: 1)
        let amostras = mix22.copiarCanal(0)
        let audio = criarAudioMono(amostras, taxa: 22050)
        defer { rm_audio_destruir(audio) }

        let casos: [(arquivo: String, params: String)] = [
            ("onset_strength_0_hop512.npy", #"{"sr": 22050, "hop_length": 512, "aggregate": "median"}"#),
            ("onset_strength_1_hop256.npy", #"{"sr": 22050, "hop_length": 256}"#),
            ("onset_strength_2_hop64.npy", #"{"sr": 22050, "hop_length": 64}"#),
            ("onset_strength_3_hop128.npy", #"{"sr": 22050, "hop_length": 128, "fmax": 200, "n_mels": 32}"#),
        ]

        var piorErro = 0.0
        for caso in casos {
            let ref = try ArrayNPY(url: Referencias.versionada("analise/sintetica-completa/etapas/\(caso.arquivo)")).comoDouble()
            let obt = valores(try diagnosticar("onset_strength", caso.params, entrada: audio))
            #expect(obt.count == ref.count, "\(caso.arquivo): tamanho \(obt.count) vs \(ref.count)")
            let erro = erroMaximoAbsoluto(obt, ref)
            piorErro = max(piorErro, erro)
            print("erro máximo absoluto \(caso.arquivo): \(erro)")
            #expect(erro <= 1e-4, "\(caso.arquivo): erro \(erro)")
        }
        print("pior erro absoluto onset_strength (4 fixtures de análise): \(piorErro)")
    }

    @Test("match_events cobre left/right e entradas fora de ordem")
    func matchEvents() throws {
        let r1 = try diagnosticar("match_events", #"{"events_from": [10, 2, 7], "events_to": [0, 5, 9, 15], "left": true, "right": false}"#)
        #expect((r1["indices"] as! [Any]).map(inteiro) == [2, 0, 1])

        let r2 = try diagnosticar("match_events", #"{"events_from": [10, 2, 7], "events_to": [9, 0, 15, 5], "left": true, "right": true}"#)
        // mais próximo: 10->9(idx 0), 2->0(idx 1), 7->5(idx 3) (dist 2 vs 9 dist 2: left vence se estritamente menor; vamos conferir distância)
        let idx2 = (r2["indices"] as! [Any]).map(inteiro)
        #expect(idx2[0] == 0 && idx2[1] == 1)
    }

    @Test("pYIN contra fixtures de chops/sintetica (T1 e T2): erro <= 1e-3 ou <= 1 cent nos quadros sonoros")
    func pyinContraFixtures() async throws {
        // Carrega T1 direto do .npy e gera T2 do stem vocal da música de teste (mesmo recorte de chops.py)
        let sinalT1 = try ArrayNPY(url: Referencias.versionada("chops/sintetica/T1/sinal_22050.npy")).comoFloat()

        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (_, stems) = try await motor.gerarMusicaDeTeste()
        let analise = try lerJSONExato(Referencias.versionada("analise/sintetica-completa/analise.json")) as! [String: Any]
        let inicios = (analise["inicios_compasso"] as! [Any]).map(numero)
        let vocal44 = stems.vocals.copiarCanal(0)
        let aT2 = Int(inicios[8] * 44100.0)
        let bT2 = Int(inicios[12] * 44100.0)
        let fatiaT2 = Array(vocal44[aT2..<bT2])
        let audioFatiaT2 = try AudioNativo.construir(canais: 1, amostras: fatiaT2.count, taxa: 44100) { _, buf in
            fatiaT2.withUnsafeBufferPointer { src in
                buf.baseAddress?.update(from: src.baseAddress!, count: fatiaT2.count)
            }
        }
        let sinalT2 = try await motor.converter(audioFatiaT2, taxa: 22050, canais: 1).copiarCanal(0)

        var piorCents = 0.0
        var piorProb = 0.0
        for (nome, sinal) in [("T1", sinalT1), ("T2", sinalT2)] {
            let f0Ref = try ArrayNPY(url: Referencias.versionada("chops/sintetica/\(nome)/pyin_f0.npy")).comoDouble()
            let voicedRef = try ArrayNPY(url: Referencias.versionada("chops/sintetica/\(nome)/pyin_voiced.npy")).comoBool()
            let probRef = try ArrayNPY(url: Referencias.versionada("chops/sintetica/\(nome)/pyin_voiced_prob.npy")).comoDouble()

            let audio = criarAudioMono(sinal, taxa: 22050)
            defer { rm_audio_destruir(audio) }

            let r = try diagnosticar("pyin", #"{"fmin": 70, "fmax": 900, "sr": 22050, "frame_length": 1024, "hop_length": 128}"#, entrada: audio)
            let f0Raw = r["f0"] as! [Any]
            let voiced = (r["voiced_flag"] as! [Any]).map { $0 as! Bool }
            let probs = valores(r, "voiced_probs")

            #expect(f0Raw.count == f0Ref.count, "\(nome): n_frames")
            #expect(voiced.count == voicedRef.count)
            #expect(probs.count == probRef.count)

            let diffsVoiced = zip(voiced, voicedRef).filter { $0 != $1 }.count
            let errProb = erroMaximoAbsoluto(probs, probRef)
            piorProb = max(piorProb, errProb)

            var maxCentsSecao = 0.0
            var maxRelSecao = 0.0
            var sonorosComuns = 0
            for i in 0..<f0Ref.count {
                if voiced[i] && voicedRef[i] {
                    let f = numero(f0Raw[i])
                    let fr = f0Ref[i]
                    let cents = 1200.0 * abs(log2(f / fr))
                    let rel = abs(f - fr) / fr
                    maxCentsSecao = max(maxCentsSecao, cents)
                    maxRelSecao = max(maxRelSecao, rel)
                    sonorosComuns += 1
                    #expect(cents <= 1.0 || rel <= 1e-3, "\(nome) quadro \(i): f0=\(f) vs ref=\(fr) (\(cents) cents)")
                } else if !voiced[i] {
                    #expect(f0Raw[i] is NSNull, "\(nome) quadro \(i) surdo deveria ser null/NaN")
                }
            }
            piorCents = max(piorCents, maxCentsSecao)
            print("pYIN \(nome): quadros=\(f0Ref.count), sonorosComuns=\(sonorosComuns), diffsVoiced=\(diffsVoiced), maxCents=\(maxCentsSecao), maxRel=\(maxRelSecao), maxErrProb=\(errProb)")
            #expect(diffsVoiced == 0, "\(nome): divergências de voiced_flag = \(diffsVoiced)")
            #expect(errProb <= 1e-3, "\(nome): erro de voiced_prob = \(errProb)")
        }
        print("pYIN pior erro nos quadros sonoros: \(piorCents) cents, pior erro voiced_prob: \(piorProb)")
    }
}
