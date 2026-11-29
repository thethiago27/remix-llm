import Foundation
import Testing
@testable import RemixCore

// Tarefa 15.3, Property 8: notas. `resolverNotaBaixo` fica em [28, 39] (Mi1 a Ré#2) mesmo com transposição e, com `seguir_original`, a classe da nota é a
// do baixo da origem (ou a do acorde, ou a do recuo de até 3 compassos). A condução de vozes preserva as classes de altura do acorde e mantém cada nota
// em [48 + 12·oitava, 76 + 12·oitava] sempre que existe candidata nessa faixa. Os valores exatos contra o Python estão nos bytes do MIDI (MIDITests).

private func texto(_ valor: JSONValor) -> String { EscritorJSON.escrever(valor, indentacao: nil) }

private func mod(_ a: Int, _ b: Int) -> Int { ((a % b) + b) % b }

private struct Cenario {
    let analise: Analise
    let analiseTexto: String
    let planoBase: Plano

    static func carregar() throws -> Cenario {
        let analiseJSON = try LeitorJSON.ler(String(contentsOf: Referencias.versionada("analise/sintetica-completa/analise.json"), encoding: .utf8))
        let analise = try Analise(json: analiseJSON)
        let plano = try Plano(json: ResumoDoRenderDePython("completo_house").plano)
        return Cenario(analise: analise, analiseTexto: texto(analiseJSON), planoBase: plano)
    }

    /// Um plano de uma seção só, com a fonte, a tonalidade, a transposição e o baixo sorteados.
    func sorteado(_ s: inout Sorteio) -> (plano: Plano, secao: SecaoDoPlano, fonte: Secao) {
        let fonte = s.escolher(analise.secoes)
        var secao = SecaoDoPlano(nome: "teste", compassos: s.inteiro(1...8))
        secao.fonte = fonte.id
        secao.vocal = s.escolher([.normal, .loop, .stutter])
        secao.loopCompassos = s.inteiro(1...4)
        secao.baixo.graus = (0..<s.inteiro(1...4)).map { _ in s.inteiro(1...7) }
        secao.baixo.seguirOriginal = s.inteiro(0...1) == 1
        var plano = planoBase
        plano.secoes = [secao]
        plano.transporSemitons = s.inteiro(-12...12)
        plano.tom = Tonalidade(tonica: s.inteiro(0...11), modo: s.escolher([.maior, .menor]))
        return (plano, secao, fonte)
    }
}

private func ciclo(_ secao: SecaoDoPlano, _ compassosDaFonte: Int) -> Int {
    switch secao.vocal {
    case .loop: min(secao.loopCompassos, compassosDaFonte)
    case .stutter: min(2, compassosDaFonte)
    default: compassosDaFonte
    }
}

@Suite("Notas do render (Property 8)")
struct NotasTests {
    private func midiDoBaixo(_ c: Cenario, _ plano: Plano, compasso: Int) throws -> Int {
        let parametros = #"{"analise": \#(c.analiseTexto), "plano": \#(texto(plano.paraDict())), "secao": 0, "compasso": \#(compasso)}"#
        return inteiro(try diagnosticar("resolver_nota_baixo", parametros)["midi"])
    }

    @Test("propriedade: o baixo fica entre Mi1 e Ré#2 e, com seguir_original, vem do baixo da origem, do acorde ou do recuo de até 3 compassos")
    func baixo() throws {
        let c = try Cenario.carregar()
        var sorteio = Sorteio(estado: 8)
        var seguiu = 0
        for _ in 0..<300 {
            let (plano, secao, fonte) = c.sorteado(&sorteio)
            let compasso = sorteio.inteiro(0...(secao.compassos - 1))
            let midi = try midiDoBaixo(c, plano, compasso: compasso)
            #expect((28...39).contains(midi), "fora de Mi1..Ré#2: \(midi)")

            let tom = plano.tom!
            let escala = tom.modo == .maior ? [0, 2, 4, 5, 7, 9, 11] : [0, 2, 3, 5, 7, 8, 10]
            var classe = tom.tonica + escala[secao.baixo.graus[compasso % secao.baixo.graus.count] - 1]
            if secao.baixo.seguirOriginal {
                let cic = ciclo(secao, fonte.compassos)
                var achada: Int?
                if !c.analise.notasBaixo.isEmpty {
                    for recuo in 0..<4 {
                        let origem = fonte.compassoInicio + max(compasso - recuo, 0) % cic
                        if origem < c.analise.notasBaixo.count, c.analise.notasBaixo[origem] >= 0 {
                            achada = c.analise.notasBaixo[origem]
                            break
                        }
                    }
                }
                if achada == nil, !c.analise.acordes.isEmpty {
                    let origem = fonte.compassoInicio + compasso % cic
                    if origem < c.analise.acordes.count, c.analise.acordes[origem].tonica >= 0 { achada = c.analise.acordes[origem].tonica }
                }
                if let achada { classe = achada; seguiu += 1 }
            }
            #expect(mod(midi, 12) == mod(classe + plano.transporSemitons, 12), "classe de altura do baixo")
        }
        #expect(seguiu > 30, "o sorteio quase não exercitou o seguir_original (\(seguiu))")
    }

    @Test("propriedade: a condução de vozes preserva as classes do acorde e mantém cada nota na faixa quando há candidata")
    func conducaoDeVozes() throws {
        let c = try Cenario.carregar()
        var sorteio = Sorteio(estado: 15)
        var conduzidos = 0
        for _ in 0..<300 {
            var (plano, secao, _) = c.sorteado(&sorteio)
            var camada = Sinte(instrumento: .piano)
            camada.papel = .acordes
            camada.voicing = sorteio.escolher([.triade, .setima])
            camada.oitava = sorteio.inteiro(-1...1)
            camada.graus = [sorteio.inteiro(1...7), sorteio.inteiro(1...7)]
            camada.seguirOriginal = sorteio.inteiro(0...1) == 1
            secao.sintes = [camada]
            plano.secoes = [secao]
            let compasso = sorteio.inteiro(0...(secao.compassos - 1))
            let anterior = (0..<sorteio.inteiro(3...4)).map { _ in Double(sorteio.inteiro(40...90)) }

            func notas(_ anterior: [Double]) throws -> [Double] {
                let parametros = #"{"analise": \#(c.analiseTexto), "plano": \#(texto(plano.paraDict())), "secao": 0, "camada": 0, "compasso": \#(compasso), "batida": 0, "anterior": \#(anterior)}"#
                return try valores(diagnosticar("resolver_notas_camada", parametros), "notas")
            }
            let soltas = try notas([]), conduzidas = try notas(anterior)
            #expect(soltas.count == conduzidas.count)
            #expect(Set(soltas.map { mod(Int($0), 12) }) == Set(conduzidas.map { mod(Int($0), 12) }), "as classes de altura mudaram")
            #expect(conduzidas == conduzidas.sorted())
            let (minimo, maximo) = (48 + 12 * camada.oitava, 76 + 12 * camada.oitava)
            for (solta, conduzida) in zip(soltas, conduzidas) {
                let candidatas = [-1, 0, 1].map { solta + 12 * Double($0) }.filter { Double(minimo) <= $0 && $0 <= Double(maximo) }
                #expect(!candidatas.isEmpty || conduzida == solta, "sem candidata na faixa a nota fica como estava")
            }
            // a condução só reordena as notas dentro da faixa: o conjunto de candidatas escolhidas está dentro dela
            let todasNaFaixa = soltas.allSatisfy { s in [-1, 0, 1].contains { Double(minimo) <= s + 12 * Double($0) && s + 12 * Double($0) <= Double(maximo) } }
            if todasNaFaixa {
                #expect(conduzidas.allSatisfy { Double(minimo) <= $0 && $0 <= Double(maximo) }, "nota fora de [\(minimo), \(maximo)]: \(conduzidas)")
                conduzidos += 1
            }
        }
        #expect(conduzidos > 100)
    }

    @Test("o arpejo e a melodia devolvem uma nota só, na oitava e no grau pedidos")
    func arpejoEMelodia() throws {
        let c = try Cenario.carregar()
        var sorteio = Sorteio(estado: 23)
        for _ in 0..<100 {
            var (plano, secao, _) = c.sorteado(&sorteio)
            var camada = Sinte(instrumento: .pluck)
            camada.papel = sorteio.escolher([.arpejo, .melodia])
            camada.graus = [sorteio.inteiro(1...14), sorteio.inteiro(1...14)]
            camada.oitava = sorteio.inteiro(-1...1)
            secao.sintes = [camada]
            plano.secoes = [secao]
            let parametros = #"{"analise": \#(c.analiseTexto), "plano": \#(texto(plano.paraDict())), "secao": 0, "camada": 0, "compasso": 0, "batida": 1}"#
            let notas = try valores(diagnosticar("resolver_notas_camada", parametros), "notas")
            #expect(notas.count == 1)
            if camada.papel == .melodia {
                let tom = plano.tom!
                let escala = tom.modo == .maior ? [0, 2, 4, 5, 7, 9, 11] : [0, 2, 3, 5, 7, 8, 10]
                let grau = camada.graus[1]
                var base = 60 + tom.tonica % 12
                if base > 66 { base -= 12 }
                #expect(notas[0] == Double(base + escala[(grau - 1) % 7] + 12 * ((grau - 1) / 7) + 12 * camada.oitava + plano.transporSemitons))
            }
        }
    }
}
