import Foundation
import SQLite3

private let SQLITE_TRANSIENT_CAT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Erro do Índice do Catálogo (SQLite).
public enum ErroDoIndiceDeCatalogo: Error, Sendable, Equatable, LocalizedError {
    case falhaSQLite(codigo: Int32, operacao: String, mensagem: String)
    case bancoFechado
    case cancelado

    public var errorDescription: String? {
        switch self {
        case .falhaSQLite(let c, let op, let msg): "Erro SQLite (\(c)) em \(op): \(msg)."
        case .bancoFechado: "Índice do Catálogo não inicializado."
        case .cancelado: "Indexação do Catálogo cancelada."
        }
    }
}

/// Resultado de uma varredura incremental do Índice do Catálogo.
public struct ResumoDaIndexacao: Sendable, Equatable {
    public let totalRecursos: Int
    public let arquivosLidos: Int
    public let arquivosReaproveitados: Int
    public let arquivosRemovidos: Int
    public let arquivosIgnorados: Int
    public let contagemPorFonte: [FonteDeSons: Int]

    public init(
        totalRecursos: Int,
        arquivosLidos: Int,
        arquivosReaproveitados: Int,
        arquivosRemovidos: Int,
        arquivosIgnorados: Int,
        contagemPorFonte: [FonteDeSons: Int]
    ) {
        self.totalRecursos = totalRecursos
        self.arquivosLidos = arquivosLidos
        self.arquivosReaproveitados = arquivosReaproveitados
        self.arquivosRemovidos = arquivosRemovidos
        self.arquivosIgnorados = arquivosIgnorados
        self.contagemPorFonte = contagemPorFonte
    }
}

/// Evento de progresso durante a indexação do Catálogo.
public struct ProgressoDaIndexacao: Sendable, Equatable {
    public let fracao: Double
    public let etapa: String
    public let ignorados: Int

    public init(fracao: Double, etapa: String, ignorados: Int) {
        self.fracao = fracao
        self.etapa = etapa
        self.ignorados = ignorados
    }
}

/// Índice SQLite persistido, incremental e transacional do Catálogo de Sons.
/// Espelha `BancoVetorialSQLite` (WAL, `user_version`, versão de formato, transação única).
/// Cumpre os Requisitos 3.1–3.7, 3.10 e 6.2.
public final class IndiceDoCatalogo: @unchecked Sendable {
    public static let versaoFormatoAtual = 1
    public static let versaoPerfilAtual = 1

    private let lock = NSLock()
    private var db: OpaquePointer?
    public let url: URL?
    private let caminho: String

    /// Abre o índice em disco (`url != nil`) ou em memória (`url == nil`, útil para testes).
    public init(url: URL? = GerenciadorDeCaches().arquivoIndiceCatalogo) throws {
        self.url = url
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            self.caminho = url.path
        } else {
            self.caminho = ":memory:"
        }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(caminho, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "erro ao abrir"
            if let handle { sqlite3_close(handle) }
            throw ErroDoIndiceDeCatalogo.falhaSQLite(codigo: rc, operacao: "sqlite3_open_v2", mensagem: msg)
        }
        sqlite3_busy_timeout(handle, 5000)
        self.db = handle
        try configurarSchemaLocked()
    }

    deinit {
        lock.withLock {
            if let db { sqlite3_close(db) }
            db = nil
        }
    }

    /// Verdadeiro quando o índice já concluiu ao menos uma varredura neste formato.
    public func estaInicializado() -> Bool {
        lock.withLock {
            (try? lerMetaLocked("versao_formato")) == "\(Self.versaoFormatoAtual)"
                && (try? lerMetaLocked("atualizado_em")) != nil
        }
    }

    /// Data da última indexação confirmada (global ou de uma fonte específica).
    public func ultimaIndexacao(fonte: FonteDeSons? = nil) -> Date? {
        lock.withLock {
            let chave = fonte.map { "atualizado_em_\($0.rawValue)" } ?? "atualizado_em"
            guard let texto = try? lerMetaLocked(chave), let ts = Double(texto), ts.isFinite else { return nil }
            return Date(timeIntervalSince1970: ts)
        }
    }

    /// Lê todos os recursos persistidos (sem tocar nos arquivos das fontes).
    public func todosRecursos() throws -> [RecursoDeSom] {
        try lock.withLock {
            let versao = try lerMetaLocked("versao_formato")
            if let versao, versao != "\(Self.versaoFormatoAtual)" { return [] }
            let stmt = try prepararLocked("SELECT recurso_json FROM arquivos ORDER BY caminho ASC;")
            defer { sqlite3_finalize(stmt) }
            let dec = JSONDecoder()
            var todos: [RecursoDeSom] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let jsonTexto = colunaTexto(stmt, 0)
                guard !jsonTexto.isEmpty, let data = jsonTexto.data(using: .utf8) else { continue }
                if let lista = try? dec.decode([RecursoDeSom].self, from: data) {
                    todos.append(contentsOf: lista)
                } else if let um = try? dec.decode(RecursoDeSom.self, from: data) {
                    todos.append(um)
                }
            }
            return todos
        }
    }

    /// Atualiza o índice incrementalmente: relê só arquivos novos ou com `(tamanho, mtime)` alterado (3.3),
    /// remove sumidos (3.4), pula ilegíveis contando (3.5), confirma em transação única (3.6),
    /// e interrompe sem confirmar se `cancelamento` retornar `true` (3.10).
    @discardableResult
    public func atualizar(
        fontes config: FontesDeSons.ConfiguracaoDeFontes,
        progresso: (@Sendable (ProgressoDaIndexacao) -> Void)? = nil,
        cancelamento: (@Sendable () -> Bool)? = nil
    ) throws -> ResumoDaIndexacao {
        func verificarCancelamento() throws {
            if Task.isCancelled || (cancelamento?() == true) {
                throw ErroDoIndiceDeCatalogo.cancelado
            }
        }

        try verificarCancelamento()

        // Lê estado anterior dentro do lock e solta o lock durante I/O das fontes.
        let (versaoAnterior, anteriores): (String?, [String: (tamanho: Int64, mtime: Double, recursos: [RecursoDeSom])]) = try lock.withLock {
            let versao = try lerMetaLocked("versao_formato")
            if versao != "\(Self.versaoFormatoAtual)" {
                return (versao, [:])
            }
            let stmt = try prepararLocked("SELECT caminho, tamanho, mtime, recurso_json FROM arquivos;")
            defer { sqlite3_finalize(stmt) }
            let dec = JSONDecoder()
            var mapa: [String: (Int64, Double, [RecursoDeSom])] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let cam = colunaTexto(stmt, 0)
                let tam = sqlite3_column_int64(stmt, 1)
                let mtime = sqlite3_column_double(stmt, 2)
                let jsonStr = colunaTexto(stmt, 3)
                guard let data = jsonStr.data(using: .utf8),
                      let recs = try? dec.decode([RecursoDeSom].self, from: data) else { continue }
                mapa[cam] = (tam, mtime, recs)
            }
            return (versao, mapa)
        }

        progresso?(ProgressoDaIndexacao(fracao: 0.05, etapa: "Descobrindo arquivos de som", ignorados: 0))
        let descobertos = FontesDeSons.descobrirArquivos(config: config)
        try verificarCancelamento()

        var brutosPorChave: [String: (fonte: String, tamanho: Int64, mtime: Double, itens: [RecursoDeSomBruto])] = [:]
        var lidos = 0
        var reaproveitados = 0
        var ignorados = 0
        let totalArqs = max(1, descobertos.count)

        for (idx, arq) in descobertos.enumerated() {
            try verificarCancelamento()
            let chave = arq.chaveNoIndice
            if let salvo = anteriores[chave],
               salvo.tamanho == arq.tamanho,
               abs(salvo.mtime - arq.mtime) < 1e-6,
               !salvo.recursos.isEmpty {
                brutosPorChave[chave] = (arq.fonte.rawValue, arq.tamanho, arq.mtime, salvo.recursos.map(Self.paraBruto))
                reaproveitados += 1
            } else {
                do {
                    let itens = try FontesDeSons.lerRecursos(de: arq)
                    brutosPorChave[chave] = (arq.fonte.rawValue, arq.tamanho, arq.mtime, itens)
                    lidos += 1
                } catch {
                    ignorados += 1
                }
            }
            if idx % 50 == 0 || idx == descobertos.count - 1 {
                let frac = 0.05 + 0.80 * (Double(idx + 1) / Double(totalArqs))
                progresso?(ProgressoDaIndexacao(fracao: frac, etapa: "Indexando sons (\(idx + 1)/\(descobertos.count))", ignorados: ignorados))
            }
        }

        try verificarCancelamento()
        // Kits são diretórios agregados leves.
        let kits = FontesDeSons.varrerKits(config: config)
        for kit in kits {
            brutosPorChave[kit.chaveNoIndice] = (kit.fonte.rawValue, kit.tamanhoArquivo, kit.mtimeArquivo, [kit])
        }

        // Atribui IDs determinísticos resolvendo colisões por extensão dentro do mesmo (tipo, fonteID, pasta).
        let recursosPorChave = Self.resolverIDs(brutosPorChave: brutosPorChave)
        let removidos = Set(anteriores.keys).subtracting(recursosPorChave.keys).count

        try verificarCancelamento()

        // Persiste tudo em uma única transação (Requisito 3.6).
        let agora = Date().timeIntervalSince1970
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]

        var contagemPorFonte: [FonteDeSons: Int] = [:]
        var totalRecursos = 0
        for entrada in recursosPorChave.values {
            for r in entrada.recursos {
                contagemPorFonte[r.fonte, default: 0] += 1
                totalRecursos += 1
            }
        }

        try lock.withLock {
            try executarLocked("BEGIN IMMEDIATE TRANSACTION;")
            do {
                if versaoAnterior != "\(Self.versaoFormatoAtual)" {
                    try executarLocked("DELETE FROM arquivos;")
                }
                let delStmt = try prepararLocked("DELETE FROM arquivos WHERE caminho = ?1;")
                defer { sqlite3_finalize(delStmt) }
                for antigo in anteriores.keys where recursosPorChave[antigo] == nil {
                    sqlite3_reset(delStmt)
                    sqlite3_clear_bindings(delStmt)
                    sqlite3_bind_text(delStmt, 1, antigo, -1, SQLITE_TRANSIENT_CAT)
                    try verificarStepDoneLocked(delStmt, operacao: "DELETE arquivos")
                }

                let upStmt = try prepararLocked("""
                    INSERT OR REPLACE INTO arquivos (caminho, fonte, tamanho, mtime, id_recurso, recurso_json)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6);
                    """)
                defer { sqlite3_finalize(upStmt) }

                for (chave, entry) in recursosPorChave.sorted(by: { $0.key < $1.key }) {
                    // Se o arquivo não mudou nem teve colisão alterada, ainda assim gravamos rápido apenas os novos/alterados ou se versão mudou.
                    if versaoAnterior == "\(Self.versaoFormatoAtual)",
                       let old = anteriores[chave],
                       old.tamanho == entry.tamanho,
                       abs(old.mtime - entry.mtime) < 1e-6,
                       old.recursos == entry.recursos {
                        continue
                    }
                    let data = try enc.encode(entry.recursos)
                    let jsonStr = String(decoding: data, as: UTF8.self)
                    let primeiroID = entry.recursos.first?.id ?? ""

                    sqlite3_reset(upStmt)
                    sqlite3_clear_bindings(upStmt)
                    sqlite3_bind_text(upStmt, 1, chave, -1, SQLITE_TRANSIENT_CAT)
                    sqlite3_bind_text(upStmt, 2, entry.fonte, -1, SQLITE_TRANSIENT_CAT)
                    sqlite3_bind_int64(upStmt, 3, entry.tamanho)
                    sqlite3_bind_double(upStmt, 4, entry.mtime)
                    sqlite3_bind_text(upStmt, 5, primeiroID, -1, SQLITE_TRANSIENT_CAT)
                    sqlite3_bind_text(upStmt, 6, jsonStr, -1, SQLITE_TRANSIENT_CAT)
                    try verificarStepDoneLocked(upStmt, operacao: "INSERT arquivos")
                }

                try verificarCancelamento()

                try gravarMetaLocked("versao_formato", "\(Self.versaoFormatoAtual)")
                try gravarMetaLocked("versao_perfil", "\(Self.versaoPerfilAtual)")
                try gravarMetaLocked("atualizado_em", String(agora))
                try gravarMetaLocked("ignorados_ultima", "\(ignorados)")
                for fonte in config.fontesLigadas {
                    try gravarMetaLocked("atualizado_em_\(fonte.rawValue)", String(agora))
                    try gravarMetaLocked("total_\(fonte.rawValue)", "\(contagemPorFonte[fonte, default: 0])")
                }

                try executarLocked("COMMIT;")
            } catch {
                try? executarLocked("ROLLBACK;")
                throw error
            }
        }

        progresso?(ProgressoDaIndexacao(fracao: 1.0, etapa: "Catálogo atualizado", ignorados: ignorados))
        return ResumoDaIndexacao(
            totalRecursos: totalRecursos,
            arquivosLidos: lidos,
            arquivosReaproveitados: reaproveitados,
            arquivosRemovidos: removidos,
            arquivosIgnorados: ignorados,
            contagemPorFonte: contagemPorFonte
        )
    }

    // MARK: Cache de Perfil Harmônico (Requisito 6.2, Property 7)

    public func lerPerfil(chaveArquivo: String, versao: Int = IndiceDoCatalogo.versaoPerfilAtual) throws -> [[Double]]? {
        try lock.withLock {
            let stmt = try prepararLocked("SELECT versao, croma FROM perfis WHERE chave_arquivo = ?1;")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, chaveArquivo, -1, SQLITE_TRANSIENT_CAT)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            let versaoSalva = Int(sqlite3_column_int64(stmt, 0))
            guard versaoSalva == versao else { return nil }
            let nBytes = Int(sqlite3_column_bytes(stmt, 1))
            guard nBytes >= 4, let ptr = sqlite3_column_blob(stmt, 1) else { return nil }
            let data = Data(bytes: ptr, count: nBytes)
            return Self.decodificarCroma(data)
        }
    }

    public func gravarPerfil(chaveArquivo: String, croma: [[Double]], versao: Int = IndiceDoCatalogo.versaoPerfilAtual) throws {
        let blob = Self.codificarCroma(croma)
        try lock.withLock {
            let stmt = try prepararLocked("INSERT OR REPLACE INTO perfis (chave_arquivo, versao, croma) VALUES (?1, ?2, ?3);")
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, chaveArquivo, -1, SQLITE_TRANSIENT_CAT)
            sqlite3_bind_int64(stmt, 2, Int64(versao))
            _ = blob.withUnsafeBytes { raw in
                sqlite3_bind_blob(stmt, 3, raw.baseAddress, Int32(raw.count), SQLITE_TRANSIENT_CAT)
            }
            try verificarStepDoneLocked(stmt, operacao: "INSERT perfis")
        }
    }

    // MARK: Resolução de IDs determinísticos (Requisitos 1.2, 1.4, 1.5, 1.6)

    static func resolverIDs(
        brutosPorChave: [String: (fonte: String, tamanho: Int64, mtime: Double, itens: [RecursoDeSomBruto])]
    ) -> [String: (fonte: String, tamanho: Int64, mtime: Double, recursos: [RecursoDeSom])] {
        // Agrupa caminhos por (tipo, fonteID, prioridadeRaiz) para detectar colisões por extensão na mesma pasta/raiz.
        struct GrupoChave: Hashable {
            let tipo: TipoDeRecurso
            let fonteID: String
            let raizPath: String
        }
        var caminhosPorGrupo: [GrupoChave: [String]] = [:]
        for entry in brutosPorChave.values {
            for b in entry.itens {
                let g = GrupoChave(tipo: b.tipo, fonteID: b.fonteID, raizPath: b.raiz.standardizedFileURL.path)
                caminhosPorGrupo[g, default: []].append(b.caminhoRelativo)
            }
        }
        var colisoesPorGrupo: [GrupoChave: Set<String>] = [:]
        for (g, caminhos) in caminhosPorGrupo {
            colisoesPorGrupo[g] = FormadorDeID.detectarColisoes(em: caminhos)
        }

        var resultado: [String: (fonte: String, tamanho: Int64, mtime: Double, recursos: [RecursoDeSom])] = [:]
        for (chave, entry) in brutosPorChave {
            let convertidos = entry.itens.map { b -> RecursoDeSom in
                let g = GrupoChave(tipo: b.tipo, fonteID: b.fonteID, raizPath: b.raiz.standardizedFileURL.path)
                let colisoes = colisoesPorGrupo[g] ?? []
                let id = FormadorDeID.id(tipo: b.tipo, fonte: b.fonteID, caminhoRelativo: b.caminhoRelativo, colisoes: colisoes)
                return b.comID(id)
            }
            resultado[chave] = (entry.fonte, entry.tamanho, entry.mtime, convertidos)
        }
        return resultado
    }

    private static func paraBruto(_ r: RecursoDeSom) -> RecursoDeSomBruto {
        RecursoDeSomBruto(
            tipo: r.tipo, fonte: r.fonte, fonteID: r.fonteID, raiz: r.raiz,
            caminhoRelativo: r.caminhoRelativo, nome: r.nome, pacote: r.pacote,
            categoria: r.categoria, subcategoria: r.subcategoria, genero: r.genero,
            descritores: r.descritores, beatCount: r.beatCount, compassos: r.compassos,
            bpmOriginal: r.bpmOriginal, tonica: r.tonica, modo: r.modo,
            timeSignature: r.timeSignature, papelPadrao: r.papelPadrao,
            papeisPermitidos: r.papeisPermitidos, program: r.program,
            bankMSB: r.bankMSB, bankLSB: r.bankLSB, slotsDeBateria: r.slotsDeBateria,
            ganhoCalibracaoDB: r.ganhoCalibracaoDB, tamanhoArquivo: r.tamanhoArquivo,
            mtimeArquivo: r.mtimeArquivo, prioridadeRaiz: r.prioridadeRaiz
        )
    }

    // MARK: Serialização do BLOB de croma

    static func codificarCroma(_ croma: [[Double]]) -> Data {
        var data = Data()
        var count = UInt32(croma.count).littleEndian
        withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
        for compasso in croma {
            var vetor = compasso
            if vetor.count != 12 {
                var ajustado = [Double](repeating: 0, count: 12)
                for i in 0..<min(12, vetor.count) { ajustado[i] = vetor[i] }
                vetor = ajustado
            }
            for x in vetor {
                var bits = x.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
            }
        }
        return data
    }

    static func decodificarCroma(_ data: Data) -> [[Double]]? {
        guard data.count >= 4 else { return nil }
        let nCompassos = data.withUnsafeBytes { raw -> Int in
            let v = raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            return Int(UInt32(littleEndian: v))
        }
        let esperado = 4 + nCompassos * 12 * MemoryLayout<UInt64>.size
        guard data.count == esperado else { return nil }
        return data.withUnsafeBytes { raw -> [[Double]] in
            var saida: [[Double]] = []
            saida.reserveCapacity(nCompassos)
            var offset = 4
            for _ in 0..<nCompassos {
                var v: [Double] = []
                v.reserveCapacity(12)
                for _ in 0..<12 {
                    let bits = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
                    v.append(Double(bitPattern: bits))
                    offset += 8
                }
                saida.append(v)
            }
            return saida
        }
    }

    // MARK: Internals SQLite

    private func configurarSchemaLocked() throws {
        if caminho != ":memory:" {
            try executarLocked("PRAGMA journal_mode=WAL;")
            try executarLocked("PRAGMA synchronous=NORMAL;")
        }
        guard try lerInteiroLocked("PRAGMA user_version;") != Self.versaoFormatoAtual else {
            try criarTabelasLocked()
            return
        }
        try executarLocked("BEGIN IMMEDIATE TRANSACTION;")
        do {
            try executarLocked("""
                DROP TABLE IF EXISTS perfis;
                DROP TABLE IF EXISTS arquivos;
                DROP TABLE IF EXISTS meta;
                """)
            try criarTabelasLocked()
            try executarLocked("PRAGMA user_version = \(Self.versaoFormatoAtual);")
            try executarLocked("COMMIT;")
        } catch {
            try? executarLocked("ROLLBACK;")
            throw error
        }
    }

    private func criarTabelasLocked() throws {
        try executarLocked("""
            CREATE TABLE IF NOT EXISTS meta (
                chave TEXT PRIMARY KEY,
                valor TEXT
            );
            CREATE TABLE IF NOT EXISTS arquivos (
                caminho TEXT PRIMARY KEY,
                fonte TEXT,
                tamanho INTEGER,
                mtime REAL,
                id_recurso TEXT,
                recurso_json TEXT
            );
            CREATE TABLE IF NOT EXISTS perfis (
                chave_arquivo TEXT PRIMARY KEY,
                versao INTEGER,
                croma BLOB
            );
            """)
    }

    private func lerMetaLocked(_ chave: String) throws -> String? {
        let stmt = try prepararLocked("SELECT valor FROM meta WHERE chave = ?1;")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, chave, -1, SQLITE_TRANSIENT_CAT)
        if sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) {
            return String(cString: ptr)
        }
        return nil
    }

    private func gravarMetaLocked(_ chave: String, _ valor: String) throws {
        let stmt = try prepararLocked("INSERT OR REPLACE INTO meta (chave, valor) VALUES (?1, ?2);")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, chave, -1, SQLITE_TRANSIENT_CAT)
        sqlite3_bind_text(stmt, 2, valor, -1, SQLITE_TRANSIENT_CAT)
        try verificarStepDoneLocked(stmt, operacao: "INSERT meta")
    }

    private func lerInteiroLocked(_ sql: String) throws -> Int {
        let stmt = try prepararLocked(sql)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func executarLocked(_ sql: String) throws {
        guard let db else { throw ErroDoIndiceDeCatalogo.bancoFechado }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if let errMsg { sqlite3_free(errMsg) }
            throw ErroDoIndiceDeCatalogo.falhaSQLite(codigo: rc, operacao: String(sql.prefix(48)), mensagem: msg)
        }
    }

    private func prepararLocked(_ sql: String) throws -> OpaquePointer {
        guard let db else { throw ErroDoIndiceDeCatalogo.bancoFechado }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw ErroDoIndiceDeCatalogo.falhaSQLite(codigo: rc, operacao: "sqlite3_prepare_v2", mensagem: String(cString: sqlite3_errmsg(db)))
        }
        return stmt
    }

    private func verificarStepDoneLocked(_ stmt: OpaquePointer, operacao: String) throws {
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "erro desconhecido"
            throw ErroDoIndiceDeCatalogo.falhaSQLite(codigo: rc, operacao: operacao, mensagem: msg)
        }
    }

    private func colunaTexto(_ stmt: OpaquePointer, _ idx: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: ptr)
    }
}
