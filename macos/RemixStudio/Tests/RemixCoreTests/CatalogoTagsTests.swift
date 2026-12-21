import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Requisito 21 (tags livres), Properties 24 a 26: tags e consulta só reordenam, o casamento de tags, o palpite do kit e as facetas.

@Suite("Catálogo · tags livres no Ranqueador (21)")
struct CatalogoTagsTests {
    private static let raiz = URL(fileURLWithPath: "/tmp")

    private static func loop(_ id: String, nome: String, genero: String = "", categoria: String = "Percussion", subcategoria: String = "Shaker",
                             descritores: [String] = [], pacote: String = "", bpm: Double = 124, papel: PapelDoLoop = .percussao) -> RecursoDeSom {
        RecursoDeSom(id: id, tipo: .loop, fonte: .appleLoops, raiz: raiz, caminhoRelativo: "\(id).caf", nome: nome, pacote: pacote,
                     categoria: categoria, subcategoria: subcategoria, genero: genero, descritores: descritores,
                     beatCount: 8, compassos: 2, bpmOriginal: bpm, timeSignature: "4/4", papelPadrao: papel, papeisPermitidos: [papel])
    }

    private static func retrato() -> RetratoDoCatalogo {
        RetratoDoCatalogo(recursos: [
            loop("loop:apple/a", nome: "Driving Fast Shaker", genero: "House", descritores: ["Processed", "Grooving"], pacote: "Backlight Bounce", bpm: 128),
            loop("loop:apple/b", nome: "Dark Conga", genero: "Hip Hop", subcategoria: "Conga", descritores: ["Dark", "Dry"], pacote: "Step Sequencer"),
            loop("loop:apple/c", nome: "Bass House Top", genero: "Bass House", subcategoria: "Hi-hat", descritores: ["Intense"], pacote: "Chromium Fray"),
            loop("loop:apple/d", nome: "Funk Tambourine", genero: "Funk", subcategoria: "Tambourine", descritores: ["Acoustic", "Relaxed", "Fill"],
                 pacote: "Cory Wong", bpm: 112),
            loop("loop:apple/e", nome: "Slow Shaker", genero: "House", bpm: 70),
            loop("loop:apple/f", nome: "Piano Chords", genero: "House", categoria: "Keyboards", subcategoria: "Piano", descritores: ["Melodic"], papel: .harmonico),
        ])
    }

    /// Palavras que casam, que não casam e em português, para combinar à vontade.
    private static let vocabulario = ["dark", "Dry", "house", "Hi-hat", "escuro", "seco", "chimbal", "tamborzão", "baile", "conga", "shaker", "Fill",
                                      "Cory Wong", "xyz", "percussão"]

    private static func escolher(_ mascara: Int) -> [String] {
        vocabulario.indices.filter { mascara & (1 << $0) != 0 }.map { vocabulario[$0] }
    }

    @Test("Property 24: tags e consulta nunca tiram resultado")
    func property24() async {
        let retrato = Self.retrato()
        let semNada = RanqueadorDeSons.buscar(ConsultaDeSons(tipo: .loop, papel: .percussao, bpmAlvo: 124, limite: 0), no: retrato).map(\.recurso.id)
        #expect(Set(semNada) == ["loop:apple/a", "loop:apple/b", "loop:apple/c", "loop:apple/d"])
        let teto = (1 << Self.vocabulario.count) - 1
        await propertyCheck(count: 80, input: Gen.int(in: 0...teto), Gen.int(in: 0...teto)) { mascaraTags, mascaraTermos in
            let tags = Array(Self.escolher(mascaraTags).prefix(8))
            let termos = Self.escolher(mascaraTermos)
            let c = ConsultaDeSons(tipo: .loop, papel: .percussao, termos: termos, tags: tags, bpmAlvo: 124, limite: 0)
            let ids = RanqueadorDeSons.buscar(c, no: retrato).map(\.recurso.id)
            #expect(Set(ids) == Set(semNada), "tags \(tags), termos \(termos)")
            #expect(RanqueadorDeSons.candidatos(c, no: retrato).map(\.id).sorted() == semNada.sorted())
        }
    }

    @Test("Property 25: casar uma tag pedida nunca piora a posição")
    func property25() async {
        let tags = ["Dark", "Dry", "Intense", "Relaxed", "Fill", "Cheerful", "Clean", "Distorted"]
        await propertyCheck(count: 40, input: Gen.int(in: 0...(tags.count - 1)), Gen.double(in: 100...150)) { i, bpm in
            let tag = tags[i]
            // dois sons iguais, menos a tag; o que tem a tag tem o maior ID, para o desempate por ID não ajudar
            let sem = Self.loop("loop:apple/a-sem", nome: "Loop", genero: "House", bpm: bpm)
            let com = Self.loop("loop:apple/z-com", nome: "Loop", genero: "House", descritores: [tag], bpm: bpm)
            let pedida = tag.lowercased()
            let r = RanqueadorDeSons.buscar(ConsultaDeSons(tipo: .loop, papel: .percussao, tags: [pedida], bpmAlvo: 124, limite: 0),
                                            no: RetratoDoCatalogo(recursos: [sem, com]))
            #expect(r.map(\.recurso.id) == ["loop:apple/z-com", "loop:apple/a-sem"])
            #expect(r.first?.casou == [pedida])
            #expect(r.last?.casou == [])
            let diferenca = (r.first?.pontuacao ?? 0) - (r.last?.pontuacao ?? 0)
            #expect(abs(diferenca - TagsDeSom.pontosTagExata) < 1e-9)
        }
    }

    @Test("tag casa sem maiúsculas, acentos e plural, por palavra inteira, e com o português comum")
    func casamento() {
        let r = Self.loop("loop:apple/x", nome: "X", genero: "Bass House", categoria: "Drums", subcategoria: "Hi-hat", descritores: ["Dark", "Dry"],
                          pacote: "Cory Wong")
        let exata = TagsDeSom.pontosTagExata, porPalavra = TagsDeSom.pontosTagPorPalavra
        for pedida in ["dark", "DARK", "bass house", "drum", "hi-hat", "Hi Hat", "cory wong", "escuro", "seco", "chimbal", "bateria"] {
            #expect(TagsDeSom.pontos(pedida: pedida, recurso: r) == exata, "\(pedida)")
        }
        for pedida in ["house", "hat", "wong"] {
            #expect(TagsDeSom.pontos(pedida: pedida, recurso: r) == porPalavra, "\(pedida)")
        }
        for pedida in ["dar", "tamborzão", "baile", "", "   "] {
            #expect(TagsDeSom.pontos(pedida: pedida, recurso: r) == 0, "\(pedida)")
        }
        #expect(TagsDeSom.doRecurso(r) == ["Bass House", "Drums", "Hi-hat", "Dark", "Dry", "Cory Wong"])
        let repetidas = Self.loop("loop:apple/y", nome: "Y", genero: "Percussion", categoria: "Percussion", subcategoria: "", descritores: ["Dry", "dry"])
        #expect(TagsDeSom.doRecurso(repetidas) == ["Percussion", "Dry"])
    }

    @Test("consulta casa no nome e nas tags, em português comum, e diz o que casou")
    func consultaPontuaSemFiltrar() {
        let retrato = Self.retrato()
        let r = RanqueadorDeSons.buscar(ConsultaDeSons(tipo: .loop, papel: .percussao, termos: ["conga", "escuro", "baile"], bpmAlvo: 124, limite: 0),
                                        no: retrato)
        #expect(r.count == 4)
        #expect(r.first?.recurso.id == "loop:apple/b")
        #expect(r.first?.casou == ["conga", "escuro"])
    }

    @Test("com tags pedidas, o palpite de gênero do kit não conta")
    func tagsDesligamOPalpiteDoKit() throws {
        let house = Self.loop("loop:apple/a-house", nome: "Loop A", genero: "House")
        let hipHop = Self.loop("loop:apple/b-hiphop", nome: "Loop B", genero: "Hip Hop")
        let retrato = RetratoDoCatalogo(recursos: [house, hipHop])
        let semTags = RanqueadorDeSons.buscar(ConsultaDeSons(tipo: .loop, papel: .percussao, bpmAlvo: 124, kit: .house, limite: 0), no: retrato)
        #expect(semTags.map(\.recurso.id) == ["loop:apple/a-house", "loop:apple/b-hiphop"])
        let comTags = RanqueadorDeSons.buscar(ConsultaDeSons(tipo: .loop, papel: .percussao, tags: ["Hip Hop"], bpmAlvo: 124, kit: .house, limite: 0),
                                              no: retrato)
        #expect(comTags.map(\.recurso.id) == ["loop:apple/b-hiphop", "loop:apple/a-house"])
        let houseSemTags = try #require(semTags.first { $0.recurso.id == "loop:apple/a-house" })
        let houseComTags = try #require(comTags.first { $0.recurso.id == "loop:apple/a-house" })
        #expect(abs(houseSemTags.pontuacao - houseComTags.pontuacao - 15) < 1e-9)
    }

    @Test("gênero com a palavra house ganha a nota do kit house")
    func familiaHouse() {
        for genero in ["House", "Tech House", "Bass House", "Electro House"] {
            #expect(RanqueadorDeSons.scoreGenero(genero, kit: "house") == 15, "\(genero)")
        }
        #expect(RanqueadorDeSons.scoreGenero("Houseparty", kit: "house") == 0)
        #expect(RanqueadorDeSons.scoreGenero("Electronic/Dance", kit: "house") == 10)
        #expect(RanqueadorDeSons.scoreGenero("Funk", kit: "house") == 5)
        #expect(RanqueadorDeSons.scoreGenero("Hip Hop", kit: "house") == 0)
    }

    @Test("Property 26: tags_disponiveis contam os candidatos, por contagem e nome, com teto por faceta")
    func property26() async {
        let generos = ["House", "Funk", "Hip Hop", "Techno"]
        let descritores = ["Dark", "Dry", "Intense", "Relaxed", "Fill"]
        await propertyCheck(count: 40, input: Gen.int(in: 1...40)) { n in
            let recursos = (0..<n).map { i in
                Self.loop(String(format: "loop:apple/%03d", i), nome: "L\(i)", genero: generos[i % generos.count],
                          subcategoria: "Sub \(i % 15)",
                          descritores: [descritores[i % descritores.count], descritores[(i * 3) % descritores.count]],
                          pacote: "Pacote \(i % 3)")
            }
            let facetas = TagsDeSom.facetas(recursos)
            #expect(facetas.map(\.faceta) == [.genero, .categoria, .subcategoria, .descritores, .pacote])
            for (faceta, contagens) in facetas {
                for (a, b) in zip(contagens, contagens.dropFirst()) {
                    #expect(a.quantidade > b.quantidade || (a.quantidade == b.quantidade && a.tag < b.tag), "\(faceta)")
                }
                let teto = faceta == .descritores ? TagsDeSom.limiteDosDescritores : TagsDeSom.limitePorFaceta
                #expect(contagens.count <= teto)
                for (tag, quantidade) in contagens {
                    let esperado = recursos.filter { TagsDeSom.valores($0, faceta).contains(tag) }.count
                    #expect(quantidade == esperado, "\(faceta) \(tag)")
                }
            }
            let subcategorias = facetas.first { $0.faceta == .subcategoria }?.contagens.count ?? 0
            #expect(subcategorias == min(n, TagsDeSom.limitePorFaceta))
            let descritoresVistos = facetas.first { $0.faceta == .descritores }?.contagens.count ?? 0
            #expect(descritoresVistos == Set(recursos.flatMap(\.descritores)).count)
        }
    }
}
