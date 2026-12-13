import Foundation
import Testing
@testable import RemixCore

// Tarefa 34.12 (Modelo 9, Requisitos 37.2 e 37.3): o campo `secoes[].breque` do formato 2, que só a F-BREQUE-COM-CAUDA honra, entra no
// `CampoDoFormato2.catalogo`. `breque.tempos` é 1, 2 ou 4 e `breque.cauda` é booleano; os dois são opcionais (sem eles, 1 tempo e com cauda).
// `breque` e `pausa_antes_do_drop` na mesma seção são erro: o equivalente de `pausa_antes_do_drop` é `{"tempos": 1, "cauda": false}`.

/// O primeiro plano base do corpus da validação (2.8), com a análise dele, e o nome da seção 2.
private func base() throws -> (analise: Analise, plano: JSONValor, nome: String) {
    let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
    let bloco = try #require(bases.pares.first)
    let plano = try #require(bloco.valor["planos"]?.objeto?.pares.first?.valor)
    let nome = try #require(plano["secoes"]?.lista?[1]["nome"]?.texto)
    return (try AnalisesDeReferencia.carregar(bloco.chave), plano, nome)
}

/// O plano com `valor` no `breque` da seção 2 (índice 1) e, se pedido, `pausa_antes_do_drop` nos efeitos dela; sem `pausa`, a seção fica sem ela.
private func comBreque(_ plano: JSONValor, _ valor: JSONValor, pausa: Bool = false) throws -> JSONValor {
    guard case .objeto(var objeto) = plano, case .lista(var secoes)? = objeto["secoes"], case .objeto(var secao) = secoes[1] else {
        throw ErroDeModelo("plano sem a seção 2")
    }
    var fx: [JSONValor] = []
    if case .lista(let lista)? = secao["fx"] { fx = lista.filter { $0 != .texto("pausa_antes_do_drop") } }
    if pausa { fx.append(.texto("pausa_antes_do_drop")) }
    secao["fx"] = .lista(fx)
    secao["breque"] = valor
    secoes[1] = .objeto(secao)
    objeto["secoes"] = .lista(secoes)
    return .objeto(objeto)
}

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo breque do formato 2 (tarefa 34.12)")
struct BrequeDoPlanoTests {
    @Test("o catálogo do formato 2 tem o breque, honrado pela F-BREQUE-COM-CAUDA, depois do grave")
    func noCatalogo() {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["grave", "breque", "groove", "saturacao", "master", "bateria_pecas", "reverb"])
        #expect(CampoDoFormato2.catalogo.first { $0.nome == "breque" }?.flag == "F-BREQUE-COM-CAUDA")
    }

    @Test("valores válidos de breque validam como o plano sem o campo: tempos 1, 2 ou 4, cauda verdadeira ou falsa, objeto vazio e nulos")
    func valoresValidos() throws {
        let (analise, plano, _) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(try comBreque(plano, .nulo), analise: analise, stems: todos)
        #expect(semCampo.ok, "\(semCampo.erros)")
        for valor in [objeto(("tempos", .inteiro(1)), ("cauda", .booleano(true))), objeto(("tempos", .inteiro(2))),
                      objeto(("tempos", .inteiro(4)), ("cauda", .booleano(false))), objeto(("cauda", .booleano(false))), objeto(),
                      objeto(("tempos", .nulo)), objeto(("tempos", .inteiro(1)), ("cauda", .nulo))] {
            #expect(validarPlano(try comBreque(plano, valor), analise: analise, stems: todos) == semCampo, "\(valor)")
        }
        // breque nulo com pausa_antes_do_drop não é erro: nulo é como ausente
        #expect(validarPlano(try comBreque(plano, .nulo, pausa: true), analise: analise, stems: todos).ok)
    }

    @Test("valores inválidos de breque dão um erro a mais, com a mensagem e o prefixo da seção, e breque com pausa_antes_do_drop na seção também")
    func valoresInvalidos() throws {
        let (analise, plano, nome) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(try comBreque(plano, .nulo), analise: analise, stems: todos)
        let prefixo = "Seção 2 (\(nome))"
        let casos: [(JSONValor, Bool, String)] = [
            (.inteiro(1), false, "\(prefixo): breque deve ser um objeto com 'tempos' e 'cauda'."),
            (.lista([]), false, "\(prefixo): breque deve ser um objeto com 'tempos' e 'cauda'."),
            (objeto(("tempos", .inteiro(3))), false, "\(prefixo): breque.tempos deve ser 1, 2 ou 4."),
            (objeto(("tempos", .inteiro(8))), false, "\(prefixo): breque.tempos deve ser 1, 2 ou 4."),
            (objeto(("tempos", .real(2))), false, "\(prefixo): breque.tempos deve ser 1, 2 ou 4."),
            (objeto(("tempos", .texto("1"))), false, "\(prefixo): breque.tempos deve ser 1, 2 ou 4."),
            (objeto(("tempos", .booleano(true))), false, "\(prefixo): breque.tempos deve ser 1, 2 ou 4."),
            (objeto(("cauda", .texto("sim"))), false, "\(prefixo): breque.cauda deve ser true ou false."),
            (objeto(("cauda", .inteiro(1))), false, "\(prefixo): breque.cauda deve ser true ou false."),
            (objeto(("tempos", .inteiro(1)), ("eco", .booleano(true))), false, "\(prefixo): breque só aceita 'tempos' e 'cauda' (recebi 'eco')."),
            (objeto(("tempos", .inteiro(1))), true, "\(prefixo): breque e pausa_antes_do_drop na mesma seção; use um só."),
        ]
        for (valor, pausa, mensagem) in casos {
            let r = validarPlano(try comBreque(plano, valor, pausa: pausa), analise: analise, stems: todos)
            #expect(r.erros == semCampo.erros + [mensagem], "\(valor): \(r.erros)")
            #expect(r.avisos == semCampo.avisos, "\(valor)")
        }
    }

    @Test("o leitor guarda o breque e o escritor o grava depois dos campos de sempre, com \"formato\": 2 na frente; ida e volta iguais")
    func leitorEEscritor() throws {
        let (_, plano, _) = try base()
        let valor = objeto(("tempos", .inteiro(2)), ("cauda", .booleano(true)))
        let lido = try Plano(json: try comBreque(plano, valor))
        #expect(lido.secoes[1].camposDoFormato2["breque"] == valor)
        let escrito = lido.paraDict()
        #expect(escrito.objeto?.chaves.first == "formato" && escrito["formato"] == .inteiro(2))
        #expect(escrito["secoes"]?.lista?[1].objeto?.chaves.last == "breque")
        #expect(try Plano(json: escrito) == lido)
    }
}
