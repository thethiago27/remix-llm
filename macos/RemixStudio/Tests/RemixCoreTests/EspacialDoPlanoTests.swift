import Foundation
import Testing
@testable import RemixCore

// Tarefa 48.2 (design de 10/12/2026, seção 5.4): o campo opcional nativo `espacial` (`abertura`, `movimento`, `altura`, de 0 a 1) na raiz do
// plano e em cada seção, que sobrescreve só as chaves presentes. Não é campo do formato 2 nem pede flag; o JSON que vai ao motor não o leva.

/// O primeiro plano base do corpus da validação (2.8), com a análise dele.
private func base() throws -> (analise: Analise, plano: JSONValor) {
    let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
    let bloco = try #require(bases.pares.first)
    let plano = try #require(bloco.valor["planos"]?.objeto?.pares.first?.valor)
    return (try AnalisesDeReferencia.carregar(bloco.chave), plano)
}

/// O plano com `valor` em `espacial`, na raiz (`secao` nulo) ou na seção de índice `secao`.
private func comEspacial(_ plano: JSONValor, _ valor: JSONValor, secao: Int? = nil) throws -> JSONValor {
    guard case .objeto(var raiz) = plano else { throw ErroDeModelo("plano sem objeto") }
    guard let secao else {
        raiz["espacial"] = valor
        return .objeto(raiz)
    }
    guard case .lista(var secoes)? = raiz["secoes"], case .objeto(var s) = secoes[secao] else { throw ErroDeModelo("plano sem a seção \(secao)") }
    s["espacial"] = valor
    secoes[secao] = .objeto(s)
    raiz["secoes"] = .lista(secoes)
    return .objeto(raiz)
}

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

/// Todas as chaves `espacial` do JSON, em qualquer profundidade.
private func temEspacial(_ json: JSONValor) -> Bool {
    switch json {
    case .objeto(let o): o.chaves.contains("espacial") || o.pares.contains { temEspacial($0.valor) }
    case .lista(let itens): itens.contains(where: temEspacial)
    default: false
    }
}

@Suite("O campo espacial do plano, para o master Atmos (tarefa 48.2)")
struct EspacialDoPlanoTests {
    @Test("valores válidos, na raiz e na seção, validam como o plano sem o campo, com e sem flags: nulo, objeto vazio, chaves nulas, extremos 0 e 1, parciais")
    func valoresValidos() throws {
        let (analise, plano) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(plano, analise: analise, stems: todos)
        #expect(semCampo.ok, "\(semCampo.erros)")
        let validos: [JSONValor] = [
            .nulo,
            objeto(),
            objeto(("abertura", .nulo), ("movimento", .nulo), ("altura", .nulo)),
            objeto(("abertura", .inteiro(0)), ("movimento", .inteiro(1)), ("altura", .real(0.5))),
            objeto(("abertura", .real(0.7)), ("movimento", .real(0.55)), ("altura", .real(0.65))),
            objeto(("altura", .real(1.0))),
        ]
        for valor in validos {
            for secao in [nil, 0] as [Int?] {
                let comCampo = try comEspacial(plano, valor, secao: secao)
                #expect(validarPlano(comCampo, analise: analise, stems: todos) == semCampo, "\(valor) na seção \(String(describing: secao))")
                #expect(validarPlano(comCampo, analise: analise, stems: todos, flags: ["F-PALETA-2", "F-MASTER-ESTUDIO"]) ==
                        validarPlano(plano, analise: analise, stems: todos, flags: ["F-PALETA-2", "F-MASTER-ESTUDIO"]), "\(valor)")
            }
        }
    }

    @Test("valores inválidos dão um erro a mais cada: sem prefixo na raiz e com o prefixo da seção na seção")
    func valoresInvalidos() throws {
        let (analise, plano) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(plano, analise: analise, stems: todos)
        guard case .lista(let secoes)? = plano["secoes"], case .texto(let nome)? = secoes[0]["nome"] else { throw ErroDeModelo("plano sem seções") }
        let casos: [(JSONValor, String)] = [
            (.real(0.5), "espacial deve ser um objeto com 'abertura', 'movimento' e 'altura'."),
            (.lista([]), "espacial deve ser um objeto com 'abertura', 'movimento' e 'altura'."),
            (.texto("aberto"), "espacial deve ser um objeto com 'abertura', 'movimento' e 'altura'."),
            (objeto(("abertura", .real(1.2))), "espacial.abertura deve ser um número entre 0 e 1."),
            (objeto(("movimento", .real(-0.01))), "espacial.movimento deve ser um número entre 0 e 1."),
            (objeto(("altura", .booleano(true))), "espacial.altura deve ser um número entre 0 e 1."),
            (objeto(("altura", .texto("0.5"))), "espacial.altura deve ser um número entre 0 e 1."),
            (objeto(("estilo", .texto("amplo"))), "espacial só aceita 'abertura', 'movimento' e 'altura' (recebi 'estilo')."),
        ]
        for (valor, mensagem) in casos {
            let naRaiz = validarPlano(try comEspacial(plano, valor), analise: analise, stems: todos)
            #expect(naRaiz.erros == semCampo.erros + [mensagem], "\(valor): \(naRaiz.erros)")
            #expect(naRaiz.avisos == semCampo.avisos, "\(valor)")
            let naSecao = validarPlano(try comEspacial(plano, valor, secao: 0), analise: analise, stems: todos)
            #expect(naSecao.erros == semCampo.erros + ["Seção 1 (\(nome)): \(mensagem)"], "\(valor): \(naSecao.erros)")
        }
        // duas chaves desconhecidas e um número fora: as duas mensagens, na ordem
        let varios = validarPlano(try comEspacial(plano, objeto(("x", .inteiro(1)), ("abertura", .inteiro(2)), ("y", .nulo))), analise: analise, stems: todos)
        #expect(varios.erros == semCampo.erros + ["espacial só aceita 'abertura', 'movimento' e 'altura' (recebi 'x', 'y').",
                                                  "espacial.abertura deve ser um número entre 0 e 1."])
        // o editor do plano usa a mesma validação
        let texto = EscritorJSON.escrever(try comEspacial(plano, objeto(("abertura", .real(3)))), indentacao: 2)
        #expect(EditorDoPlano.verificar(texto, analise: analise, stems: todos) == .reprovado(semCampo.erros + ["espacial.abertura deve ser um número entre 0 e 1."]))
    }

    @Test("o leitor guarda o espacial da raiz e das seções; o escritor grava só as chaves presentes, sem pedir formato 2; nulo é como ausente; filtrarSecoes preserva")
    func leitorEEscritor() throws {
        let (_, plano) = try base()
        let raiz = objeto(("abertura", .real(0.7)), ("altura", .inteiro(1)))
        let daSecao = objeto(("movimento", .real(0.8)))
        let lido = try Plano(json: try comEspacial(try comEspacial(plano, raiz), daSecao, secao: 0))
        #expect(lido.espacial == EspacialDoPlano(abertura: 0.7, altura: 1.0))
        #expect(lido.secoes[0].espacial == EspacialDoPlano(movimento: 0.8))
        #expect(lido.secoes.dropFirst().allSatisfy { $0.espacial == nil })

        let escrito = lido.paraDict()
        let chaves = try #require(escrito.objeto?.chaves)
        #expect(!chaves.contains("formato"), "o espacial não pede o formato 2: \(chaves)")
        #expect(chaves.last == "espacial" && chaves.firstIndex(of: "espacial") == chaves.firstIndex(of: "swing").map { $0 + 1 })
        #expect(escrito["espacial"] == objeto(("abertura", .real(0.7)), ("altura", .real(1.0))))
        guard case .lista(let secoes)? = escrito["secoes"] else { throw ErroDeModelo("sem seções") }
        #expect(secoes[0].objeto?.chaves.last == "espacial" && secoes[0]["espacial"] == objeto(("movimento", .real(0.8))))
        #expect(secoes.dropFirst().allSatisfy { $0["espacial"] == nil })
        #expect(try Plano(json: escrito) == lido)

        // com um campo do formato 2 da raiz, o espacial vem antes dele, e as seções também deixam os campos do formato 2 por último
        var comMaster = lido
        comMaster.camposDaRaiz["master"] = objeto(("perfil", .texto("rave")))
        comMaster.secoes[0].camposDoFormato2["groove"] = objeto(("variacao", .real(0.5)))
        let escritoComMaster = comMaster.paraDict()
        #expect(escritoComMaster.objeto?.chaves.first == "formato" && escritoComMaster.objeto?.chaves.suffix(2) == ["espacial", "master"])
        if case .lista(let s)? = escritoComMaster["secoes"] { #expect(s[0].objeto?.chaves.suffix(2) == ["espacial", "groove"]) }

        let semCampo = try Plano(json: plano)
        #expect(semCampo.espacial == nil && semCampo.secoes.allSatisfy { $0.espacial == nil })
        #expect(try Plano(json: try comEspacial(try comEspacial(plano, .nulo), .nulo, secao: 0)) == semCampo)
        #expect(!temEspacial(semCampo.paraDict()))
        // objeto vazio: o campo existe e volta vazio
        let vazio = try Plano(json: try comEspacial(plano, objeto()))
        #expect(vazio.espacial == EspacialDoPlano() && vazio.paraDict()["espacial"] == objeto())

        let filtrado = try lido.filtrarSecoes("1")
        #expect(filtrado.espacial == lido.espacial && filtrado.secoes.count == 1 && filtrado.secoes[0].espacial == EspacialDoPlano(movimento: 0.8))
    }

    @Test("o JSON que vai ao motor não leva o espacial: é, byte a byte, o do mesmo plano sem ele")
    func jsonDoMotor() throws {
        let (_, plano) = try base()
        var lido = try Plano(json: try comEspacial(try comEspacial(plano, objeto(("abertura", .real(0.9)))), objeto(("altura", .real(0.2))), secao: 0))
        lido.camposDaRaiz["master"] = objeto(("cola", .real(0.4)))
        var semEspacial = lido
        semEspacial.espacial = nil
        for i in semEspacial.secoes.indices { semEspacial.secoes[i].espacial = nil }
        #expect(temEspacial(lido.paraDict()))
        #expect(!temEspacial(lido.paraDictDoMotor()))
        #expect(EscritorJSON.escrever(lido.paraDictDoMotor(), indentacao: nil) == EscritorJSON.escrever(semEspacial.paraDict(), indentacao: nil))
    }

    @Test("a resolução: cada chave da seção, senão a da raiz, senão a do padrão do kit (funk 0.55/0.40/0.50, house 0.72/0.55/0.65)")
    func resolucao() throws {
        #expect(EspacialResolvido.padrao(kit: .funk) == EspacialResolvido(abertura: 0.55, movimento: 0.40, altura: 0.50))
        #expect(EspacialResolvido.padrao(kit: .house) == EspacialResolvido(abertura: 0.72, movimento: 0.55, altura: 0.65))
        var plano = Plano(bpm: 124, secoes: [SecaoDoPlano(nome: "verso", compassos: 8), SecaoDoPlano(nome: "drop", compassos: 8)])
        #expect(plano.espacialResolvido(secao: 0) == .padrao(kit: .house))
        plano.kit = .funk
        #expect(plano.espacialResolvido(secao: 1) == .padrao(kit: .funk))
        plano.espacial = EspacialDoPlano(abertura: 0.6)
        plano.secoes[1].espacial = EspacialDoPlano(movimento: 0.9, altura: 0.95)
        #expect(plano.espacialResolvido(secao: 0) == EspacialResolvido(abertura: 0.6, movimento: 0.40, altura: 0.50))
        #expect(plano.espacialResolvido(secao: 1) == EspacialResolvido(abertura: 0.6, movimento: 0.9, altura: 0.95))
        plano.secoes[1].espacial = EspacialDoPlano(abertura: 0.0)
        #expect(plano.espacialResolvido(secao: 1) == EspacialResolvido(abertura: 0.0, movimento: 0.40, altura: 0.50))
        #expect(plano.espacialResolvido(secao: 7) == EspacialResolvido(abertura: 0.6, movimento: 0.40, altura: 0.50))
    }

    @Test("o schema de obter_schema_plano tem o espacial na raiz e na seção, com e sem flags, fechado e de 0 a 1; o schema do planejador clássico não muda")
    func schema() throws {
        let (analise, _) = try base()
        func valor(_ schema: JSONValor, _ caminho: [String]) -> JSONValor? {
            caminho.reduce(Optional(schema)) { atual, chave in if case .objeto(let o)? = atual { o[chave] } else { nil } }
        }
        for flags in [Set<FlagDoMotor.ID>(), ["F-MASTER-ESTUDIO", "F-PALETA-2"]] {
            let schema = SchemaDoFormato2.para(analise, stems: nil, flags: flags)
            for caminho in [["properties", "espacial"], ["properties", "secoes", "items", "properties", "espacial"]] {
                let espacial = try #require(valor(schema, caminho), "\(caminho)")
                #expect(valor(espacial, ["additionalProperties"]) == .booleano(false))
                #expect(valor(espacial, ["properties"])?.objeto?.chaves == ["abertura", "movimento", "altura"])
                for chave in ["abertura", "movimento", "altura"] {
                    #expect(valor(espacial, ["properties", chave, "type"]) == .texto("number"))
                    #expect(valor(espacial, ["properties", chave, "minimum"]) == .inteiro(0))
                    #expect(valor(espacial, ["properties", chave, "maximum"]) == .inteiro(1))
                }
                if case .texto(let d)? = valor(espacial, ["description"]) {
                    #expect(d.contains("abertura") && d.contains("movimento") && d.contains("altura"))
                } else {
                    Issue.record("espacial sem descrição em \(caminho)")
                }
            }
            if case .texto(let d)? = valor(schema, ["properties", "espacial", "description"]) { #expect(d.contains("Atmos") && d.contains("estéreo")) }
        }
        let classico = schemaParaAnalise(analise, stems: nil)
        #expect(valor(classico, ["properties", "espacial"]) == nil)
        #expect(valor(classico, ["properties", "secoes", "items", "properties", "espacial"]) == nil)
    }
}
