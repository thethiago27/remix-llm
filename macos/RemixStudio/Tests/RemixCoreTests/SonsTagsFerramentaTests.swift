import Foundation
import Testing
@testable import RemixCore

// Requisito 21 (tags livres) em `buscar_sons`: tags e casou por resultado, candidatos, tags_disponiveis e nao_encontradas na raiz,
// consulta que não esvazia, recusa de tags mal formadas, limite até 12, orçamento padrão de 12 buscas e a linha da instrução de sistema.

@Suite("buscar_sons com tags livres (21)")
struct SonsTagsFerramentaTests {
    private static let raiz = URL(fileURLWithPath: "/tmp")

    private static func analise() throws -> Analise {
        try Analise(json: [
            "bpm": 120.0,
            "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": .lista((0...8).map { .real(Double($0) * 2) }),
            "secoes": [
                ["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.4, "vocal": 0.6],
                ["id": "S2", "rotulo": "b", "compasso_inicio": 4, "compassos": 4, "energia": 0.85, "vocal": 0.5],
            ],
            "duracao": 16.0,
            "notas_baixo": .lista((0..<8).map { _ in .inteiro(0) }),
            "acordes": .lista((0..<8).map { _ in .lista([0, "maior"]) }),
        ])
    }

    private static func loop(_ id: String, nome: String, genero: String, subcategoria: String, descritores: [String], pacote: String,
                             bpm: Double = 120) -> RecursoDeSom {
        RecursoDeSom(id: id, tipo: .loop, fonte: .appleLoops, raiz: raiz, caminhoRelativo: "\(id).caf", nome: nome, pacote: pacote,
                     categoria: "Percussion", subcategoria: subcategoria, genero: genero, descritores: descritores,
                     beatCount: 8, compassos: 2, bpmOriginal: bpm, timeSignature: "4/4", papelPadrao: .percussao, papeisPermitidos: [.percussao])
    }

    private static func retrato() -> RetratoDoCatalogo {
        RetratoDoCatalogo(recursos: [
            loop("loop:apple/a", nome: "Driving Fast Shaker", genero: "House", subcategoria: "Shaker", descritores: ["Processed", "Grooving"],
                 pacote: "Backlight Bounce", bpm: 128),
            loop("loop:apple/b", nome: "Dark Conga", genero: "Hip Hop", subcategoria: "Conga", descritores: ["Dark", "Dry"], pacote: "Step Sequencer"),
            loop("loop:apple/c", nome: "Bass House Top", genero: "Bass House", subcategoria: "Hi-hat", descritores: ["Intense"], pacote: "Chromium Fray"),
            RecursoDeSom(id: "inst:logic/piano", tipo: .inst, fonte: .logic, raiz: raiz, caminhoRelativo: "piano.exs", nome: "Steinway Grand Piano",
                         categoria: "Keyboards"),
        ])
    }

    private static func buscar(_ argumentos: JSONValor) throws -> ResultadoDeFerramenta {
        let retrato = retrato()
        let ferramentas = FerramentasV2(skills: try CatalogoDeSkills.carregarDoBundle(), retratoDeSons: retrato)
        let ctx = ContextoDaSessaoV2(analise: try analise(), detalhes: nil, stems: nil, flags: [LimitesDoPlano.flagDosSons],
                                     limiares: try Limiares.doBundle(), retrato: retrato)
        var orcamento = ConsumoDoOrcamento(limites: OrcamentoV2())
        return ferramentas.buscarSonsDaFerramenta(argumentos, ctx, estado: EstadoDaSessaoV2(), orcamento: &orcamento)
    }

    private static func resultados(_ j: JSONValor) -> [JSONValor] {
        if case .lista(let itens)? = j.campo("resultados") { itens } else { [] }
    }

    @Test("os resultados trazem tags e casou; a raiz traz candidatos, tags_disponiveis e nao_encontradas")
    func respostaComTags() throws {
        let r = try Self.buscar(["papel": "percussao", "tags": ["escuro", "tamborzão"], "consulta": "conga baile"])
        #expect(r.aceita, "\(r.texto)")
        let j = try LeitorJSON.ler(r.texto)
        #expect(j.campo("candidatos") == .inteiro(3))
        #expect(j.campo("total") == .inteiro(3))
        let itens = Self.resultados(j)
        let ordem: [JSONValor] = ["loop:apple/b", "loop:apple/c", "loop:apple/a"]
        #expect(itens.compactMap { $0.campo("id") } == ordem)
        #expect(itens.first?.campo("casou") == .textos(["escuro", "conga"]))
        #expect(itens.first?.campo("tags") == .textos(["Hip Hop", "Percussion", "Conga", "Dark", "Dry", "Step Sequencer"]))
        #expect(itens.last?.campo("casou") == .textos([]))
        #expect(j.campo("nao_encontradas") == .textos(["tamborzão", "baile"]))
        let facetas = try #require(j.campo("tags_disponiveis"))
        let generos: JSONValor = ["Bass House": 1, "Hip Hop": 1, "House": 1]
        let categorias: JSONValor = ["Percussion": 3]
        let descritores: JSONValor = ["Dark": 1, "Dry": 1, "Grooving": 1, "Intense": 1, "Processed": 1]
        #expect(facetas.campo("genero") == generos)
        #expect(facetas.campo("categoria") == categorias)
        #expect(facetas.campo("descritores") == descritores)
        #expect(j.campo("diagnostico_filtro_vazio") == nil)
    }

    @Test("uma consulta que não casa com nada não esvazia a busca e diz o que não existe")
    func consultaSemCasamentoNaoEsvazia() throws {
        let r = try Self.buscar(["papel": "percussao", "consulta": "tamborzao baile"])
        #expect(r.aceita)
        let j = try LeitorJSON.ler(r.texto)
        #expect(j.campo("total") == .inteiro(3))
        #expect(j.campo("nao_encontradas") == .textos(["tamborzao", "baile"]))
        #expect(j.campo("diagnostico_filtro_vazio") == nil)
        let sem = try LeitorJSON.ler(try Self.buscar(["papel": "percussao"]).texto)
        #expect(Self.resultados(sem).compactMap { $0.campo("id") } == Self.resultados(j).compactMap { $0.campo("id") })
        #expect(sem.campo("nao_encontradas") == nil)
        #expect(Self.resultados(sem).first?.campo("casou") == nil)
        #expect(Self.resultados(sem).first?.campo("tags") != nil)
    }

    @Test("tags mal formadas e limite acima de 12 são recusados; limite 12 e lista de tags vazia passam")
    func argumentosDasTags() throws {
        let invalidos: [JSONValor] = [
            ["tags": "dark"],
            ["tags": [1]],
            ["tags": [""]],
            ["tags": .textos([String(repeating: "a", count: 41)])],
            ["tags": .textos((0..<9).map { "t\($0)" })],
            ["limite": 13],
        ]
        for argumentos in invalidos {
            let r = try Self.buscar(argumentos)
            #expect(!r.aceita, "\(argumentos)")
            #expect(r.texto.contains("tags") || r.texto.contains("limite"), "\(r.texto)")
        }
        #expect(try Self.buscar(["limite": 12]).aceita)
        #expect(try Self.buscar(["tags": []]).aceita)
        #expect(try Self.buscar(["tipo": "instrumento", "tags": ["keyboards"]]).aceita)
    }

    @Test("o orçamento padrão é de 12 buscas de sons e a instrução de sistema cita as tags")
    func orcamentoEInstrucao() throws {
        #expect(OrcamentoV2().buscasDeSons == 12)
        #expect(OrcamentoV2.padrao.buscasDeSons == 12)
        #expect(try JSONDecoder().decode(OrcamentoV2.self, from: Data("{}".utf8)).buscasDeSons == 12)
        let linha = Prompts.linhaDeBuscarSons(true, buscasDeSons: 12)
        #expect(linha.contains("tags?"), "\(linha)")
        #expect(linha.contains("tags_disponiveis"), "\(linha)")
        #expect(linha.contains("no máximo 12 buscas"), "\(linha)")
        #expect(Prompts.linhaDeBuscarSons(false, buscasDeSons: 12).isEmpty)
    }

    @Test("a declaração de buscar_sons aceita tags e limite até 12")
    func declaracao() throws {
        let d = FerramentasV2.declaracaoDeBuscarSons(analise: try Self.analise())
        let propriedades = try #require(d.parametros?.campo("properties"))
        #expect(propriedades.campo("tags")?.campo("type") == .texto("array"))
        #expect(propriedades.campo("tags")?.campo("items")?.campo("type") == .texto("string"))
        #expect(propriedades.campo("limite")?.campo("maximum") == .inteiro(12))
        #expect(d.descricao.contains("tags_disponiveis"))
    }
}
