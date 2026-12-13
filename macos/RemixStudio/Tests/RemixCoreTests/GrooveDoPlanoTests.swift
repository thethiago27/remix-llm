import Foundation
import Testing
@testable import RemixCore

// Tarefa 47.1 (design de 09/12/2026, Frente B): o campo `secoes[].groove` do formato 2, que só a F-GROOVE-SIMBOLICO honra, entra no
// `CampoDoFormato2.catalogo` depois do breque. `variacao` e `humanizar` de 0 a 1, `fills` nenhum, sutil ou frase, `transicoes_baixo` booleano;
// todos opcionais. O schema de obter_schema_plano só o mostra com a flag.

/// O primeiro plano base do corpus da validação (2.8), com a análise dele, e o nome da seção 2.
private func base() throws -> (analise: Analise, plano: JSONValor, nome: String) {
    let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
    let bloco = try #require(bases.pares.first)
    let plano = try #require(bloco.valor["planos"]?.objeto?.pares.first?.valor)
    let nome = try #require(plano["secoes"]?.lista?[1]["nome"]?.texto)
    return (try AnalisesDeReferencia.carregar(bloco.chave), plano, nome)
}

/// O plano com `valor` no `groove` da seção 2 (índice 1).
private func comGroove(_ plano: JSONValor, _ valor: JSONValor) throws -> JSONValor {
    guard case .objeto(var objeto) = plano, case .lista(var secoes)? = objeto["secoes"], case .objeto(var secao) = secoes[1] else {
        throw ErroDeModelo("plano sem a seção 2")
    }
    secao["groove"] = valor
    secoes[1] = .objeto(secao)
    objeto["secoes"] = .lista(secoes)
    return .objeto(objeto)
}

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo groove do formato 2 (tarefa 47.1)")
struct GrooveDoPlanoTests {
    @Test("o catálogo do formato 2 tem o groove, honrado pela F-GROOVE-SIMBOLICO, depois do breque")
    func noCatalogo() {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["grave", "breque", "groove", "saturacao", "master", "bateria_pecas", "reverb"])  // saturacao, master e reverb na raiz
        #expect(CampoDoFormato2.catalogo.first { $0.nome == "groove" }?.flag == "F-GROOVE-SIMBOLICO")
    }

    @Test("valores válidos de groove validam como o plano sem o campo, com e sem a flag: as quatro chaves nos limites, objeto vazio e nulos")
    func valoresValidos() throws {
        let (analise, plano, _) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(try comGroove(plano, .nulo), analise: analise, stems: todos)
        #expect(semCampo.ok, "\(semCampo.erros)")
        let validos: [JSONValor] = [
            objeto(("variacao", .real(0.5)), ("fills", .texto("frase")), ("humanizar", .real(0.35)), ("transicoes_baixo", .booleano(true))),
            objeto(("variacao", .inteiro(0)), ("humanizar", .inteiro(1))), objeto(("fills", .texto("nenhum"))), objeto(("fills", .texto("sutil"))),
            objeto(("transicoes_baixo", .booleano(false))), objeto(), objeto(("variacao", .nulo), ("fills", .nulo)),
        ]
        for valor in validos {
            #expect(validarPlano(try comGroove(plano, valor), analise: analise, stems: todos) == semCampo, "\(valor)")
            #expect(validarPlano(try comGroove(plano, valor), analise: analise, stems: todos, flags: ["F-GROOVE-SIMBOLICO"]) == semCampo, "\(valor)")
        }
    }

    @Test("valores inválidos de groove dão um erro a mais cada, com a mensagem e o prefixo da seção")
    func valoresInvalidos() throws {
        let (analise, plano, nome) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(try comGroove(plano, .nulo), analise: analise, stems: todos)
        let prefixo = "Seção 2 (\(nome))"
        let casos: [(JSONValor, String)] = [
            (.texto("frase"), "\(prefixo): groove deve ser um objeto com 'variacao', 'fills', 'humanizar' e 'transicoes_baixo'."),
            (.lista([]), "\(prefixo): groove deve ser um objeto com 'variacao', 'fills', 'humanizar' e 'transicoes_baixo'."),
            (objeto(("variacao", .real(1.5))), "\(prefixo): groove.variacao deve ser um número entre 0 e 1."),
            (objeto(("variacao", .real(-0.1))), "\(prefixo): groove.variacao deve ser um número entre 0 e 1."),
            (objeto(("variacao", .booleano(true))), "\(prefixo): groove.variacao deve ser um número entre 0 e 1."),
            (objeto(("humanizar", .texto("0.3"))), "\(prefixo): groove.humanizar deve ser um número entre 0 e 1."),
            (objeto(("fills", .texto("muito"))), "\(prefixo): groove.fills deve ser um de nenhum, sutil, frase."),
            (objeto(("fills", .inteiro(1))), "\(prefixo): groove.fills deve ser um de nenhum, sutil, frase."),
            (objeto(("transicoes_baixo", .inteiro(1))), "\(prefixo): groove.transicoes_baixo deve ser true ou false."),
            (objeto(("swing", .real(0.2))), "\(prefixo): groove só aceita 'variacao', 'fills', 'humanizar' e 'transicoes_baixo' (recebi 'swing')."),
        ]
        for (valor, mensagem) in casos {
            let r = validarPlano(try comGroove(plano, valor), analise: analise, stems: todos)
            #expect(r.erros == semCampo.erros + [mensagem], "\(valor): \(r.erros)")
            #expect(r.avisos == semCampo.avisos, "\(valor)")
        }
    }

    @Test("o leitor guarda o groove e o escritor o grava depois dos campos de sempre; ida e volta iguais")
    func leitorEEscritor() throws {
        let (_, plano, _) = try base()
        let valor = objeto(("variacao", .real(0.7)), ("fills", .texto("sutil")))
        let lido = try Plano(json: try comGroove(plano, valor))
        #expect(lido.secoes[1].camposDoFormato2["groove"] == valor)
        let escrito = lido.paraDict()
        #expect(escrito["formato"] == .inteiro(2) && escrito["secoes"]?.lista?[1].objeto?.chaves.last == "groove")
        #expect(try Plano(json: escrito) == lido)
    }

    @Test("o schema de obter_schema_plano: sem a flag, sem o groove; com ela, o groove nas propriedades da seção, com os limites e o padrão na descrição")
    func schema() throws {
        let (analise, _, _) = try base()
        let propriedades = ["properties", "secoes", "items", "properties"]
        func valor(_ schema: JSONValor, _ caminho: [String]) -> JSONValor? {
            caminho.reduce(Optional(schema)) { atual, chave in if case .objeto(let o)? = atual { o[chave] } else { nil } }
        }
        let sem = SchemaDoFormato2.para(analise, stems: nil, flags: [])
        let com = SchemaDoFormato2.para(analise, stems: nil, flags: ["F-GROOVE-SIMBOLICO"])
        #expect(valor(sem, propriedades + ["groove"]) == nil)
        let groove = try #require(valor(com, propriedades + ["groove"]))
        #expect(valor(groove, ["properties", "fills", "enum"]) == .textos(["nenhum", "sutil", "frase"]))
        #expect(valor(groove, ["properties", "variacao", "maximum"]) == .inteiro(1))
        #expect(valor(groove, ["properties", "transicoes_baixo", "type"]) == .texto("boolean"))
        #expect(valor(groove, ["additionalProperties"]) == .booleano(false))
        if case .texto(let d)? = valor(groove, ["description"]) {
            #expect(d.contains("F-GROOVE-SIMBOLICO") && d.contains("0.35"))
        } else {
            Issue.record("o groove sem descrição")
        }
        // fora do nó do groove, o schema com a flag é o de sem ela
        func semONo(_ s: JSONValor) -> JSONValor {
            guard case .objeto(var props)? = valor(s, propriedades) else { return s }
            props["groove"] = nil
            return s.atualizando(propriedades) { _ in .objeto(props) }
        }
        #expect(semONo(com) == sem)
    }
}
