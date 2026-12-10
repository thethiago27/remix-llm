import Foundation

// Serviço principal de RAG On-Device (`ServicoRAGLocal`), combinando:
//   - Persistência em SQLite3 + FTS5 (`BancoVetorialSQLite`, inspirado em `TutorCore/retriever.db`)
//   - Reindexação automática apenas quando o SHA-256 do corpus ou o codificador mudam
//   - Busca híbrida em 2 estágios (pool de rerank unindo vetorial `vDSP_dotpr` + lexical FTS5 BM25 + bônus de tags/citações,
//     inspirado em `MASearchKit.MASKFusedRankingCalculator`).

public actor ServicoRAGLocal {
    public struct PesosDeFusao: Sendable, Equatable {
        public var vetorial: Double
        public var lexicalBM25: Double
        public var tags: Double

        public static let padrao = PesosDeFusao(vetorial: 0.50, lexicalBM25: 0.40, tags: 0.10)

        public init(vetorial: Double, lexicalBM25: Double, tags: Double) {
            self.vetorial = vetorial
            self.lexicalBM25 = lexicalBM25
            self.tags = tags
        }
    }

    private let banco: BancoVetorialSQLite
    private let codificador: any CodificadorVetorialRAG
    private let pesos: PesosDeFusao
    private var estatisticasAtuais: EstatisticasRAG?

    /// Cria um serviço RAG em arquivo persistente (`bancoURL != nil`) ou em memória (`bancoURL == nil`).
    public init(bancoURL: URL? = nil,
                codificador: any CodificadorVetorialRAG = CodificadorHibridoLocal(),
                pesos: PesosDeFusao = .padrao) throws {
        self.banco = try BancoVetorialSQLite(url: bancoURL)
        self.codificador = codificador
        self.pesos = pesos
    }

    /// Inicializa o índice a partir do `CatalogoDeSkills` + `Limiares` (+ flags opcionais).
    /// Se o banco em disco já tiver o mesmo `hash_corpus`, `codificador` e `versao_schema`, carrega direto do cache sem re-codificar.
    @discardableResult
    public func inicializar(catalogo: CatalogoDeSkills, limiares: Limiares, flags: [FlagDoMotor] = []) throws -> EstatisticasRAG {
        let trechos = ConstrutorDeCorpusRAG.construir(catalogo: catalogo, limiares: limiares, flags: flags)
        return try inicializar(trechos: trechos)
    }

    /// Atalho para carregar diretamente do bundle do app (`CatalogoDeSkills.carregarDoBundle()` + `Limiares.doBundle()`).
    @discardableResult
    public func inicializarDoBundle(flags: [FlagDoMotor] = []) throws -> EstatisticasRAG {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let limiares = try Limiares.doBundle()
        return try inicializar(catalogo: catalogo, limiares: limiares, flags: flags)
    }

    /// Inicializa a partir de uma lista explícita de `TrechoRAG` (útil para testes ou corpora customizados).
    @discardableResult
    public func inicializar(trechos: [TrechoRAG]) throws -> EstatisticasRAG {
        let hash = ConstrutorDeCorpusRAG.hashDoCorpus(trechos)
        let versaoAtual = "\(BancoVetorialSQLite.versaoSchemaAtual)"
        let dimAtual = "\(codificador.dimensao)"

        let metaVersao = try banco.lerMeta("versao_schema")
        let metaHash = try banco.lerMeta("hash_corpus")
        let metaCod = try banco.lerMeta("codificador")
        let metaDim = try banco.lerMeta("dimensao")

        if metaVersao == versaoAtual, metaHash == hash, metaCod == codificador.nome, metaDim == dimAtual {
            let carregados = try banco.carregarMemoria()
            if carregados == trechos.count {
                let stats = EstatisticasRAG(
                    versaoSchema: BancoVetorialSQLite.versaoSchemaAtual,
                    dimensaoVetor: codificador.dimensao,
                    totalTrechos: carregados,
                    hashDoCorpus: hash,
                    nomeDoCodificador: codificador.nome,
                    carregadoDoCache: true
                )
                estatisticasAtuais = stats
                return stats
            }
        }

        let vetores = trechos.map { trecho -> [Float] in
            let entrada = "\(trecho.titulo)\n\(trecho.tags.joined(separator: " "))\n\(trecho.conteudo)"
            return codificador.codificar(entrada)
        }
        try banco.reindexar(
            trechos: trechos,
            vetores: vetores,
            dimensao: codificador.dimensao,
            hashDoCorpus: hash,
            nomeDoCodificador: codificador.nome
        )
        let stats = EstatisticasRAG(
            versaoSchema: BancoVetorialSQLite.versaoSchemaAtual,
            dimensaoVetor: codificador.dimensao,
            totalTrechos: banco.totalTrechos,
            hashDoCorpus: hash,
            nomeDoCodificador: codificador.nome,
            carregadoDoCache: false
        )
        estatisticasAtuais = stats
        return stats
    }

    public func estatisticas() -> EstatisticasRAG? {
        estatisticasAtuais
    }

    /// Busca híbrida fundida: une candidatos de `vDSP_dotpr` (vetorial) e `FTS5 BM25` (lexical) num pool de rerank
    /// e aplica pontuação explicável (`DetalheDaPontuacaoRAG`).
    public func buscar(_ consulta: String, limite: Int = 5, filtro: FiltroRAG = .nenhum, poolDeRerank: Int = 30) throws -> [ResultadoRAG] {
        guard estatisticasAtuais != nil else { throw ErroRAG.bancoNaoInicializado }
        let limpa = consulta.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpa.isEmpty, limite > 0 else { return [] }

        let tamanhoPool = max(poolDeRerank, limite * 3)
        let vetorConsulta = codificador.codificar(limpa)
        let termosFTS = NormalizadorDeTextoRAG.termosFTS5(limpa)

        let vetoriais = try banco.buscarVetorial(consulta: vetorConsulta, limite: tamanhoPool, filtro: filtro)
        let lexicais = try banco.buscarFTS5(termos: termosFTS, limite: tamanhoPool, filtro: filtro)

        var mapaCosseno: [Int64: Double] = [:]
        for (rowId, cos) in vetoriais { mapaCosseno[rowId] = max(0.0, cos) }

        var mapaBM25: [Int64: Double] = [:]
        let maxBM25 = lexicais.map(\.score).max() ?? 0.0
        for (rowId, score) in lexicais {
            mapaBM25[rowId] = maxBM25 > 1e-9 ? (score / maxBM25) : 0.0
        }

        let candidatos = Set(mapaCosseno.keys).union(mapaBM25.keys)
        let tokensConsulta = Set(NormalizadorDeTextoRAG.tokens(limpa, removerStopwords: true))

        var ranqueados: [ResultadoRAG] = []
        ranqueados.reserveCapacity(candidatos.count)

        for rowId in candidatos {
            guard let trecho = banco.trecho(para: rowId), filtro.aceita(trecho) else { continue }
            let cos = mapaCosseno[rowId] ?? 0.0
            let bm25 = mapaBM25[rowId] ?? 0.0
            let bonusTag = Self.calcularBonusDeTags(trecho: trecho, tokensConsulta: tokensConsulta, consultaBruta: limpa)
            let final = pesos.vetorial * cos + pesos.lexicalBM25 * bm25 + pesos.tags * bonusTag
            guard final > 1e-6 else { continue }
            ranqueados.append(ResultadoRAG(
                trecho: trecho,
                pontuacao: DetalheDaPontuacaoRAG(
                    cossenoVetorial: cos,
                    bm25Normalizado: bm25,
                    bonusDeTags: bonusTag,
                    pontuacaoFinal: final
                )
            ))
        }

        ranqueados.sort { a, b in
            if a.pontuacao.pontuacaoFinal != b.pontuacao.pontuacaoFinal {
                return a.pontuacao.pontuacaoFinal > b.pontuacao.pontuacaoFinal
            }
            return a.trecho.id < b.trecho.id
        }

        if ranqueados.count > limite {
            ranqueados.removeSubrange(limite..<ranqueados.count)
        }
        return ranqueados
    }

    /// Quantidade de trechos indexados atualmente em memória.
    public func totalIndexado() -> Int {
        banco.totalTrechos
    }

    /// Contexto enxuto recuperado automaticamente para uma sessão de planejamento ou revisão (`Claude Code` e `Gemini v2`).
    public struct ContextoDeSessaoRAG: Sendable, Equatable {
        public let texto: String
        public let totalResultados: Int
        public let citacoes: [String]
        public let totalIndexado: Int
    }

    /// Constrói a consulta a partir do pedido, da análise, das flags ativas e (na revisão) dos portões do verificador,
    /// devolvendo um bloco pronto para injetar na instrução de sistema do planejador.
    public func contextoParaSessao(pedido: String, analise: Analise, flags: Set<FlagDoMotor.ID>, portoes: [String] = [],
                                   limite: Int = 4, maxCaracteres: Int = 2200) throws -> ContextoDeSessaoRAG? {
        guard banco.totalTrechos > 0 else { return nil }
        var partes: [String] = []
        let pedidoLimpo = pedido.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pedidoLimpo.isEmpty { partes.append(pedidoLimpo) }
        partes.append("\(analise.tonalidade.nome) \(Int(analise.bpm.rounded())) bpm")
        if !portoes.isEmpty { partes.append(portoes.joined(separator: " ")) }
        if !flags.isEmpty { partes.append(flags.sorted().joined(separator: " ")) }
        let consulta = partes.joined(separator: " ")
        let resultados = try buscar(consulta, limite: limite)
        let formatado = Self.formatarContexto(resultados, maxCaracteres: maxCaracteres)
        guard !formatado.isEmpty else { return nil }
        let cabecalho = """
        ## Conhecimento recuperado automaticamente (RAG local)
        Trechos mais relevantes das skills, limiares e flags para este pedido (use `buscar_conhecimento` se precisar aprofundar algum tópico específico):
        """
        return ContextoDeSessaoRAG(
            texto: cabecalho + "\n\n" + formatado,
            totalResultados: resultados.count,
            citacoes: resultados.map(\.trecho.citacao),
            totalIndexado: banco.totalTrechos
        )
    }

    /// Formata os resultados recuperados com citações exatas (`[fonte#ancora]`) respeitando um teto de caracteres para contexto.
    public static func formatarContexto(_ resultados: [ResultadoRAG], maxCaracteres: Int = 3000) -> String {
        guard !resultados.isEmpty, maxCaracteres > 0 else { return "" }
        var blocos: [String] = []
        var usados = 0
        for r in resultados {
            let cabecalho = "[\(r.trecho.citacao)] (\(r.trecho.tipo.rawValue), score=\(String(format: "%.2f", r.pontuacao.pontuacaoFinal)))"
            let corpo = r.trecho.conteudo.trimmingCharacters(in: .whitespacesAndNewlines)
            let bloco = "\(cabecalho)\n\(corpo)"
            if usados + bloco.count > maxCaracteres {
                let restante = maxCaracteres - usados
                if restante > cabecalho.count + 40 {
                    blocos.append(String(bloco.prefix(restante - 1)) + "…")
                }
                break
            }
            blocos.append(bloco)
            usados += bloco.count + 2
        }
        return blocos.joined(separator: "\n\n")
    }

    private static func calcularBonusDeTags(trecho: TrechoRAG, tokensConsulta: Set<String>, consultaBruta: String) -> Double {
        guard !tokensConsulta.isEmpty else { return 0.0 }
        let consultaLower = consultaBruta.lowercased()
        // Casamento exato de ID técnico (ex.: `L-FRASE-8`, `F-MASTER-ESTUDIO`, `grave-808-e-kick`) ganha bônus cheio
        if consultaLower.contains(trecho.titulo.lowercased()) || consultaLower.contains(trecho.fonte.lowercased()) {
            return 1.0
        }
        var acertos = 0
        for tag in trecho.tags {
            let norm = NormalizadorDeTextoRAG.normalizar(tag)
            if tokensConsulta.contains(norm) || consultaLower.contains(norm) {
                acertos += 1
            }
        }
        return min(1.0, Double(acertos) / 3.0)
    }
}
