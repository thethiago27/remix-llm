import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefas 10.2 e 10.3 — Property 4: paridade da validação. O corpus de 620 casos da 2.8 (plano base + mutações + stems) com os erros e avisos do Python.

/// Aplica as mutações do corpus (`_aplicar` da captura): caminho de chaves e índices, `apagar` ou `trocar`.
private func aplicar(_ plano: JSONValor, _ mutacoes: [JSONValor]) throws -> JSONValor {
    func trocar(_ no: JSONValor, _ caminho: ArraySlice<JSONValor>, _ acao: String, _ valor: JSONValor?) throws -> JSONValor {
        guard let passo = caminho.first else { throw ErroDeModelo("caminho vazio") }
        let ultimo = caminho.count == 1
        switch (no, passo) {
        case (.objeto(var o), .texto(let chave)):
            if ultimo {
                if acao == "apagar" { o[chave] = nil } else { o[chave] = valor }
            } else {
                guard let filho = o[chave] else { throw ErroDeModelo("chave \(chave) não existe") }
                o[chave] = try trocar(filho, caminho.dropFirst(), acao, valor)
            }
            return .objeto(o)
        case (.lista(var l), .inteiro(let i)):
            guard l.indices.contains(Int(i)) else { throw ErroDeModelo("índice \(i) fora da lista") }
            if ultimo {
                if acao == "apagar" { l.remove(at: Int(i)) } else { l[Int(i)] = valor! }
            } else {
                l[Int(i)] = try trocar(l[Int(i)], caminho.dropFirst(), acao, valor)
            }
            return .lista(l)
        default: throw ErroDeModelo("caminho inválido")
        }
    }
    var atual = plano
    for m in mutacoes {
        guard let o = m.objeto, let caminho = o["caminho"]?.lista, let acao = o["acao"]?.texto else { throw ErroDeModelo("mutação malformada") }
        atual = try trocar(atual, caminho[...], acao, o["valor"])
    }
    return atual
}

@Suite("Validação do plano (Property 4)")
struct ValidacaoTests {
    @Test("o corpus de 2.8: 620 casos, erros e avisos idênticos aos do Python, mesmo texto e mesma ordem")
    func corpus() throws {
        let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
        let analises = ["sintetica": try AnalisesDeReferencia.carregar("sintetica"), "demo": try AnalisesDeReferencia.carregar("demo")]
        let linhas = try Referencias.linhas("planejamento/validacao_corpus.jsonl")
        #expect(linhas.count == 620)
        var comErros = 0, diferentes = 0
        for linha in linhas {
            let caso = try #require(LeitorJSON.ler(linha).objeto)
            let id = caso["id"]?.inteiro ?? -1
            let nomeDaAnalise = try #require(caso["analise"]?.texto), nomeDaBase = try #require(caso["base"]?.texto)
            let base = try #require(bases[nomeDaAnalise]?["planos"]?[nomeDaBase])
            let plano = try aplicar(base, try #require(caso["mutacoes"]?.lista))
            let stems = try AnalisesDeReferencia.conjunto(try #require(caso["stems"]?.texto))
            let obtido = validarPlano(plano, analise: try #require(analises[nomeDaAnalise]), stems: stems)
            let erros = try #require(caso["erros"]?.lista).compactMap(\.texto), avisos = try #require(caso["avisos"]?.lista).compactMap(\.texto)
            if !erros.isEmpty { comErros += 1 }
            if obtido.erros != erros || obtido.avisos != avisos {
                diferentes += 1
                Issue.record("caso \(id) (\(nomeDaBase), \(try #require(caso["stems"]?.texto))): erros \(obtido.erros) contra \(erros); avisos \(obtido.avisos) contra \(avisos)")
            }
        }
        #expect(comErros == 498, "o resumo da captura diz 498 casos com erros")
        #expect(diferentes == 0)
    }

    @Test("os planos base do corpus passam sem erro com todos os stems e as regras tocam em todos os campos")
    func basesValidas() throws {
        let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
        let todos = try AnalisesDeReferencia.conjunto("todos")
        for (nome, bloco) in bases.pares {
            let analise = try AnalisesDeReferencia.carregar(nome)
            for (base, plano) in try #require(bloco["planos"]?.objeto).pares {
                let r = validarPlano(plano, analise: analise, stems: todos)
                #expect(r.ok, "\(nome)/\(base): \(r.erros)")
            }
        }
    }

    @Test("mensagens com repr do Python: texto, None, True, float e lista")
    func mensagensComRepr() throws {
        let analise = try AnalisesDeReferencia.carregar("demo")
        func erros(_ compassos: String) -> [String] {
            let json = #"{"bpm": 120, "secoes": [{"nome": "a", "compassos": \#(compassos), "vocal": "nenhum", "kick": "x...x...x...x..."}]}"#
            return validarPlano(try! LeitorJSON.ler(json), analise: analise, stems: nil).erros
        }
        let esperado = { (r: String) in ["Seção 1 (a): 'compassos' deve ser múltiplo de 4 entre 4 e 32 (recebi \(r))."] }
        #expect(erros(#""oito""#) == esperado("'oito'"))
        #expect(erros("null") == esperado("None"))
        #expect(erros("true") == esperado("True"))
        #expect(erros("8.0") == esperado("8.0"))
        #expect(erros("[4, 8]") == esperado("[4, 8]"))
        #expect(erros(#"{"a": 1}"#) == esperado("{'a': 1}"))
        #expect(erros("5") == esperado("5"))
        #expect(erros("9223372036854775808") == esperado("9223372036854775808"))
        #expect(erros("1e400") == esperado("inf"))
        #expect(erros("NaN") == esperado("nan"))
        #expect(erros("8") == [])
    }

    @Test("o padrão aceita um \\n final, como o $ da expressão regular do Python")
    func quebraDeLinhaNoPadrao() throws {
        let analise = try AnalisesDeReferencia.carregar("demo")
        func kick(_ texto: String) -> [String] {
            let valor = JSONValor.objeto(ObjetoJSON([("bpm", .inteiro(120)), ("secoes", .lista([.objeto(ObjetoJSON([
                ("nome", .texto("a")), ("compassos", .inteiro(4)), ("kick", .texto(texto)),
            ]))]))]))
            return validarPlano(valor, analise: analise, stems: nil).erros
        }
        #expect(kick("x...x...x...x...\n").isEmpty)        // re.match devolve um casamento
        #expect(kick("\n").isEmpty)
        #expect(!kick("x...x...x...x...\n\n").isEmpty)
        #expect(!kick("x...x...x...x....").isEmpty)
        #expect(!kick("X...x...x...x...").isEmpty)
    }

    @Test("propriedade: para qualquer JSON, a validação termina sem lançar erro, é determinística e ok == erros.isEmpty")
    func totalidade() async throws {
        let analise = try AnalisesDeReferencia.carregar("sintetica")
        let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
        let base = try #require(bases["sintetica"]?["planos"]?["completo_house"])
        await propertyCheck(count: 400, input: Gen.uint64(in: 0...UInt64.max), Gen.int(in: 0...3)) { semente, nStems in
            var gerador = GeradorAleatorio(semente: semente)
            let stems: Set<String>? = [nil, ["vocals"], ["vocals", "drums"], ["vocals", "other", "drums", "bass"]][nStems]
            let aleatorio = GeradoresDePlano.jsonQualquer(&gerador)
            let mutado = GeradoresDePlano.mutar(base, &gerador, vezes: 1 + gerador.inteiro(3))
            for dados in [aleatorio, mutado] {
                let a = validarPlano(dados, analise: analise, stems: stems), b = validarPlano(dados, analise: analise, stems: stems)
                #expect(a == b)
                #expect(a.ok == a.erros.isEmpty)
            }
        }
    }

    @Test("planos válidos não geram erro e o aviso do vocal ausente aparece só sem vocal")
    func avisoSemVocal() throws {
        let analise = try AnalisesDeReferencia.carregar("demo")
        let semVocal = try LeitorJSON.ler(#"{"bpm": 120, "secoes": [{"nome": "a", "compassos": 4, "vocal": "nenhum", "kick": "x...x...x...x..."}]}"#)
        let r = validarPlano(semVocal, analise: analise, stems: nil)
        #expect(r.erros.isEmpty && r.avisos == ["Nenhuma seção usa o vocal original; o remix não vai lembrar a música."])
        let naoObjeto = validarPlano(.lista([]), analise: analise, stems: nil)
        #expect(naoObjeto.erros == ["O plano precisa ser um objeto JSON."] && naoObjeto.avisos.isEmpty)
    }
}
