import Foundation
import PropertyBased
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 13.2 — Property 2: Contrato Swift↔C++.
// Para todo plano válido `p` (gerado ou de referência), o plano que o C++ devolve em `rm_diagnostico("eco_plano")`,
// decodificado no Swift, é igual a `Plano(json: p)`. Para toda análise `a`, `Analise(json: eco(a)) == a`.

private let repositorioRaiz: URL = Referencias.versionadas
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // RemixStudio
    .deletingLastPathComponent()  // macos
    .deletingLastPathComponent()  // raiz do repo

private func textoVersionado(_ relativo: String) throws -> String {
    try String(contentsOf: Referencias.versionada(relativo), encoding: .utf8)
}

private func resolverCaminhoExterno(_ caminho: String) -> URL {
    let base = caminho.hasPrefix("gui/") ? repositorioRaiz.appendingPathComponent(".stems") : repositorioRaiz
    return base.appendingPathComponent(caminho)
}

private func musicasLocais() -> [String] {
    guard Referencias.locaisDisponiveis,
          let nomes = try? FileManager.default.contentsOfDirectory(atPath: Referencias.locais.path) else { return [] }
    return nomes.sorted().filter {
        FileManager.default.fileExists(atPath: Referencias.locais.appendingPathComponent("\($0)/analise/analise.json").path)
    }
}

private func chamarDiagnosticoJSON(_ primitiva: String, _ payloadJSON: String) throws -> JSONValor {
    var saida: OpaquePointer?
    var erro: OpaquePointer?
    let status = rm_diagnostico(nil, primitiva, payloadJSON, nil, &saida, nil, &erro)
    let texto = consumir(saida)
    let mensagem = consumir(erro)
    guard status == RM_OK else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    return try LeitorJSON.ler(texto)
}

private func ecoPlano(_ valor: JSONValor) throws -> Plano {
    let ecoado = try chamarDiagnosticoJSON("eco_plano", EscritorJSON.escrever(valor, indentacao: nil))
    return try Plano(json: ecoado)
}

private func ecoAnalise(_ valor: JSONValor) throws -> Analise {
    let ecoado = try chamarDiagnosticoJSON("eco_analise", EscritorJSON.escrever(valor, indentacao: nil))
    return try Analise(json: ecoado)
}

private func objetoDe(_ valor: JSONValor) -> ObjetoJSON? {
    if case .objeto(let o) = valor { return o }
    return nil
}

private func listaDe(_ valor: JSONValor) -> [JSONValor]? {
    if case .lista(let l) = valor { return l }
    return nil
}

private func textoDe(_ valor: JSONValor) -> String? {
    if case .texto(let t) = valor { return t }
    return nil
}

private func inteiroDe(_ valor: JSONValor) -> Int? {
    if case .inteiro(let i) = valor { return Int(i) }
    return nil
}

/// Gerador determinístico (SplitMix64) para mutações de plano válidas em JSON RFC 8259.
private struct MutadorDePlano {
    var estado: UInt64
    init(semente: UInt64) { estado = semente }

    mutating func proximo() -> UInt64 {
        estado &+= 0x9E37_79B9_7F4A_7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func inteiro(_ limite: Int) -> Int { Int(proximo() % UInt64(max(1, limite))) }
    mutating func escolher<T>(_ itens: [T]) -> T { itens[inteiro(itens.count)] }
    mutating func sorte(_ p: Double) -> Bool { Double(proximo() >> 11) / 9_007_199_254_740_992.0 < p }
    mutating func real(_ min: Double, _ max: Double) -> Double {
        min + (max - min) * (Double(proximo() >> 11) / 9_007_199_254_740_992.0)
    }

    static let valores: [JSONValor] = [
        .nulo, .booleano(true), .booleano(false), .inteiro(0), .inteiro(-1), .inteiro(1), .inteiro(2), .inteiro(3),
        .inteiro(4), .inteiro(7), .inteiro(8), .inteiro(16), .inteiro(120), .inteiro(124), .inteiro(160),
        .real(0.0), .real(0.2), .real(0.4), .real(0.5), .real(1.0), .real(1.5), .real(2.0), .real(124.5), .real(1e9),
        .texto(""), .texto(" "), .texto("x"), .texto("house"), .texto("funk"), .texto("x...x...x...x..."),
        .texto(String(repeating: "x.", count: 16)), .texto("Dó#"), .texto("Réb"), .texto("C#"), .texto("maior"),
        .texto("menor"), .texto("loop"), .texto("normal"), .texto("stutter"), .texto("nenhum"),
        .texto("S1"), .texto("S2"), .texto("S3"), .texto("riser"), .texto("808"), .texto("slap"),
        .lista([]), .lista([.inteiro(1)]), .lista([.inteiro(1), .inteiro(4), .inteiro(5)]),
        .lista([.texto("riser")]), .objeto(ObjetoJSON()), .objeto(ObjetoJSON([("a", .inteiro(1))])),
        .inteiroGrande("9223372036854775808"), .inteiro(-(1 << 31)),
    ]

    enum Passo { case chave(String), indice(Int) }

    static func caminhosDe(_ no: JSONValor, prefixo: [Passo] = []) -> [[Passo]] {
        var saida: [[Passo]] = []
        switch no {
        case .objeto(let o):
            for (c, v) in o.pares {
                saida.append(prefixo + [.chave(c)])
                saida += caminhosDe(v, prefixo: prefixo + [.chave(c)])
            }
        case .lista(let l):
            for (i, v) in l.enumerated() {
                saida.append(prefixo + [.indice(i)])
                saida += caminhosDe(v, prefixo: prefixo + [.indice(i)])
            }
        default: break
        }
        return saida
    }

    static func alterar(_ no: JSONValor, _ caminho: ArraySlice<Passo>, apagar: Bool, valor: JSONValor) -> JSONValor {
        guard let primeiro = caminho.first else { return valor }
        let ultimo = caminho.count == 1
        switch (no, primeiro) {
        case (.objeto(var o), .chave(let c)):
            if ultimo { o[c] = apagar ? nil : valor }
            else if let filho = o[c] { o[c] = alterar(filho, caminho.dropFirst(), apagar: apagar, valor: valor) }
            return .objeto(o)
        case (.lista(var l), .indice(let i)) where l.indices.contains(i):
            if ultimo { if apagar { l.remove(at: i) } else { l[i] = valor } }
            else { l[i] = alterar(l[i], caminho.dropFirst(), apagar: apagar, valor: valor) }
            return .lista(l)
        default: return no
        }
    }

    mutating func mutar(_ plano: JSONValor, vezes: Int) -> JSONValor {
        var atual = plano
        for _ in 0..<vezes {
            let caminhos = Self.caminhosDe(atual)
            guard !caminhos.isEmpty else { break }
            atual = Self.alterar(atual, caminhos[inteiro(caminhos.count)][...], apagar: sorte(0.25), valor: escolher(Self.valores))
        }
        return atual
    }
}

@Suite("Contrato Swift↔C++ (Property 2)")
struct ContratoTests {
    @Test("classe_da_nota no C++ bate com os 62 casos do Python (helpers.json) e com o Swift")
    func classeDaNota() throws {
        let helpers = try #require(objetoDe(try LeitorJSON.ler(textoVersionado("planejamento/helpers.json"))))
        let casos = try #require(helpers["classe_da_nota"].flatMap(listaDe))
        #expect(casos.count == 62)
        for caso in casos {
            let c = try #require(objetoDe(caso))
            let entrada = try #require(c["entrada"])
            let esperado = c["classe"].flatMap(inteiroDe)
            let payload = EscritorJSON.escrever(.objeto(ObjetoJSON([("entrada", entrada)])), indentacao: nil)
            let saida = try chamarDiagnosticoJSON("classe_da_nota", payload)
            let obtido = objetoDe(saida)?["classe"].flatMap(inteiroDe)
            #expect(obtido == esperado, "classeDaNota C++ de \(entrada): obtido \(String(describing: obtido)) != \(String(describing: esperado))")
            #expect(obtido == RemixCore.classeDaNota(entrada))
        }
    }

    @Test("eco_analise nas análises de referência (versionadas e locais)")
    func ecoAnaliseReferencias() throws {
        var arquivos = [
            Referencias.versionada("analise/sintetica-completa/analise.json"),
            Referencias.versionada("planejamento/analise_demo.json"),
        ]
        arquivos += musicasLocais().map { Referencias.locais.appendingPathComponent("\($0)/analise/analise.json") }
        #expect(arquivos.count >= 2)
        for url in arquivos {
            let texto = try String(contentsOf: url, encoding: .utf8)
            let json = try LeitorJSON.ler(texto)
            let analiseSwift = try Analise(json: json)
            let ecoadoDireto = try Analise(json: chamarDiagnosticoJSON("eco_analise", texto))
            let ecoadoDoDict = try ecoAnalise(analiseSwift.paraDict())
            #expect(ecoadoDireto == analiseSwift, "\(url.path): eco direto")
            #expect(ecoadoDoDict == analiseSwift, "\(url.path): eco de paraDict")
        }
    }

    @Test("eco_plano nos 7 planos de exemplos/ e planos da GUI (quando locais disponíveis)")
    func ecoPlanoExemplos() throws {
        let externos = try #require(objetoDe(try LeitorJSON.ler(textoVersionado("planejamento/planos_externos.json"))))
        #expect(externos.count == 7)
        let analises: [String: Analise] = [
            "sintetica": try Analise(json: LeitorJSON.ler(textoVersionado("analise/sintetica-completa/analise.json"))),
            "demo": try Analise(json: LeitorJSON.ler(textoVersionado("planejamento/analise_demo.json"))),
        ]

        var conferidos = 0
        for (nome, valor) in externos.pares {
            let o = try #require(objetoDe(valor))
            let caminho = try #require(o["arquivo"].flatMap(textoDe))
            let cru = try LeitorJSON.ler(String(contentsOf: resolverCaminhoExterno(caminho), encoding: .utf8))
            let normalizadoPython = try #require(o["normalizado"])
            let validacoes = try #require(o["validacoes"].flatMap(objetoDe))

            var algumAprovado = false
            for (chave, val) in validacoes.pares {
                let vo = try #require(objetoDe(val))
                let nomeAnalise = String(chave.split(separator: "|")[0])
                let stems: Set<String>? = vo["stems"].flatMap(listaDe).map { Set($0.compactMap(textoDe)) }
                if validarPlano(cru, analise: try #require(analises[nomeAnalise]), stems: stems).ok {
                    algumAprovado = true
                    break
                }
            }
            if algumAprovado {
                let swiftPlano = try Plano(json: cru)
                let cppPlano = try ecoPlano(cru)
                #expect(cppPlano == swiftPlano, "\(nome): Swift vs C++")
                #expect(cppPlano.paraDict() == normalizadoPython, "\(nome): contra Python")
                #expect(try ecoPlano(cppPlano.paraDict()) == cppPlano, "\(nome): idempotência")
                conferidos += 1
            }
        }
        #expect(conferidos >= 5)

        if Referencias.locaisDisponiveis {
            for musica in musicasLocais() {
                let arquivo = Referencias.locais.appendingPathComponent("\(musica)/planejamento/planos_externos.json")
                guard FileManager.default.fileExists(atPath: arquivo.path) else { continue }
                let analise = try Analise(json: LeitorJSON.ler(String(contentsOf: Referencias.locais.appendingPathComponent("\(musica)/analise/analise.json"), encoding: .utf8)))
                let locais = try #require(objetoDe(try LeitorJSON.ler(String(contentsOf: arquivo, encoding: .utf8))))
                for (nome, valor) in locais.pares {
                    let o = try #require(objetoDe(valor))
                    let caminho = try #require(o["arquivo"].flatMap(textoDe))
                    let cru = try LeitorJSON.ler(String(contentsOf: resolverCaminhoExterno(caminho), encoding: .utf8))
                    if validarPlano(cru, analise: analise, stems: nil).ok {
                        #expect(try ecoPlano(cru) == Plano(json: cru), "\(musica)/\(nome)")
                    }
                }
            }
        }
    }

    @Test("eco_plano nas bases do corpus, nos renders sintéticos e nas saídas das regras")
    func ecoPlanoCorpusEReferencias() throws {
        let bases = try #require(objetoDe(try LeitorJSON.ler(textoVersionado("planejamento/validacao_bases.json"))))
        let analises: [String: Analise] = [
            "sintetica": try Analise(json: LeitorJSON.ler(textoVersionado("analise/sintetica-completa/analise.json"))),
            "demo": try Analise(json: LeitorJSON.ler(textoVersionado("planejamento/analise_demo.json"))),
        ]
        var vistos = 0
        for (nomeAnalise, bloco) in bases.pares {
            let analise = try #require(analises[nomeAnalise])
            let planos = try #require(objetoDe(bloco)?["planos"].flatMap(objetoDe))
            for (nomeBase, planoJSON) in planos.pares where validarPlano(planoJSON, analise: analise, stems: ["vocals", "drums", "bass", "other"]).ok {
                #expect(try ecoPlano(planoJSON) == Plano(json: planoJSON), "\(nomeAnalise)/\(nomeBase)")
                vistos += 1
            }
        }
        #expect(vistos >= 14)

        // Todos os 8 arquivos de render/sintetica/*.json
        let pastaRender = Referencias.versionada("render/sintetica")
        let arquivosRender = try FileManager.default.contentsOfDirectory(at: pastaRender, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        #expect(arquivosRender.count == 8)
        for url in arquivosRender {
            let raiz = try #require(objetoDe(try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8))))
            let planoJSON = try #require(raiz["plano"])
            #expect(try ecoPlano(planoJSON) == Plano(json: planoJSON), "\(url.lastPathComponent)")
        }
    }

    @Test("semântica do `or`, padrões e fallback de `loop_compassos` quando vocal != loop")
    func semanticaDeDictEFallback() throws {
        let texto = #"""
        {
          "bpm": 124,
          "chave_desconhecida": [1, 2, 3],
          "tom": {"tonica": "Réb", "modo": "menor"},
          "justificativa": null,
          "secoes": [
            {
              "nome": "intro",
              "compassos": 8,
              "fonte": null,
              "vocal": "nenhum",
              "loop_compassos": "invalido_ignorado_quando_nao_loop",
              "baixo": null,
              "fx": null,
              "chops": {},
              "sintes": null,
              "extra": true
            },
            {
              "nome": "drop",
              "compassos": 8,
              "fonte": "S2",
              "vocal": "loop",
              "baixo": {"padrao": "x...x...x...x...", "graus": []},
              "chops": {"padrao": "x...x...x...x...", "graus": [], "fonte": null},
              "sintes": [
                {"instrumento": "piano", "graus": null, "seguir_original": false},
                {"instrumento": "supersaw", "padrao": "x...............", "graus": [1, 3]}
              ]
            },
            {
              "nome": "outro",
              "compassos": 4,
              "vocal": "stutter",
              "fonte": "S1",
              "loop_compassos": 9223372036854775808,
              "sintes": [
                {"instrumento": "orgao", "padrao": "x...............", "seguir_original": null}
              ]
            }
          ]
        }
        """#
        let json = try LeitorJSON.ler(texto)
        let swiftPlano = try Plano(json: json)
        let cppPlano = try Plano(json: chamarDiagnosticoJSON("eco_plano", texto))
        #expect(cppPlano == swiftPlano)
        #expect(cppPlano.tom == Tonalidade(tonica: 1, modo: .menor))
        #expect(cppPlano.secoes[0].loopCompassos == 2)
        #expect(cppPlano.secoes[0].chops == nil)
        #expect(cppPlano.secoes[1].baixo.graus == [1])
        #expect(cppPlano.secoes[1].chops?.graus == [1])
        #expect(cppPlano.secoes[1].chops?.fonte == "")
        #expect(cppPlano.secoes[1].sintes[0].seguirOriginal == false)
        #expect(cppPlano.secoes[1].sintes[1].seguirOriginal == true)
        #expect(cppPlano.secoes[2].loopCompassos == 2)
        #expect(cppPlano.secoes[2].sintes[0].seguirOriginal == false)
    }

    @Test("propriedade: todo plano mutado válido tem eco_plano no C++ idêntico ao Plano(json:) do Swift")
    func propriedadePlanosMutados() async throws {
        let bases = try #require(objetoDe(try LeitorJSON.ler(textoVersionado("planejamento/validacao_bases.json"))))
        let analise = try Analise(json: LeitorJSON.ler(textoVersionado("analise/sintetica-completa/analise.json")))
        let planosBase: [JSONValor] = [
            try #require(bases["sintetica"].flatMap(objetoDe)?["planos"].flatMap(objetoDe)?["completo_funk"]),
            try #require(bases["sintetica"].flatMap(objetoDe)?["planos"].flatMap(objetoDe)?["completo_house"]),
        ]

        await propertyCheck(count: 300, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = MutadorDePlano(semente: semente)
            let base = g.escolher(planosBase)
            let mutado = g.mutar(base, vezes: 1 + g.inteiro(3))
            guard validarPlano(mutado, analise: analise, stems: nil).ok else { return }
            let swiftPlano = try Plano(json: mutado)
            let cppPlano = try ecoPlano(mutado)
            #expect(cppPlano == swiftPlano)
        }
    }

    @Test("propriedade: todo plano gerado por PlanejadorPorRegras e toda Analise gerada batem no eco Swift↔C++")
    func propriedadeAnaliseERegras() async throws {
        let estilos = EstiloDeRegras.allCases
        let qualidades: [QualidadeDoAcorde] = [.maior, .menor, .cinco, .indefinida]
        let conjuntosDeStems: [Set<String>?] = [
            ["vocals", "drums", "bass", "other"],
            ["vocals"],
            ["vocals", "other"],
            ["vocals", "instrumental"],
            nil,
        ]

        await propertyCheck(count: 100, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = MutadorDePlano(semente: semente)
            let bpm = (g.real(75.0, 185.0) * 10.0).rounded() / 10.0
            let nSecoes = 1 + g.inteiro(8)
            var secoes: [Secao] = []
            var inicio = 0
            for i in 0..<nSecoes {
                let comp = 4 * (1 + g.inteiro(4))
                secoes.append(Secao(
                    id: "S\(i + 1)",
                    rotulo: String(UnicodeScalar(65 + g.inteiro(4))!),
                    compassoInicio: inicio,
                    compassos: comp,
                    energia: (g.real(0.0, 1.0) * 100.0).rounded() / 100.0,
                    vocal: (g.real(0.0, 1.0) * 100.0).rounded() / 100.0
                ))
                inicio += comp
            }
            let spb = 240.0 / bpm
            let inicios = (0...inicio).map { Double($0) * spb }
            let notasBaixo = g.sorte(0.85) ? (0..<inicio).map { _ in g.sorte(0.15) ? -1 : g.inteiro(12) } : []
            let acordes: [Acorde] = g.sorte(0.85) ? (0..<inicio).map { _ in
                let q = g.escolher(qualidades)
                return q == .indefinida ? Acorde(tonica: -1, qualidade: .indefinida) : Acorde(tonica: g.inteiro(12), qualidade: q)
            } : []
            let analise = Analise(
                bpm: bpm,
                tonalidade: Tonalidade(tonica: g.inteiro(12), modo: g.sorte(0.5) ? .maior : .menor),
                iniciosCompasso: inicios,
                secoes: secoes,
                duracao: inicios.last ?? 0.0,
                notasBaixo: notasBaixo,
                acordes: acordes
            )

            // Property 2 (Analise): Analise(json: eco(a)) == a
            let analiseEcoada = try ecoAnalise(analise.paraDict())
            #expect(analiseEcoada == analise)

            // Property 2 (Plano das regras): Plano(json: eco(p)) == Plano(json: p)
            let estilo = g.escolher(estilos)
            let bpmAlvo: Double = g.sorte(0.3) ? 124.0 : g.real(60.0, 200.0).rounded()
            let stems = g.escolher(conjuntosDeStems)
            let planejador = PlanejadorPorRegras(bpmAlvo: bpmAlvo, estilo: estilo)
            let planoJSON = planejador.planejar(analise, stems: stems)
            #expect(validarPlano(planoJSON, analise: analise, stems: stems).ok)
            let planoSwift = try Plano(json: planoJSON)
            let planoCpp = try ecoPlano(planoJSON)
            #expect(planoCpp == planoSwift)
        }
    }

    @Test("JSON ou domínio inválido devolve RM_ERRO_ENTRADA com mensagem UTF-8")
    func entradasInvalidas() {
        let casos: [(String, String)] = [
            ("eco_plano", "[]"),
            ("eco_plano", #"{"secoes": []}"#),
            ("eco_plano", #"{"bpm": 120, "kit": "trap", "secoes": []}"#),
            ("eco_plano", #"{"bpm": 120, "secoes": [{"nome": "a", "compassos": 4, "vocal": "loop", "loop_compassos": "dois"}]}"#),
            ("eco_analise", "[]"),
            ("eco_analise", #"{"bpm": 120, "tonalidade": {"tonica": 12, "modo": "maior"}, "inicios_compasso": [0, 2], "secoes": [], "duracao": 2}"#),
            ("eco_analise", #"{"bpm": 120, "tonalidade": {"tonica": 0, "modo": "dorico"}, "inicios_compasso": [0, 2], "secoes": [], "duracao": 2}"#),
        ]
        for (primitiva, payload) in casos {
            var erro: OpaquePointer?
            let status = rm_diagnostico_para_teste(primitiva, payload, &erro)
            let mensagem = consumir(erro)
            #expect(status == Int32(RM_ERRO_ENTRADA.rawValue), "\(primitiva) com \(payload)")
            #expect(!mensagem.isEmpty, "\(primitiva) sem mensagem")
        }
    }
}
