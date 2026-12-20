import Foundation
import PropertyBased
import Testing
@testable import RemixCore

@Suite("Catálogo · Índice Incremental e Retrato (3.2, 4.2)")
struct CatalogoIndiceERetratoTests {
    private static func gravarCAFSintetico(em url: URL, categoria: String = "Percussion", beatCount: Int = 8,
                                           timeSig: String = "4/4", sampleRate: Double = 44_100.0) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data()
        func appendASCII(_ s: String) { data.append(contentsOf: s.utf8) }
        func appendBE64(_ v: UInt64) { var b = v.bigEndian; withUnsafeBytes(of: &b) { data.append(contentsOf: $0) } }
        func appendBE32(_ v: UInt32) { var b = v.bigEndian; withUnsafeBytes(of: &b) { data.append(contentsOf: $0) } }
        // Header CAF
        appendASCII("caff")
        data.append(contentsOf: [0, 1, 0, 0]) // version=1, flags=0
        // Chunk `desc`
        appendASCII("desc")
        appendBE64(32)
        appendBE64(sampleRate.bitPattern)
        data.append(Data(count: 24))
        // Chunk `pakt` (4s a 44100 Hz = 176400 frames => 8 tempos = 120 BPM)
        appendASCII("pakt")
        appendBE64(24)
        appendBE64(0)
        appendBE64(UInt64(Int64(sampleRate * 4.0)))
        appendBE64(0)
        // Chunk `uuid` Apple Loop
        let pares: [(String, String)] = [
            ("category", categoria), ("subcategory", "Shaker"), ("genre", "House"),
            ("beat count", "\(beatCount)"), ("time signature", timeSig),
            ("descriptors", "bright, crisp"),
        ]
        var uuidPayload = Data(IndiceAppleLoops.uuidMetadadosAppleLoop)
        var countBE = UInt32(pares.count).bigEndian
        withUnsafeBytes(of: &countBE) { uuidPayload.append(contentsOf: $0) }
        for (k, v) in pares {
            uuidPayload.append(contentsOf: k.utf8); uuidPayload.append(0)
            uuidPayload.append(contentsOf: v.utf8); uuidPayload.append(0)
        }
        appendASCII("uuid")
        appendBE64(UInt64(uuidPayload.count))
        data.append(uuidPayload)
        // Chunk `data`
        appendASCII("data")
        appendBE64(UInt64(bitPattern: Int64(-1)))
        try data.write(to: url)
    }

    @Test("Property 2: IDs estáveis e índice incremental equivalente a indexar do zero")
    func property2() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cat-prop2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let raizLoops = tmp.appendingPathComponent("AppleLoops")
        let dbIncr = tmp.appendingPathComponent("incr.sqlite")
        let dbZero = tmp.appendingPathComponent("zero.sqlite")

        try Self.gravarCAFSintetico(em: raizLoops.appendingPathComponent("PackA/Shaker 1.caf"))
        try Self.gravarCAFSintetico(em: raizLoops.appendingPathComponent("PackA/Shaker 2.caf"), beatCount: 16)
        try Data("corrompido".utf8).write(to: raizLoops.appendingPathComponent("PackA/Lixo.caf"))

        let config = FontesDeSons.ConfiguracaoDeFontes(
            raizesAppleLoops: [raizLoops],
            bancoLivre: BancoLivre(pastaBase: tmp.appendingPathComponent("SemLivre"), pastasExtrasSoundFonts: [], soundBankFallback: nil),
            fontesLigadas: [.appleLoops]
        )

        let idxIncr = try IndiceDoCatalogo(url: dbIncr)
        let r1 = try idxIncr.atualizar(fontes: config)
        #expect(r1.arquivosIgnorados == 1)
        let idsPrimeira = try idxIncr.todosRecursos().map(\.id).sorted()

        // Segunda rodada sem mudanças: tudo reaproveitado e IDs idênticos.
        let r2 = try idxIncr.atualizar(fontes: config)
        #expect(r2.arquivosLidos == 0 && r2.arquivosReaproveitados == 2)
        #expect(try idxIncr.todosRecursos().map(\.id).sorted() == idsPrimeira)

        // Cria 1, altera 1, remove 1.
        try Self.gravarCAFSintetico(em: raizLoops.appendingPathComponent("PackB/Clap 3.caf"))
        try Self.gravarCAFSintetico(em: raizLoops.appendingPathComponent("PackA/Shaker 2.caf"), categoria: "Drums", beatCount: 8)
        try FileManager.default.removeItem(at: raizLoops.appendingPathComponent("PackA/Shaker 1.caf"))

        _ = try idxIncr.atualizar(fontes: config)
        let idxZero = try IndiceDoCatalogo(url: dbZero)
        _ = try idxZero.atualizar(fontes: config)

        let recsIncr = try idxIncr.todosRecursos().sorted { $0.id < $1.id }
        let recsZero = try idxZero.todosRecursos().sorted { $0.id < $1.id }
        #expect(recsIncr == recsZero)
    }

    @Test("dedup de Apple Loops por prioridade de raiz (1.7), filtros de modo/fonte (2.5–2.7) e cancelamento (3.10)")
    func dedupFiltrosECancelamento() throws {
        let rCustom = RecursoDeSom(
            id: "loop:apple/pack/a", tipo: .loop, fonte: .appleLoops, raiz: URL(fileURLWithPath: "/custom"),
            caminhoRelativo: "Pack/a.caf", nome: "Custom", categoria: "Percussion", beatCount: 8, compassos: 2,
            bpmOriginal: 120, timeSignature: "4/4", papelPadrao: .percussao, papeisPermitidos: [.percussao], prioridadeRaiz: 0
        )
        let rSistema = RecursoDeSom(
            id: "loop:apple/pack/a", tipo: .loop, fonte: .appleLoops, raiz: URL(fileURLWithPath: "/Library"),
            caminhoRelativo: "Pack/a.caf", nome: "Sistema", categoria: "Percussion", beatCount: 8, compassos: 2,
            bpmOriginal: 120, timeSignature: "4/4", papelPadrao: .percussao, papeisPermitidos: [.percussao], prioridadeRaiz: 2
        )
        let rInst = RecursoDeSom(id: "inst:logic/piano", tipo: .inst, fonte: .logic, raiz: URL(fileURLWithPath: "/logic"), caminhoRelativo: "piano.exs", nome: "Piano")
        let rGM = RecursoDeSom(id: "gm:gm-macos/piano", tipo: .gm, fonte: .bancoLivre, fonteID: "gm-macos", raiz: URL(fileURLWithPath: "/sys"), caminhoRelativo: "gs/piano", nome: "GM Piano")

        let auto = CatalogoDeSons.filtrarRetrato(recursos: [rSistema, rCustom, rInst, rGM], modo: .automatico, fontesLigadas: Set(FonteDeSons.allCases))
        #expect(auto.porID["loop:apple/pack/a"]?.nome == "Custom")
        #expect(auto.porID["inst:logic/piano"] != nil && auto.porID["gm:gm-macos/piano"] != nil)

        let livre = CatalogoDeSons.filtrarRetrato(recursos: [rCustom, rInst, rGM], modo: .bancoLivre, fontesLigadas: Set(FonteDeSons.allCases))
        #expect(livre.porID["inst:logic/piano"] == nil && livre.porID["gm:gm-macos/piano"] != nil)

        let sintese = CatalogoDeSons.filtrarRetrato(recursos: [rCustom, rInst, rGM], modo: .sintese, fontesLigadas: Set(FonteDeSons.allCases))
        #expect(sintese.porID["inst:logic/piano"] == nil && sintese.porID["gm:gm-macos/piano"] == nil && sintese.porID["loop:apple/pack/a"] != nil)

        let semApple = CatalogoDeSons.filtrarRetrato(recursos: [rCustom, rInst], modo: .automatico, fontesLigadas: [.logic])
        #expect(semApple.porID["loop:apple/pack/a"] == nil)

        // Cancelamento não confirma transação.
        let idxMem = try IndiceDoCatalogo(url: nil)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cat-cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Self.gravarCAFSintetico(em: tmp.appendingPathComponent("a.caf"))
        let cfg = FontesDeSons.ConfiguracaoDeFontes(
            raizesAppleLoops: [tmp],
            bancoLivre: BancoLivre(pastaBase: tmp.appendingPathComponent("none"), pastasExtrasSoundFonts: [], soundBankFallback: nil),
            fontesLigadas: [.appleLoops]
        )
        #expect(throws: ErroDoIndiceDeCatalogo.cancelado) {
            try idxMem.atualizar(fontes: cfg, cancelamento: { true })
        }
        #expect(try idxMem.todosRecursos().isEmpty)
    }

    @Test("Property 6: assinatura do Retrato sensível a adição, remoção, tamanho e data")
    func property6() async {
        await propertyCheck(count: 80, input: Gen.int64(in: 100...99_999), Gen.double(in: 1_000...2_000_000)) { tam, mtime in
            let r1 = RecursoDeSom(
                id: "loop:apple/a", tipo: .loop, fonte: .appleLoops, raiz: URL(fileURLWithPath: "/r"),
                caminhoRelativo: "a.caf", nome: "A", categoria: "Percussion", beatCount: 8, compassos: 2,
                bpmOriginal: 120, timeSignature: "4/4", papelPadrao: .percussao, papeisPermitidos: [.percussao],
                tamanhoArquivo: tam, mtimeArquivo: mtime
            )
            let r2 = RecursoDeSom(
                id: "loop:apple/b", tipo: .loop, fonte: .appleLoops, raiz: URL(fileURLWithPath: "/r"),
                caminhoRelativo: "b.caf", nome: "B", categoria: "Percussion", beatCount: 8, compassos: 2,
                bpmOriginal: 120, timeSignature: "4/4", papelPadrao: .percussao, papeisPermitidos: [.percussao],
                tamanhoArquivo: tam + 1, mtimeArquivo: mtime
            )
            let base = RetratoDoCatalogo(recursos: [r1])
            let igual = RetratoDoCatalogo(recursos: [r1])
            let comMais = RetratoDoCatalogo(recursos: [r1, r2])
            let mudTam = RetratoDoCatalogo(recursos: [RecursoDeSom(
                id: r1.id, tipo: r1.tipo, fonte: r1.fonte, raiz: r1.raiz, caminhoRelativo: r1.caminhoRelativo,
                nome: r1.nome, categoria: r1.categoria, beatCount: r1.beatCount, compassos: r1.compassos,
                bpmOriginal: r1.bpmOriginal, timeSignature: r1.timeSignature, papelPadrao: r1.papelPadrao,
                papeisPermitidos: r1.papeisPermitidos, tamanhoArquivo: tam + 1, mtimeArquivo: mtime
            )])
            let mudData = RetratoDoCatalogo(recursos: [RecursoDeSom(
                id: r1.id, tipo: r1.tipo, fonte: r1.fonte, raiz: r1.raiz, caminhoRelativo: r1.caminhoRelativo,
                nome: r1.nome, categoria: r1.categoria, beatCount: r1.beatCount, compassos: r1.compassos,
                bpmOriginal: r1.bpmOriginal, timeSignature: r1.timeSignature, papelPadrao: r1.papelPadrao,
                papeisPermitidos: r1.papeisPermitidos, tamanhoArquivo: tam, mtimeArquivo: mtime + 1.0
            )])

            #expect(base.assinatura == igual.assinatura)
            #expect(base.assinatura != comMais.assinatura)
            #expect(base.assinatura != mudTam.assinatura)
            #expect(base.assinatura != mudData.assinatura)
        }
    }
}
