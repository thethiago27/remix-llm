import Foundation
import Testing
@testable import RemixCore

@Suite("Loops e timbres no plano: leitura, escrita e validação (tarefa 7.3)")
struct LoopsDoPlanoTests {
    private func criarAnalise() throws -> Analise {
        try Analise(json: [
            "bpm": 120.0,
            "tonalidade": ["tonica": 9, "modo": "menor"],
            "inicios_compasso": .lista((0...8).map { .real(Double($0) * 2) }),
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 8, "energia": 0.7, "vocal": 0.6]],
            "duracao": 16.0,
            "notas_baixo": .lista((0..<8).map { _ in .inteiro(9) }),
            "acordes": .lista((0..<8).map { _ in .lista([9, "menor"]) }),
        ])
    }

    private func criarRetrato() -> RetratoDoCatalogo {
        let raiz = URL(fileURLWithPath: "/tmp/catalogo-fake", isDirectory: true)
        return RetratoDoCatalogo(recursos: [
            RecursoDeSom(
                id: "loop:apple-loops/perc-ok", tipo: .loop, fonte: .appleLoops, fonteID: "apple-loops",
                raiz: raiz, caminhoRelativo: "perc-ok.caf", nome: "Perc OK", compassos: 4, bpmOriginal: 120.0,
                papelPadrao: .percussao, papeisPermitidos: [.percussao, .textura]
            ),
            RecursoDeSom(
                id: "loop:apple-loops/lento-demais", tipo: .loop, fonte: .appleLoops, fonteID: "apple-loops",
                raiz: raiz, caminhoRelativo: "lento.caf", nome: "Lento", compassos: 4, bpmOriginal: 70.0,
                papelPadrao: .percussao, papeisPermitidos: [.percussao]
            ),
            RecursoDeSom(
                id: "inst:logic/piano-warm", tipo: .inst, fonte: .logic, fonteID: "logic",
                raiz: raiz, caminhoRelativo: "piano.exs", nome: "Warm Piano", categoria: "Keyboards", subcategoria: "Piano"
            ),
            RecursoDeSom(
                id: "kit:logic/house-kit", tipo: .kit, fonte: .logic, fonteID: "logic",
                raiz: raiz, caminhoRelativo: "house-kit", nome: "House Kit", genero: "house",
                slotsDeBateria: ["kick": "kick.wav"]
            ),
        ])
    }

    private func planoBaseJSON(loops: JSONValor? = nil, timbres: JSONValor? = nil) -> JSONValor {
        var secao = ObjetoJSON([
            ("nome", "drop"),
            ("fonte", "S1"),
            ("compassos", 4),
            ("vocal", "normal"),
            ("kick", "x...x...x...x..."),
            ("baixo", ["padrao": "..x...x...x...x.", "graus": [1]]),
        ])
        if let loops { secao["loops"] = loops }
        var raiz = ObjetoJSON([
            ("bpm", 120.0),
            ("kit", "house"),
            ("secoes", .lista([.objeto(secao)])),
        ])
        if let timbres { raiz["timbres"] = timbres }
        return .objeto(raiz)
    }

    @Test("round trip JSON preserva loops e timbres quando presentes e omite quando ausentes")
    func roundTripJSON() throws {
        var secao = SecaoDoPlano(nome: "drop", compassos: 4)
        secao.fonte = "S1"
        secao.loops = [LoopDoPlano(id: "loop:apple-loops/perc-ok", volume: 0.75, papel: .percussao)]
        var plano = Plano(bpm: 120, secoes: [secao])
        plano.timbres = TimbresDoPlano(
            sintes: ["piano": "inst:logic/piano-warm"],
            baixo: ["sintetizado": "sintese"],
            bateria: "kit:logic/house-kit"
        )
        let dict = plano.paraDict()
        #expect(dict.campo("formato") == .inteiro(2))
        #expect(dict.campo("timbres")?.campo("bateria") == .texto("kit:logic/house-kit"))
        let relido = try Plano(json: dict)
        #expect(relido.secoes[0].loops == secao.loops)
        #expect(relido.timbres == plano.timbres)

        let simples = Plano(bpm: 120, secoes: [SecaoDoPlano(nome: "drop", compassos: 4)])
        let simplesDict = simples.paraDict()
        #expect(simplesDict.campo("timbres") == nil)
        if case .lista(let secoesSimples)? = simplesDict.campo("secoes") {
            #expect(secoesSimples.first?.campo("loops") == nil)
        } else {
            Issue.record("esperava lista em secoes")
        }
    }

    @Test("com F-SONS-DO-CATALOGO aceita loops e timbres válidos do Retrato")
    func validoComFlag() throws {
        let analise = try criarAnalise()
        let retrato = criarRetrato()
        let json = planoBaseJSON(
            loops: [["id": "loop:apple-loops/perc-ok", "volume": 0.8, "papel": "percussao"]],
            timbres: ["sintes": ["piano": "inst:logic/piano-warm"], "baixo": ["sintetizado": "sintese"], "bateria": "kit:logic/house-kit"]
        )
        let res = validarPlano(json, analise: analise, stems: nil, flags: [LimitesDoPlano.flagDosSons], sons: ContextoDeValidacaoDeSons(retrato: retrato))
        #expect(res.ok, "erros inesperados: \(res.erros)")
    }

    @Test("com F-SONS-DO-CATALOGO recusa ID inexistente com parecidos (10.4)")
    func idInexistente() throws {
        let analise = try criarAnalise()
        let retrato = criarRetrato()
        let json = planoBaseJSON(loops: [["id": "loop:apple-loops/perc-okk", "volume": 0.8]])
        let res = validarPlano(json, analise: analise, stems: nil, flags: [LimitesDoPlano.flagDosSons], sons: ContextoDeValidacaoDeSons(retrato: retrato))
        #expect(!res.ok)
        #expect(res.erros.contains { $0.contains("perc-okk") && $0.contains("perc-ok") })
    }

    @Test("com F-SONS-DO-CATALOGO recusa tipo errado, papel não permitido, esticamento fora da faixa e repetição (10.5–10.8)")
    func errosSemanticos() throws {
        let analise = try criarAnalise()
        let retrato = criarRetrato()
        let ctx = ContextoDeValidacaoDeSons(retrato: retrato)
        let flags: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDosSons]

        // Tipo errado em loops[]
        let rTipo = validarPlano(planoBaseJSON(loops: [["id": "inst:logic/piano-warm", "volume": 0.8]]), analise: analise, stems: nil, flags: flags, sons: ctx)
        #expect(!rTipo.ok)
        #expect(rTipo.erros.contains { $0.contains("loop") })

        // Tipo errado em timbres.bateria
        let rKit = validarPlano(planoBaseJSON(timbres: ["bateria": "loop:apple-loops/perc-ok"]), analise: analise, stems: nil, flags: flags, sons: ctx)
        #expect(!rKit.ok)
        #expect(rKit.erros.contains { $0.contains("kit") })

        // Papel não permitido
        let rPapel = validarPlano(planoBaseJSON(loops: [["id": "loop:apple-loops/perc-ok", "volume": 0.8, "papel": "baixo"]]), analise: analise, stems: nil, flags: flags, sons: ctx)
        #expect(!rPapel.ok)
        #expect(rPapel.erros.contains { $0.contains("baixo") })

        // Esticamento fora da faixa [0.8, 1.25] (120 / 70 = 1.714)
        let rEst = validarPlano(planoBaseJSON(loops: [["id": "loop:apple-loops/lento-demais", "volume": 0.8]]), analise: analise, stems: nil, flags: flags, sons: ctx)
        #expect(!rEst.ok)
        #expect(rEst.erros.contains { $0.contains("esticamento") || $0.contains("0.8") || $0.contains("1.25") })

        // Repetição na mesma seção
        let rDup = validarPlano(
            planoBaseJSON(loops: [
                ["id": "loop:apple-loops/perc-ok", "volume": 0.8],
                ["id": "loop:apple-loops/perc-ok", "volume": 0.5],
            ]),
            analise: analise, stems: nil, flags: flags, sons: ctx
        )
        #expect(!rDup.ok)
        #expect(rDup.erros.contains { $0.contains("repet") || $0.contains("duplic") })
    }

    @Test("com F-SONS-DO-CATALOGO aceita ID presente na Trava de Sons mesmo fora do Retrato (13.5)")
    func idAceitoPelaTrava() throws {
        let analise = try criarAnalise()
        let item = ItemDaTravaDeSons(
            id: "loop:apple-loops/travado", tipo: .loop, fonte: .appleLoops,
            raizID: "apple-loops", caminhoRelativo: "travado.caf", tamanho: 100, sha256: "abc",
            bpmOriginal: 120.0, esticamento: 1.0, transposicao: 0, ganho: 1.0, papel: .percussao
        )
        let trava = TravaDeSons(assinaturaCatalogo: "sig", itens: [item])
        let ctx = ContextoDeValidacaoDeSons(retrato: .vazio, trava: trava)
        let res = validarPlano(
            planoBaseJSON(loops: [["id": "loop:apple-loops/travado", "volume": 0.7]]),
            analise: analise, stems: nil, flags: [LimitesDoPlano.flagDosSons], sons: ctx
        )
        #expect(res.ok, "erros: \(res.erros)")
    }

    @Test("sem F-SONS-DO-CATALOGO valida só formato e aceita ID desconhecido (10.9)")
    func semFlagSoFormato() throws {
        let analise = try criarAnalise()
        let ok = validarPlano(
            planoBaseJSON(loops: [["id": "loop:qualquer/coisa", "volume": 0.5]], timbres: ["bateria": "kit:qualquer/x"]),
            analise: analise, stems: nil, flags: []
        )
        #expect(ok.ok, "sem flag deveria aceitar formato válido: \(ok.erros)")

        let ruim = validarPlano(
            planoBaseJSON(loops: [["id": "", "volume": 5.0]]),
            analise: analise, stems: nil, flags: []
        )
        #expect(!ruim.ok)
    }
}
