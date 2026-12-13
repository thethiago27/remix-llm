import Foundation
import Testing
@testable import RemixCore

// Tarefa 34.1 (Modelo 9, Requisitos 37.2 e 37.3): o campo `secoes[].grave` do formato 2, que só a F-GRAVE-DUCK honra, entra no
// `CampoDoFormato2.catalogo`. `grave.dono` é kick, 808, baixo ou compartilhado (o padrão, que é o render sem a flag); `grave.ducking` fica em
// [0, 1] e só vale com um dono definido (kick, 808 ou baixo). O leitor guarda o campo e o escritor o devolve, com "formato": 2 na frente.

/// O primeiro plano base do corpus da validação (2.8), com a análise dele, e o nome da seção 2.
private func base() throws -> (analise: Analise, plano: JSONValor, nome: String) {
    let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
    let bloco = try #require(bases.pares.first)
    let plano = try #require(bloco.valor["planos"]?.objeto?.pares.first?.valor)
    let nome = try #require(plano["secoes"]?.lista?[1]["nome"]?.texto)
    return (try AnalisesDeReferencia.carregar(bloco.chave), plano, nome)
}

/// O plano com `valor` no `grave` da seção 2 (índice 1).
private func comGrave(_ plano: JSONValor, _ valor: JSONValor) throws -> JSONValor {
    guard case .objeto(var objeto) = plano, case .lista(var secoes)? = objeto["secoes"], case .objeto(var secao) = secoes[1] else {
        throw ErroDeModelo("plano sem a seção 2")
    }
    secao["grave"] = valor
    secoes[1] = .objeto(secao)
    objeto["secoes"] = .lista(secoes)
    return .objeto(objeto)
}

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo grave do formato 2 (tarefa 34.1)")
struct GraveDoPlanoTests {
    @Test("o catálogo do formato 2 tem o grave, honrado pela F-GRAVE-DUCK (e, desde a 34.12, o breque depois dele)")
    func noCatalogo() {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["grave", "breque", "groove", "saturacao", "master", "bateria_pecas", "reverb"])
        #expect(CampoDoFormato2.catalogo.first?.flag == "F-GRAVE-DUCK")
    }

    @Test("valores válidos de grave validam como o plano sem o campo: os quatro donos, ducking de 0 a 1 com dono definido, objeto vazio e nulos")
    func valoresValidos() throws {
        let (analise, plano, _) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(plano, analise: analise, stems: todos)
        #expect(semCampo.ok, "\(semCampo.erros)")
        for valor in [objeto(("dono", .texto("kick"))), objeto(("dono", .texto("808")), ("ducking", .real(0.5))),
                      objeto(("dono", .texto("baixo")), ("ducking", .inteiro(0))), objeto(("dono", .texto("kick")), ("ducking", .inteiro(1))),
                      objeto(("dono", .texto("compartilhado"))), objeto(), objeto(("dono", .nulo)), objeto(("dono", .texto("kick")), ("ducking", .nulo)),
                      .nulo] {
            #expect(validarPlano(try comGrave(plano, valor), analise: analise, stems: todos) == semCampo, "\(valor)")
        }
    }

    @Test("valores inválidos de grave dão um erro a mais, com a mensagem e o prefixo da seção")
    func valoresInvalidos() throws {
        let (analise, plano, nome) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(plano, analise: analise, stems: todos)
        let prefixo = "Seção 2 (\(nome))"
        let casos: [(JSONValor, String)] = [
            (.texto("kick"), "\(prefixo): grave deve ser um objeto com 'dono' e, se quiser, 'ducking'."),
            (.lista([]), "\(prefixo): grave deve ser um objeto com 'dono' e, se quiser, 'ducking'."),
            (objeto(("dono", .texto("bumbo"))), "\(prefixo): grave.dono deve ser um de kick, 808, baixo, compartilhado."),
            (objeto(("dono", .inteiro(808))), "\(prefixo): grave.dono deve ser um de kick, 808, baixo, compartilhado."),
            (objeto(("dono", .texto("kick")), ("ducking", .real(1.5))), "\(prefixo): grave.ducking deve ser um número entre 0 e 1."),
            (objeto(("dono", .texto("kick")), ("ducking", .real(-0.1))), "\(prefixo): grave.ducking deve ser um número entre 0 e 1."),
            (objeto(("dono", .texto("kick")), ("ducking", .booleano(true))), "\(prefixo): grave.ducking deve ser um número entre 0 e 1."),
            (objeto(("dono", .texto("kick")), ("ducking", .texto("0.5"))), "\(prefixo): grave.ducking deve ser um número entre 0 e 1."),
            (objeto(("ducking", .real(0.5))), "\(prefixo): grave.ducking só vale com grave.dono kick, 808 ou baixo."),
            (objeto(("dono", .texto("compartilhado")), ("ducking", .real(0.5))), "\(prefixo): grave.ducking só vale com grave.dono kick, 808 ou baixo."),
            (objeto(("dono", .texto("kick")), ("volume", .inteiro(1))), "\(prefixo): grave só aceita 'dono' e 'ducking' (recebi 'volume')."),
        ]
        for (valor, mensagem) in casos {
            let r = validarPlano(try comGrave(plano, valor), analise: analise, stems: todos)
            #expect(r.erros == semCampo.erros + [mensagem], "\(valor): \(r.erros)")
            #expect(r.avisos == semCampo.avisos, "\(valor)")
        }
    }

    @Test("o leitor guarda o grave e o escritor o grava depois dos campos de sempre, com \"formato\": 2 na frente; ida e volta iguais")
    func leitorEEscritor() throws {
        let (_, plano, _) = try base()
        let valor = objeto(("dono", .texto("808")), ("ducking", .real(0.5)))
        let lido = try Plano(json: try comGrave(plano, valor))
        #expect(lido.secoes[1].camposDoFormato2["grave"] == valor)
        #expect(lido.secoes.enumerated().allSatisfy { $0.offset == 1 || $0.element.camposDoFormato2.count == 0 })
        let escrito = lido.paraDict()
        #expect(escrito.objeto?.chaves.first == "formato" && escrito["formato"] == .inteiro(2))
        #expect(escrito["secoes"]?.lista?[1].objeto?.chaves.last == "grave")
        #expect(try Plano(json: escrito) == lido)
        // grave nulo é como ausente: o plano volta ao JSON de sempre
        #expect(try Plano(json: try comGrave(plano, .nulo)).paraDict() == (try Plano(json: plano)).paraDict())
    }
}
