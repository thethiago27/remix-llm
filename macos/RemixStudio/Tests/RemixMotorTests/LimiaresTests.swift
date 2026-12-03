import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 30.6, D28 e critério 45.1: todo número calibrável com origem e data em `limiares.json`, e o JSON ligado ao que o motor usa.

@Suite("Limiares iniciais (tarefa 30.6)")
struct LimiaresTests {
    @Test("o limiares.json do bundle abre, e cada limiar tem valor finito, unidade, status, origem e data (AAAA-MM-DD); nenhum id se repete")
    func formato() throws {
        let limiares = try Limiares.doBundle()
        #expect(limiares.versao == 1 && !limiares.entradas.isEmpty)
        let data = /^\d{4}-\d{2}-\d{2}$/
        for e in limiares.entradas {
            #expect(e.valor.isFinite && !e.unidade.isEmpty && !e.status.isEmpty && !e.origem.isEmpty, "\(e.id)")
            #expect(e.data.wholeMatch(of: data) != nil, "\(e.id): data '\(e.data)'")
            #expect(e.id.hasPrefix("L-"), "\(e.id)")
        }
        #expect(Set(limiares.entradas.map(\.id)).count == limiares.entradas.count)
        #expect(try limiares.valor("L-VOZ-PAUSA-DB") == -24.0)
        #expect(throws: ErroDosLimiares.self) { try limiares.valor("L-NAO-EXISTE") }
    }

    @Test("o leitor recusa JSON sem valor, com tipo desconhecido ou com id repetido")
    func leitorRecusa() throws {
        func abrir(_ texto: String) throws -> Limiares { try Limiares(json: LeitorJSON.ler(texto)) }
        let boa = #"{"id":"L-A","tipo":"motor","valor":1,"unidade":"s","status":"x","origem":"y","data":"2026-11-30"}"#
        _ = try abrir(#"{"versao":1,"limiares":[\#(boa)]}"#)
        #expect(throws: ErroDosLimiares.self) { try abrir(#"{"versao":1,"limiares":[{"id":"L-A","tipo":"motor","unidade":"s","status":"x","origem":"y","data":"d"}]}"#) }
        #expect(throws: ErroDosLimiares.self) { try abrir(#"{"versao":1,"limiares":[{"id":"L-A","tipo":"outro","valor":1,"unidade":"s","status":"x","origem":"y","data":"d"}]}"#) }
        #expect(throws: ErroDosLimiares.self) { try abrir(#"{"versao":1,"limiares":[\#(boa),\#(boa)]}"#) }
        #expect(throws: ErroDosLimiares.self) { try abrir(#"{"limiares":[]}"#) }
    }

    @Test("o leitor aceita o tipo skill (tarefa 38.4), e os limiares de skill do bundle estão 'a validar', com a origem citando a skill que os usa")
    func limiaresDeSkill() throws {
        let um = try Limiares(json: LeitorJSON.ler(#"{"versao":1,"limiares":[{"id":"L-A","tipo":"skill","valor":8,"unidade":"compassos","status":"a validar","origem":"skill x","data":"2026-12-03"}]}"#))
        #expect(um.entradas.map(\.tipo.rawValue) == ["skill"])
        let limiares = try Limiares.doBundle()
        let deSkill = limiares.entradas.filter { $0.tipo.rawValue == "skill" }
        #expect(!deSkill.isEmpty)
        for e in deSkill {
            #expect(e.status == "a validar", "\(e.id): \(e.status)")
            #expect(e.origem.contains("skill "), "\(e.id): a origem não diz a skill")
        }
        #expect(try limiares.valor("L-FRASE-COMPASSOS") == 8)
    }

    @Test("os números calibráveis que o motor usa são os do limiares.json: o rm_diagnostico devolve cada valor e os ids batem nos dois sentidos")
    func motorUsaOsValoresDoJSON() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let usados = try #require(try LeitorJSON.ler(try await motor.diagnosticar("limiares_do_motor").json).objeto)
        let limiares = try Limiares.doBundle()
        let doMotor = Dictionary(uniqueKeysWithValues: limiares.doMotor.map { ($0.id, $0.valor) })
        #expect(Set(usados.chaves) == Set(doMotor.keys), "ids do motor \(usados.chaves.sorted()) contra os do JSON \(doMotor.keys.sorted())")
        for (id, valor) in doMotor {
            let usado = try #require(usados[id]?.comoDoublePython, "\(id): o motor não devolveu o valor")
            #expect(usado == valor, "\(id): o motor usa \(usado) e o limiares.json diz \(valor)")
        }
    }

    @Test("os portões suaves têm os limiares da distribuição medida nos 4 renders v1 da linha de base: calibrados em Guess, confirmados nas outras e marcados a validar",
          .enabled(if: Referencias.locaisDisponiveis))
    func portoesSuavesVemDaLinhaDeBase() throws {
        let limiares = try Limiares.doBundle()
        let resultados = try PortoesSuaves.calcular()
        print("PORTOES_JSON \(PortoesSuaves.json(resultados))")
        #expect(Set(limiares.portoesSuaves.map(\.id)) == Set(PortoesSuaves.regras.map(\.id)), "portões no JSON: \(limiares.portoesSuaves.map(\.id))")
        for r in resultados {
            let e = try #require(limiares.entrada(r.regra.id), "\(r.regra.id) não está no limiares.json")
            #expect(abs(e.valor - r.limiar) < 1e-9, "\(r.regra.id): o JSON diz \(e.valor) e a distribuição dá \(r.limiar)")
            #expect(e.status == "a validar" && e.calibradoEm == PortoesSuaves.calibracao, "\(r.regra.id): \(e.status) / \(String(describing: e.calibradoEm))")
            #expect(Set(e.confirmadoEm) == Set(r.confirmadoEm) && Set(e.naoConfirmadoEm) == Set(r.naoConfirmadoEm) && Set(e.semDadosEm) == Set(r.semDadosEm), "\(r.regra.id)")
            let d = try #require(e.distribuicao, "\(r.regra.id): sem a distribuição")
            #expect(Set(d.chaves) == Set(r.distribuicao.keys), "\(r.regra.id): músicas \(d.chaves)")
            for (musica, medidas) in r.distribuicao {
                let o = try #require(d[musica]?.objeto, "\(r.regra.id) \(musica)")
                for (chave, valor) in medidas { #expect(abs((o[chave]?.comoDoublePython ?? .nan) - valor) < 1e-9, "\(r.regra.id) \(musica).\(chave)") }
            }
        }
    }
}
