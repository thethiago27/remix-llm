import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 46.1 (design de 08/12/2026, seção 5.1): a partitura no núcleo. O formato fechado nos dois modos (agente e derivada), a derivação a
// partir do plano, a diferença de estrutura e de orquestração com o plano e a regra de risco conferido. A propriedade: a partitura derivada de
// qualquer plano válido valida no modo derivado e bate com o plano, e o modo derivado nunca passa como partitura do agente.

/// A partitura do agente que bate com o `PlanosDeLint.base` (7 seções, 72 compassos, 118 BPM, análise sintética).
enum PartiturasDeTeste {
    static func naipes(bateria: [String] = [], grave: [String] = [], harmonia: [String] = [], melodia: [String] = [], voz: [String] = [],
                       transicao: [String] = []) -> JSONValor {
        ["bateria": .textos(bateria), "grave": .textos(grave), "harmonia": .textos(harmonia), "melodia": .textos(melodia), "voz": .textos(voz),
         "transicao": .textos(transicao)]
    }

    static let base: JSONValor = [
        "conceito": "house a 118 BPM: dois drops com 808, builds de palmas e a voz picada",
        "bpm": 118,
        "gancho": "a voz em stutter nos builds",
        "secoes": [
            ["nome": "intro", "compassos": 8, "energia": 0.3, "funcao": "apresentar o groove",
             "naipes": naipes(bateria: ["kick"], grave: ["sintetizado"], transicao: ["filtro_abrindo"])],
            ["nome": "build_1", "compassos": 8, "fonte": "S2", "energia": 0.6, "funcao": "subir para o drop",
             "naipes": naipes(bateria: ["clap"], voz: ["voz"], transicao: ["filtro_fechando", "riser"])],
            ["nome": "drop_1", "compassos": 16, "fonte": "S3", "energia": 1.0, "funcao": "o refrão com o 808",
             "naipes": naipes(bateria: ["kick"], grave: ["808"], voz: ["voz"], transicao: ["impacto"])],
            ["nome": "break", "compassos": 8, "fonte": "S2", "energia": 0.4, "funcao": "respiro com a voz",
             "naipes": naipes(bateria: ["clap"], voz: ["voz"], transicao: ["reverb_no_vocal"])],
            ["nome": "build_2", "compassos": 8, "fonte": "S4", "energia": 0.7, "funcao": "segundo build, com rolo",
             "naipes": naipes(bateria: ["clap"], voz: ["voz"], transicao: ["rolo_de_caixa", "pausa_antes_do_drop"])],
            ["nome": "drop_2", "compassos": 16, "fonte": "S5", "energia": 1.0, "funcao": "o drop final",
             "naipes": naipes(bateria: ["kick"], grave: ["808"], voz: ["voz"], transicao: ["impacto"])],
            ["nome": "outro", "compassos": 8, "energia": 0.3, "funcao": "sair para o próximo disco",
             "naipes": naipes(bateria: ["kick"], transicao: ["filtro_fechando"])],
        ],
        "riscos": [
            ["risco": "a voz do S3 esticada para 118 BPM", "conferir": "esticamento"],
            ["risco": "o tom da análise com margem baixa", "conferir": "confianca"],
        ],
    ]

    static func mudando(_ partitura: JSONValor, _ campo: String, _ valor: JSONValor?) -> JSONValor {
        PlanosDeLint.mudando(partitura, campo, valor)
    }

    /// A partitura com o campo `campo` da seção `secao` (contada de 1) trocado; `nil` apaga o campo.
    static func mudando(_ partitura: JSONValor, secao: Int, _ campo: String, _ valor: JSONValor?) -> JSONValor {
        PlanosDeLint.mudando(partitura, secao: secao, campo, valor)
    }

    /// A partitura com um naipe da seção `secao` trocado.
    static func mudando(_ partitura: JSONValor, secao: Int, naipe: String, _ valor: JSONValor?) -> JSONValor {
        guard case .objeto(let raiz) = partitura, case .lista(let secoes)? = raiz["secoes"], secoes.indices.contains(secao - 1),
              case .objeto(let s) = secoes[secao - 1], case .objeto(var naipes)? = s["naipes"] else { return partitura }
        naipes[naipe] = valor
        return mudando(partitura, secao: secao, "naipes", .objeto(naipes))
    }
}

/// Os planos do corpus da validação (2.8) que validam, com a análise de cada um.
private func basesValidas() throws -> [(rotulo: String, analise: Analise, plano: JSONValor)] {
    let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
    var lista: [(rotulo: String, analise: Analise, plano: JSONValor)] = []
    for (nome, bloco) in bases.pares {
        let analise = try AnalisesDeReferencia.carregar(nome)
        for (base, plano) in try #require(bloco["planos"]?.objeto).pares where validarPlano(plano, analise: analise, stems: nil).ok {
            lista.append(("\(nome)/\(base)", analise, plano))
        }
    }
    return lista
}

/// Um plano do gerador do lint com camadas de sinte e chops em algumas seções, para a derivação ver harmonia, melodia e chops, e às vezes a
/// paleta 2 (46.8c: um sinte, o reese e um efeito novo), que valida com a `F-PALETA-2`.
private func planoComSintes(_ g: inout GeradorAleatorio) -> JSONValor {
    guard case .objeto(var raiz) = GeradoresDeLint.plano(&g), case .lista(let secoes)? = raiz["secoes"] else { return .nulo }
    let padroes = ["x...x...x...x...", "................", "x.x.x.x.x.x.x.x.", "..o...o...o...o."]
    raiz["secoes"] = .lista(secoes.map { item in
        guard case .objeto(var s) = item else { return item }
        if g.sorte(0.5) {
            s["sintes"] = .lista((0..<(1 + g.inteiro(2))).map { _ in
                ["instrumento": .texto(g.escolher(LimitesDoPlano.instrumentos + LimitesDoPlano.instrumentosDaPaleta2)),
                 "papel": .texto(g.escolher(LimitesDoPlano.papeis)),
                 "padrao": .texto(g.escolher(padroes)), "graus": [1, 6, 4, 5]]
            })
        }
        if s["fonte"] != nil, g.sorte(0.3) { s["chops"] = ["padrao": .texto(g.escolher(padroes)), "graus": [1, 3, 5]] }
        if s["fonte"] != nil, g.sorte(0.2) { s["bateria_original"] = true }
        if g.sorte(0.2), case .objeto(var baixo)? = s["baixo"] {
            baixo["timbre"] = "reese"
            s["baixo"] = .objeto(baixo)
        }
        if g.sorte(0.3), case .lista(let fx)? = s["fx"] ?? .lista([]) {
            let novo = JSONValor.texto(g.escolher(LimitesDoPlano.efeitosDaPaleta2.filter { $0 != "parada_de_fita" }))
            if !fx.contains(novo) { s["fx"] = .lista(fx + [novo]) }
        }
        return .objeto(s)
    })
    return .objeto(raiz)
}

@Suite("Partitura (46.1)")
struct PartituraTests {
    let analise: Analise
    let plano: Plano

    init() throws {
        analise = try PlanosDeLint.analise()
        plano = try Plano(json: PlanosDeLint.base)
    }

    func erros(_ dados: JSONValor, modo: OrigemDaPartitura = .agente) -> [String] {
        Partitura.validar(dados, analise: analise, modo: modo).erros
    }

    // MARK: formato

    @Test("a partitura de exemplo valida no modo do agente, lê e volta ao mesmo JSON")
    func exemploValida() throws {
        #expect(erros(PartiturasDeTeste.base).isEmpty, "\(erros(PartiturasDeTeste.base))")
        let partitura = try Partitura(json: PartiturasDeTeste.base, analise: analise, modo: .agente)
        #expect(partitura.origem == .agente)
        #expect(partitura.secoes.count == 7 && partitura.secoes[2].fonte == "S3" && partitura.secoes[0].fonte == "")
        #expect(partitura.secoes[2].naipes[.grave] == ["808"])
        #expect(partitura.riscos.map(\.conferir) == [.esticamento, .confianca])
        let escrita = partitura.paraJSON()
        #expect(try Partitura(json: escrita, analise: analise) == partitura)
        #expect(escrita.campo("origem") == .texto("agente"))
        // as 6 chaves dos naipes saem sempre, na ordem fixa
        guard case .lista(let escritas)? = escrita.campo("secoes"), case .objeto(let naipes)? = escritas.first?.campo("naipes") else {
            Issue.record("a primeira seção escrita não tem naipes")
            return
        }
        #expect(naipes.chaves == ["bateria", "grave", "harmonia", "melodia", "voz", "transicao"])
    }

    @Test("o formato é fechado: cada campo, cada limite e cada vocabulário recusam com a mensagem do campo", arguments: [
        ("chave desconhecida", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "tempo", "4/4"), "não aceita 'tempo'"),
        ("sem conceito", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "conceito", nil), "'conceito'"),
        ("conceito vazio", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "conceito", "  "), "'conceito'"),
        ("sem gancho", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "gancho", nil), "'gancho'"),
        ("bpm fora", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "bpm", 200), "bpm"),
        ("bpm booleano", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "bpm", true), "bpm"),
        ("sem seções", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "secoes", []), "'secoes'"),
        ("compassos 10", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 3, "compassos", 10), "secoes[3] (drop_1): 'compassos'"),
        ("fonte que não existe", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 3, "fonte", "S99"), "fonte 'S99' não existe"),
        ("energia acima de 1", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 1, "energia", 1.5), "'energia'"),
        ("energia booleana", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 1, "energia", false), "'energia'"),
        ("função vazia", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 2, "funcao", ""), "'funcao'"),
        ("chave desconhecida na seção", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 2, "padrao", "x..."), "não aceita 'padrao'"),
        ("sem o naipe voz", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 2, naipe: "voz", nil), "naipes"),
        ("naipe desconhecido", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 2, naipe: "cordas", ["violino"]), "naipes"),
        ("instrumento fora do vocabulário", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 3, naipe: "harmonia", ["violino"]), "'violino'"),
        ("instrumento de outro naipe", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 3, naipe: "grave", ["kick"]), "'kick'"),
        ("instrumento repetido", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 3, naipe: "bateria", ["kick", "kick"]), "repetido"),
        ("naipe que não é lista", PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 3, naipe: "bateria", "kick"), "lista"),
        ("sem riscos", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "riscos", []), "'riscos'"),
        ("riscos demais", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "riscos",
                                                   .lista(Array(repeating: ["risco": "x", "conferir": "secoes"], count: 7))), "'riscos'"),
        ("conferir desconhecido", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "riscos", [["risco": "x", "conferir": "ouvir"]]), "'conferir'"),
        ("risco vazio", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "riscos", [["risco": "", "conferir": "secoes"]]), "'risco'"),
        ("origem derivada no modo do agente", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "origem", "derivada"), "origem"),
        ("origem desconhecida", PartiturasDeTeste.mudando(PartiturasDeTeste.base, "origem", "humano"), "origem"),
        ("não é objeto", JSONValor.lista([]), "objeto"),
    ] as [(String, JSONValor, String)])
    func formatoFechado(_ caso: String, _ dados: JSONValor, _ trecho: String) {
        let lista = erros(dados)
        #expect(lista.contains { $0.contains(trecho) }, "\(caso): \(lista)")
        #expect((try? Partitura(json: dados, analise: analise, modo: .agente)) == nil, "\(caso)")
    }

    @Test("o total passa de 160 compassos: recusa")
    func totalDeCompassos() {
        let secao: JSONValor = ["nome": "drop", "compassos": 32, "fonte": "S3", "energia": 1.0, "funcao": "drop",
                                "naipes": PartiturasDeTeste.naipes(bateria: ["kick"])]
        let dados = PartiturasDeTeste.mudando(PartiturasDeTeste.base, "secoes", .lista(Array(repeating: secao, count: 6)))
        #expect(erros(dados).contains { $0.contains("160") }, "\(erros(dados))")
    }

    @Test("o modo derivado dispensa gancho e riscos e recusa riscos e a origem do agente")
    func modoDerivado() {
        var derivada = PartiturasDeTeste.mudando(PartiturasDeTeste.base, "gancho", nil)
        derivada = PartiturasDeTeste.mudando(derivada, "riscos", nil)
        derivada = PartiturasDeTeste.mudando(derivada, "origem", "derivada")
        #expect(erros(derivada, modo: .derivada).isEmpty, "\(erros(derivada, modo: .derivada))")
        #expect(!erros(derivada, modo: .agente).isEmpty)
        let comRiscos = PartiturasDeTeste.mudando(derivada, "riscos", [["risco": "x", "conferir": "secoes"]])
        #expect(erros(comRiscos, modo: .derivada).contains { $0.contains("'riscos'") })
        let doAgente = PartiturasDeTeste.mudando(derivada, "origem", "agente")
        #expect(erros(doAgente, modo: .derivada).contains { $0.contains("origem") })
    }

    @Test("sem análise (a leitura do disco), a fonte e o bpm não são conferidos contra a música, e a origem vem do arquivo")
    func leituraSemAnalise() throws {
        let outraFonte = PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 3, "fonte", "S99")
        let lida = try Partitura(json: outraFonte)
        #expect(lida.secoes[2].fonte == "S99" && lida.origem == .agente)
        let derivada = Partitura.derivar(de: plano)
        #expect(try Partitura(json: derivada.paraJSON()) == derivada)
    }

    // MARK: derivação

    @Test("a derivação do plano base: a estrutura, a orquestração por naipe, a energia pela fração de naipes e a função pelo papel")
    func derivacaoDoBase() throws {
        let derivada = Partitura.derivar(de: plano)
        #expect(derivada.origem == .derivada && derivada.gancho.isEmpty && derivada.riscos.isEmpty && !derivada.conceito.isEmpty)
        #expect(derivada.bpm == 118)
        #expect(derivada.secoes.map(\.nome) == ["intro", "build_1", "drop_1", "break", "build_2", "drop_2", "outro"])
        #expect(derivada.secoes.map(\.fonte) == ["", "S2", "S3", "S2", "S4", "S5", ""])
        #expect(derivada.secoes[2].naipes == [.bateria: ["kick"], .grave: ["808"], .harmonia: [], .melodia: [], .voz: ["voz"], .transicao: ["impacto"]])
        #expect(derivada.secoes[2].energia == 0.67)  // 4 de 6 naipes
        #expect(derivada.secoes[2].funcao == "drop" && derivada.secoes[3].funcao == "breakdown")
        let esperada = try Partitura(json: PartiturasDeTeste.base, analise: analise)
        #expect(derivada.secoes.map(\.naipes) == esperada.secoes.map(\.naipes))
    }

    @Test("a orquestração lê o que toca: padrão sem batida não toca, arpejo é melodia, acordes e harmonia original são harmonia, chops é voz")
    func orquestracao() throws {
        let secao = try #require(Plano(json: [
            "bpm": 118, "secoes": [[
                "nome": "drop", "compassos": 8, "fonte": "S3", "vocal": "nenhum", "kick": "................", "hat": "..x...x...x...x.",
                "perc": "", "bateria_original": true, "harmonia_original": true, "chops": ["padrao": "x.x.x.x.x.x.x.x.", "graus": [1]],
                "baixo": ["padrao": "................", "timbre": "slap"],
                "sintes": [["instrumento": "pluck", "papel": "arpejo", "padrao": "x.x.x.x.x.x.x.x."],
                           ["instrumento": "piano", "papel": "acordes", "padrao": "x...x...x...x..."],
                           ["instrumento": "supersaw", "papel": "melodia", "padrao": "................", "graus": [1]],
                           ["instrumento": "orgao", "papel": "melodia", "padrao": "..o...o...o...o.", "graus": [1]]],
                "fx": ["riser", "impacto"],
            ]],
        ]).secoes.first)
        let naipes = Partitura.orquestracao(de: secao)
        #expect(naipes[.bateria] == ["hat", "bateria_original"])
        #expect(naipes[.grave] == [])
        #expect(naipes[.harmonia] == ["piano", "harmonia_original"])
        #expect(naipes[.melodia] == ["pluck", "orgao"])
        #expect(naipes[.voz] == ["chops"])
        #expect(naipes[.transicao] == ["riser", "impacto"])
    }

    @Test("propriedade: a partitura derivada de qualquer plano válido valida no modo derivado, bate com o plano e nunca passa como do agente")
    func propriedadeDaDerivacao() async throws {
        let analise = self.analise
        let corpus = try basesValidas()
        #expect(!corpus.isEmpty)
        for item in corpus { try Self.conferirDerivacao(item.plano, item.analise, rotulo: item.rotulo) }
        let validos = Contador()
        await propertyCheck(count: 300, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let dados = planoComSintes(&g)
            guard validarPlano(dados, analise: analise, stems: nil, flags: [LimitesDoPlano.flagDaPaleta2]).ok else { return }
            validos.somar()
            try Self.conferirDerivacao(dados, analise, rotulo: "semente \(semente)")
        }
        #expect(validos.valor >= 100, "só \(validos.valor) planos válidos")
    }

    static func conferirDerivacao(_ dados: JSONValor, _ analise: Analise, rotulo: String) throws {
        let plano = try Plano(json: dados)
        let derivada = Partitura.derivar(de: plano)
        let json = derivada.paraJSON()
        let validacao = Partitura.validar(json, analise: analise, modo: .derivada)
        #expect(validacao.erros.isEmpty, "\(rotulo): \(validacao.erros)")
        #expect(derivada.diferencasDeEstrutura(com: plano).isEmpty, "\(rotulo): \(derivada.diferencasDeEstrutura(com: plano))")
        #expect(derivada.diferencasDeOrquestracao(com: plano).isEmpty, "\(rotulo)")
        #expect(try Partitura(json: json, analise: analise, modo: .derivada) == derivada, "\(rotulo)")
        #expect(!Partitura.validar(json, analise: analise, modo: .agente).ok, "\(rotulo): a derivada passou como do agente")
        #expect(derivada.secoes.allSatisfy { (0...1).contains($0.energia) }, "\(rotulo)")
    }

    // MARK: estrutura e orquestração contra o plano

    @Test("a estrutura igual não tem diferença; cada mudança de compassos, fonte, nome, ordem, quantidade ou bpm aparece, seção a seção")
    func diferencaDeEstrutura() throws {
        let base = try Partitura(json: PartiturasDeTeste.base, analise: analise)
        #expect(base.diferencasDeEstrutura(com: plano).isEmpty)

        func diferencas(_ dados: JSONValor) throws -> [String] { try Partitura(json: dados, analise: analise).diferencasDeEstrutura(com: plano) }
        let compassos = try diferencas(PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 3, "compassos", 8))
        #expect(compassos.count == 1 && compassos[0].contains("seção 3") && compassos[0].contains("16") && compassos[0].contains("8"), "\(compassos)")
        let fonte = try diferencas(PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 4, "fonte", "S3"))
        #expect(fonte.count == 1 && fonte[0].contains("seção 4") && fonte[0].contains("S2") && fonte[0].contains("S3"), "\(fonte)")
        let semFonte = try diferencas(PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 4, "fonte", nil))
        #expect(semFonte.count == 1 && semFonte[0].contains("seção 4"), "\(semFonte)")
        let nome = try diferencas(PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 7, "nome", "fim"))
        #expect(nome.count == 1 && nome[0].contains("seção 7") && nome[0].contains("outro") && nome[0].contains("fim"), "\(nome)")
        let bpm = try diferencas(PartiturasDeTeste.mudando(PartiturasDeTeste.base, "bpm", 120))
        #expect(bpm.count == 1 && bpm[0].contains("bpm") && bpm[0].contains("118") && bpm[0].contains("120"), "\(bpm)")

        guard case .objeto(let raiz) = PartiturasDeTeste.base, case .lista(let secoes)? = raiz["secoes"] else { Issue.record("base"); return }
        let menos = try diferencas(PartiturasDeTeste.mudando(PartiturasDeTeste.base, "secoes", .lista(Array(secoes.dropLast()))))
        #expect(menos.contains { $0.contains("7 seções") && $0.contains("6") }, "\(menos)")
        var trocadas = secoes
        trocadas.swapAt(0, 6)
        let ordem = try diferencas(PartiturasDeTeste.mudando(PartiturasDeTeste.base, "secoes", .lista(trocadas)))
        #expect(ordem.count == 2 && ordem[0].contains("seção 1") && ordem[1].contains("seção 7"), "\(ordem)")
    }

    @Test("a orquestração diferente: o naipe que a partitura declara e o plano não toca, e o instrumento que o plano toca fora da partitura")
    func diferencaDeOrquestracao() throws {
        var dados = PartiturasDeTeste.mudando(PartiturasDeTeste.base, secao: 3, naipe: "harmonia", ["piano"])
        dados = PartiturasDeTeste.mudando(dados, secao: 1, naipe: "bateria", [])
        let partitura = try Partitura(json: dados, analise: analise)
        let diferencas = partitura.diferencasDeOrquestracao(com: plano)
        #expect(diferencas == [
            DiferencaDeOrquestracao(secao: 1, naipe: .bateria, instrumento: "kick", tipo: .foraDaPartitura),
            DiferencaDeOrquestracao(secao: 3, naipe: .harmonia, instrumento: "piano", tipo: .naoToca),
        ])
        // com estrutura diferente, só as seções na mesma posição são comparadas, até a menor das duas listas
        guard case .objeto(let raiz) = dados, case .lista(let secoes)? = raiz["secoes"] else { return }
        let curta = try Partitura(json: PartiturasDeTeste.mudando(dados, "secoes", .lista(Array(secoes.prefix(2)))), analise: analise)
        #expect(curta.diferencasDeOrquestracao(com: plano) == [DiferencaDeOrquestracao(secao: 1, naipe: .bateria, instrumento: "kick", tipo: .foraDaPartitura)])
    }

    // MARK: riscos

    @Test("um risco só conta como conferido pela chamada da ferramenta dele; no esticamento, com o bpm da partitura", arguments: [
        (ConferenciaDoRisco.confianca, [ChamadaDeConferencia(ferramenta: "inspecionar_analise", aspecto: "confianca")], true),
        (.confianca, [ChamadaDeConferencia(ferramenta: "inspecionar_analise", aspecto: "harmonia")], false),
        (.confianca, [], false),
        (.secoes, [ChamadaDeConferencia(ferramenta: "inspecionar_analise", aspecto: "secoes")], true),
        (.frasesVocais, [ChamadaDeConferencia(ferramenta: "inspecionar_analise", aspecto: "frases_vocais")], true),
        (.harmonia, [ChamadaDeConferencia(ferramenta: "lint_musical")], false),
        (.esticamento, [ChamadaDeConferencia(ferramenta: "inspecionar_analise", aspecto: "esticamento", bpmAlvo: 118)], true),
        (.esticamento, [ChamadaDeConferencia(ferramenta: "inspecionar_analise", aspecto: "esticamento", bpmAlvo: 124)], false),
        (.esticamento, [ChamadaDeConferencia(ferramenta: "inspecionar_analise", aspecto: "esticamento")], false),
        (.previa, [ChamadaDeConferencia(ferramenta: "previa_secoes")], true),
        (.previa, [ChamadaDeConferencia(ferramenta: "verificar_plano")], false),
        (.verificacao, [ChamadaDeConferencia(ferramenta: "verificar_plano")], true),
    ] as [(ConferenciaDoRisco, [ChamadaDeConferencia], Bool)])
    func riscoConferido(_ conferir: ConferenciaDoRisco, _ chamadas: [ChamadaDeConferencia], _ esperado: Bool) throws {
        let partitura = try Partitura(json: PartiturasDeTeste.base, analise: analise)
        let risco = RiscoDaPartitura(risco: "um risco", conferir: conferir)
        #expect(partitura.conferido(risco, porChamadasDepoisDoRegistro: chamadas) == esperado)
    }
}

/// Um contador que o fecho da propriedade pode mudar.
private final class Contador: @unchecked Sendable {
    private let trava = NSLock()
    private var n = 0
    func somar() { trava.withLock { n += 1 } }
    var valor: Int { trava.withLock { n } }
}

@Suite("Aba Partitura (46.3)")
struct QuadroDaPartituraTests {
    @Test("o quadro da partitura do agente: conceito, gancho, uma coluna por seção, uma linha por naipe e os riscos com a ferramenta")
    func doAgente() throws {
        let partitura = try Partitura(json: PartiturasDeTeste.base, analise: PlanosDeLint.analise())
        let quadro = QuadroDaPartitura(partitura)
        #expect(quadro.origem == "Escrita pelo agente" && quadro.gancho == "a voz em stutter nos builds")
        #expect(quadro.colunas.map(\.nome) == ["intro", "build_1", "drop_1", "break", "build_2", "drop_2", "outro"])
        #expect(quadro.colunas[0].fonte == "—" && quadro.colunas[2].fonte == "S3" && quadro.colunas[2].compassos == 16 && quadro.colunas[2].energia == 1)
        #expect(quadro.linhas.map(\.naipe) == ["Bateria", "Grave", "Harmonia", "Melodia", "Voz", "Transição"])
        #expect(quadro.linhas.allSatisfy { $0.celulas.count == 7 })
        #expect(quadro.linhas[1].celulas == ["sintetizado", "—", "808", "—", "—", "808", "—"])
        #expect(quadro.linhas[5].celulas[4] == "rolo de caixa, pausa antes do drop")
        #expect(quadro.riscos == [QuadroDaPartitura.Risco(texto: "a voz do S3 esticada para 118 BPM", conferir: "esticamento"),
                                  QuadroDaPartitura.Risco(texto: "o tom da análise com margem baixa", conferir: "confiança")])
    }

    @Test("o quadro da partitura derivada não tem gancho nem riscos e diz que veio do plano")
    func derivada() throws {
        let quadro = QuadroDaPartitura(Partitura.derivar(de: try Plano(json: PlanosDeLint.base)))
        #expect(quadro.origem == "Derivada do plano" && quadro.gancho == nil && quadro.riscos.isEmpty)
        #expect(quadro.linhas[0].celulas[0] == "kick")
    }
}
