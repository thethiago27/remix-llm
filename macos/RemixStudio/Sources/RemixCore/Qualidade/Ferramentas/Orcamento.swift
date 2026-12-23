import Foundation

// Tarefas 39.3 e 39.4 (Componente 11, Requisitos 39.3, 40.1 e 43.2): o orçamento do planejador v2 e o consumo dele numa sessão. Nenhum contador
// passa do limite: quando o limite acaba, a ferramenta responde com o motivo e não executa, e a recusa conta como execução de ferramenta enquanto
// houver execuções (Error Scenario 16).

/// Os limites de uma sessão do v2 (parâmetros iniciais e configuráveis em Ajustes ▸ Qualidade, revistos com M5).
public struct OrcamentoV2: Codable, Sendable, Equatable {
    public var chamadasDeModelo = 16
    public var execucoesDeFerramenta = 40
    public var skills = 8
    public var previas = 4
    public var compassosPorPrevia = 32
    public var verificacoes = 2
    public var trechosDeAudio = 3
    public var segundosPorTrecho = 15.0
    /// Buscas de `buscar_sons` por sessão (Requisito 8.12, padrão 12 desde as tags livres do Requisito 21).
    public var buscasDeSons = 12

    public static let padrao = OrcamentoV2()
    /// Os tetos do design: uma prévia tem até 32 compassos e um trecho de áudio até 15 s, qualquer que seja o ajuste.
    public static let compassosPorPreviaMaximo = 32
    public static let segundosPorTrechoMaximo = 15.0

    /// O orçamento de uma sessão de set, que pode criar vários remixes no meio: pelo menos 60 chamadas de modelo e 240 ferramentas, ou mais, se os
    /// Ajustes pedem mais. O resto vale por remix aberto na sessão.
    public var doSet: OrcamentoV2 {
        var o = self
        o.chamadasDeModelo = max(60, chamadasDeModelo)
        o.execucoesDeFerramenta = max(240, execucoesDeFerramenta)
        return o
    }

    public init() {}

    public init(chamadasDeModelo: Int, execucoesDeFerramenta: Int, skills: Int, previas: Int, compassosPorPrevia: Int, verificacoes: Int,
                trechosDeAudio: Int, segundosPorTrecho: Double, buscasDeSons: Int = 12) {
        self.chamadasDeModelo = chamadasDeModelo
        self.execucoesDeFerramenta = execucoesDeFerramenta
        self.skills = skills
        self.previas = previas
        self.compassosPorPrevia = compassosPorPrevia
        self.verificacoes = verificacoes
        self.trechosDeAudio = trechosDeAudio
        self.segundosPorTrecho = segundosPorTrecho
        self.buscasDeSons = buscasDeSons
    }

    /// O orçamento com cada limite em zero ou mais e os dois tetos do design respeitados.
    public var limitado: OrcamentoV2 {
        OrcamentoV2(chamadasDeModelo: max(0, chamadasDeModelo), execucoesDeFerramenta: max(0, execucoesDeFerramenta), skills: max(0, skills),
                    previas: max(0, previas), compassosPorPrevia: min(max(1, compassosPorPrevia), Self.compassosPorPreviaMaximo),
                    verificacoes: max(0, verificacoes), trechosDeAudio: max(0, trechosDeAudio),
                    segundosPorTrecho: min(max(1, segundosPorTrecho.isFinite ? segundosPorTrecho : Self.segundosPorTrechoMaximo), Self.segundosPorTrechoMaximo),
                    buscasDeSons: max(0, buscasDeSons))
    }

    enum CodingKeys: String, CodingKey {
        case chamadasDeModelo = "chamadas_de_modelo"
        case execucoesDeFerramenta = "execucoes_de_ferramenta"
        case skills, previas
        case compassosPorPrevia = "compassos_por_previa"
        case verificacoes
        case trechosDeAudio = "trechos_de_audio"
        case segundosPorTrecho = "segundos_por_trecho"
        case buscasDeSons = "buscas_de_sons"
    }

    /// Um campo que falta fica no padrão, para um ajuste gravado por uma versão anterior abrir.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let p = OrcamentoV2.padrao
        chamadasDeModelo = try c.decodeIfPresent(Int.self, forKey: .chamadasDeModelo) ?? p.chamadasDeModelo
        execucoesDeFerramenta = try c.decodeIfPresent(Int.self, forKey: .execucoesDeFerramenta) ?? p.execucoesDeFerramenta
        skills = try c.decodeIfPresent(Int.self, forKey: .skills) ?? p.skills
        previas = try c.decodeIfPresent(Int.self, forKey: .previas) ?? p.previas
        compassosPorPrevia = try c.decodeIfPresent(Int.self, forKey: .compassosPorPrevia) ?? p.compassosPorPrevia
        verificacoes = try c.decodeIfPresent(Int.self, forKey: .verificacoes) ?? p.verificacoes
        trechosDeAudio = try c.decodeIfPresent(Int.self, forKey: .trechosDeAudio) ?? p.trechosDeAudio
        segundosPorTrecho = try c.decodeIfPresent(Double.self, forKey: .segundosPorTrecho) ?? p.segundosPorTrecho
        buscasDeSons = try c.decodeIfPresent(Int.self, forKey: .buscasDeSons) ?? p.buscasDeSons
    }
}

/// O que uma ferramenta gasta além da execução.
public enum GastoDeFerramenta: String, Sendable, CaseIterable {
    case skill, previa, verificacao, trecho, buscaDeSons
}

/// O consumo do orçamento numa sessão. Cada contador só cresce e nunca passa do limite.
public struct ConsumoDoOrcamento: Sendable, Equatable {
    public let limites: OrcamentoV2
    public private(set) var chamadasDeModelo = 0
    public private(set) var execucoesDeFerramenta = 0
    public private(set) var skills = 0
    public private(set) var previas = 0
    public private(set) var verificacoes = 0
    public private(set) var trechosDeAudio = 0
    public private(set) var buscasDeSons = 0

    public init(limites: OrcamentoV2) { self.limites = limites.limitado }

    public var podeChamarModelo: Bool { chamadasDeModelo < limites.chamadasDeModelo }
    public var podeExecutarFerramenta: Bool { execucoesDeFerramenta < limites.execucoesDeFerramenta }

    /// Conta uma chamada de modelo; sem orçamento, não conta (o loop não chama).
    @discardableResult
    public mutating func contarModelo() -> Bool {
        guard podeChamarModelo else { return false }
        chamadasDeModelo += 1
        return true
    }

    /// Conta uma execução de ferramenta, inclusive uma recusa; sem orçamento de execuções, não conta e devolve falso.
    @discardableResult
    public mutating func contarExecucao() -> Bool {
        guard podeExecutarFerramenta else { return false }
        execucoesDeFerramenta += 1
        return true
    }

    public func temOrcamento(_ gasto: GastoDeFerramenta) -> Bool {
        switch gasto {
        case .skill: skills < limites.skills
        case .previa: previas < limites.previas
        case .verificacao: verificacoes < limites.verificacoes
        case .trecho: trechosDeAudio < limites.trechosDeAudio
        case .buscaDeSons: buscasDeSons < limites.buscasDeSons
        }
    }

    /// Conta o gasto próprio de uma ferramenta que executou; sem orçamento, não conta e devolve falso.
    @discardableResult
    public mutating func contar(_ gasto: GastoDeFerramenta) -> Bool {
        guard temOrcamento(gasto) else { return false }
        switch gasto {
        case .skill: skills += 1
        case .previa: previas += 1
        case .verificacao: verificacoes += 1
        case .trecho: trechosDeAudio += 1
        case .buscaDeSons: buscasDeSons += 1
        }
        return true
    }

    /// A recusa de uma ferramenta sem o orçamento próprio, com o que foi usado.
    public func motivoDaRecusa(_ gasto: GastoDeFerramenta) -> String {
        switch gasto {
        case .skill: "ERRO: orçamento de skills esgotado (\(skills) de \(limites.skills) carregadas). Siga com as skills que já estão no histórico."
        case .previa: "ERRO: orçamento de prévias esgotado (\(previas) de \(limites.previas)). Siga com o lint e registre o plano."
        case .verificacao: "ERRO: orçamento de verificações esgotado (\(verificacoes) de \(limites.verificacoes)). Registre o melhor plano e encerre."
        case .trecho: "ERRO: orçamento de trechos de áudio esgotado (\(trechosDeAudio) de \(limites.trechosDeAudio))."
        case .buscaDeSons: "ERRO: orçamento de buscas de sons esgotado (\(buscasDeSons) de \(limites.buscasDeSons)). Escolha entre os IDs já retornados ou registre o plano."
        }
    }

    public var motivoDaRecusaDeExecucao: String {
        "ERRO: orçamento de execuções de ferramenta esgotado (\(execucoesDeFerramenta) de \(limites.execucoesDeFerramenta)). Encerre a sessão."
    }

    /// A fração das chamadas de modelo já usadas, o progresso dentro da faixa de planejamento.
    public var fracaoDoModelo: Double {
        limites.chamadasDeModelo > 0 ? Double(chamadasDeModelo) / Double(limites.chamadasDeModelo) : 1
    }

    /// `{"chamadas_de_modelo": {"usadas": n, "limite": m}, ...}`, para o registro e o Diagnóstico.
    public func paraDict() -> JSONValor {
        func par(_ usadas: Int, _ limite: Int) -> JSONValor { ["usadas": .inteiro(Int64(usadas)), "limite": .inteiro(Int64(limite))] }
        return .objeto(ObjetoJSON([
            ("chamadas_de_modelo", par(chamadasDeModelo, limites.chamadasDeModelo)),
            ("execucoes_de_ferramenta", par(execucoesDeFerramenta, limites.execucoesDeFerramenta)),
            ("skills", par(skills, limites.skills)), ("previas", par(previas, limites.previas)),
            ("verificacoes", par(verificacoes, limites.verificacoes)), ("trechos_de_audio", par(trechosDeAudio, limites.trechosDeAudio)),
            ("buscas_de_sons", par(buscasDeSons, limites.buscasDeSons)),
        ]))
    }

    /// Nenhum contador passou do limite (o invariante do Algoritmo 8).
    public var dentroDosLimites: Bool {
        chamadasDeModelo <= limites.chamadasDeModelo && execucoesDeFerramenta <= limites.execucoesDeFerramenta && skills <= limites.skills
            && previas <= limites.previas && verificacoes <= limites.verificacoes && trechosDeAudio <= limites.trechosDeAudio
            && buscasDeSons <= limites.buscasDeSons
    }
}
