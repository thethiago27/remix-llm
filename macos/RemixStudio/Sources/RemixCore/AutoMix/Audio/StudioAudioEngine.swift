import AVFoundation
import Foundation
import Observation

/// Player nativo in-process para prévia de mixes, transições isoladas e comparação A/B (zero HTTP / FastAPI).
@MainActor
@Observable
public final class StudioAudioEngine {
    public var currentURL: URL?
    public var alternateURL: URL?
    public var activeSlot: Int = 0 // 0 = A, 1 = B
    public var isPlaying: Bool = false
    public var isLooping: Bool = false
    public var durationS: Double = 0.0
    public var playheadS: Double = 0.0
    public var volume: Float = 0.9 {
        didSet { player.volume = volume }
    }
    public var levelL: Float = 0.0
    public var levelR: Float = 0.0
    public var lastError: String?

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var fileA: AVAudioFile?
    private var fileB: AVAudioFile?
    private var baseFrame: AVAudioFramePosition = 0
    private var timer: Timer?
    /// Um número por trecho agendado. `player.stop()` também chama o aviso de fim do trecho que estava tocando; o aviso só vale se o trecho
    /// dele ainda é o atual, senão buscar ou retomar parecia o fim da música.
    private var trecho = 0

    public init() {
        engine.attach(player)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)
        engine.connect(player, to: engine.mainMixerNode, format: fmt)
        player.volume = volume
    }

    private var activeFile: AVAudioFile? {
        activeSlot == 0 ? fileA : (fileB ?? fileA)
    }

    public func load(url: URL, alternateURL alt: URL? = nil, autoPlay: Bool = false) {
        stop()
        do {
            fileA = try AVAudioFile(forReading: url)
            currentURL = url
            if let alt {
                fileB = try? AVAudioFile(forReading: alt)
                alternateURL = alt
            } else {
                fileB = nil
                alternateURL = nil
            }
            activeSlot = 0
            if let f = fileA {
                durationS = Double(f.length) / max(1.0, f.processingFormat.sampleRate)
            }
            playheadS = 0.0
            if autoPlay { play() }
        } catch {
            lastError = "Falha ao abrir prévia: \(error.localizedDescription)"
        }
    }

    public func switchAB(to slot: Int) {
        guard slot != activeSlot, (slot == 0 ? fileA : fileB) != nil else { return }
        let pos = playheadS
        let wasPlaying = isPlaying
        activeSlot = slot
        if let f = activeFile {
            durationS = Double(f.length) / max(1.0, f.processingFormat.sampleRate)
        }
        seek(to: pos)
        if wasPlaying { play() }
    }

    public func togglePlay() {
        if isPlaying { pause() } else { play() }
    }

    public func play() {
        guard let file = activeFile else { return }
        if !engine.isRunning {
            do { try engine.start() } catch {
                lastError = "Falha ao iniciar reprodução: \(error.localizedDescription)"
                return
            }
        }
        let sr = max(1.0, file.processingFormat.sampleRate)
        var start = max(0, AVAudioFramePosition(playheadS * sr))
        if start >= file.length - 1 { // no fim, tocar recomeça
            start = 0
            playheadS = 0
        }
        let count = AVAudioFrameCount(max(0, file.length - start))
        guard count > 0 else { return }
        trecho += 1
        let meu = trecho
        player.stop()
        // `.dataPlayedBack`: o aviso vem quando o som acabou de sair, não quando o arquivo acabou de ser lido
        player.scheduleSegment(file, startingFrame: start, frameCount: count, at: nil,
                               completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying, self.trecho == meu else { return }
                if self.isLooping {
                    self.playheadS = 0.0
                    self.play()
                } else {
                    self.playheadS = self.durationS
                    self.isPlaying = false
                    self.pararRelogio()
                }
            }
        }
        baseFrame = start
        player.play()
        isPlaying = true
        timer?.invalidate()
        let relogio = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(relogio, forMode: .common) // o cursor anda também durante um arraste ou com um menu aberto
        timer = relogio
    }

    private func pararRelogio() {
        timer?.invalidate()
        timer = nil
        levelL = 0
        levelR = 0
    }

    public func pause() {
        refresh() // a posição exata da pausa, para retomar dela
        player.pause()
        isPlaying = false
        pararRelogio()
    }

    public func stop() {
        trecho += 1
        player.stop()
        isPlaying = false
        playheadS = 0.0
        pararRelogio()
    }

    /// Para e esquece o que estava carregado (o set aberto agora não tem render).
    public func unload() {
        stop()
        fileA = nil
        fileB = nil
        currentURL = nil
        alternateURL = nil
        activeSlot = 0
        durationS = 0
    }

    public func seek(to seconds: Double) {
        let wasPlaying = isPlaying
        playheadS = max(0.0, min(durationS, seconds))
        if wasPlaying { play() }
    }

    private func refresh() {
        guard isPlaying, let file = activeFile, let nt = player.lastRenderTime, let pt = player.playerTime(forNodeTime: nt) else {
            levelL *= 0.85
            levelR *= 0.85
            return
        }
        let sr = max(1.0, file.processingFormat.sampleRate)
        // `sampleTime` conta na taxa do nó (44,1 kHz), não na do arquivo
        playheadS = min(durationS, Double(baseFrame) / sr + Double(max(0, pt.sampleTime)) / pt.sampleRate)
        let lvl = Float(volume * 0.65)
        levelL = lvl
        levelR = lvl * 0.96
    }
}
