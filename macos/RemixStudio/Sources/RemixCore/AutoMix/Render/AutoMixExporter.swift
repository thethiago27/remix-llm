import AVFoundation
import Foundation

public enum AutoMixExportFormat: String, CaseIterable, Identifiable, Sendable {
    case wav16
    case wav24
    case aiff24
    case m4a

    public var id: String { rawValue }
    public var fileExtension: String {
        switch self {
        case .wav16, .wav24: return "wav"
        case .aiff24: return "aiff"
        case .m4a: return "m4a"
        }
    }
    public var label: String {
        switch self {
        case .wav16: return "WAV 16-bit PCM"
        case .wav24: return "WAV 24-bit PCM"
        case .aiff24: return "AIFF 24-bit PCM"
        case .m4a: return "M4A AAC 256 kbps"
        }
    }
}

public struct AutoMixSpectralDiagnostics: Codable, Equatable, Sendable {
    public let durationS: Double
    public let lufs: Double
    public let truePeakDB: Double
    public let sampleRate: Int
    public let waveformRGB: WaveformRGB
}

public struct AutoMixTracklistEntry: Codable, Equatable, Sendable {
    public let index: Int
    public let trackID: String
    public let title: String
    public let startTimeS: Double
    public let timestamp: String
    public let bpm: Double
    public let key: String
}

extension AutoMixSetProject {
    /// Os horários da tracklist e dos hot cues vêm do mesmo render do plano atual.
    public var tracklistDoRender: [AutoMixTracklistEntry] {
        guard lastRenderRelativePath != nil, let plan, let offsets = lastRenderTrackOffsetsS else { return [] }
        return AutoMixExporter.tracklist(plan: plan, offsetsS: offsets)
    }

    public var textoDaTracklist: String? {
        let faixas = tracklistDoRender
        guard !faixas.isEmpty else { return nil }
        return AutoMixExporter.cueSheetText(faixas, title: nome)
    }
}

/// Exportador do set: WAV pelo gravador do motor (o mesmo dos remixes), AIFF e M4A pelo AVAudioFile, cue sheet / tracklist e diagnóstico espectral.
public enum AutoMixExporter {
    public static func formatTimestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    public static func tracklist(plan: MixPlan, offsetsS: [Double]) -> [AutoMixTracklistEntry] {
        guard offsetsS.count == plan.tracks.count, offsetsS.first == 0,
              offsetsS.allSatisfy({ Int(exactly: $0.rounded()) != nil }),
              zip(offsetsS, offsetsS.dropFirst()).allSatisfy({ $0 <= $1 }) else { return [] }
        return plan.tracks.enumerated().map { idx, t in
            let offset = offsetsS[idx]
            let title = URL(fileURLWithPath: t.file).deletingPathExtension().lastPathComponent
            return AutoMixTracklistEntry(
                index: idx + 1, trackID: t.id, title: title,
                startTimeS: offset, timestamp: formatTimestamp(offset),
                bpm: t.bpm, key: t.key
            )
        }
    }

    public static func cueSheetText(plan: MixPlan, offsetsS: [Double], title: String = "AutoMix Set") -> String {
        cueSheetText(tracklist(plan: plan, offsetsS: offsetsS), title: title)
    }

    fileprivate static func cueSheetText(_ items: [AutoMixTracklistEntry], title: String) -> String {
        guard !items.isEmpty else { return "" }
        var lines = ["\(title) — Tracklist", ""]
        for item in items {
            lines.append(String(format: "%02d. [%@] %@ (%.1f BPM · %@)", item.index, item.timestamp, item.title, item.bpm, item.key))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func export(
        audio: AudioNativo,
        to url: URL,
        format: AutoMixExportFormat,
        motor: MotorNativo
    ) async throws {
        let sr = audio.taxa
        let channels = max(1, min(2, audio.canais))
        let n = audio.amostras
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        switch format {
        case .wav16: return try await motor.gravarWAV(audio, em: url, bits: 16)
        case .wav24: return try await motor.gravarWAV(audio, em: url, bits: 24)
        case .aiff24, .m4a: break
        }

        let processingFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: AVAudioChannelCount(channels), interleaved: false)!
        let settings: [String: Any] = format == .aiff24
            ? [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 24,
               AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: true]
            : [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sr, AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 256_000]

        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let blockSize = 16_384
        guard let pcm = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: AVAudioFrameCount(blockSize)) else {
            throw AutoMixDomainError.invalidValue("falha ao alocar buffer PCM para exportação")
        }
        let ch0 = audio.copiarCanal(0)
        let ch1 = channels > 1 ? audio.copiarCanal(1) : ch0
        var pos = 0
        while pos < n {
            let chunk = min(blockSize, n - pos)
            pcm.frameLength = AVAudioFrameCount(chunk)
            if let floatData = pcm.floatChannelData {
                for i in 0..<chunk {
                    floatData[0][i] = ch0[pos + i]
                    if channels > 1 { floatData[1][i] = ch1[pos + i] }
                }
            }
            try file.write(from: pcm)
            pos += chunk
        }
    }
}
