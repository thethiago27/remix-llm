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

/// Console dual-deck em tempo real: o áudio sai do DSP do motor (`TempoRealNativo`) por um `AVAudioSourceNode`.
/// Pitch (varispeed), EQ de 3 bandas LR4 e crossfader equal-power rodam em C++; a prévia é aproximada, como na decisão da fusão.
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
        didSet { updateMixerGains() }
    }
    public var lastError: String?

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let tempoReal: TempoRealNativo?
    @ObservationIgnored private let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
    @ObservationIgnored private var meterTimer: Timer?

    public init() {
        do {
            let tr = try TempoRealNativo(taxa: 44100)
            tempoReal = tr
            let formato = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)
            let fonte = AVAudioSourceNode(format: formato ?? AVAudioFormat()) { _, _, quadros, lista -> OSStatus in
                let buffers = UnsafeMutableAudioBufferListPointer(lista)
                guard buffers.count >= 2,
                      let esq = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                      let dir = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
                tr.renderizar(esquerda: esq, direita: dir, quadros: Int(quadros))
                return noErr
            }
            engine.attach(fonte)
            engine.connect(fonte, to: engine.mainMixerNode, format: formato)
        } catch {
            tempoReal = nil
            lastError = "Console DJ indisponível: \(error.localizedDescription)"
        }
        updateMixerGains()
    }

    private func deck(_ isDeckA: Bool) -> (estado: DJDeckState, indice: Int) { isDeckA ? (deckA, 0) : (deckB, 1) }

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
        guard let tempoReal else { return }
        for (estado, i) in [(deckA, 0), (deckB, 1)] {
            let pos = tempoReal.posicao(deck: i)
            if estado.isPlaying {
                estado.playheadS = min(estado.durationS, pos)
                if estado.durationS > 0, pos >= estado.durationS - 0.01 { estado.isPlaying = false }
            }
            estado.level = tempoReal.nivel(deck: i)
        }
    }

    public func load(url: URL, onto isDeckA: Bool, bpm: Double = 120.0, key: String = "8A") {
        let (estado, i) = deck(isDeckA)
        tempoReal?.definir(.tocando, deck: i, valor: 0)
        estado.isPlaying = false
        Task { [weak self, motor] in
            do {
                let audio = try await motor.decodificar(url)
                guard let self, let tempoReal = self.tempoReal else { return }
                try tempoReal.carregar(audio, deck: i)
                estado.fileURL = url
                estado.title = url.deletingPathExtension().lastPathComponent
                estado.bpm = bpm
                estado.key = key
                estado.durationS = audio.duracao
                estado.playheadS = 0.0
                estado.cuePointS = 0.0
                self.applyPitchAndEQ(isDeckA: isDeckA)
            } catch {
                self?.lastError = "Não foi possível abrir o áudio: \(error.localizedDescription)"
            }
        }
    }

    public func togglePlay(isDeckA: Bool) {
        if deck(isDeckA).estado.isPlaying { pause(isDeckA: isDeckA) } else { play(isDeckA: isDeckA) }
    }

    public func play(isDeckA: Bool) {
        let (estado, i) = deck(isDeckA)
        guard let tempoReal, estado.fileURL != nil, estado.durationS > 0 else { return }
        ensureStarted()
        tempoReal.definir(.posicaoS, deck: i, valor: estado.playheadS >= estado.durationS ? 0 : estado.playheadS)
        tempoReal.definir(.tocando, deck: i, valor: 1)
        estado.isPlaying = true
    }

    public func pause(isDeckA: Bool) {
        let (estado, i) = deck(isDeckA)
        estado.playheadS = min(estado.durationS, tempoReal?.posicao(deck: i) ?? estado.playheadS)
        tempoReal?.definir(.tocando, deck: i, valor: 0)
        estado.isPlaying = false
    }

    public func cue(isDeckA: Bool) {
        seek(isDeckA: isDeckA, to: deck(isDeckA).estado.cuePointS)
    }

    public func setCue(isDeckA: Bool) {
        let estado = deck(isDeckA).estado
        estado.cuePointS = estado.playheadS
    }

    public func seek(isDeckA: Bool, to seconds: Double) {
        let (estado, i) = deck(isDeckA)
        estado.playheadS = max(0.0, min(estado.durationS, seconds))
        tempoReal?.definir(.posicaoS, deck: i, valor: estado.playheadS)
    }

    public func nudge(isDeckA: Bool, deltaSeconds: Double) {
        let (estado, i) = deck(isDeckA)
        let atual = estado.isPlaying ? (tempoReal?.posicao(deck: i) ?? estado.playheadS) : estado.playheadS
        seek(isDeckA: isDeckA, to: atual + deltaSeconds)
    }

    public func syncBPM(sourceIsA: Bool) {
        let src = sourceIsA ? deckA : deckB
        let dst = sourceIsA ? deckB : deckA
        guard dst.bpm > 0 else { return }
        let ratio = src.effectiveBPM / dst.bpm
        dst.pitchPercent = max(-12.0, min(12.0, (ratio - 1.0) * 100.0))
        applyPitchAndEQ(isDeckA: !sourceIsA)
    }

    public func applyPitchAndEQ(isDeckA: Bool) {
        let (estado, i) = deck(isDeckA)
        guard let tempoReal else { return }
        tempoReal.definir(.pitchPercent, deck: i, valor: estado.pitchPercent)
        tempoReal.definir(.eqBaixoDB, deck: i, valor: Double(estado.eqLowDB))
        tempoReal.definir(.eqMedioDB, deck: i, valor: Double(estado.eqMidDB))
        tempoReal.definir(.eqAltoDB, deck: i, valor: Double(estado.eqHighDB))
        updateMixerGains()
    }

    public func updateMixerGains() {
        guard let tempoReal else { return }
        tempoReal.definir(.ganho, deck: 0, valor: deckA.gain)
        tempoReal.definir(.ganho, deck: 1, valor: deckB.gain)
        tempoReal.definirMestre(crossfader: crossfader, volume: Double(masterVolume))
    }

    public func stopAll() {
        tempoReal?.definir(.tocando, deck: 0, valor: 0)
        tempoReal?.definir(.tocando, deck: 1, valor: 0)
        deckA.isPlaying = false
        deckB.isPlaying = false
        meterTimer?.invalidate()
        meterTimer = nil
        if engine.isRunning { engine.stop() }
    }
}
