import Foundation
import PropertyBased
import Synchronization
import Testing
@testable import RemixCore

// Tarefa 34.2, Property 29: compatibilidade do formato do plano (Requisitos 37.1 e 37.4). Primeira frase: todo plano sem campo do formato 2 (os de
// `exemplos/`, os 2 da GUI e os gerados), com ou sem "formato": 2, valida e decodifica no código das fases de qualidade como na paridade
// (Propriedades 3 e 4). Aqui, os planos de `exemplos/` e da GUI são conferidos contra as validações e a forma normalizada gravadas do Python, já
// com "formato": 2; os gerados, contra o mesmo plano sem "formato". Os campos do formato 2 nos valores de antes (`grave` compartilhado e
// `breque` fora das seções com `pausa_antes_do_drop`) não mudam a validação nem o resto do plano. A segunda frase, o render sem flags, fica no
// alvo do motor: `SemFlagsTests.planosFormato2` (o `grave`) e `SemFlagsTests.planosFormato2ComBreque` (o `breque`, desde a 34.12).

private struct PlanoExterno {
    let nome: String
    let cru: JSONValor
    let normalizadoPeloPython: JSONValor
    let validacoes: ObjetoJSON
}

private func resolverCaminho(_ caminho: String) -> URL {
    let base = caminho.hasPrefix("gui/") ? Referencias.repositorio.appendingPathComponent(".stems") : Referencias.repositorio
    return base.appendingPathComponent(caminho)
}

private func carregar(_ arquivo: URL) throws -> [PlanoExterno] {
    let tudo = try #require(LeitorJSON.ler(String(contentsOf: arquivo, encoding: .utf8)).objeto)
    return try tudo.pares.map { nome, valor in
        let o = try #require(valor.objeto)
        let caminho = try #require(o["arquivo"]?.texto)
        let cru = try LeitorJSON.ler(String(contentsOf: resolverCaminho(caminho), encoding: .utf8))
        return PlanoExterno(nome: nome, cru: cru, normalizadoPeloPython: try #require(o["normalizado"]), validacoes: try #require(o["validacoes"]?.objeto))
    }
}

private func comFormato2(_ plano: JSONValor) -> JSONValor {
    guard case .objeto(var objeto) = plano else { return plano }
    objeto["formato"] = .inteiro(2)
    return .objeto(objeto)
}

/// Os planos base do corpus da validação (2.8), com a análise de cada um.
private func bases() throws -> [(rotulo: String, analise: Analise, plano: JSONValor)] {
    let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
    var lista: [(rotulo: String, analise: Analise, plano: JSONValor)] = []
    for (nome, bloco) in bases.pares {
        let analise = try AnalisesDeReferencia.carregar(nome)
        for (base, plano) in try #require(bloco["planos"]?.objeto).pares { lista.append(("\(nome)/\(base)", analise, plano)) }
    }
    return lista
}

private func temPausa(_ secao: ObjetoJSON) -> Bool {
    if case .lista(let fx)? = secao["fx"] { return fx.contains(.texto("pausa_antes_do_drop")) }
    return false
}

/// O plano com os campos do formato 2 nos valores de antes: `grave` compartilhado (o render sem a flag) em toda seção e `breque` com o
/// equivalente da pausa (`{"tempos": 1, "cauda": false}`) nas seções sem `pausa_antes_do_drop`, onde ele é permitido. Devolve também quantos
/// campos entraram.
private func comCamposDeAntes(_ plano: JSONValor) -> (plano: JSONValor, campos: Int) {
    guard case .objeto(var objeto) = plano, case .lista(let secoes)? = objeto["secoes"] else { return (plano, 0) }
    var campos = 0
    objeto["secoes"] = .lista(secoes.map { item in
        guard case .objeto(var secao) = item else { return item }
        secao["grave"] = .objeto(ObjetoJSON([("dono", .texto("compartilhado"))]))
        campos += 1
        if !temPausa(secao) {
            secao["breque"] = .objeto(ObjetoJSON([("tempos", .inteiro(1)), ("cauda", .booleano(false))]))
            campos += 1
        }
        return .objeto(secao)
    })
    return (.objeto(objeto), campos)
}

/// Um plano válido gerado a partir de uma semente: uma base do corpus, às vezes mutada (só fica a mutação que continua válida).
private func planoGerado(_ semente: UInt64, _ bases: [(rotulo: String, analise: Analise, plano: JSONValor)],
                         stems: Set<String>?) -> (rotulo: String, analise: Analise, plano: JSONValor) {
    var g = GeradorAleatorio(semente: semente)
    let base = bases[g.inteiro(bases.count)]
    let mutado = GeradoresDePlano.mutar(base.plano, &g, vezes: 1 + g.inteiro(3))
    let plano = g.sorte(0.5) && validarPlano(mutado, analise: base.analise, stems: stems).ok ? mutado : base.plano
    return (base.rotulo, base.analise, plano)
}

@Suite("Compatibilidade do formato do plano (Property 29, tarefa 34.2)")
struct FormatoDoPlanoTests {
    /// Confere cada validação gravada do Python com o plano já com "formato": 2 e, se alguma aprovou, a decodificação normalizada.
    private func conferir(_ plano: PlanoExterno, analises: [String: Analise]) throws -> Int {
        let explicito = comFormato2(plano.cru)
        var aprovados = 0
        for (chave, valor) in plano.validacoes.pares {
            let o = try #require(valor.objeto)
            let stems: Set<String>? = o["stems"]?.lista.map { Set($0.compactMap(\.texto)) }
            let obtido = validarPlano(explicito, analise: try #require(analises[String(chave.split(separator: "|")[0])]), stems: stems)
            let erros = try #require(o["erros"]?.lista).compactMap(\.texto), avisos = try #require(o["avisos"]?.lista).compactMap(\.texto)
            #expect(obtido.erros == erros && obtido.avisos == avisos, "\(plano.nome) contra \(chave), com \"formato\": 2: \(obtido.erros) / \(obtido.avisos)")
            if erros.isEmpty { aprovados += 1 }
        }
        if aprovados > 0 {
            let decodificado = try Plano(json: explicito)
            #expect(decodificado == (try Plano(json: plano.cru)), "\(plano.nome): o \"formato\": 2 mudou o plano decodificado")
            #expect(decodificado.paraDict() == plano.normalizadoPeloPython, "\(plano.nome): a forma normalizada mudou com \"formato\": 2")
        }
        return aprovados
    }

    @Test("os 7 planos de exemplos/, com \"formato\": 2: as validações do Python (12 combinações de análise e stems) e a forma normalizada não mudam")
    func exemplos() throws {
        let planos = try carregar(Referencias.versionada("planejamento/planos_externos.json"))
        #expect(planos.count == 7)
        let analises = ["sintetica": try AnalisesDeReferencia.carregar("sintetica"), "demo": try AnalisesDeReferencia.carregar("demo")]
        let comAprovacao = try planos.filter { try conferir($0, analises: analises) > 0 }.count
        #expect(comAprovacao >= 5)
    }

    @Test("os 2 planos da GUI e os planos das músicas reais, com \"formato\": 2: as validações do Python e a forma normalizada não mudam",
          .enabled(if: Referencias.locaisDisponiveis))
    func planosDaGUI() throws {
        var guiVistos = Set<String>()
        for musica in Referencias.musicasLocais() {
            let arquivo = Referencias.locais.appendingPathComponent("\(musica)/planejamento/planos_externos.json")
            guard FileManager.default.fileExists(atPath: arquivo.path) else { continue }
            let analise = try Analise(json: LeitorJSON.ler(String(contentsOf: Referencias.locais.appendingPathComponent("\(musica)/analise/analise.json"),
                                                                  encoding: .utf8)))
            for plano in try carregar(arquivo) {
                _ = try conferir(plano, analises: [musica: analise])
                if plano.nome.hasPrefix("gui_") { guiVistos.insert(plano.nome) }
            }
        }
        #expect(guiVistos.count == 2, "os dois jobs de 27/11: \(guiVistos)")
    }

    @Test("propriedade: um plano gerado, válido ou não, com ou sem \"formato\": 2, dá os mesmos erros e avisos; válido, decodifica no mesmo plano e escreve o mesmo JSON, sem \"formato\"")
    func geradosComESemFormato() async throws {
        let bases = try bases()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        await propertyCheck(count: 400, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let base = bases[g.inteiro(bases.count)]
            let plano = GeradoresDePlano.mutar(base.plano, &g, vezes: g.inteiro(4))
            guard case .objeto = plano else { return }
            let sem = validarPlano(plano, analise: base.analise, stems: todos)
            let com = validarPlano(comFormato2(plano), analise: base.analise, stems: todos)
            #expect(com == sem, "\(base.rotulo), semente \(semente)")
            guard sem.ok else { return }
            let lidoSem = try Plano(json: plano), lidoCom = try Plano(json: comFormato2(plano))
            #expect(lidoCom == lidoSem, "\(base.rotulo), semente \(semente)")
            #expect(EscritorJSON.escrever(lidoCom.paraDict()) == EscritorJSON.escrever(lidoSem.paraDict()))
            #expect(lidoCom.paraDict().objeto?["formato"] == nil, "o escritor marcou o formato 2 sem campo do formato 2")
        }
    }

    @Test("propriedade: os campos do formato 2 nos valores de antes (grave compartilhado e breque fora da pausa) não mudam a validação; o plano decodificado só ganha os campos, e o escritor os grava com \"formato\": 2")
    func camposNosValoresDeAntes() async throws {
        let bases = try bases()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        await propertyCheck(count: 300, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            let (rotulo, analise, plano) = planoGerado(semente, bases, stems: todos)
            let (comCampos, campos) = comCamposDeAntes(plano)
            #expect(campos > 0)
            #expect(validarPlano(comCampos, analise: analise, stems: todos) == validarPlano(plano, analise: analise, stems: todos), "\(rotulo), semente \(semente)")
            guard validarPlano(plano, analise: analise, stems: todos).ok else { return }
            var lido = try Plano(json: comCampos)
            #expect(lido.secoes.reduce(0) { $0 + $1.camposDoFormato2.count } == campos)
            let escrito = lido.paraDict()
            #expect(escrito.objeto?["formato"] == .inteiro(2), "\(rotulo): o escritor não marcou o formato 2")
            #expect(try Plano(json: escrito) == lido, "\(rotulo): o plano com os campos não volta igual do disco")
            for i in lido.secoes.indices { lido.secoes[i].camposDoFormato2 = ObjetoJSON() }
            #expect(lido == (try Plano(json: plano)), "\(rotulo), semente \(semente): os campos mudaram o resto do plano")
        }
    }

    @Test("propriedade: breque com pausa_antes_do_drop na mesma seção dá exatamente um erro a mais, com a seção, e os outros erros e avisos ficam na mesma ordem")
    func brequeComPausa() async throws {
        let bases = try bases()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let vistos = Mutex(0)
        await propertyCheck(count: 200, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            let (rotulo, analise, plano) = planoGerado(semente, bases, stems: todos)
            guard case .objeto(var objeto) = plano, case .lista(var secoes)? = objeto["secoes"],
                  let i = secoes.firstIndex(where: { if case .objeto(let s) = $0 { return temPausa(s) } else { return false } }),
                  case .objeto(var secao) = secoes[i], case .texto(let nome)? = secao["nome"] else { return }
            secao["breque"] = .objeto(ObjetoJSON([("tempos", .inteiro(2))]))
            secoes[i] = .objeto(secao)
            objeto["secoes"] = .lista(secoes)
            let antes = validarPlano(plano, analise: analise, stems: todos)
            let depois = validarPlano(.objeto(objeto), analise: analise, stems: todos)
            let rotuloDaSecao = nome.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "sem nome" : nome
            let novo = "Seção \(i + 1) (\(rotuloDaSecao)): breque e pausa_antes_do_drop na mesma seção; use um só."
            #expect(depois.erros.filter { $0 == novo }.count == 1, "\(rotulo), semente \(semente): \(depois.erros)")
            #expect(depois.erros.filter { $0 != novo } == antes.erros && depois.avisos == antes.avisos, "\(rotulo), semente \(semente)")
            vistos.withLock { $0 += 1 }
        }
        let total = vistos.withLock { $0 }
        #expect(total > 50, "poucos planos com pausa_antes_do_drop: \(total)")
    }
}
