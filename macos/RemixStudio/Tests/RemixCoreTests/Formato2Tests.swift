import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.5 (D23, Modelo 9, Requisitos 37.1, 37.2 e 37.5), com o formato 2 como padrão (decisão do usuário em 01/12/2026, R9): um plano sem
// `formato` é do formato 2, e os planos de antes, que não têm campo do formato 2, validam e decodificam como sempre (a paridade da validação
// segue em `ValidacaoTests`). `formato`, quando vem, só aceita o inteiro 2. Os campos do formato 2 vêm do `CampoDoFormato2.catalogo`, que
// nasce vazio, como o catálogo de flags: `grave` entra na 34.1 e `breque` na 34.12. Até lá, os casos com campo usam um catálogo sintético.

/// Um campo sintético do formato 2: só aceita `true`, e só vale com a flag F-TESTE.
private let campoDeTeste = CampoDoFormato2(nome: "teste_v2", flag: "F-TESTE") { valor, _, prefixo in
    valor == .booleano(true) ? [] : ["\(prefixo): teste_v2 deve ser true."]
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

private func comChave(_ plano: JSONValor, _ chave: String, _ valor: JSONValor) -> JSONValor {
    guard case .objeto(var objeto) = plano else { return plano }
    objeto[chave] = valor
    return .objeto(objeto)
}

/// O plano com `valor` no campo `campo` da seção `indice`.
private func comCampoNaSecao(_ plano: JSONValor, _ indice: Int, _ campo: String, _ valor: JSONValor) throws -> JSONValor {
    guard case .objeto(var objeto) = plano, case .lista(var secoes)? = objeto["secoes"], case .objeto(var secao) = secoes[indice] else {
        throw ErroDeModelo("plano sem a seção \(indice)")
    }
    secao[campo] = valor
    secoes[indice] = .objeto(secao)
    objeto["secoes"] = .lista(secoes)
    return .objeto(objeto)
}

@Suite("Formato 2 do plano (tarefa 33.5, padrão desde a R9)")
struct Formato2Tests {
    @Test("um plano sem formato já é do formato 2: com \"formato\": 2, a validação dá os mesmos erros e avisos, nos planos base e em mutações deles")
    func formatoDoisExplicito() throws {
        let todos = try AnalisesDeReferencia.conjunto("todos")
        var g = GeradorAleatorio(semente: 0x33_05)
        var casos = 0
        for (rotulo, analise, base) in try bases() {
            for k in 0..<40 {
                let plano = k == 0 ? base : GeradoresDePlano.mutar(base, &g, vezes: 1 + k % 3)
                guard case .objeto = plano else { continue }
                let semFormato = validarPlano(plano, analise: analise, stems: todos)
                let comFormato = validarPlano(comChave(plano, "formato", .inteiro(2)), analise: analise, stems: todos)
                #expect(comFormato == semFormato, "\(rotulo), mutação \(k): \(comFormato) contra \(semFormato)")
                casos += 1
            }
        }
        #expect(casos > 100)
    }

    @Test("\"formato\" só aceita o inteiro 2: 1, 3, 2.0, \"2\", true, null e [] dão um erro a mais, com a mensagem, e o resto da validação não muda")
    func formatoRecusado() throws {
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let (rotulo, analise, base) = try #require(try bases().first)
        let semFormato = validarPlano(base, analise: analise, stems: todos)
        #expect(semFormato.ok, "\(rotulo): \(semFormato.erros)")
        for (valor, repr) in [(JSONValor.inteiro(1), "1"), (.inteiro(3), "3"), (.real(2), "2.0"), (.texto("2"), "'2'"), (.booleano(true), "True"),
                              (.nulo, "None"), (.lista([]), "[]")] {
            let r = validarPlano(comChave(base, "formato", valor), analise: analise, stems: todos)
            #expect(r.erros == ["formato deve ser o inteiro 2 (recebi \(repr)); sem 'formato', o plano já é do formato 2."], "\(repr): \(r.erros)")
            #expect(r.avisos == semFormato.avisos, "\(repr)")
        }
    }

    @Test("um campo do catálogo do formato 2 é validado em cada seção que o traz, com ou sem \"formato\"; nulo é como ausente; fora do catálogo, é ignorado como antes")
    func campoValidado() throws {
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let (_, analise, base) = try #require(try bases().first)
        let limpo = validarPlano(base, analise: analise, stems: todos)
        let certo = try comCampoNaSecao(base, 1, "teste_v2", .booleano(true))
        #expect(validarPlano(certo, analise: analise, stems: todos, camposDoFormato2: [campoDeTeste]) == limpo)
        #expect(validarPlano(try comCampoNaSecao(base, 1, "teste_v2", .nulo), analise: analise, stems: todos, camposDoFormato2: [campoDeTeste]) == limpo)
        let errado = try comCampoNaSecao(base, 1, "teste_v2", .inteiro(7))
        let nome = try #require(base["secoes"]?.lista?[1]["nome"]?.texto)
        for plano in [errado, comChave(errado, "formato", .inteiro(2))] {
            let r = validarPlano(plano, analise: analise, stems: todos, camposDoFormato2: [campoDeTeste])
            #expect(r.erros == ["Seção 2 (\(nome)): teste_v2 deve ser true."], "\(r.erros)")
        }
        // sem o campo no catálogo, a chave é desconhecida e o validador a ignora, como o do Python
        #expect(validarPlano(errado, analise: analise, stems: todos) == limpo)
    }

    @Test("o leitor guarda os campos do catálogo e o escritor os grava de volta, com \"formato\": 2 na frente; sem campo do formato 2, o JSON escrito não muda")
    func leitorEEscritor() throws {
        let (_, _, base) = try #require(try bases().first)
        let semCampo = try Plano(json: base)
        #expect(semCampo.paraDict()["formato"] == nil)
        #expect(try Plano(json: comChave(base, "formato", .inteiro(2))).paraDict() == semCampo.paraDict())
        #expect(semCampo.secoes.allSatisfy { $0.camposDoFormato2.count == 0 })

        let comCampo = try Plano(json: try comCampoNaSecao(base, 1, "teste_v2", .booleano(true)), camposDoFormato2: [campoDeTeste])
        #expect(comCampo.secoes[1].camposDoFormato2["teste_v2"] == .booleano(true))
        let escrito = comCampo.paraDict()
        #expect(escrito.objeto?.chaves.first == "formato" && escrito["formato"] == .inteiro(2))
        #expect(escrito["secoes"]?.lista?[1]["teste_v2"] == .booleano(true))
        #expect(escrito["secoes"]?.lista?[1].objeto?.chaves.last == "teste_v2", "o campo do formato 2 vai depois dos campos de sempre")
        #expect(try Plano(json: escrito, camposDoFormato2: [campoDeTeste]) == comCampo, "ida e volta")
        // o mesmo plano lido sem o campo no catálogo: a chave fica de fora, e o escritor volta ao JSON de sempre
        #expect(try Plano(json: escrito).paraDict() == semCampo.paraDict())
    }

    @Test("o leitor recusa \"formato\" diferente do inteiro 2; o catálogo de campos tem nomes únicos e cada um aponta uma flag")
    func leitorRecusaECatalogo() throws {
        let (_, _, base) = try #require(try bases().first)
        for valor in [JSONValor.inteiro(3), .real(2), .texto("2"), .nulo] {
            #expect(throws: ErroDeModelo("Plano: 'formato' só aceita o inteiro 2.")) { try Plano(json: comChave(base, "formato", valor)) }
        }
        let nomes = CampoDoFormato2.catalogo.map(\.nome)
        #expect(Set(nomes).count == nomes.count && CampoDoFormato2.catalogo.allSatisfy { $0.flag.hasPrefix("F-") })
        print("CAMPOS DO FORMATO 2: \(CampoDoFormato2.catalogo.map { "\($0.nome) (\($0.flag))" })")
    }
}
