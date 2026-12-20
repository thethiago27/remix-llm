import Foundation
internal import RemixMotor

/// Waveform RGB 3-bandas (Low/Mid/High via LR4) para visualização estilo CDJ/Rekordbox.
public struct WaveformRGB: Codable, Equatable, Sendable {
    public let amp: [Float]
    public let low: [Float]
    public let mid: [Float]
    public let high: [Float]
    public let rms: [Float]

    public init(amp: [Float], low: [Float], mid: [Float], high: [Float], rms: [Float]) {
        self.amp = amp
        self.low = low
        self.mid = mid
        self.high = high
        self.rms = rms
    }
}

/// Resultado do alinhamento fino de fase pelo kick (< 150 Hz).
public struct AlinhamentoDeKick: Codable, Equatable, Sendable {
    public let shiftAmostras: Int
    public let confianca: Double
    public let offsetMs: Double

    enum CodingKeys: String, CodingKey {
        case shiftAmostras = "shift_samples"
        case confianca = "confidence"
        case offsetMs = "offset_ms"
    }
}

/// Ponte Swift 6 para as funções AutoMix DSP nativas da ABI v10.
public extension MotorNativo {
    static func aplicarEQ3Bandas(
        _ entrada: AudioNativo,
        gLow: [Float] = [1.0],
        gMid: [Float] = [1.0],
        gHigh: [Float] = [1.0],
        lowHz: Double = 250.0,
        highHz: Double = 2500.0
    ) throws -> AudioNativo {
        let payload: [String: Any] = [
            "g_low": gLow,
            "g_mid": gMid,
            "g_high": gHigh,
            "low_hz": lowHz,
            "high_hz": highHz,
        ]
        let json = try encodeJSON(payload)
        var saida: OpaquePointer?
        var erro: OpaquePointer?
        let status = rm_automix_eq_3bandas(entrada.handle, json, &saida, &erro)
        try verificar(status, erro: erro)
        guard let saida else { throw ErroDoMotor.interno("rm_automix_eq_3bandas não retornou áudio.") }
        return AudioNativo(selado: saida)
    }

    static func separarBandaLR4(
        _ entrada: AudioNativo,
        banda: String,
        lowHz: Double = 250.0,
        highHz: Double = 2500.0
    ) throws -> AudioNativo {
        let payload: [String: Any] = [
            "split_only": true,
            "band": banda,
            "low_hz": lowHz,
            "high_hz": highHz,
        ]
        let json = try encodeJSON(payload)
        var saida: OpaquePointer?
        var erro: OpaquePointer?
        let status = rm_automix_eq_3bandas(entrada.handle, json, &saida, &erro)
        try verificar(status, erro: erro)
        guard let saida else { throw ErroDoMotor.interno("rm_automix_eq_3bandas não retornou banda.") }
        return AudioNativo(selado: saida)
    }

    static func aplicarFiltroSVF(
        _ entrada: AudioNativo,
        mode: String = "lp",
        cutoffHz: [Double] = [1000.0],
        q: [Double] = [0.7071]
    ) throws -> AudioNativo {
        let payload: [String: Any] = [
            "mode": mode,
            "cutoff_hz": cutoffHz,
            "q": q,
        ]
        let json = try encodeJSON(payload)
        var saida: OpaquePointer?
        var erro: OpaquePointer?
        let status = rm_automix_filtro_svf(entrada.handle, json, &saida, &erro)
        try verificar(status, erro: erro)
        guard let saida else { throw ErroDoMotor.interno("rm_automix_filtro_svf não retornou áudio.") }
        return AudioNativo(selado: saida)
    }

    static func aplicarDJColorFilter(
        _ entrada: AudioNativo,
        knob: [Double],
        resonance: Double = 1.25
    ) throws -> AudioNativo {
        let payload: [String: Any] = [
            "mode": "color",
            "knob": knob,
            "resonance": resonance,
        ]
        let json = try encodeJSON(payload)
        var saida: OpaquePointer?
        var erro: OpaquePointer?
        let status = rm_automix_filtro_svf(entrada.handle, json, &saida, &erro)
        try verificar(status, erro: erro)
        guard let saida else { throw ErroDoMotor.interno("rm_automix_filtro_svf não retornou áudio.") }
        return AudioNativo(selado: saida)
    }

    func aplicarEfeitoDJ(
        _ entrada: AudioNativo,
        bpm: Double,
        spec: EffectSpec,
        wetOnly: Bool = false,
        progresso: @escaping @Sendable (Progresso) -> Void = { _ in }
    ) async throws -> AudioNativo {
        let specData = try JSONEncoder().encode(spec)
        var dict = (try JSONSerialization.jsonObject(with: specData) as? [String: Any]) ?? [:]
        dict["bpm"] = bpm
        dict["wet_only"] = wetOnly
        let json = try Self.encodeJSON(dict)
        return try await noMotor(progresso: progresso) { job in
            var saida: OpaquePointer?
            var erro: OpaquePointer?
            let status = rm_automix_efeito_dj(job, entrada.handle, json, &saida, &erro)
            try verificar(status, erro: erro)
            guard let saida else { throw ErroDoMotor.interno("rm_automix_efeito_dj não retornou áudio.") }
            return AudioNativo(selado: saida)
        }
    }

    func warpComTempoRamp(
        _ entrada: AudioNativo,
        grid: BeatGrid,
        startBeat: Double,
        ramp: TempoRamp,
        pitchShiftSemitones: Double = 0.0,
        highQuality: Bool = true,
        padBefore: Int = 0,
        padAfter: Int = 0,
        progresso: @escaping @Sendable (Progresso) -> Void = { _ in }
    ) async throws -> AudioNativo {
        let gridDict = try JSONSerialization.jsonObject(with: JSONEncoder().encode(grid))
        let rampDict = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ramp))
        let payload: [String: Any] = [
            "grid": gridDict,
            "ramp": rampDict,
            "start_beat": startBeat,
            "pitch_shift_semitones": pitchShiftSemitones,
            "high_quality": highQuality,
            "pad_before": padBefore,
            "pad_after": padAfter,
        ]
        let json = try Self.encodeJSON(payload)
        return try await noMotor(progresso: progresso) { job in
            var saida: OpaquePointer?
            var erro: OpaquePointer?
            let status = rm_automix_warp_rampa(job, entrada.handle, json, &saida, &erro)
            try verificar(status, erro: erro)
            guard let saida else { throw ErroDoMotor.interno("rm_automix_warp_rampa não retornou áudio.") }
            return AudioNativo(selado: saida)
        }
    }

    static func alinharKick(
        _ audioA: AudioNativo,
        _ audioB: AudioNativo,
        maxShiftMs: Double = 35.0
    ) throws -> AlinhamentoDeKick {
        let json = try encodeJSON(["max_shift_ms": maxShiftMs])
        var resultado: OpaquePointer?
        var erro: OpaquePointer?
        let status = rm_automix_alinhar_kick(audioA.handle, audioB.handle, json, &resultado, &erro)
        let texto = consumirTexto(resultado)
        try verificar(status, erro: erro)
        return try JSONDecoder().decode(AlinhamentoDeKick.self, from: Data(texto.utf8))
    }

    static func calcularWaveformRGB(
        _ entrada: AudioNativo,
        bins: Int = 420
    ) throws -> WaveformRGB {
        var resultado: OpaquePointer?
        var erro: OpaquePointer?
        let status = rm_automix_waveform_rgb(entrada.handle, Int32(bins), &resultado, &erro)
        let texto = consumirTexto(resultado)
        try verificar(status, erro: erro)
        return try JSONDecoder().decode(WaveformRGB.self, from: Data(texto.utf8))
    }

    static func masterizarAutoMix(
        _ entrada: AudioNativo,
        targetLUFS: Double = -14.0,
        truePeakDB: Double = -1.0,
        fadeInS: Double = 0.03,
        fadeOutS: Double = 1.2,
        maxGainDB: Double = 6.0
    ) throws -> (audio: AudioNativo, lufs: Double, truePeakDB: Double) {
        let json = try encodeJSON([
            "target_lufs": targetLUFS,
            "true_peak_db": truePeakDB,
            "fade_in_s": fadeInS,
            "fade_out_s": fadeOutS,
            "max_gain_db": maxGainDB,
        ])
        var saida: OpaquePointer?
        var relatorio: OpaquePointer?
        var erro: OpaquePointer?
        let status = rm_automix_masterizar(entrada.handle, json, &saida, &relatorio, &erro)
        let texto = consumirTexto(relatorio)
        try verificar(status, erro: erro)
        guard let saida else { throw ErroDoMotor.interno("rm_automix_masterizar não retornou áudio.") }
        struct Report: Decodable {
            let lufs: Double
            let true_peak_db: Double
        }
        let rep = try JSONDecoder().decode(Report.self, from: Data(texto.utf8))
        return (AudioNativo(selado: saida), rep.lufs, rep.true_peak_db)
    }

    private static func encodeJSON(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object)
        return String(decoding: data, as: UTF8.self)
    }
}

/// Resultado da extração nativa de perfil espectral por batida + loudness.
public struct PerfilDeBatidasResultado: Codable, Equatable, Sendable {
    public let profile: BeatSpectralProfile
    public let lufs: Double
    public let truePeakDB: Double
    public let embedding: [Double]

    enum CodingKeys: String, CodingKey {
        case profile, lufs, embedding
        case truePeakDB = "true_peak_db"
    }
}

public extension MotorNativo {
    /// Perfil espectral por batida (bandas, croma, MFCC, percussivo, vocal) + LUFS, true peak e embedding de timbre, no `RemixMotor`.
    func extrairPerfilDeBatidas(
        _ audio: AudioNativo,
        vocal: AudioNativo? = nil,
        grid: BeatGrid,
        progresso: @escaping @Sendable (Progresso) -> Void = { _ in }
    ) async throws -> PerfilDeBatidasResultado {
        let gridObj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(grid))
        let data = try JSONSerialization.data(withJSONObject: ["grid": gridObj])
        let jsonStr = String(decoding: data, as: UTF8.self)
        return try await noMotor(progresso: progresso) { job in
            var saida: OpaquePointer?
            var erro: OpaquePointer?
            let status = rm_automix_extrair_perfil_batidas(job, audio.handle, vocal?.handle, jsonStr, &saida, &erro)
            let texto = consumirTexto(saida)
            try verificar(status, erro: erro)
            return try JSONDecoder().decode(PerfilDeBatidasResultado.self, from: Data(texto.utf8))
        }
    }
}
