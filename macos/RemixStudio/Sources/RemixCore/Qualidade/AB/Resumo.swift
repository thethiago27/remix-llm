import Foundation

// Algoritmo 11 (resumo) e Função 16: `resumir` só depois de revelada. Vitórias e derrotas sem empates, proporção, Clopper-Pearson a 95%
// e as caudas exatas da binomial com p = 0,5. Os ensaios de controle entram só no viés de lado.

public struct ResumoDeCriterio: Sendable, Equatable {
    public let vitorias: Int
    public let derrotas: Int
    public let empates: Int
    /// `vitorias + derrotas` (os empates ficam de fora).
    public var n: Int { vitorias + derrotas }
    public var proporcao: Double? { n > 0 ? Double(vitorias) / Double(n) : nil }
    public let ic95: ClosedRange<Double>?
    /// P(X ≥ vitórias): a probabilidade, só pelo acaso, de a candidata vencer tanto ou mais.
    public let pMelhora: Double
    /// P(X ≥ derrotas): a mesma conta para a candidata perder tanto ou mais.
    public let pPiora: Double

    init(vitorias: Int, derrotas: Int, empates: Int) {
        self.vitorias = vitorias
        self.derrotas = derrotas
        self.empates = empates
        let n = vitorias + derrotas
        ic95 = Binomial.clopperPearson(vitorias, n: n)
        pMelhora = Binomial.caudaSuperior(vitorias, n: n)
        pPiora = Binomial.caudaSuperior(derrotas, n: n)
    }
}

/// O resultado de um ABX: quantas vezes o ouvinte identificou X.
public struct ResumoABX: Sendable, Equatable {
    public let acertos: Int
    public let n: Int
    public var proporcao: Double? { n > 0 ? Double(acertos) / Double(n) : nil }
    public let ic95: ClosedRange<Double>?
    /// P(X ≥ acertos) com p = 0,5.
    public let p: Double
    /// Paridade aprovada: o ouvinte não acerta acima do acaso (p > α). "Não distinguiu" não prova igualdade; a paridade também exige as tolerâncias numéricas.
    public let aprovada: Bool
    public let alfa: Double
}

public struct ResumoAB: Sendable, Equatable {
    public let tipo: TipoDeSessaoAB
    /// Preferência: um resumo por critério (geral e os seis sintomas).
    public let criterios: [Criterio: ResumoDeCriterio]
    /// ABX: o resultado dos acertos.
    public let abx: ResumoABX?
    /// Entre os pares com pelo menos 2 respostas decisivas no geral, a fração em que todas escolheram a mesma origem. `nil` sem pares assim.
    public let consistencia: Double?
    /// Nos ensaios de controle respondidos, a fração em que o ouvinte escolheu o primeiro lugar (X na preferência, A no ABX). Perto de 0,5 = sem viés.
    public let viesDeLado: Double?
    public let controlesRespondidos: Int
    public let ensaiosContados: Int
    public let semResposta: Int
    /// Ensaios descartados por usarem um estímulo ausente do disco.
    public let descartados: Int
}

/// Calcula o resumo de uma sessão revelada. `ausentes` são os estímulos cujo WAV sumiu: os ensaios que os usam são descartados e contados.
public func resumir(_ sessao: SessaoAB, ausentes: Set<String> = []) -> ResumoAB {
    precondition(sessao.revelada, "resumir só depois de revelada")
    let invalidos = sessao.ensaiosInvalidos(ausentes: ausentes)
    let usaveis = sessao.ensaios.filter { !invalidos.contains($0.indice) }
    let validos = usaveis.filter { !$0.controle && $0.resposta != nil }
    let controles = usaveis.filter { $0.controle && $0.resposta != nil }

    var criterios: [Criterio: ResumoDeCriterio] = [:]
    var abx: ResumoABX?
    switch sessao.tipo {
    case .preferencia:
        for criterio in Criterio.allCases {
            var vitorias = 0, derrotas = 0, empates = 0
            for ensaio in validos {
                switch sessao.veredito(ensaio, criterio) {
                case .candidataMelhor: vitorias += 1
                case .linhaDeBaseMelhor: derrotas += 1
                case .empate, nil: empates += 1
                }
            }
            criterios[criterio] = ResumoDeCriterio(vitorias: vitorias, derrotas: derrotas, empates: empates)
        }
    case .abx:
        let acertos = validos.filter { sessao.acertouX($0) == true }.count
        let n = validos.count
        let p = Binomial.caudaSuperior(acertos, n: n)
        abx = ResumoABX(acertos: acertos, n: n, ic95: Binomial.clopperPearson(acertos, n: n), p: p, aprovada: p > 0.05, alfa: 0.05)
    }

    let primeiroLugar: [Bool] = controles.compactMap { ensaio in
        guard let r = ensaio.resposta else { return nil }
        return sessao.tipo == .preferencia ? r.preferido.map { $0 == .x } : r.xE.map { $0 == .a }
    }
    return ResumoAB(tipo: sessao.tipo, criterios: criterios, abx: abx, consistencia: sessao.consistencia(validos),
                    viesDeLado: primeiroLugar.isEmpty ? nil : Double(primeiroLugar.filter { $0 }.count) / Double(primeiroLugar.count),
                    controlesRespondidos: controles.count, ensaiosContados: validos.count,
                    semResposta: usaveis.filter { $0.resposta == nil }.count, descartados: invalidos.count)
}

extension SessaoAB {
    enum Veredito { case candidataMelhor, linhaDeBaseMelhor, empate }

    /// Quem ganhou o ensaio num critério, do ponto de vista da candidata. `nil` quando o ouvinte não opinou (sem preferência ou sintoma sem nota).
    func veredito(_ ensaio: EnsaioAB, _ criterio: Criterio) -> Veredito? {
        guard let resposta = ensaio.resposta, let y = ensaio.y else { return nil }
        let candidataEstaEmX = ehCandidata(ensaio.x), candidataEstaEmY = ehCandidata(y)
        guard candidataEstaEmX != candidataEstaEmY else { return nil }  // estímulos iguais (controle) ou sem a candidata: não decide nada
        // lado vencedor: positivo = Y melhor, negativo = X melhor
        let sinal: Int
        if criterio == .geral {
            switch resposta.preferido { case .x?: sinal = -1; case .y?: sinal = 1; case nil: return .empate }
        } else {
            guard let nota = resposta.nota(criterio) else { return .empate }
            sinal = nota.signum()
        }
        if sinal == 0 { return .empate }
        let yVenceu = sinal > 0
        return yVenceu == candidataEstaEmY ? .candidataMelhor : .linhaDeBaseMelhor
    }

    /// ABX: o ouvinte acertou a posição de X? `nil` sem resposta ou em ensaio de controle (A e B são o mesmo estímulo).
    func acertouX(_ ensaio: EnsaioAB) -> Bool? {
        guard !ensaio.controle, let resposta = ensaio.resposta, let dito = resposta.xE, let a = ensaio.a else { return nil }
        return dito == (ensaio.x == a ? .a : .b)
    }

    /// Consistência entre repetições: por par (de estímulos), todas as respostas decisivas apontam a mesma origem?
    func consistencia(_ validos: [EnsaioAB]) -> Double? {
        var porPar: [Set<String>: [Bool]] = [:]  // par -> "a candidata foi a escolhida" de cada repetição decisiva
        for ensaio in validos {
            let escolheuCandidata: Bool?
            switch tipo {
            case .preferencia:
                escolheuCandidata = veredito(ensaio, .geral).flatMap { v in v == .empate ? nil : v == .candidataMelhor }
            case .abx:
                escolheuCandidata = ensaio.resposta?.xE.flatMap { dito in
                    guard let a = ensaio.a, let b = ensaio.b else { return nil }
                    return ehCandidata(dito == .a ? a : b)  // a origem que o ouvinte diz ser X
                }
            }
            guard let escolheuCandidata else { continue }
            let par: Set<String> = tipo == .preferencia ? [ensaio.x, ensaio.y ?? ""] : [ensaio.a ?? "", ensaio.b ?? ""]  // sem ordem: os lados variam
            porPar[par, default: []].append(escolheuCandidata)
        }
        let comRepeticao = porPar.values.filter { $0.count >= 2 }
        guard !comRepeticao.isEmpty else { return nil }
        return Double(comRepeticao.filter { Set($0).count == 1 }.count) / Double(comRepeticao.count)
    }
}

// MARK: - Regra de decisão de uma correção

public struct DecisaoDeCorrecao: Sendable, Equatable {
    public let aprovada: Bool
    /// Por que não foi aprovada (vazio quando foi).
    public let motivos: [String]
}

/// Aprova uma correção quando a candidata vence no sintoma-alvo com p ≤ α, nenhum outro sintoma piora com p ≤ α e o ouvinte confirma ao ver o resumo
/// (Requisito 44.7). O tamanho da sessão (N músicas, R repetições) já está nos ensaios que entraram no resumo.
public func decidirCorrecao(_ resumo: ResumoAB, sintomaAlvo: Criterio, confirmadaPeloOuvinte: Bool, alfa: Double = 0.05) -> DecisaoDeCorrecao {
    var motivos: [String] = []
    if resumo.tipo != .preferencia {
        motivos.append("Só a sessão de preferência aprova correções; o ABX aprova a paridade.")
    } else {
        if let alvo = resumo.criterios[sintomaAlvo], alvo.n > 0, alvo.pMelhora <= alfa {
            // o alvo melhorou com significância
        } else {
            let p = resumo.criterios[sintomaAlvo].map { $0.n > 0 ? "p = \(formatarComoPython($0.pMelhora, casas: 3))" : "sem ensaios decisivos" } ?? "sem ensaios"
            motivos.append("O sintoma-alvo (\(sintomaAlvo.rawValue)) não melhorou com significância (\(p); é preciso p ≤ \(formatarComoPython(alfa, casas: 2))).")
        }
        for sintoma in Criterio.sintomas where sintoma != sintomaAlvo {
            if let r = resumo.criterios[sintoma], r.n > 0, r.pPiora <= alfa {
                motivos.append("O sintoma \(sintoma.rawValue) piorou (p = \(formatarComoPython(r.pPiora, casas: 3))).")
            }
        }
    }
    if !confirmadaPeloOuvinte { motivos.append("O ouvinte ainda não confirmou depois de ver o resumo.") }
    return DecisaoDeCorrecao(aprovada: motivos.isEmpty, motivos: motivos)
}
