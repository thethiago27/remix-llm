import Foundation
internal import RemixMotor

/// Os controles de um deck do console em tempo real (`rm_tr_definir`).
public enum ParametroDoDeck: Int32, Sendable {
    case tocando = 0, posicaoS, pitchPercent, ganho, eqBaixoDB, eqMedioDB, eqAltoDB
}

/// Console DJ de dois decks sobre o DSP do motor (ABI 11, `automix/tempo_real`). `renderizar` é o único método seguro para a thread de áudio.
/// A prévia é aproximada: varispeed e EQ LR4 em blocos, sem bater amostra a amostra com o render offline.
public final class TempoRealNativo: @unchecked Sendable {
    private let ponteiro: OpaquePointer

    public init(taxa: Double = 44100) throws {
        var erro: OpaquePointer?
        guard let p = rm_tr_criar(taxa, &erro) else {
            throw ErroDoMotor.interno(consumirTexto(erro))
        }
        ponteiro = p
    }

    deinit { rm_tr_destruir(ponteiro) }

    /// Copia o áudio para o deck (0 ou 1) e para a reprodução dele.
    public func carregar(_ audio: AudioNativo, deck: Int) throws {
        var erro: OpaquePointer?
        let status = rm_tr_carregar(ponteiro, Int32(deck), audio.handle, &erro)
        try verificar(status, erro: erro)
    }

    public func definir(_ parametro: ParametroDoDeck, deck: Int, valor: Double) {
        rm_tr_definir(ponteiro, Int32(deck), parametro.rawValue, valor)
    }

    public func definirMestre(crossfader: Double, volume: Double) {
        rm_tr_definir_mestre(ponteiro, crossfader, volume)
    }

    public func posicao(deck: Int) -> Double { rm_tr_posicao(ponteiro, Int32(deck)) }
    public func nivel(deck: Int) -> Float { rm_tr_nivel(ponteiro, Int32(deck)) }

    public func renderizar(esquerda: UnsafeMutablePointer<Float>, direita: UnsafeMutablePointer<Float>, quadros: Int) {
        rm_tr_renderizar(ponteiro, esquerda, direita, Int32(quadros))
    }
}
