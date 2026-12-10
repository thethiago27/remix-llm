import Foundation

// Inspirado em `MAFlowSkillBridge.SnapshotCache`, `StateSnapshot`, `ResourceDelta` e `ContextDeltaRenderer`:
// extrai um snapshot compacto do plano JSON, calcula deltas estruturais por seção/campo e deltas de achados do lint
// entre registros consecutivos, e renderiza um resumo mínimo de mudanças para o agente.

/// Snapshot imutável de um plano registrado (`StateSnapshot`).
public struct SnapshotDePlano: Sendable, Equatable {
    public struct Secao: Sendable, Equatable {
        public let indice: Int  // 1-based
        public let nome: String
        public let campos: [String: String]
    }

    public let bpm: String?
    public let kit: String?
    public let swing: String?
    public let secoes: [Secao]

    public static func extrair(de plano: JSONValor) -> SnapshotDePlano? {
        guard case .objeto(let obj) = plano else { return nil }
        let compactar: (JSONValor?) -> String? = { valor in
            guard let valor, valor != .nulo else { return nil }
            return EscritorJSON.escrever(valor, indentacao: nil)
        }
        var secoes: [Secao] = []
        if case .lista(let lista)? = obj["secoes"] {
            for (idx, item) in lista.enumerated() {
                guard case .objeto(let s) = item else { continue }
                let nome: String = if case .texto(let t)? = s["nome"] { t } else { "secao_\(idx + 1)" }
                var campos: [String: String] = [:]
                for (k, v) in s.pares {
                    campos[k] = EscritorJSON.escrever(v, indentacao: nil)
                }
                secoes.append(Secao(indice: idx + 1, nome: nome, campos: campos))
            }
        }
        return SnapshotDePlano(
            bpm: compactar(obj["bpm"]),
            kit: compactar(obj["kit"]),
            swing: compactar(obj["swing"]),
            secoes: secoes
        )
    }
}

/// Diferença entre dois snapshots consecutivos de plano (`ResourceDelta`).
public struct DeltaDePlano: Sendable, Equatable {
    public struct AlteracaoDeSecao: Sendable, Equatable {
        public let indice: Int  // 1-based
        public let nome: String
        public let camposAlterados: [String]
    }

    public let camposGlobaisAlterados: [String]
    public let secoesAdicionadas: Int
    public let secoesRemovidas: Int
    public let totalSecoes: Int
    public let secoesAlteradas: [AlteracaoDeSecao]

    public var semAlteracoes: Bool {
        camposGlobaisAlterados.isEmpty && secoesAdicionadas == 0 && secoesRemovidas == 0 && secoesAlteradas.isEmpty
    }

    public static func calcular(de anterior: SnapshotDePlano, para atual: SnapshotDePlano) -> DeltaDePlano {
        var globais: [String] = []
        if anterior.bpm != atual.bpm { globais.append("bpm") }
        if anterior.kit != atual.kit { globais.append("kit") }
        if anterior.swing != atual.swing { globais.append("swing") }

        let comuns = min(anterior.secoes.count, atual.secoes.count)
        let adicionadas = max(0, atual.secoes.count - anterior.secoes.count)
        let removidas = max(0, anterior.secoes.count - atual.secoes.count)

        var alteradas: [AlteracaoDeSecao] = []
        for i in 0..<comuns {
            let a = anterior.secoes[i]
            let b = atual.secoes[i]
            let chaves = Set(a.campos.keys).union(b.campos.keys).sorted()
            let mudou = chaves.filter { a.campos[$0] != b.campos[$0] }
            if !mudou.isEmpty {
                alteradas.append(AlteracaoDeSecao(indice: b.indice, nome: b.nome, camposAlterados: mudou))
            }
        }

        return DeltaDePlano(
            camposGlobaisAlterados: globais,
            secoesAdicionadas: adicionadas,
            secoesRemovidas: removidas,
            totalSecoes: atual.secoes.count,
            secoesAlteradas: alteradas
        )
    }

    public func paraJSON() -> JSONValor {
        let listaAlteradas: [JSONValor] = secoesAlteradas.map { s in
            .objeto(ObjetoJSON([
                ("indice", .inteiro(Int64(s.indice))),
                ("nome", .texto(s.nome)),
                ("campos_alterados", .textos(s.camposAlterados)),
            ]))
        }
        return .objeto(ObjetoJSON([
            ("globais_alterados", .textos(camposGlobaisAlterados)),
            ("secoes_adicionadas", .inteiro(Int64(secoesAdicionadas))),
            ("secoes_removidas", .inteiro(Int64(secoesRemovidas))),
            ("total_secoes", .inteiro(Int64(totalSecoes))),
            ("secoes_alteradas", .lista(listaAlteradas)),
        ]))
    }
}

/// Diferença entre os achados do lint de dois registros consecutivos.
public struct DeltaDeLint: Sendable, Equatable {
    public let resolvidos: [String]
    public let novos: [String]
    public let restantesFortes: Int
    public let restantesAvisos: Int

    public static func assinatura(_ achado: AchadoDoLint) -> String {
        if achado.secoes.isEmpty { return achado.regra }
        return "\(achado.regra)@\(achado.secoes.map(String.init).joined(separator: ","))"
    }

    public static func calcular(de anterior: [AchadoDoLint], para atual: [AchadoDoLint]) -> DeltaDeLint {
        let antes = Set(anterior.map(assinatura))
        let depois = Set(atual.map(assinatura))
        return DeltaDeLint(
            resolvidos: antes.subtracting(depois).sorted(),
            novos: depois.subtracting(antes).sorted(),
            restantesFortes: atual.filter { $0.severidade == .forte }.count,
            restantesAvisos: atual.filter { $0.severidade == .aviso }.count
        )
    }

    public func paraJSON() -> JSONValor {
        .objeto(ObjetoJSON([
            ("resolvidos", .textos(resolvidos)),
            ("novos", .textos(novos)),
            ("restantes_fortes", .inteiro(Int64(restantesFortes))),
            ("restantes_avisos", .inteiro(Int64(restantesAvisos))),
        ]))
    }
}

/// Cache de snapshots por registro (`SnapshotCache`).
public struct CacheDeSnapshot: Sendable, Equatable {
    public private(set) var ultimo: SnapshotDePlano?

    public init() {}

    /// Atualiza o cache com `plano` e devolve o `DeltaDePlano` relativo ao snapshot anterior (nil no primeiro registro).
    public mutating func atualizar(com plano: JSONValor) -> DeltaDePlano? {
        guard let novo = SnapshotDePlano.extrair(de: plano) else { return nil }
        defer { ultimo = novo }
        guard let anterior = ultimo else { return nil }
        return DeltaDePlano.calcular(de: anterior, para: novo)
    }
}

/// Renderizador compacto de deltas de estado para o contexto do agente (`ContextDeltaRenderer`).
public enum RenderizadorDeDeltaDeContexto {
    public static func renderizar(plano deltaPlano: DeltaDePlano?, lint deltaLint: DeltaDeLint?) -> String? {
        var linhas: [String] = []
        if let dp = deltaPlano {
            if dp.semAlteracoes {
                linhas.append("Plano: sem alterações estruturais em relação ao registro anterior.")
            } else {
                var partes: [String] = []
                if !dp.camposGlobaisAlterados.isEmpty {
                    partes.append("globais [\(dp.camposGlobaisAlterados.joined(separator: ", "))]")
                }
                if dp.secoesAdicionadas > 0 { partes.append("+\(dp.secoesAdicionadas) seção(ões)") }
                if dp.secoesRemovidas > 0 { partes.append("-\(dp.secoesRemovidas) seção(ões)") }
                for alt in dp.secoesAlteradas {
                    partes.append("#\(alt.indice) \(alt.nome): \(alt.camposAlterados.joined(separator: ", "))")
                }
                linhas.append("Plano (\(dp.totalSecoes) seções): \(partes.joined(separator: "; ")).")
            }
        }
        if let dl = deltaLint {
            var partes: [String] = []
            if !dl.resolvidos.isEmpty { partes.append("resolvidos: \(dl.resolvidos.joined(separator: ", "))") }
            if !dl.novos.isEmpty { partes.append("novos: \(dl.novos.joined(separator: ", "))") }
            partes.append("restantes: \(dl.restantesFortes) forte(s), \(dl.restantesAvisos) aviso(s)")
            linhas.append("Lint: \(partes.joined(separator: "; ")).")
        }
        return linhas.isEmpty ? nil : linhas.joined(separator: "\n")
    }
}
