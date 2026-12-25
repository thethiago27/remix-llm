import Foundation

// Ajudantes do set (design de 24/12/2026): outras sessões do mesmo modelo, com um papel cada, que o modelo que monta o set chama no meio do
// trabalho. Eles devolvem um remix, uma proposta ou achados; só o principal muda o plano.

/// O papel de um ajudante. O nome gravado é o que o modelo usa em `spawn_helper`.
public enum PapelDoAjudante: String, Codable, Sendable, CaseIterable {
    case remixador = "remixer"
    case transicoes = "transitions"
    case critico = "critic"

    public var rotulo: String {
        switch self {
        case .remixador: "Remixador"
        case .transicoes: "Transições"
        case .critico: "Crítico"
        }
    }

    var prompt: String {
        switch self {
        case .remixador: "ajudante_remixador"
        case .transicoes: "ajudante_transicoes"
        case .critico: "ajudante_critico"
        }
    }

    /// Se o papel enxerga a ferramenta.
    func permite(_ nome: String) -> Bool {
        switch self {
        case .remixador:
            nome.hasPrefix(BancadaDeRemix.prefixo) || ["finish_remix", "wait_remix", "cancel_remix"].contains(nome)
        case .transicoes:
            Self.leitura.contains(nome) || ["suggest_transitions", "update_transition", "set_loop", "search_loops", "add_loop_layer",
                                            "remove_loop_layer", "propose_plan"].contains(nome)
        case .critico:
            Self.leitura.contains(nome) || nome == "report_findings"
        }
    }

    private static let leitura: Set<String> = ["inspect_plan", "audit_mix", "list_tracks", "read_track_analysis", "pair_compatibility", "check_render"]
}

/// Os limites dos ajudantes por montagem (Ajustes ▸ Qualidade).
public struct LimitesDosAjudantes: Codable, Sendable, Equatable {
    public var simultaneos = 3
    /// As chamadas de modelo de todos os ajudantes juntos.
    public var chamadas = 160

    public static let padrao = LimitesDosAjudantes()

    public init() {}

    public init(simultaneos: Int, chamadas: Int) {
        self.simultaneos = simultaneos
        self.chamadas = chamadas
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        simultaneos = try c.decodeIfPresent(Int.self, forKey: .simultaneos) ?? Self.padrao.simultaneos
        chamadas = try c.decodeIfPresent(Int.self, forKey: .chamadas) ?? Self.padrao.chamadas
    }

    public var limitado: LimitesDosAjudantes { LimitesDosAjudantes(simultaneos: min(max(1, simultaneos), 6), chamadas: max(0, chamadas)) }
}

/// Um achado do Crítico: o que a Direção pede e o que o set faz.
struct AchadoDoCritico: Codable, Sendable, Equatable {
    let target: String
    let severity: String
    let direction: String
    let actual: String
    let suggestion: String
}

/// As duas faixas de uma passagem, pelos arquivos: o índice muda quando o set é remontado.
struct ParDeFaixas: Hashable, Sendable {
    let saindo: String
    let entrando: String

    init(_ plano: MixPlan, _ i: Int) {
        saindo = plano.tracks[i].file
        entrando = plano.tracks[i + 1].file
    }
}

/// O estado final das passagens de um ajudante de Transições, com o de antes para conferir se o set mudou nesse meio-tempo.
struct PropostaDeTransicoes: Sendable {
    struct Passagem: Sendable {
        let par: ParDeFaixas
        let antes: Retrato
        let depois: TransitionSpec
        let camadas: [LoopLayer]
    }

    /// O que precisa continuar igual para a proposta valer: as duas faixas, a transição e as camadas dela, sem os ids nem o índice.
    struct Retrato: Sendable, Equatable {
        let a: TrackEntry
        let b: TrackEntry
        let transicao: TransitionSpec
        let camadas: [LoopLayer]

        init(_ plano: MixPlan, _ i: Int) {
            var (a, b, t) = (plano.tracks[i], plano.tracks[i + 1], plano.transitions[i])
            (a.id, b.id, t.fromID, t.toID) = ("", "", "", "")
            self.a = a
            self.b = b
            transicao = t
            camadas = PropostaDeTransicoes.camadas(plano, i)
        }
    }

    let passagens: [Passagem]

    init(antes: MixPlan, depois: MixPlan, transicoes: [Int]) {
        passagens = transicoes.compactMap { i in
            let (velha, nova) = (Retrato(antes, i), Retrato(depois, i))
            guard velha != nova else { return nil }
            return Passagem(par: ParDeFaixas(antes, i), antes: velha, depois: depois.transitions[i], camadas: nova.camadas)
        }
    }

    /// As camadas de loop da transição, com o índice zerado para comparar entre planos.
    static func camadas(_ plano: MixPlan, _ i: Int) -> [LoopLayer] {
        plano.layers.filter { $0.transition == i }.map { c in
            var c = c
            c.transition = 0
            return c
        }
    }

    /// O plano com todas as passagens trocadas, ou o motivo da recusa. Nunca aplica pela metade.
    func aplicada(em plano: MixPlan) throws -> (plano: MixPlan, indices: [Int]) {
        var novo = plano
        var indices: [Int] = []
        for p in passagens {
            let nome = "\(URL(fileURLWithPath: p.par.saindo).lastPathComponent) → \(URL(fileURLWithPath: p.par.entrando).lastPathComponent)"
            let achados = plano.transitions.indices.filter { ParDeFaixas(plano, $0) == p.par }
            guard achados.count == 1, let i = achados.first else {
                throw AutoMixDomainError.invalidValue("as faixas de \(nome) não são mais vizinhas; crie outro ajudante, se ainda precisar")
            }
            let atual = Retrato(plano, i)
            guard atual == p.antes else {
                let oQue = atual.transicao != p.antes.transicao ? "a transição" : (atual.camadas != p.antes.camadas ? "as camadas de loop" : "as faixas (cues, pitch, ganho ou efeitos)")
                throw AutoMixDomainError.invalidValue("em \(nome), \(oQue) mudou desde que o ajudante começou")
            }
            var t = p.depois
            (t.fromID, t.toID) = (plano.transitions[i].fromID, plano.transitions[i].toID)
            novo.transitions[i] = t
            novo.layers.removeAll { $0.transition == i }
            novo.layers += p.camadas.map { c in
                var c = c
                c.transition = i
                return c
            }
            indices.append(i)
        }
        try novo.validate()
        try MixPlanEditor.checkNonNegativeSolos(tracks: novo.tracks, transitions: novo.transitions)
        return (novo, indices)
    }
}

/// Um ajudante como a tela e o `list_helpers` o veem.
public struct RetratoDoAjudante: Identifiable, Sendable, Equatable {
    /// O nome gravado é o `status` que o modelo lê.
    public enum Estado: String, Sendable {
        case rodando = "running", pronto = "done", aplicado = "applied", falhou = "failed", cancelado = "cancelled"
    }

    public let id: String
    public let papel: PapelDoAjudante
    /// O alvo e a tarefa, numa linha.
    public let tarefa: String
    public internal(set) var estado: Estado
    /// O que ele está fazendo, ou o motivo da falha.
    public internal(set) var etapa: String
    public internal(set) var chamadas: Int
}

public struct EstadoDosAjudantes: Sendable, Equatable {
    public let ajudantes: [RetratoDoAjudante]
    /// As chamadas de modelo já feitas por todos.
    public let chamadas: Int
    public let limite: Int
}
