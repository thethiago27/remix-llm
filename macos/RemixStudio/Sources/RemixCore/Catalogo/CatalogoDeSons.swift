import CryptoKit
import Foundation

/// Cópia imutável em memória dos Recursos de Som ativos durante um job (Requisitos 5.1–5.3).
public struct RetratoDoCatalogo: Sendable, Equatable {
    public let recursos: [RecursoDeSom]
    public let porID: [String: RecursoDeSom]
    public let assinatura: String

    public static let vazio = RetratoDoCatalogo(recursos: [])

    public init(recursos: [RecursoDeSom]) {
        let ordenados = recursos.sorted { $0.id < $1.id }
        self.recursos = ordenados
        var mapa: [String: RecursoDeSom] = [:]
        mapa.reserveCapacity(ordenados.count)
        for r in ordenados { mapa[r.id] = r }
        self.porID = mapa
        self.assinatura = Self.calcularAssinatura(ordenados)
    }

    public var contagemPorFonte: [FonteDeSons: Int] {
        var mapa: [FonteDeSons: Int] = [:]
        for r in recursos { mapa[r.fonte, default: 0] += 1 }
        return mapa
    }

    public var contagemPorTipo: [TipoDeRecurso: Int] {
        var mapa: [TipoDeRecurso: Int] = [:]
        for r in recursos { mapa[r.tipo, default: 0] += 1 }
        return mapa
    }

    /// Requisito 5.3 (Property 6): SHA-256 da lista, ordenada por ID, de `id|tamanho|mtime`.
    public static func calcularAssinatura(_ recursos: [RecursoDeSom]) -> String {
        let linhas = recursos
            .sorted { $0.id < $1.id }
            .map { "\($0.id)|\($0.tamanhoArquivo)|\($0.mtimeArquivo)" }
            .joined(separator: "\n")
        return SHA256.hash(data: Data(linhas.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Constrói o Retrato do Catálogo aplicando deduplicação por prioridade, filtros de fonte/modo,
/// exclusões de loops e assinatura determinística (Requisitos 1.7, 2.5–2.7, 4.9, 5.3).
public struct CatalogoDeSons: Sendable {
    public let indice: IndiceDoCatalogo?

    public init(indice: IndiceDoCatalogo? = nil) {
        self.indice = indice
    }

    /// Carrega os recursos do Índice e constrói o Retrato filtrado.
    public func retrato(modo: ModoDeTimbres, fontesLigadas: Set<FonteDeSons>) throws -> RetratoDoCatalogo {
        guard let indice else { return .vazio }
        let todos = try indice.todosRecursos()
        return Self.filtrarRetrato(recursos: todos, modo: modo, fontesLigadas: fontesLigadas)
    }

    /// Função pura que monta o Retrato a partir de uma lista bruta de recursos.
    public static func filtrarRetrato(
        recursos: [RecursoDeSom],
        modo: ModoDeTimbres,
        fontesLigadas: Set<FonteDeSons>
    ) -> RetratoDoCatalogo {
        // 1. Filtra fontes desligadas (2.5), modo (2.6, 2.7) e exclusões de loop (4.9).
        let filtrados = recursos.filter { r in
            guard fontesLigadas.contains(r.fonte) else { return false }
            switch modo {
            case .automatico:
                break
            case .bancoLivre:
                if r.fonte == .logic && (r.tipo == .inst || r.tipo == .kit) { return false }
            case .sintese:
                if r.tipo == .inst || r.tipo == .gm || r.tipo == .kit { return false }
            }
            if r.tipo == .loop && !AtribuidorDePapel.elegivelParaRetrato(r) {
                return false
            }
            return true
        }

        // 2. Deduplicação de Apple Loops por prioridade de raiz (1.7): menor `prioridadeRaiz` vence.
        var applePorCaminho: [String: RecursoDeSom] = [:]
        var naoApple: [RecursoDeSom] = []
        for r in filtrados {
            if r.fonte == .appleLoops {
                let chave = r.caminhoRelativo.lowercased()
                if let existente = applePorCaminho[chave] {
                    if r.prioridadeRaiz < existente.prioridadeRaiz
                        || (r.prioridadeRaiz == existente.prioridadeRaiz && r.id < existente.id) {
                        applePorCaminho[chave] = r
                    }
                } else {
                    applePorCaminho[chave] = r
                }
            } else {
                naoApple.append(r)
            }
        }

        // 3. Garante unicidade final por ID de forma determinística.
        var porID: [String: RecursoDeSom] = [:]
        for r in naoApple + Array(applePorCaminho.values) {
            if let existente = porID[r.id] {
                if r.prioridadeRaiz < existente.prioridadeRaiz
                    || (r.prioridadeRaiz == existente.prioridadeRaiz && r.caminhoRelativo < existente.caminhoRelativo) {
                    porID[r.id] = r
                }
            } else {
                porID[r.id] = r
            }
        }

        return RetratoDoCatalogo(recursos: Array(porID.values))
    }

    /// Sugere até `limite` IDs do mesmo tipo com o nome mais parecido (Requisitos 8.10, 10.4).
    public static func sugerirSimilares(para idInvalido: String, tipo: TipoDeRecurso? = nil, tipos: Set<TipoDeRecurso>? = nil,
                                        em retrato: RetratoDoCatalogo, limite: Int = 3) -> [String] {
        let aceitos: Set<TipoDeRecurso>? = tipos ?? tipo.map { [$0] }
        let candidatos = retrato.recursos.filter { r in
            guard let aceitos else { return true }
            return aceitos.contains(r.tipo)
        }
        guard !candidatos.isEmpty else { return [] }
        let alvo = normalizarParaBusca(idInvalido)
        let tokensAlvo = Set(alvo.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        let pontuados = candidatos.map { r -> (id: String, score: Int, dist: Int) in
            let candNome = normalizarParaBusca(r.nome)
            let candID = normalizarParaBusca(r.id)
            let tokensCand = Set((candNome + " " + candID).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
            let comum = tokensAlvo.intersection(tokensCand).count
            let prefixo = candID.hasPrefix(alvo.prefix(min(8, alvo.count))) ? 1 : 0
            let dist = distanciaEdicao(alvo, candNome)
            return (r.id, comum * 10 + prefixo * 3, dist)
        }
        return pontuados
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                if a.dist != b.dist { return a.dist < b.dist }
                return a.id < b.id
            }
            .prefix(limite)
            .map(\.id)
    }

    static func normalizarParaBusca(_ texto: String) -> String {
        texto.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    private static func distanciaEdicao(_ a: String, _ b: String) -> Int {
        let sa = Array(a.prefix(48))
        let sb = Array(b.prefix(48))
        if sa.isEmpty { return sb.count }
        if sb.isEmpty { return sa.count }
        var prev = Array(0...sb.count)
        var curr = [Int](repeating: 0, count: sb.count + 1)
        for i in 1...sa.count {
            curr[0] = i
            for j in 1...sb.count {
                let cost = sa[i - 1] == sb[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[sb.count]
    }
}
