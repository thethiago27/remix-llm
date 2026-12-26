import Foundation
import Testing
@testable import RemixCore

@Suite("Loops no plano: leitura, escrita e validação (tarefa 7.3)")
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
        ])
    }

    private func planoBaseJSON(loops: JSONValor? = nil) -> JSONValor {
        var secao = ObjetoJSON([
            ("nome", "drop"),
            ("fonte", "S1"),
            ("compassos", 4),
            ("vocal", "normal"),
        ])
        if let loops { secao["loops"] = loops }
        return .objeto(ObjetoJSON([
            ("bpm", 120.0),
            ("kit", "house"),
            ("secoes", .lista([.objeto(secao)])),
        ]))
    }

    @Test("round trip JSON preserva loops quando presentes e omite quando ausentes")
    func roundTripJSON() throws {
        var secao = SecaoDoPlano(nome: "drop", compassos: 4)
        secao.fonte = "S1"
        secao.loops = [LoopDoPlano(id: "loop:apple-loops/perc-ok", volume: 0.75, papel: .percussao)]
        let plano = Plano(bpm: 120, secoes: [secao])
        let dict = plano.paraDict()
        #expect(dict.campo("formato") == .inteiro(2))
        let relido = try Plano(json: dict)
        #expect(relido.secoes[0].loops == secao.loops)

        let simples = Plano(bpm: 120, secoes: [SecaoDoPlano(nome: "drop", compassos: 4)])
        let simplesDict = simples.paraDict()
        if case .lista(let secoesSimples)? = simplesDict.campo("secoes") {
            #expect(secoesSimples.first?.campo("loops") == nil)
        } else {
            Issue.record("esperava lista em secoes")
        }
    }

    @Test("com F-SONS-DO-CATALOGO aceita loops válidos do Retrato")
    func validoComFlag() throws {
        let analise = try criarAnalise()
        let retrato = criarRetrato()
        let json = planoBaseJSON(
            loops: [["id": "loop:apple-loops/perc-ok", "volume": 0.8, "papel": "percussao"]]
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

    @Test("com F-SONS-DO-CATALOGO recusa papel não permitido, esticamento fora da faixa e repetição (10.5–10.8)")
    func errosSemanticos() throws {
        let analise = try criarAnalise()
        let retrato = criarRetrato()
        let ctx = ContextoDeValidacaoDeSons(retrato: retrato)
        let flags: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDosSons]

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
            planoBaseJSON(loops: [["id": "loop:qualquer/coisa", "volume": 0.5]]),
            analise: analise, stems: nil, flags: []
        )
        #expect(ok.ok, "sem flag deveria aceitar formato válido: \(ok.erros)")

        let ruim = validarPlano(
            planoBaseJSON(loops: [["id": "", "volume": 5.0]]),
            analise: analise, stems: nil, flags: []
        )
        #expect(!ruim.ok)
    }

    @Test("entra e sai: vão e voltam no JSON só quando existem, e o intervalo efetivo cobre a seção sem eles")
    func entradaESaidaNoJSON() throws {
        var secao = SecaoDoPlano(nome: "drop", compassos: 8)
        secao.loops = [LoopDoPlano(id: "loop:a", entra: 3, sai: 6), LoopDoPlano(id: "loop:b", entra: 5), LoopDoPlano(id: "loop:c")]
        let dict = Plano(bpm: 120, secoes: [secao]).paraDict()
        #expect(try Plano(json: dict).secoes[0].loops == secao.loops)
        guard case .lista(let secoes)? = dict.campo("secoes"), case .lista(let loops)? = secoes.first?.campo("loops") else {
            Issue.record("esperava a lista de loops"); return
        }
        #expect(loops[0].campo("entra") == .inteiro(3) && loops[0].campo("sai") == .inteiro(6))
        #expect(loops[1].campo("sai") == nil && loops[2].campo("entra") == nil)
        #expect(secao.loops.map { $0.intervalo(naSecaoDe: 8) } == [3...6, 5...8, 1...8])
    }

    @Test("a validação aceita até 6 loops e o mesmo loop em intervalos separados; recusa o resto dizendo o campo")
    func validacaoDoIntervalo() throws {
        let analise = try criarAnalise()
        func erros(_ loops: JSONValor) -> [String] { validarPlano(planoBaseJSON(loops: loops), analise: analise, stems: nil).erros }
        #expect(erros(.lista((1...6).map { ["id": .texto("loop:\($0)")] })).isEmpty)
        #expect(erros([["id": "loop:a", "entra": 1, "sai": 2], ["id": "loop:a", "entra": 3]]).isEmpty)
        #expect(erros(.lista((1...7).map { ["id": .texto("loop:\($0)")] })).contains { $0.contains("no máximo 6") })
        #expect(erros([["id": "loop:a", "entra": 0]]).contains { $0.contains(".entra") })
        #expect(erros([["id": "loop:a", "entra": 1.5]]).contains { $0.contains(".entra") })
        #expect(erros([["id": "loop:a", "sai": 5]]).contains { $0.contains(".sai") })
        #expect(erros([["id": "loop:a", "entra": 3, "sai": 2]]).contains { $0.contains(".sai") })
        #expect(erros([["id": "loop:a", "entra": 1, "sai": 3], ["id": "loop:a", "entra": 3]]).contains { $0.contains("repetido") })
    }

    @Test("um plano antigo, com sons sintetizados, abre e é regravado como veio, e a validação o recusa dizendo o que saiu")
    func planoAntigo() throws {
        guard case .objeto(var raiz) = planoBaseJSON(), case .lista(let secoes)? = raiz["secoes"], case .objeto(var secao) = secoes[0] else {
            Issue.record("plano base sem seção"); return
        }
        secao["kick"] = "x...x...x...x..."
        secao["baixo"] = ["padrao": "..x...x...x...x.", "graus": [1]]
        secao["fx"] = ["riser", "filtro_fechando"]
        raiz["secoes"] = .lista([.objeto(secao)])
        raiz["timbres"] = ["bateria": "kit:logic/house-kit"]
        let antigo = JSONValor.objeto(raiz)
        let regravado = try Plano(json: antigo).paraDict()
        #expect(PartesRemovidas.citadas(em: regravado) == ["kick", "baixo", "riser", "timbres"])
        #expect(try Plano(json: regravado) == Plano(json: antigo))

        let res = validarPlano(antigo, analise: try criarAnalise(), stems: nil)
        #expect(!res.ok && res.erros.contains(PartesRemovidas.mensagem(["kick", "baixo", "riser", "timbres"])), "\(res.erros)")
    }
}
