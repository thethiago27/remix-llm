import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
public final class DJDeckState {
    public let label: String
    public var fileURL: URL?
    public var title: String = "Sem faixa"
    public var bpm: Double = 120.0
    public var key: String = "8A"
    public var durationS: Double = 0.0
    public var playheadS: Double = 0.0
    public var isPlaying: Bool = false
    public var cuePointS: Double = 0.0
    public var pitchPercent: Double = 0.0 // -12% .. +12%
    public var gain: Double = 1.0          // 0.0 .. 1.5
    public var eqLowDB: Float = 0.0        // -24 .. +6 dB
    public var eqMidDB: Float = 0.0
    public var eqHighDB: Float = 0.0
    public var level: Float = 0.0

    public var effectiveBPM: Double { bpm * (1.0 + pitchPercent / 100.0) }

    public init(label: String) {
        self.label = label
    }
}

/// Engine dual-deck nativo 100% in-process sobre `AVAudioEngine` (zero HTTP / FastAPI / Python).
@MainActor
@Observable
public final class DJConsoleEngine {
    public let deckA = DJDeckState(label: "A")
    public let deckB = DJDeckState(label: "B")
    /// Crossfader: -1.0 (100% A) .. 0.0 (centro equal-power) .. +1.0 (100% B).
    public var crossfader: Double = 0.0 {
        didSet { updateMixerGains() }
    }
    public var masterVolume: Float = 0.9 {
        didSet { engine.mainMixerNode.outputVolume = masterVolume }
    }
    public var lastError: String?

    private let engine = AVAudioEngine()
    private let playerA = AVAudioPlayerNode()
    private let playerB = AVAudioPlayerNode()
    private let pitchA = AVAudioUnitTimePitch()
    private let pitchB = AVAudioUnitTimePitch()
    private let eqA = AVAudioUnitEQ(numberOfBands: 3)
    private let eqB = AVAudioUnitEQ(numberOfBands: 3)
    private let faderA = AVAudioMixerNode()
    private let faderB = AVAudioMixerNode()

    private var fileA: AVAudioFile?
    private var fileB: AVAudioFile?
    private var baseFrameA: AVAudioFramePosition = 0
    private var baseFrameB: AVAudioFramePosition = 0
    private var meterTimer: Timer?
    private var isConfigured = false

    public init() {
        configureGraph()
    }

    private func configureEQ(_ eq: AVAudioUnitEQ) {
        let specs: [(AVAudioUnitEQFilterType, Float)] = [
            (.lowShelf, 250.0),
            (.parametric, 1000.0),
            (.highShelf, 2500.0),
        ]
        for (idx, (type, freq)) in specs.enumerated() {
            let b = eq.bands[idx]
            b.filterType = type
            b.frequency = freq
            b.bandwidth = 1.0
            b.gain = 0.0
            b.bypass = false
        }
    }

    private func configureGraph() {
        guard !isConfigured else { return }
        isConfigured = true
        configureEQ(eqA)
        configureEQ(eqB)

        engine.attach(playerA); engine.attach(pitchA); engine.attach(eqA); engine.attach(faderA)
        engine.attach(playerB); engine.attach(pitchB); engine.attach(eqB); engine.attach(faderB)

        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)
        engine.connect(playerA, to: pitchA, format: fmt)
        engine.connect(pitchA, to: eqA, format: fmt)
        engine.connect(eqA, to: faderA, format: fmt)
        engine.connect(faderA, to: engine.mainMixerNode, format: fmt)

        engine.connect(playerB, to: pitchB, format: fmt)
        engine.connect(pitchB, to: eqB, format: fmt)
        engine.connect(eqB, to: faderB, format: fmt)
        engine.connect(faderB, to: engine.mainMixerNode, format: fmt)

        engine.mainMixerNode.outputVolume = masterVolume
        updateMixerGains()
    }

    private func ensureStarted() {
        guard !engine.isRunning else { return }
        do {
            try engine.start()
            startMeterTimer()
        } catch {
            lastError = "Falha ao iniciar áudio do console DJ: \(error.localizedDescription)"
        }
    }

    private func startMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPlayheads() }
        }
    }

    private func refreshPlayheads() {
        if deckA.isPlaying, let nodeT = playerA.lastRenderTime, let pT = playerA.playerTime(forNodeTime: nodeT), let f = fileA {
            let sr = max(1.0, f.processingFormat.sampleRate)
            deckA.playheadS = min(deckA.durationS, Double(baseFrameA + pT.sampleTime) / sr)
            deckA.level = Float(faderA.outputVolume * 0.72)
        } else {
            deckA.level *= 0.85
        }
        if deckB.isPlaying, let nodeT = playerB.lastRenderTime, let pT = playerB.playerTime(forNodeTime: nodeT), let f = fileB {
            let sr = max(1.0, f.processingFormat.sampleRate)
            deckB.playheadS = min(deckB.durationS, Double(baseFrameB + pT.sampleTime) / sr)
            deckB.level = Float(faderB.outputVolume * 0.72)
        } else {
            deckB.level *= 0.85
        }
    }

    public func load(url: URL, onto isDeckA: Bool, bpm: Double = 120.0, key: String = "8A") {
        do {
            let file = try AVAudioFile(forReading: url)
            let state = isDeckA ? deckA : deckB
            let player = isDeckA ? playerA : playerB
            player.stop()
            state.fileURL = url
            state.title = url.deletingPathExtension().lastPathComponent
            state.bpm = bpm
            state.key = key
            state.durationS = Double(file.length) / max(1.0, file.processingFormat.sampleRate)
            state.playheadS = 0.0
            state.cuePointS = 0.0
            state.isPlaying = false
            if isDeckA { fileA = file; baseFrameA = 0 } else { fileB = file; baseFrameB = 0 }
        } catch {
            lastError = "Não foi possível abrir o áudio: \(error.localizedDescription)"
        }
    }

    public func togglePlay(isDeckA: Bool) {
        let state = isDeckA ? deckA : deckB
        if state.isPlaying { pause(isDeckA: isDeckA) } else { play(isDeckA: isDeckA) }
    }

    public func play(isDeckA: Bool) {
        let state = isDeckA ? deckA : deckB
        let player = isDeckA ? playerA : playerB
        guard let file = isDeckA ? fileA : fileB else { return }
        ensureStarted()
        let sr = max(1.0, file.processingFormat.sampleRate)
        let startFrame = max(0, min(file.length - 1, AVAudioFramePosition(state.playheadS * sr)))
        let remaining = AVAudioFrameCount(max(0, file.length - startFrame))
        guard remaining > 0 else { return }
        player.stop()
        player.scheduleSegment(file, startingFrame: startFrame, frameCount: remaining, at: nil)
        if isDeckA { baseFrameA = startFrame } else { baseFrameB = startFrame }
        player.play()
        state.isPlaying = true
    }

    public func pause(isDeckA: Bool) {
        let state = isDeckA ? deckA : deckB
        let player = isDeckA ? playerA : playerB
        player.pause()
        state.isPlaying = false
    }

    public func cue(isDeckA: Bool) {
        let state = isDeckA ? deckA : deckB
        seek(isDeckA: isDeckA, to: state.cuePointS)
    }

    public func setCue(isDeckA: Bool) {
        let state = isDeckA ? deckA : deckB
        state.cuePointS = state.playheadS
    }

    public func seek(isDeckA: Bool, to seconds: Double) {
        let state = isDeckA ? deckA : deckB
        let wasPlaying = state.isPlaying
        state.playheadS = max(0.0, min(state.durationS, seconds))
        if wasPlaying { play(isDeckA: isDeckA) }
    }

    public func nudge(isDeckA: Bool, deltaSeconds: Double) {
        let state = isDeckA ? deckA : deckB
        seek(isDeckA: isDeckA, to: state.playheadS + deltaSeconds)
    }

    public func syncBPM(sourceIsA: Bool) {
        let src = sourceIsA ? deckA : deckB
        let dst = sourceIsA ? deckB : deckA
        guard dst.bpm > 0 else { return }
        let ratio = src.effectiveBPM / dst.bpm
        let pct = max(-12.0, min(12.0, (ratio - 1.0) * 100.0))
        dst.pitchPercent = pct
        applyPitchAndEQ(isDeckA: !sourceIsA)
    }

    public func applyPitchAndEQ(isDeckA: Bool) {
        let state = isDeckA ? deckA : deckB
        let pitch = isDeckA ? pitchA : pitchB
        let eq = isDeckA ? eqA : eqB
        pitch.rate = Float(max(0.5, min(2.0, 1.0 + state.pitchPercent / 100.0)))
        eq.bands[0].gain = state.eqLowDB
        eq.bands[1].gain = state.eqMidDB
        eq.bands[2].gain = state.eqHighDB
        updateMixerGains()
    }

    public func updateMixerGains() {
        let u = (crossfader + 1.0) * 0.5
        let gainA = cos(0.5 * Double.pi * u) * deckA.gain
        let gainB = sin(0.5 * Double.pi * u) * deckB.gain
        faderA.outputVolume = Float(max(0.0, min(1.5, gainA)))
        faderB.outputVolume = Float(max(0.0, min(1.5, gainB)))
    }

    public func stopAll() {
        playerA.stop()
        playerB.stop()
        deckA.isPlaying = false
        deckB.isPlaying = false
        meterTimer?.invalidate()
        meterTimer = nil
        if engine.isRunning { engine.stop() }
    }
}
