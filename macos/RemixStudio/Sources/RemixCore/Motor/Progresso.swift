import Foundation

/// Uma atualização de progresso: fração em [0, 1] e a etapa em andamento.
public struct Progresso: Sendable, Equatable {
    public let fracao: Double
    public let etapa: String
    public init(fracao: Double, etapa: String) {
        self.fracao = fracao
        self.etapa = etapa
    }
}

/// Fluxo de progresso para a interface: o motor publica, a UI consome (no MainActor). Limitado a cerca de 20 atualizações por
/// segundo, sempre deixando passar a primeira e a final, e só guarda a mais recente (`bufferingNewest(1)`).
public struct FluxoDeProgresso: Sendable {
    public let eventos: AsyncStream<Progresso>
    private let continuacao: AsyncStream<Progresso>.Continuation
    private let ultimo: UltimaPublicacao

    public init(intervalo: Duration = .milliseconds(50)) {
        let (fluxo, continuacao) = AsyncStream<Progresso>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.eventos = fluxo
        self.continuacao = continuacao
        self.ultimo = UltimaPublicacao(intervalo: intervalo)
    }

    /// Passe `fluxo.publicar` como o `progresso:` dos métodos do `MotorNativo`.
    public var publicar: @Sendable (Progresso) -> Void {
        { [continuacao, ultimo] progresso in
            if ultimo.devePublicar(final: progresso.fracao >= 1.0) { continuacao.yield(progresso) }
        }
    }

    public func encerrar() { continuacao.finish() }
}

final class UltimaPublicacao: @unchecked Sendable {
    private let trava = NSLock()
    private let intervalo: Duration
    private var instante: ContinuousClock.Instant?

    init(intervalo: Duration) { self.intervalo = intervalo }

    func devePublicar(final: Bool) -> Bool {
        trava.lock()
        defer { trava.unlock() }
        let agora = ContinuousClock.now
        if let instante, !final, agora - instante < intervalo { return false }
        instante = agora
        return true
    }
}
