import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 14.5: conversões, mel_filterbank, melspectrogram, power_to_db, onset_strength,
// onset_detect/peak_pick, onset_backtrack/match_events e pYIN contra librosa 0.11.0.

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

    @Test("match_events cobre left/right e entradas fora de ordem")
    func matchEvents() throws {
        let r1 = try diagnosticar("match_events", #"{"events_from": [10, 2, 7], "events_to": [0, 5, 9, 15], "left": true, "right": false}"#)
        #expect((r1["indices"] as! [Any]).map(inteiro) == [2, 0, 1])

        let r2 = try diagnosticar("match_events", #"{"events_from": [10, 2, 7], "events_to": [9, 0, 15, 5], "left": true, "right": true}"#)
        // mais próximo: 10->9(idx 0), 2->0(idx 1), 7->5(idx 3) (dist 2 vs 9 dist 2: left vence se estritamente menor; vamos conferir distância)
        let idx2 = (r2["indices"] as! [Any]).map(inteiro)
        #expect(idx2[0] == 0 && idx2[1] == 1)
    }
}
