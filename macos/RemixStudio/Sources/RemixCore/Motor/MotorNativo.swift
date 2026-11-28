import Dispatch
import Foundation
internal import RemixMotor

/// Ponteiro do job para o `onCancel`. @unchecked: `rm_job_cancelar` é seguro em qualquer thread (contrato da ABI).
struct HandleDeJob: @unchecked Sendable { let ponteiro: OpaquePointer }

/// Ponteiro do motor. @unchecked: o `RMMotor` só é usado pelas chamadas da ABI, uma de cada vez (fila do actor), e destruído no `deinit`.
struct HandleDeMotor: @unchecked Sendable { let ponteiro: OpaquePointer }

/// Ponte entre o callback C de progresso e o closure Swift. Vive durante a chamada C (`withExtendedLifetime`).
final class CaixaDeProgresso: Sendable {
    let publicar: @Sendable (Progresso) -> Void
    init(_ publicar: @escaping @Sendable (Progresso) -> Void) { self.publicar = publicar }
}

private let progressoC: RMProgresso = { contexto, fracao, etapa in
    guard let contexto else { return }
    let caixa = Unmanaged<CaixaDeProgresso>.fromOpaque(contexto).takeUnretainedValue()
    caixa.publicar(Progresso(fracao: fracao, etapa: etapa.map { String(cString: $0) } ?? ""))
}

/// O motor nativo. As chamadas da ABI C são síncronas e longas, então o executor do actor é uma `DispatchSerialQueue` própria,
/// fora do pool cooperativo do Swift: um job do motor por vez. As tarefas seguintes acrescentam métodos em arquivos
/// `MotorNativo+<Modulo>.swift`.
public actor MotorNativo {
    private let fila = DispatchSerialQueue(label: "remix.motor", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { fila.asUnownedSerialExecutor() }

    let motor: HandleDeMotor

    public init(threads: Int, cacheDeCompassosMB: Int) {
        let config = #"{"threads": \#(max(1, threads)), "cache_compassos_mb": \#(max(0, cacheDeCompassosMB))}"#
        guard let motor = rm_motor_criar(config) else { preconditionFailure("rm_motor_criar falhou (memória insuficiente)") }
        self.motor = HandleDeMotor(ponteiro: motor)
    }

    deinit { rm_motor_destruir(motor.ponteiro) }

    /// Roda `corpo` na fila do motor com um job novo: progresso pelo callback e cancelamento da `Task` ligado ao `rm_job_cancelar`.
    /// `corpo` usa o job de forma síncrona e converte o `RMStatus` com `verificar` (`RM_CANCELADO` vira `CancellationError`).
    func noMotor<T>(progresso: @escaping @Sendable (Progresso) -> Void,
                    _ corpo: (OpaquePointer) throws -> T) async throws -> T {
        let caixa = CaixaDeProgresso(progresso)
        guard let job = rm_job_criar(progressoC, Unmanaged.passUnretained(caixa).toOpaque()) else {
            throw ErroDoMotor.memoria("Memória insuficiente para criar o job do motor.")
        }
        // A caixa precisa viver até o C++ voltar: o job guarda só o ponteiro dela. O `defer` roda depois do `await`.
        defer {
            rm_job_destruir(job)
            withExtendedLifetime(caixa) {}
        }
        let handle = HandleDeJob(ponteiro: job)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try corpo(job)  // roda na fila do motor (executor do actor)
        } onCancel: {
            rm_job_cancelar(handle.ponteiro)
        }
    }

    /// Pedido de diagnóstico ao motor (só os testes de fidelidade usam).
    func diagnosticar(_ primitiva: String, parametros: String = "{}", entrada: AudioNativo? = nil) throws -> (json: String, audio: AudioNativo?) {
        var saidaJSON: OpaquePointer?
        var saidaAudio: OpaquePointer?
        var erro: OpaquePointer?
        let status = rm_diagnostico(motor.ponteiro, primitiva, parametros, entrada?.handle, &saidaJSON, &saidaAudio, &erro)
        let json = consumirTexto(saidaJSON)
        let audio = saidaAudio.map { AudioNativo(selado: $0) }
        try verificar(status, erro: erro)
        return (json, audio)
    }
}
