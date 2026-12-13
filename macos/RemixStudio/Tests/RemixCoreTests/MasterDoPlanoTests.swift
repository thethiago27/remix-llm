import Foundation
import Testing
@testable import RemixCore

// Frente 1 (`F-MASTER-ESTUDIO` v2): o campo `master` do formato 2 na raiz do plano:
// `perfil` (house, rave, brazilian_bass, piano_house, funk, garage, transparente), `largura` (0 a 1) e `cola` (0 a 1), todos opcionais.

private func base() throws -> (analise: Analise, plano: JSONValor) {
    let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
    let bloco = try #require(bases.pares.first)
    let plano = try #require(bloco.valor["planos"]?.objeto?.pares.first?.valor)
    return (try AnalisesDeReferencia.carregar(bloco.chave), plano)
}

private func comMaster(_ plano: JSONValor, _ valor: JSONValor) throws -> JSONValor {
    guard case .objeto(var objeto) = plano else { throw ErroDeModelo("plano sem objeto") }
    objeto["master"] = valor
    return .objeto(objeto)
}

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo master do formato 2, na raiz do plano (Frente 1)")
struct MasterDoPlanoTests {
    @Test("o catálogo do formato 2 tem master na raiz, honrado pela F-MASTER-ESTUDIO")
    func noCatalogo() throws {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["grave", "breque", "groove", "saturacao", "master", "bateria_pecas", "reverb"])
        let campo = try #require(CampoDoFormato2.catalogo.first { $0.nome == "master" })
        #expect(campo.nome == "master" && campo.flag == "F-MASTER-ESTUDIO" && campo.nivel == .raiz)
    }

    @Test("valores válidos validam como o plano sem o campo, com e sem F-MASTER-ESTUDIO: 7 perfis, extremos 0/1, objeto vazio e nulos")
    func valoresValidos() throws {
        let (analise, plano) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(plano, analise: analise, stems: todos)
        #expect(semCampo.ok, "\(semCampo.erros)")
        var validos: [JSONValor] = [
            .nulo,
            objeto(),
            objeto(("perfil", .nulo), ("largura", .nulo), ("cola", .nulo)),
            objeto(("largura", .inteiro(0)), ("cola", .inteiro(1))),
            objeto(("largura", .real(0.72)), ("cola", .real(0.55))),
        ]
        for perfil in CampoDoFormato2.perfisDeMaster {
            validos.append(objeto(("perfil", .texto(perfil)), ("largura", .real(0.5)), ("cola", .real(0.5))))
        }
        for valor in validos {
            #expect(validarPlano(try comMaster(plano, valor), analise: analise, stems: todos) == semCampo, "\(valor)")
            #expect(validarPlano(try comMaster(plano, valor), analise: analise, stems: todos, flags: ["F-MASTER-ESTUDIO"]) == semCampo, "\(valor)")
        }
    }

    @Test("valores inválidos dão um erro a mais cada, com a mensagem do motor e sem prefixo de seção")
    func valoresInvalidos() throws {
        let (analise, plano) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(plano, analise: analise, stems: todos)
        let casos: [(JSONValor, String)] = [
            (.texto("rave"), "master deve ser um objeto com 'perfil', 'largura' e 'cola'."),
            (.lista([]), "master deve ser um objeto com 'perfil', 'largura' e 'cola'."),
            (objeto(("perfil", .texto("techno"))), "master.perfil deve ser um de house, rave, brazilian_bass, piano_house, funk, garage, transparente."),
            (objeto(("perfil", .inteiro(1))), "master.perfil deve ser um de house, rave, brazilian_bass, piano_house, funk, garage, transparente."),
            (objeto(("largura", .real(1.2))), "master.largura deve ser um número entre 0 e 1."),
            (objeto(("largura", .real(-0.1))), "master.largura deve ser um número entre 0 e 1."),
            (objeto(("largura", .booleano(true))), "master.largura deve ser um número entre 0 e 1."),
            (objeto(("cola", .texto("0.5"))), "master.cola deve ser um número entre 0 e 1."),
            (objeto(("cola", .real(1.01))), "master.cola deve ser um número entre 0 e 1."),
            (objeto(("brilho", .real(0.5))), "master só aceita 'perfil', 'largura' e 'cola' (recebi 'brilho')."),
        ]
        for (valor, mensagem) in casos {
            let r = validarPlano(try comMaster(plano, valor), analise: analise, stems: todos)
            #expect(r.erros == semCampo.erros + [mensagem], "\(valor): \(r.erros)")
            #expect(r.avisos == semCampo.avisos, "\(valor)")
        }
        // na seção, `master` não é campo do formato 2: fica ignorado como qualquer chave desconhecida
        guard case .objeto(var o) = plano, case .lista(var secoes)? = o["secoes"], case .objeto(var secao) = secoes[0] else {
            throw ErroDeModelo("plano sem seções")
        }
        secao["master"] = .texto("qualquer coisa")
        secoes[0] = .objeto(secao)
        o["secoes"] = .lista(secoes)
        #expect(validarPlano(.objeto(o), analise: analise, stems: todos) == semCampo)
    }

    @Test("o leitor guarda master na raiz, filtrarSecoes preserva, escritor grava com formato 2; nula é como ausente")
    func leitorEEscritor() throws {
        let (_, plano) = try base()
        let valor = objeto(("perfil", .texto("rave")), ("largura", .real(0.75)), ("cola", .real(0.6)))
        let lido = try Plano(json: try comMaster(plano, valor))
        #expect(lido.camposDaRaiz["master"] == valor && lido.secoes.allSatisfy { $0.camposDoFormato2["master"] == nil })
        let filtrado = try lido.filtrarSecoes("1")
        #expect(filtrado.camposDaRaiz["master"] == valor)
        let escrito = lido.paraDict()
        #expect(escrito.objeto?.chaves.first == "formato" && escrito.objeto?.chaves.last == "master")
        #expect(try Plano(json: escrito) == lido)
        let semCampo = try Plano(json: plano)
        #expect(try Plano(json: try comMaster(plano, .nulo)) == semCampo)
        #expect(semCampo.paraDict()["master"] == nil)
    }

    @Test("schema de obter_schema_plano: sem a flag não lista master; com F-MASTER-ESTUDIO expõe na raiz com os 7 perfis e [0,1]")
    func schema() throws {
        let (analise, _) = try base()
        func valor(_ schema: JSONValor, _ caminho: [String]) -> JSONValor? {
            caminho.reduce(Optional(schema)) { atual, chave in if case .objeto(let o)? = atual { o[chave] } else { nil } }
        }
        let sem = SchemaDoFormato2.para(analise, stems: nil, flags: [])
        let com = SchemaDoFormato2.para(analise, stems: nil, flags: ["F-MASTER-ESTUDIO"])
        #expect(valor(sem, ["properties", "master"]) == nil)
        let master = try #require(valor(com, ["properties", "master"]))
        #expect(valor(master, ["properties", "perfil", "enum"]) == .textos(["house", "rave", "brazilian_bass", "piano_house", "funk", "garage", "transparente"]))
        #expect(valor(master, ["properties", "largura", "minimum"]) == .inteiro(0))
        #expect(valor(master, ["properties", "largura", "maximum"]) == .inteiro(1))
        #expect(valor(master, ["properties", "cola", "minimum"]) == .inteiro(0))
        #expect(valor(master, ["properties", "cola", "maximum"]) == .inteiro(1))
        #expect(valor(master, ["additionalProperties"]) == .booleano(false))
        if case .texto(let d)? = valor(master, ["description"]) {
            #expect(d.contains("F-MASTER-ESTUDIO") && d.contains("rave") && d.contains("transparente"))
        } else {
            Issue.record("master sem descrição")
        }
        #expect(valor(com, ["properties", "secoes", "items", "properties", "master"]) == nil)
    }
}
