import AVFoundation
import Foundation

/// Candidato ordenado para carregar um instrumento melódico ou baixo no `AVAudioUnitSampler`.
public enum CandidatoDeInstrumento: Sendable, Equatable {
    case exs(url: URL, nome: String, ganhoDB: Float)
    case soundBank(ProgramaSoundBank)

    public var fonte: FonteDeTimbre {
        switch self {
        case .exs(_, let nome, _): .logic(nome)
        case .soundBank(let prog): .bancoLivre(prog.nomeDoPrograma)
        }
    }
}

/// Candidato ordenado para carregar um slot de bateria (`kick`, `clap`, `hat`, `perc`).
public enum CandidatoDeBateria: Sendable, Equatable {
    case arquivo(url: URL, fonte: FonteDeTimbre)
    case percussaoGM(NotaPercussaoGM)

    public var fonte: FonteDeTimbre {
        switch self {
        case .arquivo(_, let fonte): fonte
        case .percussaoGM(let gm): .bancoLivre(gm.rotulo)
        }
    }
}

/// Resolve a lista ordenada de fontes (prioridade: Projeto → Logic local → Banco Livre → Síntese C++20)
/// e decodifica one-shots (`.caf`, `.aif`, `.wav`) diretamente em `AudioNativo` a 44.100 Hz.
public struct ResolvedorDeTimbres: Sendable {
    public static let slotsBateria = ["kick", "clap", "hat", "perc"]
    public static let taxaPadrao = 44_100.0
    public static let duracaoMaximaOneShotS = 4.0

    public let modo: ModoDeTimbres
    public let indiceLogic: IndiceLogicPro?
    public let bancoLivre: BancoLivre

    public init(modo: ModoDeTimbres, indiceLogic: IndiceLogicPro? = nil, bancoLivre: BancoLivre = BancoLivre()) {
        self.modo = modo
        self.indiceLogic = (modo == .automatico) ? indiceLogic : nil
        self.bancoLivre = bancoLivre
    }

    /// Candidatos ordenados para um instrumento melódico ou timbre de baixo.
    /// Em modo `.sintese`, retorna lista vazia (cai imediatamente para a síntese C++20).
    public func candidatosDeInstrumento(para nome: String) -> [CandidatoDeInstrumento] {
        guard modo != .sintese else { return [] }
        var lista: [CandidatoDeInstrumento] = []
        if modo == .automatico, let exs = indiceLogic?.instrumentoEXS(para: nome) {
            lista.append(.exs(url: exs.url, nome: exs.nome, ganhoDB: 0.0))
        }
        if let prog = bancoLivre.programa(para: nome) {
            lista.append(.soundBank(prog))
        }
        return lista
    }

    /// Candidatos ordenados para um slot de bateria (`kick`, `clap`, `hat`, `perc`) de um kit (`house`, `funk`, `rock`).
    /// Samples explícitos de `<projeto>/samples/` têm precedência máxima e são tratados pelo chamador antes daqui.
    public func candidatosDeBateria(kit: String, slot: String) -> [CandidatoDeBateria] {
        guard modo != .sintese else { return [] }
        var lista: [CandidatoDeBateria] = []
        if modo == .automatico, let kitLogic = indiceLogic?.kit(para: kit) {
            let idx = Self.slotsBateria.firstIndex(of: slot) ?? -1
            if idx >= 0, idx < kitLogic.slots.count, let url = kitLogic.slots[idx] {
                lista.append(.arquivo(url: url, fonte: .logic(kitLogic.nome)))
            }
        }
        if let wavLivre = bancoLivre.sampleDeBateria(kit: kit, slot: slot) {
            lista.append(.arquivo(url: wavLivre, fonte: .bancoLivre(kit)))
        }
        if let gm = bancoLivre.percussaoGM(kit: kit, slot: slot) {
            lista.append(.percussaoGM(gm))
        }
        return lista
    }

    /// Decodifica um one-shot ou loop (`.caf`, `.aif`, `.aiff`, `.wav`) sincronamente para `AudioNativo` a 44.100 Hz (`Float32` planar).
    /// Rejeita arquivos silenciosos ou com `NaN`/`Inf`.
    public static func decodificarSample(_ url: URL, taxaAlvo: Double = taxaPadrao,
                                         duracaoMaximaS: Double = duracaoMaximaOneShotS,
                                         forcarEstereo: Bool = false) -> AudioNativo? {
        guard let arquivo = try? AVAudioFile(forReading: url) else { return nil }
        let formatoEntrada = arquivo.processingFormat
        let canaisSaida = forcarEstereo ? 2 : max(1, min(2, Int(formatoEntrada.channelCount)))
        guard let formatoSaida = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: taxaAlvo,
            channels: AVAudioChannelCount(canaisSaida),
            interleaved: false
        ) else { return nil }

        let totalEntrada = Int(arquivo.length)
        guard totalEntrada > 0 else { return nil }
        let limiteEntrada = min(totalEntrada, Int(duracaoMaximaS * formatoEntrada.sampleRate))
        guard let bufferEntrada = AVAudioPCMBuffer(pcmFormat: formatoEntrada, frameCapacity: AVAudioFrameCount(limiteEntrada)) else {
            return nil
        }
        do {
            try arquivo.read(into: bufferEntrada, frameCount: AVAudioFrameCount(limiteEntrada))
        } catch {
            return nil
        }
        guard bufferEntrada.frameLength > 0 else { return nil }

        let bufferFinal: AVAudioPCMBuffer
        if formatoEntrada.sampleRate == taxaAlvo && formatoEntrada.commonFormat == .pcmFormatFloat32
            && !formatoEntrada.isInterleaved && Int(formatoEntrada.channelCount) == canaisSaida {
            bufferFinal = bufferEntrada
        } else {
            guard let conversor = AVAudioConverter(from: formatoEntrada, to: formatoSaida) else { return nil }
            let capacidadeSaida = AVAudioFrameCount(max(1, Int((Double(bufferEntrada.frameLength) * taxaAlvo / formatoEntrada.sampleRate).rounded(.up)) + 64))
            guard let convertido = AVAudioPCMBuffer(pcmFormat: formatoSaida, frameCapacity: capacidadeSaida) else { return nil }
            let jaEntregue = CaixaBool()
            var erro: NSError?
            let status = conversor.convert(to: convertido, error: &erro) { _, outStatus in
                if jaEntregue.trocarParaTrue() {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                outStatus.pointee = .haveData
                return bufferEntrada
            }
            guard status != .error, erro == nil, convertido.frameLength > 0 else { return nil }
            bufferFinal = convertido
        }

        let frames = min(Int(bufferFinal.frameLength), Int(duracaoMaximaS * taxaAlvo))
        guard frames > 0, let canaisPtr = bufferFinal.floatChannelData else { return nil }

        var pico: Float = 0
        for c in 0..<canaisSaida {
            let ptr = canaisPtr[c]
            for i in 0..<frames {
                let v = ptr[i]
                if !v.isFinite { return nil }
                let a = abs(v)
                if a > pico { pico = a }
            }
        }
        guard pico > 1e-5 else { return nil }

        return try? AudioNativo.construir(canais: canaisSaida, amostras: frames, taxa: taxaAlvo) { c, dst in
            dst.baseAddress?.update(from: canaisPtr[c], count: frames)
        }
    }
}

private final class CaixaBool: @unchecked Sendable {
    private let lock = NSLock()
    private var valor = false
    func trocarParaTrue() -> Bool {
        lock.withLock {
            let anterior = valor
            valor = true
            return anterior
        }
    }
}
