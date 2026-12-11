import Accelerate
import Foundation
import SQLite3

// Armazenamento persistente SQLite3 + FTS5 (BM25 com remoção de acentos) + matriz vetorial contígua em memória
// acelerada por `Accelerate.vDSP_dotpr`. Inspirado no `retriever.db` do `TutorCore` + `MASKInMemoryVectorDatabase`.

private let SQLITE_TRANSIENT_PTR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Armazenamento local híbrido (SQLite3 + FTS5 + vetores Float32 acelerados via `vDSP`).
/// Isolado dentro de `ServicoRAGLocal` (actor) ou usado em contexto serializado.
final class BancoVetorialSQLite: @unchecked Sendable {
    /// 2: `trechos` ganhou a coluna `tags` (o texto que o FTS5 indexa), então o `trechos_fts` (external content) passou a ser função dela.
    /// No 1, o FTS declarava `tags` e `trechos` só tinha `tags_json`: `rebuild`, `integrity-check` e a leitura de colunas pelo FTS falhavam.
    static let versaoSchemaAtual = 2

    private var db: OpaquePointer?
    private let caminho: String
    private(set) var dimensao: Int = 0

    // Espelho em memória para varredura vetorial ultrarrápida via `vDSP_dotpr` sem alocar por consulta.
    private var trechosPorRowId: [Int64: TrechoRAG] = [:]
    private var ordemRowIds: [Int64] = []
    private var matrizVetores: [Float] = []  // contíguo: ordemRowIds.count * dimensao

    /// Abre banco em arquivo (`url != nil`) ou em memória (`:memory:`, ideal para testes unitários).
    init(url: URL? = nil) throws {
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            caminho = url.path
        } else {
            caminho = ":memory:"
        }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(caminho, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "erro ao abrir"
            if let handle { sqlite3_close(handle) }
            throw ErroRAG.falhaSQLite(codigo: rc, operacao: "sqlite3_open_v2", mensagem: msg)
        }
        db = handle
        try configurarSchema()
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    var totalTrechos: Int { ordemRowIds.count }

    func lerMeta(_ chave: String) throws -> String? {
        let stmt = try preparar("SELECT valor FROM meta WHERE chave = ?1;")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, chave, -1, SQLITE_TRANSIENT_PTR)
        if sqlite3_step(stmt) == SQLITE_ROW, let cstr = sqlite3_column_text(stmt, 0) {
            return String(cString: cstr)
        }
        return nil
    }

    /// Carrega todos os trechos e vetores persistidos para o espelho contíguo em memória.
    @discardableResult
    func carregarMemoria() throws -> Int {
        trechosPorRowId.removeAll(keepingCapacity: true)
        ordemRowIds.removeAll(keepingCapacity: true)
        matrizVetores.removeAll(keepingCapacity: true)

        guard let dimStr = try lerMeta("dimensao"), let dim = Int(dimStr), dim > 0 else {
            dimensao = 0
            return 0
        }
        dimensao = dim

        let sql = """
            SELECT t.rowid, t.id, t.tipo, t.fonte, t.titulo, t.ancora, t.conteudo, t.tags_json, t.sha256, v.vetor
            FROM trechos t
            JOIN vetores v ON v.trecho_rowid = t.rowid
            ORDER BY t.rowid ASC;
            """
        let stmt = try preparar(sql)
        defer { sqlite3_finalize(stmt) }

        let bytesEsperados = dim * MemoryLayout<Float>.size
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rowId = sqlite3_column_int64(stmt, 0)
            let id = colunaTexto(stmt, 1)
            let tipo = TipoDeDocumentoRAG(rawValue: colunaTexto(stmt, 2)) ?? .skill
            let fonte = colunaTexto(stmt, 3)
            let titulo = colunaTexto(stmt, 4)
            let ancora = colunaTexto(stmt, 5)
            let conteudo = colunaTexto(stmt, 6)
            let tagsTexto = colunaTexto(stmt, 7)
            let sha = colunaTexto(stmt, 8)
            let tags = Self.decodificarTags(tagsTexto)

            let blobBytes = Int(sqlite3_column_bytes(stmt, 9))
            guard blobBytes == bytesEsperados, let blobPtr = sqlite3_column_blob(stmt, 9) else {
                throw ErroRAG.dimensaoIncompativel(esperada: dim, obtida: blobBytes / MemoryLayout<Float>.size)
            }
            let floats = UnsafeBufferPointer(start: blobPtr.assumingMemoryBound(to: Float.self), count: dim)
            matrizVetores.append(contentsOf: floats)
            ordemRowIds.append(rowId)
            trechosPorRowId[rowId] = TrechoRAG(id: id, tipo: tipo, fonte: fonte, titulo: titulo,
                                               ancora: ancora, conteudo: conteudo, tags: tags, sha256: sha)
        }
        return ordemRowIds.count
    }

    /// Substitui atomicamente todo o índice (transação SQLite + reconstrução FTS5 + recarga em memória).
    func reindexar(trechos: [TrechoRAG], vetores: [[Float]], dimensao: Int, hashDoCorpus: String, nomeDoCodificador: String) throws {
        guard trechos.count == vetores.count else {
            throw ErroRAG.dimensaoIncompativel(esperada: trechos.count, obtida: vetores.count)
        }
        for v in vetores where v.count != dimensao {
            throw ErroRAG.dimensaoIncompativel(esperada: dimensao, obtida: v.count)
        }

        try executar("BEGIN IMMEDIATE TRANSACTION;")
        do {
            try executar("DELETE FROM vetores;")
            try executar("DELETE FROM trechos;")

            let insTrecho = try preparar("""
                INSERT INTO trechos (id, tipo, fonte, titulo, ancora, conteudo, tags_json, tags, sha256)
                VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9);
                """)
            defer { sqlite3_finalize(insTrecho) }

            let insVetor = try preparar("INSERT INTO vetores (trecho_rowid, vetor) VALUES (?1, ?2);")
            defer { sqlite3_finalize(insVetor) }

            for idx in 0..<trechos.count {
                let t = trechos[idx]
                let tagsJson = Self.codificarTags(t.tags)
                let tagsTexto = t.tags.joined(separator: " ")

                sqlite3_reset(insTrecho)
                sqlite3_clear_bindings(insTrecho)
                sqlite3_bind_text(insTrecho, 1, t.id, -1, SQLITE_TRANSIENT_PTR)
                sqlite3_bind_text(insTrecho, 2, t.tipo.rawValue, -1, SQLITE_TRANSIENT_PTR)
                sqlite3_bind_text(insTrecho, 3, t.fonte, -1, SQLITE_TRANSIENT_PTR)
                sqlite3_bind_text(insTrecho, 4, t.titulo, -1, SQLITE_TRANSIENT_PTR)
                sqlite3_bind_text(insTrecho, 5, t.ancora, -1, SQLITE_TRANSIENT_PTR)
                sqlite3_bind_text(insTrecho, 6, t.conteudo, -1, SQLITE_TRANSIENT_PTR)
                sqlite3_bind_text(insTrecho, 7, tagsJson, -1, SQLITE_TRANSIENT_PTR)
                sqlite3_bind_text(insTrecho, 8, tagsTexto, -1, SQLITE_TRANSIENT_PTR)
                sqlite3_bind_text(insTrecho, 9, t.sha256, -1, SQLITE_TRANSIENT_PTR)
                try verificarStepDone(insTrecho, operacao: "INSERT trechos")

                let rowId = sqlite3_last_insert_rowid(db)

                sqlite3_reset(insVetor)
                sqlite3_clear_bindings(insVetor)
                sqlite3_bind_int64(insVetor, 1, rowId)
                let vetor = vetores[idx]
                _ = vetor.withUnsafeBytes { raw in
                    sqlite3_bind_blob(insVetor, 2, raw.baseAddress, Int32(raw.count), SQLITE_TRANSIENT_PTR)
                }
                try verificarStepDone(insVetor, operacao: "INSERT vetores")
            }
            // O índice sai da tabela `trechos` (external content), não de inserções paralelas: índice e conteúdo não têm como divergir.
            try executar("INSERT INTO trechos_fts(trechos_fts) VALUES('rebuild');")

            try gravarMeta("versao_schema", "\(Self.versaoSchemaAtual)")
            try gravarMeta("dimensao", "\(dimensao)")
            try gravarMeta("hash_corpus", hashDoCorpus)
            try gravarMeta("codificador", nomeDoCodificador)
            try gravarMeta("total_trechos", "\(trechos.count)")

            try executar("COMMIT;")
        } catch {
            try? executar("ROLLBACK;")
            throw error
        }

        _ = try carregarMemoria()
    }

    /// Busca lexical via SQLite FTS5 BM25 (retorna pares `(rowId, bm25Positivo)` ordenados do mais relevante para o menos).
    /// Nota: no SQLite FTS5, `bm25()` devolve valores negativos onde mais negativo = melhor; invertemos o sinal (`-bm25`).
    func buscarFTS5(termos: [String], limite: Int, filtro: FiltroRAG) throws -> [(rowId: Int64, score: Double)] {
        guard !termos.isEmpty, limite > 0 else { return [] }
        // Constrói consulta OR com prefixo para tolerar plurais e termos compostos sem quebrar sintaxe FTS5.
        let consulta = termos.map { "\"\($0)\"*" }.joined(separator: " OR ")
        let sql = """
            SELECT rowid, bm25(trechos_fts, 0.0, 2.0, 1.0, 1.5) AS rank
            FROM trechos_fts
            WHERE trechos_fts MATCH ?1
            ORDER BY rank ASC
            LIMIT ?2;
            """
        let stmt = try preparar(sql)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, consulta, -1, SQLITE_TRANSIENT_PTR)
        // Pede mais candidatos se houver filtro estruturado, para garantir cobertura após pré-filtragem.
        let limiteSql = (filtro == .nenhum) ? limite : max(limite * 4, 60)
        sqlite3_bind_int(stmt, 2, Int32(limiteSql))

        var resultados: [(Int64, Double)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rowId = sqlite3_column_int64(stmt, 0)
            guard let trecho = trechosPorRowId[rowId], filtro.aceita(trecho) else { continue }
            let bm25Negativo = sqlite3_column_double(stmt, 1)
            let positivo = max(0.0, -bm25Negativo)
            resultados.append((rowId, positivo))
            if resultados.count >= limite { break }
        }
        return resultados
    }

    /// Busca vetorial exata acelerada por `Accelerate.vDSP_dotpr` sobre vetores L2-normalizados em memória.
    func buscarVetorial(consulta: [Float], limite: Int, filtro: FiltroRAG) throws -> [(rowId: Int64, cosseno: Double)] {
        guard dimensao > 0, !ordemRowIds.isEmpty, limite > 0 else { return [] }
        guard consulta.count == dimensao else {
            throw ErroRAG.dimensaoIncompativel(esperada: dimensao, obtida: consulta.count)
        }

        var candidatos: [(Int64, Double)] = []
        candidatos.reserveCapacity(ordemRowIds.count)
        let dim = dimensao

        consulta.withUnsafeBufferPointer { qPtr in
            matrizVetores.withUnsafeBufferPointer { mPtr in
                guard let qBase = qPtr.baseAddress, let mBase = mPtr.baseAddress else { return }
                for idx in 0..<ordemRowIds.count {
                    let rowId = ordemRowIds[idx]
                    guard let trecho = trechosPorRowId[rowId], filtro.aceita(trecho) else { continue }
                    var dot: Float = 0
                    vDSP_dotpr(qBase, 1, mBase.advanced(by: idx * dim), 1, &dot, vDSP_Length(dim))
                    if dot.isFinite {
                        candidatos.append((rowId, Double(dot)))
                    }
                }
            }
        }

        candidatos.sort { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            return a.0 < b.0
        }
        if candidatos.count > limite {
            candidatos.removeSubrange(limite..<candidatos.count)
        }
        return candidatos
    }

    func trecho(para rowId: Int64) -> TrechoRAG? {
        trechosPorRowId[rowId]
    }

    // MARK: Internals SQLite

    private func configurarSchema() throws {
        if caminho != ":memory:" {
            try executar("PRAGMA journal_mode=WAL;")
            try executar("PRAGMA synchronous=NORMAL;")
        }
        // O arquivo é um cache derivado do corpus: se ele foi gravado por outro schema (`user_version` diferente; os arquivos do schema 1
        // têm 0), as tabelas são apagadas e recriadas aqui, e o serviço reindexa por não achar o meta. Só `CREATE IF NOT EXISTS` deixaria
        // as tabelas antigas no lugar.
        guard try lerInteiro("PRAGMA user_version;") != Self.versaoSchemaAtual else {
            try criarTabelas()  // já no schema atual: os CREATE IF NOT EXISTS não mudam nada (e não pedem trava de escrita)
            return
        }
        try executar("BEGIN IMMEDIATE TRANSACTION;")
        do {
            try executar("""
                DROP TABLE IF EXISTS trechos_fts;
                DROP TABLE IF EXISTS vetores;
                DROP TABLE IF EXISTS trechos;
                DROP TABLE IF EXISTS meta;
                """)
            try criarTabelas()
            try executar("PRAGMA user_version = \(Self.versaoSchemaAtual);")
            try executar("COMMIT;")
        } catch {
            try? executar("ROLLBACK;")
            throw error
        }
    }

    private func criarTabelas() throws {
        try executar("""
            CREATE TABLE IF NOT EXISTS meta (
                chave TEXT PRIMARY KEY,
                valor TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS trechos (
                rowid INTEGER PRIMARY KEY AUTOINCREMENT,
                id TEXT UNIQUE NOT NULL,
                tipo TEXT NOT NULL,
                fonte TEXT NOT NULL,
                titulo TEXT NOT NULL,
                ancora TEXT NOT NULL,
                conteudo TEXT NOT NULL,
                tags_json TEXT NOT NULL,
                tags TEXT NOT NULL,
                sha256 TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS vetores (
                trecho_rowid INTEGER PRIMARY KEY,
                vetor BLOB NOT NULL
            );
            CREATE VIRTUAL TABLE IF NOT EXISTS trechos_fts USING fts5(
                id UNINDEXED,
                titulo,
                conteudo,
                tags,
                content='trechos',
                content_rowid='rowid',
                tokenize='unicode61 remove_diacritics 2'
            );
            """)
    }

    private func lerInteiro(_ sql: String) throws -> Int {
        let stmt = try preparar(sql)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func gravarMeta(_ chave: String, _ valor: String) throws {
        let stmt = try preparar("INSERT OR REPLACE INTO meta (chave, valor) VALUES (?1, ?2);")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, chave, -1, SQLITE_TRANSIENT_PTR)
        sqlite3_bind_text(stmt, 2, valor, -1, SQLITE_TRANSIENT_PTR)
        try verificarStepDone(stmt, operacao: "INSERT meta")
    }

    private func executar(_ sql: String) throws {
        guard let db else { throw ErroRAG.bancoNaoInicializado }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if let errMsg { sqlite3_free(errMsg) }
            throw ErroRAG.falhaSQLite(codigo: rc, operacao: sql.prefix(48).description, mensagem: msg)
        }
    }

    private func preparar(_ sql: String) throws -> OpaquePointer {
        guard let db else { throw ErroRAG.bancoNaoInicializado }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw ErroRAG.falhaSQLite(codigo: rc, operacao: "sqlite3_prepare_v2", mensagem: String(cString: sqlite3_errmsg(db)))
        }
        return stmt
    }

    private func verificarStepDone(_ stmt: OpaquePointer, operacao: String) throws {
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "erro desconhecido"
            throw ErroRAG.falhaSQLite(codigo: rc, operacao: operacao, mensagem: msg)
        }
    }

    private func colunaTexto(_ stmt: OpaquePointer, _ idx: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: ptr)
    }

    private static func codificarTags(_ tags: [String]) -> String {
        EscritorJSON.escrever(.textos(tags), indentacao: nil)
    }

    private static func decodificarTags(_ texto: String) -> [String] {
        guard case .lista(let itens) = try? LeitorJSON.ler(texto) else { return [] }
        return itens.compactMap { if case .texto(let t) = $0 { t } else { nil } }
    }
}
