import Foundation
import PropertyBased
import Testing
@testable import RemixCore

@Suite("Catálogo · FormadorDeID (1.2, 1.3)")
struct CatalogoIDTests {
    @Test("exemplos de normalização, prefixo por fonte, colisão por extensão e teto de 96")
    func exemplos() {
        let id1 = FormadorDeID.id(tipo: .loop, fonte: "apple", caminhoRelativo: "Cory Wong/Bounty Hunter Verse Drums.caf")
        #expect(id1 == "loop:apple/cory-wong/bounty-hunter-verse-drums")

        let idAcento = FormadorDeID.id(tipo: .loop, fonte: "apple", caminhoRelativo: "Café & Pão/Batidão__01.WAV")
        #expect(idAcento == "loop:apple/cafe-pao/batidao-01")

        let colisoes = FormadorDeID.detectarColisoes(em: ["Pasta/Meu Loop.wav", "Pasta/Meu Loop.caf"])
        let c1 = FormadorDeID.id(tipo: .loop, fonte: "apple", caminhoRelativo: "Pasta/Meu Loop.wav", colisoes: colisoes)
        let c2 = FormadorDeID.id(tipo: .loop, fonte: "apple", caminhoRelativo: "Pasta/Meu Loop.caf", colisoes: colisoes)
        #expect(c1 != c2)
        #expect(c1.hasSuffix("-wav") && c2.hasSuffix("-caf"))

        let longo = String(repeating: "abcde-", count: 25) + "loop.caf"
        let idLongo = FormadorDeID.id(tipo: .loop, fonte: "apple", caminhoRelativo: longo)
        #expect(idLongo.count <= 96)
        #expect(idLongo.wholeMatch(of: /.*-[0-9a-f]{6}/) != nil)

        let pasta = URL(fileURLWithPath: "/tmp/Meus Loops Épicos")
        let fid = FormadorDeID.fonteIDUsuario(pasta: pasta)
        #expect(fid.hasPrefix("usuario-meus-loops-epicos-"))
        #expect(fid.wholeMatch(of: /usuario-[a-z0-9-]+-[0-9a-f]{4}/) != nil)
    }

    @Test("Property 1: ID bem-formado e com teto de 96 caracteres")
    func property1() async {
        let tipos = TipoDeRecurso.allCases
        let fontes = ["apple", "logic", "livre", "gm-macos", "usuario-meus-loops-1a2b"]
        let fragmentos = ["Café", "Drums_01", "ÁÉÍÓÚ", "foo  bar", "###", "Synth--Pad", "sub/dir", "longo-nome-muito-grande-mesmo", "A", "99"]
        let extensoes = [".caf", ".wav", ".aif", ".aiff", ".exs", ""]
        await propertyCheck(count: 150, input: Gen.int(in: 0...3), Gen.int(in: 0...4), Gen.uint64(in: 0...10_000_000)) { idxTipo, idxFonte, semente in
            var st = semente &* 2_862_933_555_777_941_757 &+ 3_037_000_493
            func next() -> UInt64 { st = st &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return st >> 11 }
            let n = 1 + Int(next() % 8)
            var partes: [String] = []
            for _ in 0..<n { partes.append(fragmentos[Int(next() % UInt64(fragmentos.count))]) }
            let ext = extensoes[Int(next() % UInt64(extensoes.count))]
            let caminho = partes.joined(separator: "/") + ext
            let tipo = tipos[idxTipo % tipos.count]
            let fonte = fontes[idxFonte]
            let prefixo = "\(tipo.rawValue):\(fonte)/"
            let base = FormadorDeID.caminhoBaseNormalizado(caminho)
            let estouraria = (prefixo + base).count > 96
            let id = FormadorDeID.id(tipo: tipo, fonte: fonte, caminhoRelativo: caminho)

            #expect(id.hasPrefix(prefixo), "prefixo ausente em \(id)")
            #expect(id.count <= 96, "ID excedeu 96: \(id.count) (\(id))")
            #expect(!id.contains("--"), "ID contém '--': \(id)")
            #expect(!id.hasSuffix("/"), "ID termina em '/': \(id)")
            #expect(id.wholeMatch(of: /[a-z0-9:\/-]+/) != nil, "caracteres inválidos em \(id)")
            if estouraria {
                #expect(id.wholeMatch(of: /.*-[0-9a-f]{6}/) != nil, "ID cortado sem -<6 hex>: \(id)")
            }
        }
    }
}
