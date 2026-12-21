import Foundation
import PropertyBased
import Testing
@testable import RemixCore

@Suite("Catálogo · Perfil Harmônico (5.3–5.6)")
struct CatalogoPerfilHarmonicoTests {
    @Test("A janela de Hann preserva silêncio e destaca Lá em trechos curtos e longos", arguments: [7, 256, 512, 8192])
    func cromaDaJanela(amostras: Int) throws {
        let taxa = 5512.5
        let audio = try AudioNativo.construir(canais: 1, amostras: 2 * amostras, taxa: taxa) { _, buffer in
            for i in buffer.indices {
                buffer[i] = i < amostras ? 0 : Float(sin(2 * .pi * 440 * Double(i) / taxa))
            }
        }
        let perfil = PerfilHarmonico.cromaPorCompasso(audio: audio, compassos: 2)
        #expect(perfil[0] == Array(repeating: 0.0, count: 12))
        if amostras < 8 {
            #expect(perfil[1] == perfil[0])
        } else {
            #expect(abs(perfil[1].reduce(0, +) - 1) < 1e-12)
            #expect(perfil[1].max() == perfil[1][9])
        }
    }

    @Test("Property 7: Perfil Harmônico ida e volta no SQLite e chave muda com versão")
    func property7() async throws {
        let idx = try IndiceDoCatalogo(url: nil)
        await propertyCheck(count: 60, input: Gen.int(in: 1...4), Gen.uint64(in: 1...999_999)) { nBars, seed in
            var st = seed &* 6_364_136_223_846_793_005 &+ 1
            var perfil: [[Double]] = []
            for _ in 0..<nBars {
                var row = (0..<12).map { _ -> Double in st = st &* 1_103_515_245 &+ 12_345; return Double((st >> 16) % 100) }
                let s = max(1e-9, row.reduce(0, +))
                row = row.map { $0 / s }
                perfil.append(row)
            }
            let chave = "loop:apple/t|\(seed)|1000"
            try? idx.gravarPerfil(chaveArquivo: chave, croma: perfil, versao: 1)
            let lido = try? idx.lerPerfil(chaveArquivo: chave, versao: 1)
            #expect(lido == perfil)
            let outraVersao = try? idx.lerPerfil(chaveArquivo: chave, versao: 2)
            #expect(outraVersao == nil)
        }
    }

    @Test("Property 8: compatibilidade em [0,1], croma no acorde dá 1 e alinhamento k mod nLoop")
    func property8() async {
        // Croma concentrado nas notas do acorde de cada compasso dá 1.0
        var cDo = [Double](repeating: 0, count: 12); cDo[0] = 0.5; cDo[4] = 0.25; cDo[7] = 0.25
        var cLa = [Double](repeating: 0, count: 12); cLa[9] = 0.5; cLa[0] = 0.25; cLa[4] = 0.25
        let acordes = [Acorde(tonica: 0, qualidade: .maior), Acorde(tonica: 9, qualidade: .menor), Acorde(tonica: 0, qualidade: .maior), Acorde(tonica: 9, qualidade: .menor)]
        #expect(abs(PerfilHarmonico.compatibilidade(perfil: [cDo, cLa], acordesPorCompasso: acordes) - 1.0) < 1e-12)

        await propertyCheck(count: 100, input: Gen.int(in: 1...4), Gen.int(in: 0...11), Gen.bool()) { nLoop, tonica, menor in
            let perfil = (0..<nLoop).map { k -> [Double] in
                var v = [Double](repeating: 0, count: 12)
                v[(tonica + k) % 12] = 1.0
                return v
            }
            let acs = (0..<(nLoop * 2)).map { _ in Acorde(tonica: tonica, qualidade: menor ? .menor : .maior) }
            let compat = PerfilHarmonico.compatibilidade(perfil: perfil, acordesPorCompasso: acs)
            #expect(compat >= 0.0 && compat <= 1.0)
        }
    }

    @Test("Property 9: melhorTransposicao é o argmax em [-4, 4] com desempate correto")
    func property9() async {
        await propertyCheck(count: 80, input: Gen.int(in: 0...11), Gen.int(in: 0...11), Gen.bool()) { tonLoop, tonAc, menor in
            var c = [Double](repeating: 0, count: 12)
            c[tonLoop] = 0.5
            c[(tonLoop + (menor ? 3 : 4)) % 12] = 0.3
            c[(tonLoop + 7) % 12] = 0.2
            let acs = [[Acorde(tonica: tonAc, qualidade: menor ? .menor : .maior)]]
            let obtido = PerfilHarmonico.melhorTransposicao(perfil: [c], acordesPorSecao: acs, papel: .harmonico)
            #expect((-4...4).contains(obtido.shift))

            // Verifica contra força bruta.
            for s in -4...4 {
                let comp = PerfilHarmonico.compatibilidade(perfil: PerfilHarmonico.transporPerfil([c], semitons: s), acordesPorCompasso: acs[0])
                #expect(obtido.compat + 1e-12 >= comp)
                if abs(comp - obtido.compat) <= 1e-12 {
                    #expect(abs(obtido.shift) < abs(s) || (abs(obtido.shift) == abs(s) && obtido.shift <= s))
                }
            }
            // Percussão sempre transposição 0.
            let perc = PerfilHarmonico.melhorTransposicao(perfil: [c], acordesPorSecao: acs, papel: .percussao)
            #expect(perc.shift == 0)
        }
    }

    @Test("Property 10: compatibilidade sem acorde usa Pearson×Krumhansl em [0, 1]")
    func property10() async {
        await propertyCheck(count: 80, input: Gen.int(in: 0...11), Gen.bool()) { tonica, menor in
            let tom = Tonalidade(tonica: tonica, modo: menor ? .menor : .maior)
            let krum = PerfilHarmonico.perfilKrumhansl(para: tom)
            let c = PerfilHarmonico.compatibilidade(perfil: [krum], acordesPorCompasso: [Acorde(tonica: -1, qualidade: .indefinida)], tomEfetivo: tom)
            #expect(abs(c - 1.0) < 1e-9)
            #expect(c >= 0.0 && c <= 1.0)

            let tomEstimado = PerfilHarmonico.estimarTom(perfil: [krum])
            #expect(tomEstimado == tom)
        }
    }
}
