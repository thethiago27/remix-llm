import Foundation

public struct AutoMixDeckStems: Sendable {
    public let vocals: AudioNativo
    public let instrumental: AudioNativo

    public init(vocals: AudioNativo, instrumental: AudioNativo) {
        self.vocals = vocals
        self.instrumental = instrumental
    }

    /// O vocal e o instrumental (o stem `instrumental`, ou a soma dos outros stems) de uma faixa separada pelo remix-llm, na taxa pedida.
    /// `nil` sem o vocal ou sem nenhum outro stem.
    public static func carregar(_ stems: StemsEncontrados, taxa: Double, motor: MotorNativo) async throws -> AutoMixDeckStems? {
        guard let vocal = try await AutoMixTrackAnalyzer.stem("vocals", de: stems, taxa: taxa, motor: motor) else { return nil }
        let nomes = stems.disponiveis.contains("instrumental") ? ["instrumental"] : ["drums", "bass", "other"].filter(stems.disponiveis.contains)
        var partes: [AudioNativo] = []
        for nome in nomes {
            if let parte = try await AutoMixTrackAnalyzer.stem(nome, de: stems, taxa: taxa, motor: motor) { partes.append(parte) }
        }
        guard let n = partes.map(\.amostras).max() else { return nil }
        let instrumental = try AudioNativo.construir(canais: 2, amostras: n, taxa: taxa) { c, buf in
            for parte in partes {
                parte.comCanal(min(c, parte.canais - 1)) { origem in
                    for i in 0..<origem.count { buf[i] += origem[i] }
                }
            }
        }
        return AutoMixDeckStems(vocals: vocal, instrumental: instrumental)
    }
}

public struct WindowRenderResult: Sendable {
    public let audio: AudioNativo
    public let durationS: Double
    public let lufs: Double
    public let truePeakDB: Double
    public let kickOffsetMs: Double
    public let kickConfidence: Double
    public let waveformRGB: WaveformRGB
}

public struct SetRenderResult: Sendable {
    public let audio: AudioNativo
    public let timeline: SetTimeline
    public let durationS: Double
    public let lufs: Double
    public let truePeakDB: Double
    public let trackOffsetsS: [Double]
    public let waveformRGB: WaveformRGB
}

/// Renderizador multi-deck nativo `v2` (transição isolada + set completo + masterização True-Peak/LUFS via ABI v10).
public final class AutoMixRendererV2: @unchecked Sendable {
    private let motor: MotorNativo

    public init(motor: MotorNativo) {
        self.motor = motor
    }

    private func calibrateGain(entry: TrackEntry, targetLUFS: Double) -> Float {
        let lufsDelta = entry.lufs.isFinite ? (targetLUFS - entry.lufs) : 0.0
        let totalDB = min(12.0, max(-18.0, lufsDelta + entry.gainDB))
        return Float(pow(10.0, totalDB / 20.0))
    }

    private func renderTransitionWindow(
        window: TransitionWindow,
        spec: TransitionSpec,
        entryA: TrackEntry,
        entryB: TrackEntry,
        audioA: AudioNativo,
        audioB: AudioNativo,
        gridA: BeatGrid,
        gridB: BeatGrid,
        stemsA: AutoMixDeckStems?,
        stemsB: AutoMixDeckStems?,
        master: AutoMixMasterConfig,
        highQuality: Bool = true
    ) async throws -> (audio: AudioNativo, kickOffsetMs: Double, kickConfidence: Double) {
        try Task.checkCancellation()
        let sr = audioA.taxa
        let targetSamples = max(1, Int((window.durationS * sr).rounded()))

        // 1. Warp ambos os decks para a mesma rampa de andamento
        var deckA = try await motor.warpComTempoRamp(
            audioA, grid: gridA, startBeat: window.aStartBeat, ramp: window.ramp,
            pitchShiftSemitones: Double(entryA.pitchShiftSemitones), highQuality: highQuality
        )
        deckA = try DeckAudioOps.fitLength(deckA, targetSamples: targetSamples)
        deckA = try DeckAudioOps.applyGain(deckA, gain: calibrateGain(entry: entryA, targetLUFS: master.targetLUFS))

        let rampB = try TempoRamp(
            bpmStart: window.ramp.bpmStart / max(1e-6, window.tempoScale),
            bpmEnd: window.ramp.bpmEnd / max(1e-6, window.tempoScale),
            beats: window.ramp.beats / max(1e-6, window.tempoScale),
            curve: window.ramp.curve
        )
        var deckB = try await motor.warpComTempoRamp(
            audioB, grid: gridB, startBeat: window.bStartBeat, ramp: rampB,
            pitchShiftSemitones: Double(entryB.pitchShiftSemitones), highQuality: highQuality
        )
        deckB = try DeckAudioOps.fitLength(deckB, targetSamples: targetSamples)
        deckB = try DeckAudioOps.applyGain(deckB, gain: calibrateGain(entry: entryB, targetLUFS: master.targetLUFS))

        // 2. Stems opcionais (vocal_duck_a / vocal_bridge_a / vocal_mashup_a)
        let swapFrac = Double(spec.swapBeat ?? max(1, spec.beats / 2)) / Double(max(1, spec.beats))
        if spec.useStems && spec.stemMode != .none {
            if let sa = stemsA {
                deckA = try DeckAudioOps.blendStems(fullAudio: deckA, vocals: sa.vocals, instrumental: sa.instrumental, mode: spec.stemMode, isOutgoingDeckA: true, swapFraction: swapFrac)
            }
            if let sb = stemsB {
                deckB = try DeckAudioOps.blendStems(fullAudio: deckB, vocals: sb.vocals, instrumental: sb.instrumental, mode: spec.stemMode, isOutgoingDeckA: false, swapFraction: swapFrac)
            }
        }

        // 3. Alinhamento fino de kick (< 150 Hz) quando ambos os decks têm energia
        let align = (try? MotorNativo.alinharKick(deckA, deckB, maxShiftMs: 30.0))
        let kickOffsetMs = align?.offsetMs ?? 0.0
        let kickConfidence = align?.confianca ?? 0.0
        if let align, align.confianca >= 0.45, align.shiftAmostras != 0, abs(align.shiftAmostras) < targetSamples / 4 {
            deckB = try DeckAudioOps.shift(deckB, bySamples: align.shiftAmostras)
        }

        // 4. Efeitos de saída (A) e entrada (B)
        let avgBPM = 0.5 * (window.ramp.bpmStart + window.ramp.bpmEnd)
        if let fxOut = spec.fxOut {
            deckA = try await motor.aplicarEfeitoDJ(deckA, bpm: avgBPM, spec: fxOut)
        }
        if let fxIn = spec.fxIn {
            deckB = try await motor.aplicarEfeitoDJ(deckB, bpm: avgBPM, spec: fxIn)
        }

        // 5. Channel strip: EQ 3 bandas LR4 + DJ Color Filter + faders
        let c = spec.curves ?? .equalPower(points: 33)
        deckA = try DeckAudioOps.applyDeckStrip(
            audio: deckA, gainCurve: c.gainA, eqLow: c.eqALow, eqMid: c.eqAMid, eqHigh: c.eqAHigh,
            filterKnob: c.filterAKnob, crossoverLowHz: master.crossoverLowHZ, crossoverHighHz: master.crossoverHighHZ
        )
        deckB = try DeckAudioOps.applyDeckStrip(
            audio: deckB, gainCurve: c.gainB, eqLow: c.eqBLow, eqMid: c.eqBMid, eqHigh: c.eqBHigh,
            filterKnob: c.filterBKnob, crossoverLowHz: master.crossoverLowHZ, crossoverHighHz: master.crossoverHighHZ
        )

        // 6. Soma estéreo
        let aL = deckA.copiarCanal(0), aR = deckA.copiarCanal(1)
        let bL = deckB.copiarCanal(0), bR = deckB.copiarCanal(1)
        let summed = try AudioNativo.construir(canais: 2, amostras: targetSamples, taxa: sr) { ch, buf in
            let l1 = ch == 0 ? aL : aR
            let l2 = ch == 0 ? bL : bR
            for i in 0..<targetSamples {
                buf[i] = l1[i] + l2[i]
            }
        }
        return (summed, kickOffsetMs, kickConfidence)
    }

    public func renderTransition(
        plan: MixPlan,
        index: Int,
        audioA: AudioNativo,
        audioB: AudioNativo,
        gridA: BeatGrid,
        gridB: BeatGrid,
        stemsA: AutoMixDeckStems? = nil,
        stemsB: AutoMixDeckStems? = nil,
        highQuality: Bool = true
    ) async throws -> WindowRenderResult {
        guard index >= 0 && index < plan.transitions.count else {
            throw AutoMixPlanError.invalidEdit("índice de transição inválido: \(index)")
        }
        let ea = plan.tracks[index]
        let eb = plan.tracks[index + 1]
        let tr = plan.transitions[index]
        let aStart = Double(ea.cueOut - tr.beats)
        let bStart = Double(eb.cueIn)
        var scale = tempoScaleFor(bpmA: gridA.localBPM(atBeat: aStart), bpmB: gridB.localBPM(atBeat: bStart))
        if scale == 0.5 && (gridB.count < 4 || bStart + 2.0 * Double(tr.beats) > Double(eb.cueOut) + 1e-6) {
            scale = 1.0
        }
        let ramp = try TempoRamp(
            bpmStart: gridA.localBPM(atBeat: aStart),
            bpmEnd: gridB.localBPM(atBeat: bStart + max(0.0, Double(tr.beats) / scale - 1e-6)) * scale,
            beats: Double(tr.beats),
            curve: tr.tempoRamp
        )
        let win = TransitionWindow(
            index: index, startS: 0.0, endS: ramp.duration, ramp: ramp,
            aStartBeat: aStart, bStartBeat: bStart, tempoScale: scale,
            swapS: tr.swapBeat.map { ramp.time(atBeat: Double($0)) }
        )
        let (raw, kickMs, kickConf) = try await renderTransitionWindow(
            window: win, spec: tr, entryA: ea, entryB: eb,
            audioA: audioA, audioB: audioB, gridA: gridA, gridB: gridB,
            stemsA: stemsA, stemsB: stemsB, master: plan.master, highQuality: highQuality
        )
        let mastered = try MotorNativo.masterizarAutoMix(
            raw, targetLUFS: plan.master.targetLUFS, truePeakDB: plan.master.truePeakDB,
            fadeInS: 0.01, fadeOutS: 0.02
        )
        let wf = try MotorNativo.calcularWaveformRGB(mastered.audio, bins: 240)
        return WindowRenderResult(
            audio: mastered.audio, durationS: mastered.audio.duracao,
            lufs: mastered.lufs, truePeakDB: mastered.truePeakDB,
            kickOffsetMs: kickMs, kickConfidence: kickConf, waveformRGB: wf
        )
    }

    public func renderSet(
        plan: MixPlan,
        audios: [AudioNativo],
        grids: [BeatGrid],
        stems: [Int: AutoMixDeckStems] = [:],
        highQuality: Bool = true,
        progresso: @escaping @Sendable (Double, String) -> Void = { _, _ in }
    ) async throws -> SetRenderResult {
        guard audios.count == plan.tracks.count, grids.count == plan.tracks.count else {
            throw TimelineError.invalidGridCount(expected: plan.tracks.count, got: min(audios.count, grids.count))
        }
        let sr = Double(plan.master.sampleRate)
        let timeline = try TimelineCompiler.compile(plan: plan, grids: grids, sampleRate: plan.master.sampleRate)
        let totalSamples = max(1, Int((timeline.durationS * sr).rounded()))
        var masterL = [Float](repeating: 0.0, count: totalSamples)
        var masterR = [Float](repeating: 0.0, count: totalSamples)

        let totalSteps = Double(max(1, timeline.decks.count + timeline.windows.count))
        var doneSteps = 0.0

        // 1. Renderiza trechos solo de cada deck
        for deck in timeline.decks {
            try Task.checkCancellation()
            let entry = plan.tracks[deck.trackIndex]
            let src = audios[deck.trackIndex]
            let gain = calibrateGain(entry: entry, targetLUFS: plan.master.targetLUFS)
            for seg in deck.segments where seg.kind == .raw || seg.kind == .loop {
                let s0 = max(0, Int((seg.srcStartS * sr).rounded()))
                let s1 = max(s0, Int((seg.srcEndS * sr).rounded()))
                var clip = try DeckAudioOps.slice(src, startSample: s0, endSample: s1)
                if seg.kind == .loop, let lp = seg.loop {
                    clip = try DeckAudioOps.renderLoop(segment: clip, repeats: lp.repeats)
                }
                clip = try DeckAudioOps.applyGain(clip, gain: gain)
                let outOff = max(0, Int((seg.outStartS * sr).rounded()))
                DeckAudioOps.mixInto(dstL: &masterL, dstR: &masterR, src: clip, offset: outOff, crossfadeSamples: 256)
            }
            doneSteps += 1.0
            progresso(doneSteps / totalSteps * 0.9, "Deck \(entry.id) renderizado")
        }

        // 2. Renderiza janelas de transição
        for win in timeline.windows {
            try Task.checkCancellation()
            let i = win.index
            let (trAudio, _, _) = try await renderTransitionWindow(
                window: win, spec: plan.transitions[i],
                entryA: plan.tracks[i], entryB: plan.tracks[i + 1],
                audioA: audios[i], audioB: audios[i + 1],
                gridA: grids[i], gridB: grids[i + 1],
                stemsA: stems[i], stemsB: stems[i + 1],
                master: plan.master, highQuality: highQuality
            )
            let outOff = max(0, Int((win.startS * sr).rounded()))
            DeckAudioOps.mixInto(dstL: &masterL, dstR: &masterR, src: trAudio, offset: outOff, crossfadeSamples: 128)
            doneSteps += 1.0
            progresso(doneSteps / totalSteps * 0.9, "Transição #\(i + 1) renderizada")
        }

        // 3. Masterização EBU R128 + BrickwallLimiter True-Peak 4x via ABI v10
        progresso(0.92, "Masterizando set…")
        let mixAudio = try AudioNativo.construir(canais: 2, amostras: totalSamples, taxa: sr) { ch, buf in
            let src = ch == 0 ? masterL : masterR
            for i in 0..<totalSamples { buf[i] = src[i] }
        }
        let mastered = try MotorNativo.masterizarAutoMix(
            mixAudio, targetLUFS: plan.master.targetLUFS, truePeakDB: plan.master.truePeakDB
        )
        let wf = try MotorNativo.calcularWaveformRGB(mastered.audio, bins: 420)
        progresso(1.0, "Render concluído")
        return SetRenderResult(
            audio: mastered.audio, timeline: timeline, durationS: mastered.audio.duracao,
            lufs: mastered.lufs, truePeakDB: mastered.truePeakDB,
            trackOffsetsS: timeline.trackOffsetsS, waveformRGB: wf
        )
    }
}
