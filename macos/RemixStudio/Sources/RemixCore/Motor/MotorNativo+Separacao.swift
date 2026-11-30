import Foundation
internal import RemixMotor

/// Opções da separação nativa (Ajustes ▸ Separação): quantos segmentos rodam em paralelo (como o `threaded_inference.hpp` do
/// demucs.cpp; 1 é a música inteira numa inferência) e se o BLAS do Accelerate pode usar várias threads em cada segmento.
/// Segmentos diferentes dão stems um pouco diferentes (cada segmento é normalizado sozinho); o mesmo valor dá sempre os mesmos.
/// Padrão medido na tarefa 25.7 (60 s de Guess, M4 com 16 GB): 1 segmento com o BLAS multithread levou 2,0 s por segundo de música
/// com pico de 4,2 GB; 4 segmentos, 1,6 s/s com 9,5 a 10 GB; 8 segmentos, 1,6 a 1,9 s/s com 13,5 GB. O ganho de 20% não paga a memória.
/// Sem valor explícito, o BLAS só é multithread com 1 segmento: com 2 ou mais, as threads do Accelerate disputam com as dos segmentos,
/// e o BLAS de uma thread empata ou ganha (25.7: 2 segmentos, 122,7 s contra 150,4 s; 8 segmentos, 94,2 s contra 113,6 s).
public struct OpcoesDaSeparacao: Sendable, Equatable, Codable {
    public static let segmentosOferecidos = [1, 2, 4, 8]
    public static let segmentosPadrao = 1

    public var segmentos: Int
    public var blasMultithread: Bool

    public init(segmentos: Int = OpcoesDaSeparacao.segmentosPadrao, blasMultithread: Bool? = nil) {
        self.segmentos = min(64, max(1, segmentos))
        self.blasMultithread = blasMultithread ?? (self.segmentos == 1)
    }

    var json: String { #"{"segmentos": \#(segmentos), "blas_multithread": \#(blasMultithread)}"# }
}

extension MotorNativo {
    /// Separa o mix (estéreo a 44.100 Hz) em drums, bass, other e vocals com o htdemucs de 4 stems do demucs.cpp.
    /// `pesos` precisa ser um arquivo já verificado pelo `GerenciadorDePesos`. Os stems têm o tamanho e a taxa do mix.
    public func separar(_ mix: AudioNativo, pesos: URL, opcoes: OpcoesDaSeparacao = OpcoesDaSeparacao(),
                        progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> StemsSeparados {
        try await noMotor(progresso: progresso) { job in
            var bruto: [OpaquePointer?] = [nil, nil, nil, nil]
            var erro: OpaquePointer?
            let status = withExtendedLifetime(mix) {
                bruto.withUnsafeMutableBufferPointer {
                    rm_separar(motor.ponteiro, job, pesos.path(percentEncoded: false), mix.handle, opcoes.json, $0.baseAddress, &erro)
                }
            }
            do { try verificar(status, erro: erro) } catch {
                for stem in bruto { if let stem { rm_audio_destruir(stem) } }
                throw error
            }
            guard let drums = bruto[0], let bass = bruto[1], let other = bruto[2], let vocals = bruto[3] else {
                throw ErroDoMotor.interno("rm_separar não devolveu os quatro stems.")
            }
            return StemsSeparados(drums: AudioNativo(selado: drums), bass: AudioNativo(selado: bass),
                                  other: AudioNativo(selado: other), vocals: AudioNativo(selado: vocals))
        }
    }
}
