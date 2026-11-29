import Foundation
internal import RemixMotor

/// Medidas de um áudio para o preparo do A/B: só o LUFS integrado.
public struct MetricasDeAudio: Sendable, Equatable {
    /// LUFS integrado (BS.1770, como o pyloudnorm), ou `nil` para áudio em silêncio (o `-inf` do pyloudnorm).
    public let lufsIntegrado: Double?
}

/// O pedido do `rm_medir_audio` (tarefa 30.3, Modelo 8): as métricas e, para as de seção, as seções e a grade.
public struct OpcoesDeMedicao: Sendable, Equatable {
    public enum Metrica: String, Sendable, CaseIterable {
        case lufsIntegrado = "lufs_integrado"
        case momentary
        case shortTerm = "short_term"
        case truePeak = "true_peak"
        case plr
        case lra
        case bandas
        case impacto
        /// Queda do envelope a ±6 ms das emendas de compasso; trata o áudio como a voz.
        case emendas
        /// Ataques contra as semicolcheias da grade; trata o áudio como a voz.
        case ataques
    }

    /// Seções consecutivas desde o compasso 0 da grade, como as do plano.
    public struct Secao: Sendable, Equatable {
        public var nome: String
        public var compassos: Int
        public init(nome: String, compassos: Int) {
            self.nome = nome
            self.compassos = compassos
        }
    }

    /// O compasso k começa em `(inicioS + k · 240 / bpm)` segundos; o swing atrasa as semicolcheias ímpares, como no render.
    public struct Grade: Sendable, Equatable {
        public var bpm: Double
        public var inicioS: Double
        public var swing: Double
        public init(bpm: Double, inicioS: Double = 0, swing: Double = 0) {
            self.bpm = bpm
            self.inicioS = inicioS
            self.swing = swing
        }
    }

    public var metricas: [Metrica]
    public var secoes: [Secao]
    public var grade: Grade?

    public init(metricas: [Metrica] = Metrica.allCases, secoes: [Secao] = [], grade: Grade? = nil) {
        self.metricas = metricas
        self.secoes = secoes
        self.grade = grade
    }

    /// As seções e a grade de um plano, com o compasso 0 no começo do áudio (como o render do plano).
    public init(plano: Plano, metricas: [Metrica] = Metrica.allCases) {
        self.init(metricas: metricas, secoes: plano.secoes.map { Secao(nome: $0.nome, compassos: $0.compassos) },
                  grade: Grade(bpm: plano.bpm, swing: plano.swing))
    }

    var json: String {
        var objeto = ObjetoJSON([("metricas", .lista(metricas.map { .texto($0.rawValue) }))])
        if let grade {
            objeto["grade"] = .objeto(ObjetoJSON([("bpm", .real(grade.bpm)), ("inicio_s", .real(grade.inicioS)), ("swing", .real(grade.swing))]))
        }
        if !secoes.isEmpty {
            objeto["secoes"] = .lista(secoes.map { .objeto(ObjetoJSON([("nome", .texto($0.nome)), ("compassos", .inteiro(Int64($0.compassos)))])) })
        }
        return EscritorJSON.escrever(.objeto(objeto), indentacao: nil)
    }
}

/// O `metricas-v2.json` do Modelo 8: `global` e uma entrada por seção, com `null` onde a métrica não se aplica.
public struct MetricasV2: Sendable, Equatable {
    public let texto: String
    public let global: ObjetoJSON
    public let secoes: [ObjetoJSON]

    public init(texto: String) throws {
        let valor: JSONValor
        do { valor = try LeitorJSON.ler(texto) } catch { throw ErroDoMotor.interno("metricas-v2.json inválido: \(error)") }
        guard case .objeto(let raiz) = valor, case .objeto(let global)? = raiz["global"], case .lista(let itens)? = raiz["secoes"] else {
            throw ErroDoMotor.interno("metricas-v2.json sem 'global' e 'secoes'.")
        }
        self.texto = texto
        self.global = global
        secoes = itens.compactMap { if case .objeto(let o) = $0 { o } else { nil } }
    }

    /// Um número de `global` pelo caminho de chaves (`nil` para `null` ou ausente).
    public func numero(_ caminho: String...) -> Double? { Self.numero(em: global, caminho) }

    /// Um número de uma seção pelo nome e pelo caminho de chaves.
    public func numero(secao nome: String, _ caminho: String...) -> Double? {
        secao(nome).flatMap { Self.numero(em: $0, caminho) }
    }

    public func secao(_ nome: String) -> ObjetoJSON? {
        secoes.first { if case .texto(nome)? = $0["nome"] { true } else { false } }
    }

    /// Uma lista de números (com `nil` onde há `null`) de uma seção, como `smr_presenca_db_por_compasso`.
    public func lista(secao nome: String, _ chave: String) -> [Double?]? {
        guard case .lista(let itens)? = secao(nome)?[chave] else { return nil }
        return itens.map { $0.comoDoublePython }
    }

    static func numero(em objeto: ObjetoJSON, _ caminho: [String]) -> Double? {
        var atual: JSONValor = .objeto(objeto)
        for chave in caminho {
            guard case .objeto(let o) = atual, let filho = o[chave] else { return nil }
            atual = filho
        }
        return atual.comoDoublePython
    }
}

extension MotorNativo {
    /// Mede o LUFS integrado de um áudio (mínimo de 0,4 s, de 1 a 5 canais).
    public func medir(_ audio: AudioNativo, progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> MetricasDeAudio {
        let metricas = try await medir(audio, opcoes: OpcoesDeMedicao(metricas: [.lufsIntegrado]), progresso: progresso)
        switch metricas.global["lufs_integrado"] {
        case .nulo?: return MetricasDeAudio(lufsIntegrado: nil)
        case .real(let x)?: return MetricasDeAudio(lufsIntegrado: x)
        case .inteiro(let i)?: return MetricasDeAudio(lufsIntegrado: Double(i))
        default: throw ErroDoMotor.interno("rm_medir_audio não devolveu lufs_integrado como número ou null.")
        }
    }

    /// As métricas v2 de um áudio qualquer (Modelo 8).
    public func medir(_ audio: AudioNativo, opcoes: OpcoesDeMedicao,
                      progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> MetricasV2 {
        let pedido = opcoes.json
        return try await noMotor(progresso: progresso) { job in
            var saida: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime(audio) {
                rm_medir_audio(motor.ponteiro, job, audio.handle, pedido, &saida, &erro)
            }
            let texto = consumirTexto(saida)
            try verificar(status, erro: erro)
            return try MetricasV2(texto: texto)
        }
    }
}
