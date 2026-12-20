import Foundation

/// Quem monta o set (o seletor da folha de opções, como o da Direção do remix). As regras montam sempre o set base; o planejador escolhido
/// refaz o que quiser em cima dele. Os nomes gravados são os do `TipoDePlanejador`.
public enum PlanejadorDoSet: String, Codable, Sendable, CaseIterable {
    case automatico
    case geminiV2 = "gemini-v2"
    case meta
    case claudeCode = "claude-code"

    public var rotulo: String {
        switch self {
        case .automatico: "Automático"
        case .geminiV2: "Gemini v2"
        case .meta: "Meta"
        case .claudeCode: "Claude Code"
        }
    }

    /// O planejador que roda de fato. O Automático usa o Gemini v2 com chave dele, senão a Meta com chave dela, e nunca o Claude Code;
    /// `nil` é ficar só com as regras (Automático sem nenhuma chave).
    public func resolvido(temChaveGemini: Bool, temChaveMeta: Bool) -> PlanejadorDoSet? {
        switch self {
        case .automatico: temChaveGemini ? .geminiV2 : (temChaveMeta ? .meta : nil)
        case .geminiV2, .meta, .claudeCode: self
        }
    }
}

/// As opções da folha de criação do set, guardadas no set: o Revisor e o Compositor remontam o set com elas quando reordenam faixas.
public struct OpcoesDoSet: Codable, Equatable, Sendable {
    public var energyArc: EnergyArc
    public var mixMode: MixMode
    public var creativity: CreativityLevel
    public var useStems: Bool
    public var allowLoops: Bool
    public var allowCuts: Bool
    public var allowMashups: Bool

    public init(energyArc: EnergyArc = .warmupPeakCooldown, mixMode: MixMode = .club, creativity: CreativityLevel = .club, useStems: Bool = false,
                allowLoops: Bool = true, allowCuts: Bool = true, allowMashups: Bool = true) {
        self.energyArc = energyArc
        self.mixMode = mixMode
        self.creativity = creativity
        self.useStems = useStems
        self.allowLoops = allowLoops
        self.allowCuts = allowCuts
        self.allowMashups = allowMashups
    }

    /// Para um set antigo, sem as opções guardadas: o arco, o modo e a criatividade do master do plano e os padrões no resto.
    public init(master: AutoMixMasterConfig) {
        self.init(energyArc: master.energyArc, mixMode: master.mixMode, creativity: master.creativity)
    }

    public func planOptions(baseDir: URL? = nil) -> PlanOptions {
        PlanOptions(energyArc: energyArc, mixMode: mixMode, creativity: creativity, useStems: useStems, allowLoops: allowLoops,
                    allowCuts: allowCuts, allowMashups: allowMashups, baseDir: baseDir)
    }
}
