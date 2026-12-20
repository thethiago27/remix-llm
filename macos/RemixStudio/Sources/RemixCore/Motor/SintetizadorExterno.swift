import Foundation

/// Origem efetiva de um timbre usado em um render (em memória, para diagnóstico).
public enum FonteDeTimbre: Sendable, Equatable, Hashable {
    /// Arquivo explícito do projeto (`<projeto>/samples/*.wav`).
    case projeto(String)
    /// Sample `.caf`/`.aif` ou instrumento `.exs` lido localmente da biblioteca do Logic Pro.
    case logic(String)
    /// SoundFont `.sf2`/`.dls` ou one-shot `.wav` do Banco Livre (ou GM nativo do macOS).
    case bancoLivre(String)
    /// Síntese determinística em C++20 do `RemixMotor`.
    case sintese

    public var rotulo: String {
        switch self {
        case .projeto(let nome): "Projeto (\(nome))"
        case .logic(let nome): "Logic (\(nome))"
        case .bancoLivre(let nome): "Banco Livre (\(nome))"
        case .sintese: "Síntese"
        }
    }

    public var rotuloCurto: String {
        switch self {
        case .projeto(let nome): "Projeto · \(nome)"
        case .logic(let nome): "Logic · \(nome)"
        case .bancoLivre(let nome): "Livre · \(nome)"
        case .sintese: "Síntese"
        }
    }
}

/// Callback síncrono para síntese externa de notas/acordes (ABI 8).
///
/// **Importante:** é invocado sincronamente na fila do `MotorNativo` durante `rm_renderizar`.
/// Nunca faça `await` em métodos do `MotorNativo` dentro de `sintetizar`.
public protocol SintetizadorExterno: Sendable {
    /// Sintetiza uma nota ou acorde em `taxa` Hz (`Float32` planar):
    /// - 1 canal para baixos (`sintetizado`, `808`, `slap`, `reese`, `baixo_eletrico`);
    /// - 2 canais para camadas de sinte (`supersaw`, `pluck`, `piano`, `orgao`, `pad`, `stab`, `lead`, `acid`, `sino`, `guitarra`).
    /// Retornar `nil` aciona automaticamente o fallback para a síntese C++20 original do motor.
    func sintetizar(instrumento: String, notasMIDI: [Double], duracaoAmostras: Int,
                    taxa: Double, desvioSemitons: Double, acento: Bool) -> AudioNativo?

    /// Procedência dos timbres resolvidos/usados até o momento (instrumentos + peças de bateria).
    func procedenciaAtual() -> [String: FonteDeTimbre]
}
