import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.6 (Componente 12, Modelo 11, Requisitos 2.4, 42.1 e 42.2): os portões do verificador, uma função pura sobre as métricas v2 do render,
// o resumo do master e o plano renderizado. Os limiares vêm do limiares.json. Pelo B1 da revisão do fecho da R5, um portão cujo limiar está
// "a validar" só avisa: entra no relatório, mas não reprova o render nem conta na dívida. Aqui os portões suaves usam uma cópia do limiares.json
// com o status trocado, para cada um reprovar sozinho; o teste do B1 usa o arquivo do bundle.

/// Uma seção sintética das métricas v2, com valores que passam em todos os portões dos limiares do bundle.
struct SecaoMedida {
    var nome = "s"
    var compassos = 8
    var stP50 = -9.0
    var impacto: Double?
    var smr: [Double?] = Array(repeating: 5.0, count: 8)
    var grave: Double? = 0.5
    var choque: [Double] = Array(repeating: 0.05, count: 8)
    var emendas: Double? = -3.0
    var vozLUFS: Double? = -12.0

    func json(_ inicio: Double) -> JSONValor {
        let impactoJSON: JSONValor = impacto.map { .objeto(ObjetoJSON([("delta_momentary_lu", .real($0)), ("delta_grave_db", .real(15)), ("delta_fluxo", .real(0))])) } ?? .nulo
        return .objeto(ObjetoJSON([
            ("nome", .texto(nome)), ("compassos", .inteiro(Int64(compassos))), ("inicio_s", .real(inicio)), ("fim_s", .real(inicio + Double(compassos) * 2)),
            ("lufs_short_term", .objeto(ObjetoJSON([("p10", .real(stP50 - 1)), ("p50", .real(stP50)), ("max", .real(stP50 + 1))]))),
            ("impacto", impactoJSON), ("smr_presenca_db_por_compasso", .lista(smr.map { $0.map(JSONValor.real) ?? .nulo })),
            ("grave_soma_menos_808_db", grave.map(JSONValor.real) ?? .nulo), ("choque_por_compasso", .lista(choque.map(JSONValor.real))),
            ("emendas_queda_db_mediana", emendas.map(JSONValor.real) ?? .nulo),
            ("lufs_por_bus", .objeto(ObjetoJSON([("vocal", vozLUFS.map(JSONValor.real) ?? .nulo), ("baixo", .real(-13))]))),
        ]))
    }
}

/// O metricas-v2.json sintético do render inteiro.
func metricasSinteticas(_ secoes: [SecaoMedida], pico: Double = -1.0000003, truePeak: Double = -0.8) throws -> MetricasV2 {
    var inicio = 0.0
    var itens: [JSONValor] = []
    for s in secoes {
        itens.append(s.json(inicio))
        inicio += Double(s.compassos) * 2
    }
    let global = JSONValor.objeto(ObjetoJSON([("lufs_integrado", .real(-9)), ("true_peak_dbtp", .real(truePeak)), ("pico_amostra_dbfs", .real(pico))]))
    return try MetricasV2(texto: EscritorJSON.escrever(.objeto(ObjetoJSON([("versao", .inteiro(1)), ("global", global), ("secoes", .lista(itens))])), indentacao: nil))
}

/// O limiares.json do bundle, com o status dos portões suaves trocado ("validado em teste" para que reprovem).
func limiaresComStatus(_ status: String) throws -> Limiares {
    let texto = try String(contentsOf: try #require(Limiares.urlDoBundle), encoding: .utf8)
    guard case .objeto(var raiz) = try LeitorJSON.ler(texto), case .lista(let itens)? = raiz["limiares"] else { throw ErroDosLimiares.invalido("teste") }
    raiz["limiares"] = .lista(itens.map { item in
        guard case .objeto(var o) = item, o["tipo"] == .texto("portao_suave") else { return item }
        o["status"] = .texto(status)
        return .objeto(o)
    })
    return try Limiares(json: .objeto(raiz))
}

/// Um plano de 4 seções (intro, build, drop, outro) que cabe na análise sintética, e o master do tamanho que o motor daria.
func planoDoVerificador(_ analise: Analise) -> Plano {
    let fonte = analise.secoes.last?.id ?? ""
    var secoes: [SecaoDoPlano] = []
    for (nome, vocal) in [("intro", ModoVocal.nenhum), ("build", .normal), ("drop", .normal), ("outro", .nenhum)] {
        var s = SecaoDoPlano(nome: nome, compassos: 8)
        s.fonte = fonte
        s.vocal = vocal
        s.kick = "x...x...x...x..."
        secoes.append(s)
    }
    return Plano(bpm: 120, secoes: secoes)
}

func masterDoPlano(_ plano: Plano, finito: Bool = true, deslocamento: Int = 0) -> SinalDoMaster {
    SinalDoMaster(canais: 2, amostras: Verificador.amostrasEsperadas(plano) + deslocamento, finito: finito)
}

/// As métricas de um render limpo do plano do verificador: o drop sobe, a voz aparece, nada passa de limiar nenhum.
func secoesLimpas() -> [SecaoMedida] {
    var intro = SecaoMedida(); intro.nome = "intro"; intro.vozLUFS = nil; intro.smr = Array(repeating: nil, count: 8)
    var build = SecaoMedida(); build.nome = "build"; build.stP50 = -10
    var drop = SecaoMedida(); drop.nome = "drop"; drop.stP50 = -8; drop.impacto = 2.0
    var outro = SecaoMedida(); outro.nome = "outro"; outro.vozLUFS = nil; outro.smr = Array(repeating: nil, count: 8)
    return [intro, build, drop, outro]
}

func analiseDoVerificador() throws -> Analise {
    try Analise(json: LeitorJSON.ler(Referencias.texto("analise/sintetica-completa/analise.json")))
}

@Suite("Verificador: portões (tarefa 33.6)")
struct PortoesDoVerificadorTests {
    @Test("um render limpo passa em todos os portões: aprovado, nenhum portão no relatório e dívida 0")
    func renderLimpo() throws {
        let analise = try analiseDoVerificador(), plano = planoDoVerificador(analise)
        let r = try Verificador().verificar(try metricasSinteticas(secoesLimpas()), master: masterDoPlano(plano), plano: plano, analise: analise,
                                        detalhes: nil, limiares: try limiaresComStatus("validado em teste"))
        #expect(r.aprovado && !r.temPortaoDuroReprovado && r.portoes.isEmpty && r.divida == 0, "\(r.portoes)")
    }

    @Test("cada portão duro reprova sozinho, com a seção quando há: amostra não finita, comprimento errado, pico acima do teto, true peak acima do teto mais a margem e seção que pede voz e sai sem voz",
          arguments: ["V-NAO-FINITO", "V-COMPRIMENTO", "V-PICO", "V-TRUE-PEAK", "V-VOZ-AUSENTE"])
    func portaoDuro(id: String) throws {
        let analise = try analiseDoVerificador(), plano = planoDoVerificador(analise)
        var secoes = secoesLimpas()
        var master = masterDoPlano(plano), pico = -1.0000003, truePeak = -0.8
        var secaoEsperada: [Int] = []
        switch id {
        case "V-NAO-FINITO": master = masterDoPlano(plano, finito: false)
        case "V-COMPRIMENTO": master = masterDoPlano(plano, deslocamento: -1)
        case "V-PICO": pico = -0.5
        case "V-TRUE-PEAK": truePeak = 0.4
        default:
            secoes[2].vozLUFS = nil
            secaoEsperada = [3]
        }
        let r = try Verificador().verificar(try metricasSinteticas(secoes, pico: pico, truePeak: truePeak), master: master, plano: plano, analise: analise,
                                        detalhes: nil, limiares: try limiaresComStatus("a validar"))
        #expect(!r.aprovado && r.temPortaoDuroReprovado, "\(id): \(r.portoes)")
        #expect(r.portoes.map(\.id) == [id] && r.portoes.allSatisfy { $0.tipo == .duro && $0.reprova }, "\(id): \(r.portoes)")
        #expect(r.portoes.first?.secoes == secaoEsperada, "\(id)")
        #expect(r.divida == 0, "portão duro não entra na dívida: \(r.divida)")
    }

    @Test("cada portão suave com o limiar validado reprova sozinho, com as seções e o valor, e a dívida é o excesso normalizado pelo limiar",
          arguments: ["V-IMPACTO-DO-DROP", "V-BUILD-MAIS-ALTO", "V-SMR-DA-VOZ", "V-GRAVE-SOMADO", "V-CHOQUE", "V-EMENDAS"])
    func portaoSuave(id: String) throws {
        let analise = try analiseDoVerificador(), plano = planoDoVerificador(analise)
        let limiares = try limiaresComStatus("validado em teste")
        var secoes = secoesLimpas()
        let (secoesEsperadas, valor, limiar): ([Int], Double, String)
        switch id {
        case "V-IMPACTO-DO-DROP":
            secoes[2].impacto = -3.0
            (secoesEsperadas, valor, limiar) = ([3], -3.0, "L-DROP-IMPACTO-MIN-LU")
        case "V-BUILD-MAIS-ALTO":
            secoes[1].stP50 = -6.0
            (secoesEsperadas, valor, limiar) = ([2, 3], 2.0, "L-BUILD-MAIOR-QUE-DROP-LU")
        case "V-SMR-DA-VOZ":
            secoes[1].smr = [5, 5, 5, 5, 5, -40, -40, -40]
            (secoesEsperadas, valor, limiar) = ([2], 3.0 / 8.0, "L-SMR-FRACAO-MAX")
        case "V-GRAVE-SOMADO":
            secoes[2].grave = 4.0
            (secoesEsperadas, valor, limiar) = ([3], 4.0, "L-GRAVE-SOMA-MENOS-808-MAX-DB")
        case "V-CHOQUE":
            secoes[1].choque[4] = 0.5
            (secoesEsperadas, valor, limiar) = ([2], 0.5, "L-CHOQUE-MAX")
        default:
            secoes[2].emendas = -20.0
            (secoesEsperadas, valor, limiar) = ([3], 20.0, "L-EMENDA-QUEDA-MAX-DB")
        }
        let r = try Verificador().verificar(try metricasSinteticas(secoes), master: masterDoPlano(plano), plano: plano, analise: analise, detalhes: nil, limiares: limiares)
        #expect(!r.aprovado && !r.temPortaoDuroReprovado, "\(id): \(r.portoes)")
        let portao = try #require(r.portoes.first, "\(id): nenhum portão")
        #expect(r.portoes.count == 1 && portao.id == id && portao.tipo == .suave && portao.reprova, "\(id): \(r.portoes)")
        #expect(portao.secoes == secoesEsperadas && abs((portao.valor ?? .nan) - valor) < 1e-12 && portao.limiar == limiar, "\(id): \(portao)")
        let referencia = try limiares.valor(limiar)
        let excesso = abs(valor - referencia) / abs(referencia)
        #expect(abs(r.divida - excesso) < 1e-12 && abs(portao.excesso - excesso) < 1e-12, "\(id): dívida \(r.divida), esperado \(excesso)")
    }

    @Test("o atraso da grade reprova na seção que usa como fonte um bloco travado (contraste de pelo menos 2) com atraso acima do limiar; sem os detalhes da análise, o portão não roda")
    func atrasoDaGrade() throws {
        let analise = try analiseDoVerificador(), plano = planoDoVerificador(analise)
        let fonte = try #require(analise.secao(plano.secoes[1].fonte))
        let blocos: [JSONValor] = [
            ["compassos": [.inteiro(Int64(fonte.compassoInicio)), .inteiro(Int64(fonte.compassoInicio + 3))], "atraso_ms": -9.0, "contraste": 3.0],
            ["compassos": [.inteiro(Int64(fonte.compassoInicio)), .inteiro(Int64(fonte.compassoInicio + 3))], "atraso_ms": 30.0, "contraste": 1.0],
        ]
        let texto = EscritorJSON.escrever(["tom": ["margem": 0.1], "afinacao_cents": 0.0, "grade": ["blocos": .lista(blocos), "forca_grave_por_tempo": []],
                                           "baixo": []], indentacao: nil)
        let detalhes = try DetalhesDaAnalise(texto: texto)
        let limiares = try limiaresComStatus("validado em teste")
        let metricas = try metricasSinteticas(secoesLimpas())
        let r = try Verificador().verificar(metricas, master: masterDoPlano(plano), plano: plano, analise: analise, detalhes: detalhes, limiares: limiares)
        // as 4 seções usam a mesma fonte: todas marcam, com o maior atraso dos blocos travados (o de contraste 1 não conta)
        #expect(r.portoes.map(\.id) == Array(repeating: "V-ATRASO-DA-GRADE", count: 4) && r.portoes.map(\.secoes) == [[1], [2], [3], [4]], "\(r.portoes)")
        #expect(r.portoes.allSatisfy { $0.valor == 9.0 && $0.limiar == "L-GRADE-ATRASO-MAX-MS" })
        #expect(try Verificador().verificar(metricas, master: masterDoPlano(plano), plano: plano, analise: analise, detalhes: nil, limiares: limiares).portoes.isEmpty)
    }

    @Test("B1: com o limiares.json do bundle, em que os portões suaves estão 'a validar', eles só avisam: o render sai aprovado, os avisos ficam no relatório e a dívida é 0")
    func portoesAValidarSoAvisam() throws {
        let limiares = try Limiares.doBundle()
        #expect(!limiares.portoesSuaves.isEmpty && limiares.portoesSuaves.allSatisfy { $0.status == Verificador.statusAValidar })
        let analise = try analiseDoVerificador(), plano = planoDoVerificador(analise)
        var secoes = secoesLimpas()
        secoes[2].impacto = -3.0
        secoes[2].grave = 4.0
        let r = try Verificador().verificar(try metricasSinteticas(secoes), master: masterDoPlano(plano), plano: plano, analise: analise, detalhes: nil, limiares: limiares)
        #expect(r.aprovado && r.divida == 0, "\(r.portoes)")
        #expect(r.portoes.map(\.id) == ["V-IMPACTO-DO-DROP", "V-GRAVE-SOMADO"] && r.portoes.allSatisfy { !$0.reprova && $0.excesso > 0 }, "\(r.portoes)")
        let duro = try Verificador().verificar(try metricasSinteticas(secoes, pico: 0.2), master: masterDoPlano(plano), plano: plano, analise: analise,
                                           detalhes: nil, limiares: limiares)
        #expect(!duro.aprovado && duro.temPortaoDuroReprovado && duro.portoes.first?.id == "V-PICO")
    }

    @Test("o relatório segue o Modelo 11: aprovado, dívida, portões com id, tipo, seções, valor, limiar e situação, rodadas e reparos aplicados")
    func relatorioDoModelo11() throws {
        let analise = try analiseDoVerificador(), plano = planoDoVerificador(analise)
        var secoes = secoesLimpas()
        secoes[1].stP50 = -6.0
        let r = try Verificador().verificar(try metricasSinteticas(secoes), master: masterDoPlano(plano), plano: plano, analise: analise, detalhes: nil,
                                        limiares: try limiaresComStatus("validado em teste"))
        let json = r.paraDict()
        guard case .objeto(let o) = json, case .lista(let portoes)? = o["portoes"], case .objeto(let p)? = portoes.first else {
            Issue.record("relatório sem portões: \(EscritorJSON.escrever(json, indentacao: nil))")
            return
        }
        #expect(o.chaves == ["aprovado", "divida", "portoes", "rodadas_de_reparo", "reparos_aplicados"], "\(o.chaves)")
        #expect(o["aprovado"] == .booleano(false) && o["rodadas_de_reparo"] == .inteiro(0) && o["reparos_aplicados"] == .lista([]))
        #expect(p.chaves == ["id", "tipo", "secoes", "valor", "limiar", "valor_do_limiar", "situacao"], "\(p.chaves)")
        #expect(p["id"] == .texto("V-BUILD-MAIS-ALTO") && p["tipo"] == .texto("suave") && p["secoes"] == .lista([.inteiro(2), .inteiro(3)])
                && p["limiar"] == .texto("L-BUILD-MAIOR-QUE-DROP-LU") && p["situacao"] == .texto("reprovado"))
    }

    @Test("verificar é uma função pura: as mesmas entradas dão o mesmo relatório")
    func deterministico() throws {
        let analise = try analiseDoVerificador(), plano = planoDoVerificador(analise)
        var secoes = secoesLimpas()
        secoes[1].smr = [5, 5, -40, -40, -40, -40, 5, 5]
        secoes[2].grave = 3.0
        let metricas = try metricasSinteticas(secoes)
        let limiares = try limiaresComStatus("validado em teste")
        let a = try Verificador().verificar(metricas, master: masterDoPlano(plano), plano: plano, analise: analise, detalhes: nil, limiares: limiares)
        let b = try Verificador().verificar(metricas, master: masterDoPlano(plano), plano: plano, analise: analise, detalhes: nil, limiares: limiares)
        #expect(a == b && EscritorJSON.escrever(a.paraDict(), indentacao: nil) == EscritorJSON.escrever(b.paraDict(), indentacao: nil))
    }
}
