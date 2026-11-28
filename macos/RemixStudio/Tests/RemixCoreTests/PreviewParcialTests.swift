import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 10.6 — Property 10: preview parcial (`Plano.filtrarSecoes`), contra os 17 casos de helpers.json e propriedades.

private func planoDeTeste() throws -> Plano {
    let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
    return try Plano(json: try #require(bases["sintetica"]?["planos"]?["completo_house"]))
}

@Suite("Preview parcial (Property 10)")
struct PreviewParcialTests {
    @Test("os casos do Python: seleção por nome, por índice, mistos, repetidos e sem correspondência")
    func casosDoPython() throws {
        let filtrar = try #require(LeitorJSON.ler(Referencias.texto("planejamento/helpers.json")).objeto?["filtrar_secoes"])
        let plano = try Plano(json: try #require(filtrar["plano"]))
        let casos = try #require(filtrar["casos"]?.lista)
        #expect(casos.count == 17)
        for caso in casos {
            let c = try #require(caso.objeto), selecao = try #require(c["selecao"]?.texto)
            if let mensagem = c["erro"]?.texto {
                do {
                    _ = try plano.filtrarSecoes(selecao)
                    Issue.record("a seleção \(reprPython(selecao)) devia falhar")
                } catch let erro as ErroDeSelecao { #expect(erro.mensagem == mensagem, "seleção \(reprPython(selecao))") }
            } else {
                let filtrado = try plano.filtrarSecoes(selecao)
                #expect(filtrado.secoes.map(\.nome) == c["secoes"]?.lista?.compactMap(\.texto), "seleção \(reprPython(selecao))")
                #expect(filtrado.totalCompassos == c["compassos"]?.inteiro)
            }
        }
    }

    @Test("a mensagem de erro lista as seções disponíveis")
    func mensagem() throws {
        let plano = try planoDeTeste()
        let erro = #expect(throws: ErroDeSelecao.self) { try plano.filtrarSecoes("ninguem") }
        let disponiveis = plano.secoes.enumerated().map { "\($0 + 1):\($1.nome)" }.joined(separator: ", ")
        #expect(erro?.mensagem == "Nenhuma seção corresponde a 'ninguem'. Disponíveis: \(disponiveis).")
        #expect(erro?.mensagem.hasPrefix("Nenhuma seção corresponde a 'ninguem'. Disponíveis: 1:intro, 2:verso") == true)
    }

    @Test("propriedade: subsequência na ordem original, campos globais preservados e '1,2,…,n' devolve o plano inteiro")
    func propriedades() async throws {
        let plano = try planoDeTeste()
        let n = plano.secoes.count
        await propertyCheck(count: 300, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            // uma seleção de índices e nomes, com espaços, maiúsculas, repetições e lixo
            let tokens = (0..<(1 + g.inteiro(5))).map { _ -> String in
                switch g.inteiro(4) {
                case 0: " \(1 + g.inteiro(n + 2)) "
                case 1: plano.secoes[g.inteiro(n)].nome.uppercased()
                case 2: plano.secoes[g.inteiro(n)].nome
                default: g.escolher(["0", "-1", "x", "1.5", ""])
                }
            }
            let selecao = tokens.joined(separator: ",")
            let esperados = plano.secoes.enumerated().filter { i, s in
                tokens.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.contains { $0 == String(i + 1) || $0 == s.nome.lowercased() }
            }
            do {
                let filtrado = try plano.filtrarSecoes(selecao)
                if tokens.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    #expect(filtrado == plano, "sem tokens devolve o próprio plano")
                } else {
                    #expect(filtrado.secoes == esperados.map(\.element), "seleção \(reprPython(selecao))")
                }
                var semSecoes = filtrado, semSecoesOriginal = plano
                semSecoes.secoes = []
                semSecoesOriginal.secoes = []
                #expect(semSecoes == semSecoesOriginal, "bpm, kit, tom, swing, transposição e justificativa preservados")
            } catch let erro as ErroDeSelecao {
                #expect(esperados.isEmpty)
                #expect(erro.mensagem.hasPrefix("Nenhuma seção corresponde a '\(selecao)'. Disponíveis: 1:"))
            }
        }
        let todas = (1...n).map(String.init).joined(separator: ",")
        #expect(try plano.filtrarSecoes(todas) == plano)
        #expect(try plano.filtrarSecoes("") == plano && plano.filtrarSecoes(" , ") == plano)
    }
}
