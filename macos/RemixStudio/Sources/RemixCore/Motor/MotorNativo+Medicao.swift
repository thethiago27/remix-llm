import Foundation
internal import RemixMotor

/// Medidas de um áudio. Só o LUFS integrado existe hoje; as métricas v2 entram na fase Q1.
public struct MetricasDeAudio: Sendable, Equatable {
    /// LUFS integrado (BS.1770, como o pyloudnorm), ou `nil` para áudio em silêncio (o `-inf` do pyloudnorm).
    public let lufsIntegrado: Double?
}

extension MotorNativo {
    /// Mede o LUFS integrado de um áudio (mínimo de 0,4 s, de 1 a 5 canais).
    public func medir(_ audio: AudioNativo, progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> MetricasDeAudio {
        try await noMotor(progresso: progresso) { job in
            var saida: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime(audio) {
                rm_medir_audio(motor.ponteiro, job, audio.handle, #"{"metricas": ["lufs_integrado"]}"#, &saida, &erro)
            }
            let texto = consumirTexto(saida)
            try verificar(status, erro: erro)
            let json: JSONValor
            do { json = try LeitorJSON.ler(texto) } catch { throw ErroDoMotor.interno("rm_medir_audio devolveu um JSON inválido: \(error)") }
            guard case .objeto(let objeto) = json, let valor = objeto["lufs_integrado"] else {
                throw ErroDoMotor.interno("rm_medir_audio não devolveu lufs_integrado.")
            }
            switch valor {
            case .nulo: return MetricasDeAudio(lufsIntegrado: nil)
            case .real(let x): return MetricasDeAudio(lufsIntegrado: x)
            case .inteiro(let i): return MetricasDeAudio(lufsIntegrado: Double(i))
            default: throw ErroDoMotor.interno("lufs_integrado de rm_medir_audio não é um número.")
            }
        }
    }
}
