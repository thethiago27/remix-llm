import Foundation
import Testing
@testable import RemixCore

// Tarefa 15.7, Property 14: limites do render. Para todo plano, inclusive com stems silenciosos: o master tem `amostra(totalCompassos) + CAUDA` amostras,
// nenhuma amostra é NaN ou infinita, |amostra| <= 0,99 e os marcos começam nas posições da grade. Mais as recusas da entrada (RM_ERRO_ENTRADA) e a falta
// de memória (RM_ERRO_MEMORIA, "Memória insuficiente para <etapa>.").

private let cauda = Int(2.5 * 44100)

/// Algoritmo 1: `int(round(compasso * 240.0 / bpm * sr))`, com o meio-para-par do Python.
private func amostraDaGrade(_ compasso: Double, bpm: Double) -> Int { Int((compasso * 240.0 / bpm * 44100).rounded(.toNearestOrEven)) }

private func conferirLimites(_ r: ResultadoDoRender, plano: Plano, _ rotulo: String) {
    let fim = amostraDaGrade(Double(plano.totalCompassos), bpm: plano.bpm)
    #expect(r.master.amostras == fim + cauda, "\(rotulo): comprimento")
    #expect(r.fimMusical == fim)
    #expect(r.master.canais == 2)
    for canal in 0..<2 {
        r.master.comCanal(canal) { amostras in
            #expect(amostras.allSatisfy { $0.isFinite && abs($0) <= 0.99 }, "\(rotulo): amostra fora de [-0,99, 0,99] ou não finita")
        }
    }
    var inicio = 0
    #expect(r.marcos.count == plano.secoes.count)
    for (marco, secao) in zip(r.marcos, plano.secoes) {
        #expect(marco.inicioS == Double(amostraDaGrade(Double(inicio), bpm: plano.bpm)) / 44100, "\(rotulo): marco de \(secao.nome)")
        #expect(marco.nome == secao.nome && marco.compassos == secao.compassos)
        inicio += secao.compassos
    }
}

@Suite("Limites do render (Property 14)")
struct LimitesDoRenderTests {
    @Test("planos sorteados, com stems reais e com stems silenciosos, respeitam os limites do render")
    func planosSorteados() async throws {
        let musica = try await MusicaSinteticaDeRender.criar()
        let silenciosos = try musica.stemsSilenciosos()
        var sorteio = Sorteio(estado: 41)
        for k in 0..<8 {
            let plano = musica.planoSorteado(&sorteio)
            for (stems, nome) in [(musica.stems, "reais"), (silenciosos, "silenciosos")] {
                let r = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: stems)
                conferirLimites(r, plano: plano, "plano \(k) com stems \(nome)")
            }
        }
    }

    @Test("os planos de teste com stems silenciosos: master finito, dentro de 0,99 e sem buses de vocal")
    func planosDeTesteSilenciosos() async throws {
        let musica = try await MusicaSinteticaDeRender.criar()
        let silenciosos = try musica.stemsSilenciosos()
        for nome in ["completo_house", "completo_funk"] {
            let plano = try Plano(json: ResumoDoRenderDePython(nome).plano)
            let r = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: silenciosos, opcoes: OpcoesDeRender(buses: ["vocal"]))
            conferirLimites(r, plano: plano, nome)
            #expect(r.buses["vocal"] == nil, "vocal silencioso não vira bus")
        }
    }

    @Test("entrada inválida vira RM_ERRO_ENTRADA e a falta de memória vira RM_ERRO_MEMORIA com a etapa na mensagem")
    func recusas() async throws {
        let musica = try await MusicaSinteticaDeRender.criar()
        let plano = try Plano(json: ResumoDoRenderDePython("completo_house").plano)

        let mono = try await musica.motor.converter(musica.stems.vocal, taxa: 44100, canais: 1)
        await #expect(throws: ErroDoMotor.self) {
            _ = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: StemsDoRender(vocal: mono))
        }
        var semBateria = musica.stems
        semBateria.bateria = nil
        var comBateriaOriginal = plano
        comBateriaOriginal.secoes[1].bateriaOriginal = true
        await #expect(throws: ErroDoMotor.self) {  // o plano usa a bateria original e o stem não veio
            _ = try await musica.motor.renderizar(analise: musica.analise, plano: comBateriaOriginal, stems: semBateria)
        }
        var fonteInexistente = plano
        fonteInexistente.secoes[1].fonte = "S99"
        do {
            _ = try await musica.motor.renderizar(analise: musica.analise, plano: fonteInexistente, stems: musica.stems)
            Issue.record("a fonte inexistente deveria ser recusada")
        } catch let erro as ErroDoMotor {
            if case .entrada = erro {} else { Issue.record("esperava erro de entrada, veio \(erro)") }
        }

        do {
            _ = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems, opcoes: OpcoesDeRender(limiteDeMemoriaMB: 8))
            Issue.record("8 MB não bastam para o render")
        } catch let erro as ErroDoMotor {
            if case .memoria(let mensagem) = erro {
                #expect(mensagem.hasPrefix("Memória insuficiente para ") && mensagem.hasSuffix("."), Comment(rawValue: mensagem))
            } else {
                Issue.record("esperava erro de memória, veio \(erro)")
            }
        }
    }
}
