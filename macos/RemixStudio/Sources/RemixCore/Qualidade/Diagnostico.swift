import Foundation

// Tarefa 31.1: o que o painel Diagnóstico mostra de um render: as métricas v2 por seção e por compasso (Modelo 8), prontas para a tela desenhar sobre a forma
// de onda. A conta fica aqui, no RemixCore, para ter teste; a tela só desenha. As áreas de lint, verificador, skills e orçamento nascem vazias (Q2 e Q4).

public struct DiagnosticoDoRender: Sendable, Equatable {
    /// Uma seção do render, com os números que a tela mostra (`nil` onde o Modelo 8 traz `null`).
    public struct Secao: Sendable, Equatable, Identifiable {
        public var id: String { nome }
        public let nome: String
        public let inicioS: Double
        public let fimS: Double
        public let compassos: Int
        public let lufsIntegrado: Double?
        public let shortTermP50: Double?
        public let limiterReducaoP95Db: Double?
        public let graveParcelaDoPico: Double?
        public let smrPorCompasso: [Double?]
        public let choquePorCompasso: [Double?]
        public let emendasQuedaDb: Double?
        public let ataquesAtrasoP90Ms: Double?
        /// Só nas seções drop (depois da primeira).
        public let impactoLU: Double?
        public let impactoGraveDB: Double?
        public let impactoFluxo: Double?
    }

    /// Um compasso sobre a forma de onda: onde começa e acaba, e o SMR da voz e o choque dele.
    public struct Compasso: Sendable, Equatable {
        public let secao: String
        public let indiceNaSecao: Int
        public let inicioS: Double
        public let fimS: Double
        public let smrDb: Double?
        public let choque: Double?
    }

    /// As áreas que só ganham conteúdo nas fases Q2 e Q4.
    public static let areasPendentes: [(titulo: String, fase: String)] = [
        ("Lint musical", "Q2"), ("Verificador", "Q2"), ("Skills", "Q4"), ("Orçamento", "Q4"),
    ]

    public let lufsIntegrado: Double?
    public let truePeakDBTP: Double?
    public let plrDB: Double?
    public let lraLU: Double?
    public let secoes: [Secao]
    public let compassos: [Compasso]

    public init(metricas: MetricasV2) {
        lufsIntegrado = metricas.numero("lufs_integrado")
        truePeakDBTP = metricas.numero("true_peak_dbtp")
        plrDB = metricas.numero("plr_db")
        lraLU = metricas.numero("lra_lu")
        var secoes: [Secao] = []
        var compassos: [Compasso] = []
        for objeto in metricas.secoes {
            guard case .texto(let nome)? = objeto["nome"], let inicio = objeto["inicio_s"]?.comoDoublePython,
                  let fim = objeto["fim_s"]?.comoDoublePython else { continue }
            func lista(_ chave: String) -> [Double?] {
                guard case .lista(let itens)? = objeto[chave] else { return [] }
                return itens.map { $0.comoDoublePython }
            }
            func numero(_ caminho: String...) -> Double? { MetricasV2.numero(em: objeto, caminho) }
            let smr = lista("smr_presenca_db_por_compasso"), choque = lista("choque_por_compasso")
            let n = Int(objeto["compassos"]?.comoDoublePython ?? 0)
            secoes.append(Secao(
                nome: nome, inicioS: inicio, fimS: fim, compassos: n, lufsIntegrado: numero("lufs_integrado"),
                shortTermP50: numero("lufs_short_term", "p50"), limiterReducaoP95Db: numero("limiter_reducao_db", "p95"),
                graveParcelaDoPico: numero("grave_parcela_do_pico"), smrPorCompasso: smr, choquePorCompasso: choque,
                emendasQuedaDb: numero("emendas_queda_db_mediana"), ataquesAtrasoP90Ms: numero("voz_ataques_atraso_ms", "p90"),
                impactoLU: numero("impacto", "delta_momentary_lu"), impactoGraveDB: numero("impacto", "delta_grave_db"),
                impactoFluxo: numero("impacto", "delta_fluxo")))
            guard n > 0 else { continue }
            let passo = (fim - inicio) / Double(n)
            for k in 0..<n {
                compassos.append(Compasso(secao: nome, indiceNaSecao: k, inicioS: inicio + Double(k) * passo, fimS: inicio + Double(k + 1) * passo,
                                          smrDb: k < smr.count ? smr[k] : nil, choque: k < choque.count ? choque[k] : nil))
            }
        }
        self.secoes = secoes
        self.compassos = compassos
    }
}
