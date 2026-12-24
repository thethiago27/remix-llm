import AVFoundation
import Foundation
import Testing
@testable import RemixCore

private func makeBeatPulseAudio(bpm: Double, beats: Int, sampleRate: Double = 44100.0, freq: Double = 60.0) throws -> AudioNativo {
    let spb = 60.0 / bpm
    let total = max(1, Int((Double(beats) * spb * sampleRate).rounded()))
    return try AudioNativo.construir(canais: 2, amostras: total, taxa: sampleRate) { ch, buf in
        for i in 0..<total {
            let t = Double(i) / sampleRate
            let inBeat = t.truncatingRemainder(dividingBy: spb)
            let kick = Float(exp(-inBeat * 22.0) * sin(2.0 * .pi * freq * inBeat))
            let hat = Float(exp(-inBeat * 45.0) * 0.12 * sin(2.0 * .pi * (ch == 0 ? 5200.0 : 5800.0) * t))
            let pad = Float(0.08 * sin(2.0 * .pi * (freq * 4.0) * t))
            buf[i] = 0.55 * kick + hat + pad
        }
    }
}

@Suite("AutoMix Render v2, Export & Auditor")
struct AutoMixRenderAuditTests {
    @Test("A tracklist só fica disponível com os horários do render para todas as faixas do plano")
    func tracklistDoRender() throws {
        let a = try TrackEntry(id: "a", file: "audio/Intro.wav", bpm: 120, key: "8A", lufs: -12, cueIn: 0, cueOut: 64)
        let b = try TrackEntry(id: "b", file: "audio/Pico.wav", bpm: 124, key: "9A", lufs: -12, cueIn: 0, cueOut: 64)
        let tr = try TransitionSpec(fromID: "a", toID: "b", style: .bassSwap, beats: 16, tempoRamp: .sCurve, curves: .bassSwapTemplate(points: 17))
        let plano = MixPlan(tracks: [a, b], transitions: [tr])
        var set = AutoMixSetProject(nome: "Pista", plan: plano)
        #expect(set.textoDaTracklist == nil)
        set.lastRenderTrackOffsetsS = [0, 24]
        #expect(set.textoDaTracklist == nil)
        set.lastRenderRelativePath = "renders/set_latest.wav"
        let texto = try #require(set.textoDaTracklist)
        #expect(texto.contains("Pista — Tracklist"))
        #expect(texto.contains("01. [00:00] Intro") && texto.contains("02. [00:24] Pico"))
        set.lastRenderTrackOffsetsS = nil
        #expect(set.textoDaTracklist == nil)
        for horarios: [Double] in [[], [0], [0, 24, 48], [0, -1], [0, .nan], [0, .infinity], [0, 1e30], [12, 24]] {
            set.lastRenderTrackOffsetsS = horarios
            #expect(set.textoDaTracklist == nil)
            #expect(AutoMixExporter.tracklist(plan: plano, offsetsS: horarios).isEmpty)
        }
        set.lastRenderTrackOffsetsS = [0, 24]
        set.plan = try MixPlanEditor.editTrack(plano, index: 0, gainDB: -1)
        #expect(set.textoDaTracklist == nil)
    }

    @Test("TimelineV2 compila duração e offsets exatos sem solo negativo")
    func timelineCompilation() throws {
        let t1 = try TrackEntry(id: "t1", file: "/m/1.wav", bpm: 120, key: "8A", lufs: -12, cueIn: 0, cueOut: 64)
        let t2 = try TrackEntry(id: "t2", file: "/m/2.wav", bpm: 124, key: "9A", lufs: -12, cueIn: 0, cueOut: 64)
        let tr = try TransitionSpec(fromID: "t1", toID: "t2", style: .bassSwap, beats: 16, tempoRamp: .sCurve, curves: .bassSwapTemplate(points: 17), swapBeat: 8)
        let plan = MixPlan(tracks: [t1, t2], transitions: [tr])
        let grids = try TimelineCompiler.regularGrids(for: plan)
        let tl = try TimelineCompiler.compile(plan: plan, grids: grids, sampleRate: 44100)

        #expect(tl.decks.count == 2)
        #expect(tl.windows.count == 1)
        #expect(tl.trackOffsetsS.count == 2)
        #expect(tl.trackOffsetsS[0] == 0.0)
        // Solo de t1 = 48 batidas a 120 BPM = 24.0 s
        #expect(abs(tl.trackOffsetsS[1] - 24.0) < 1e-6)
        #expect(tl.durationS > tl.windows[0].endS)
        #expect(tl.windows[0].durationS > 7.5 && tl.windows[0].durationS < 8.5)
    }

    @Test("O motor renderiza transição isolada, set completo masterizado e exporta WAV/AIFF/M4A")
    func renderAndExportConformance() async throws {
        let sr = 44100.0
        let a = try makeBeatPulseAudio(bpm: 120, beats: 32, sampleRate: sr, freq: 58.0)
        let b = try makeBeatPulseAudio(bpm: 124, beats: 32, sampleRate: sr, freq: 64.0)
        let gA = try BeatGrid.regular(bpm: 120, count: 32)
        let gB = try BeatGrid.regular(bpm: 124, count: 32)
        let t1 = try TrackEntry(id: "t1", file: "/m/1.wav", bpm: 120, key: "8A", lufs: -14, cueIn: 0, cueOut: 32)
        let t2 = try TrackEntry(id: "t2", file: "/m/2.wav", bpm: 124, key: "9A", lufs: -14, cueIn: 0, cueOut: 32)
        let tr = try TransitionSpec(
            fromID: "t1", toID: "t2", style: .bassSwap, beats: 8, tempoRamp: .sCurve,
            curves: .bassSwapTemplate(points: 17), swapBeat: 4
        )
        let master = try AutoMixMasterConfig(sampleRate: 44100, targetLUFS: -14.0, truePeakDB: -1.0)
        let plan = MixPlan(tracks: [t1, t2], transitions: [tr], master: master)

        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        let renderer = motor

        // Transição isolada
        let wRes = try await renderer.renderizarTransicao(plan: plan, index: 0, audioA: a, audioB: b, gridA: gA, gridB: gB, highQuality: false)
        #expect(wRes.durationS > 3.5 && wRes.durationS < 4.5)
        #expect(wRes.lufs.isFinite)
        #expect(wRes.truePeakDB <= -1.0 + 0.25)
        #expect(wRes.waveformRGB.amp.count == 240)
        #expect(wRes.audio.copiarCanal(0).allSatisfy { $0.isFinite })

        // Set completo
        let sRes = try await renderer.renderizarSet(plan: plan, audios: [a, b], grids: [gA, gB], highQuality: false)
        #expect(abs(sRes.durationS - sRes.timeline.durationS) < 0.05)
        #expect(sRes.truePeakDB <= -1.0 + 0.25)
        #expect(sRes.audio.copiarCanal(0).allSatisfy { $0.isFinite })
        #expect(sRes.audio.copiarCanal(1).allSatisfy { $0.isFinite })
        #expect(sRes.waveformRGB.amp.count == 420)

        // Exportação WAV / AIFF / M4A + leitura de volta via AVAudioFile
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("automix_exp_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        for fmt in AutoMixExportFormat.allCases {
            let outURL = dir.appendingPathComponent("set.\(fmt.fileExtension)")
            try await AutoMixExporter.export(audio: sRes.audio, to: outURL, format: fmt, motor: motor)
            #expect(FileManager.default.fileExists(atPath: outURL.path))
            let readable = try AVAudioFile(forReading: outURL)
            #expect(readable.length > 0)
            #expect(readable.fileFormat.channelCount == 2)
        }
        let cueSheet = AutoMixExporter.cueSheetText(plan: plan, offsetsS: sRes.trackOffsetsS, title: "Teste")
        #expect(cueSheet.contains("01. [00:00]"))
        #expect(cueSheet.contains("02. ["))
    }

    @Test("MixAuditor aprova set limpo e detecta choque de grave, FX solo proibido, pitch excessivo e desalinhamento")
    func mixAuditorDetection() throws {
        // Set limpo
        let c1 = try TrackEntry(id: "t1", file: "/m/1.wav", bpm: 124, key: "8A", lufs: -12, cueIn: 0, cueOut: 96)
        let c2 = try TrackEntry(id: "t2", file: "/m/2.wav", bpm: 125, key: "9A", lufs: -12, cueIn: 0, cueOut: 96)
        let ctr = try TransitionSpec(fromID: "t1", toID: "t2", style: .bassSwap, beats: 16, tempoRamp: .sCurve, curves: .bassSwapTemplate(points: 17), swapBeat: 8)
        let cleanPlan = MixPlan(tracks: [c1, c2], transitions: [ctr])
        let cleanAudit = MixAuditor.audit(plan: cleanPlan)
        #expect(cleanAudit.score >= 90.0)
        #expect(cleanAudit.criticalCount == 0)

        // Set problemático
        let badFX = try EffectSpec(kind: .vinylBrake, atBeat: 20, durationBeats: 2)
        let b1 = try TrackEntry(id: "t1", file: "/m/1.wav", bpm: 110, key: "8A", lufs: -12, cueIn: 0, cueOut: 61, pitchShiftSemitones: 3, fx: [badFX])
        let b2 = try TrackEntry(id: "t2", file: "/m/2.wav", bpm: 138, key: "2B", lufs: -12, cueIn: 2, cueOut: 64)
        let fullLow = try AutomationCurves(
            u: [0.0, 0.5, 1.0],
            gainA: [1.0, 0.9, 0.0], gainB: [0.0, 0.9, 1.0],
            eqALow: [1.0, 1.0, 1.0], eqAMid: [1.0, 1.0, 1.0], eqAHigh: [1.0, 1.0, 1.0],
            eqBLow: [1.0, 1.0, 1.0], eqBMid: [1.0, 1.0, 1.0], eqBHigh: [1.0, 1.0, 1.0],
            filterAKnob: [0.0, 0.0, 0.0], filterBKnob: [0.0, 0.0, 0.0],
            fxAWet: [0.0, 0.0, 0.0], fxBWet: [0.0, 0.0, 0.0]
        )
        let btr = try TransitionSpec(fromID: "t1", toID: "t2", style: .crossfade, beats: 16, tempoRamp: .constant, curves: fullLow)
        let badPlan = MixPlan(tracks: [b1, b2], transitions: [btr])
        let badAudit = MixAuditor.audit(plan: badPlan)
        let codes = Set(badAudit.issues.map(\.code))
        #expect(codes.contains("SOLO_STOP_FX"))
        #expect(codes.contains("PITCH_SHIFT_EXCESSIVE"))
        #expect(codes.contains("CUE_OUT_NOT_BAR_ALIGNED"))
        #expect(codes.contains("CUE_IN_NOT_BAR_ALIGNED"))
        #expect(codes.contains("BASS_CLASH"))
        #expect(codes.contains("HARMONIC_CLASH"))
        #expect(codes.contains("BPM_GAP_LARGE"))
        #expect(badAudit.score < 60.0)
    }
}
