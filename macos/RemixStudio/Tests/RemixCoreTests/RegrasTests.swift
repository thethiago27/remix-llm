import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefas 10.9 e 10.10 — Property 5: o planejador por regras sempre gera um plano válido
// com BPM na faixa confortável [0,9×, 1,12×] do original.

private func gerarAnalise(_ g: inout GeradorAleatorio) -> Analise {
    let bpm = 75.0 + Double(g.inteiro(1101)) / 10.0  // 75.0...185.0
    let tom = Tonalidade(tonica: g.inteiro(12), modo: g.escolher(Modo.allCases))
    let nSecoes = 1 + g.inteiro(12)  // 1...12
    let rotulos = ["A", "B", "C", "D", "E"]
    // Inclui seções com 0 vocal, todas com vocal, ou mista — para cobrir todos os caminhos de escolherRefrao e escolherVerso.
    let modoVocal = g.inteiro(3)
    var secoes: [Secao] = []
    var cursor = 0
    for i in 0..<nSecoes {
        // Primeira seção pode ser anacruse curta (1..3); demais de 1..16 compassos.
        let compassos = i == 0 && g.sorte(0.25) ? (1 + g.inteiro(3)) : (1 + g.inteiro(16))
        let energia = Double(g.inteiro(101)) / 100.0
        let vocal: Double = switch modoVocal {
        case 0: 0.0
        case 1: 0.5 + Double(g.inteiro(51)) / 100.0
        default: Double(g.inteiro(101)) / 100.0
        }
        secoes.append(Secao(id: "S\(i + 1)", rotulo: g.escolher(rotulos), compassoInicio: cursor, compassos: compassos, energia: energia, vocal: vocal))
        cursor += compassos
    }
    let duracaoCompasso = 240.0 / bpm
    let inicios = (0...cursor).map { Double($0) * duracaoCompasso }
    let notasBaixo: [Int] = switch g.inteiro(3) {
    case 0: []
    case 1: Array(repeating: -1, count: cursor)
    default: (0..<cursor).map { _ in g.inteiro(13) - 1 }  // -1...11
    }
    let qualidades: [QualidadeDoAcorde] = [.maior, .menor, .cinco]
    let acordes: [Acorde] = g.sorte(0.3) ? [] : (0..<cursor).map { _ in
        let t = g.inteiro(13) - 1
        return t < 0 ? Acorde(tonica: -1, qualidade: .indefinida) : Acorde(tonica: t, qualidade: g.escolher(qualidades))
    }
    return Analise(bpm: bpm, tonalidade: tom, iniciosCompasso: inicios, secoes: secoes, duracao: inicios.last ?? 0, notasBaixo: notasBaixo, acordes: acordes)
}

@Suite("Planejador por regras (Property 5)")
struct RegrasTests {
    @Test("estilo inválido lança ErroDeEstilo com a mensagem que lista os estilos")
    func estiloInvalido() throws {
        #expect(PlanejadorPorRegras.estilos == ["house", "brazilian_bass", "piano_house", "big_room", "funk", "garage", "pop", "synth_pop"])
        for nome in ["techno", "", "HOUSE", "house ", "dubstep"] {
            let erro = #expect(throws: ErroDeEstilo.self) { _ = try PlanejadorPorRegras(bpmAlvo: 124, estilo: nome) }
            let esperado = "Estilo '\(nome)' inválido; escolha um de house, brazilian_bass, piano_house, big_room, funk, garage, pop, synth_pop."
            #expect(erro?.mensagem == esperado)
            #expect(erro?.errorDescription == esperado)
        }
    }

    @Test("PlanoInvalido formata errorDescription com os erros")
    func planoInvalidoDescricao() {
        let erro = PlanoInvalido(erros: ["erro um", "erro dois"])
        #expect(erro.erros == ["erro um", "erro dois"])
        #expect(erro.errorDescription == "O LLM não conseguiu gerar um plano válido:\n- erro um\n- erro dois")
    }

    @Test("propriedade: toda análise gerada, todo estilo, todo bpmAlvo em [60, 200] e todo conjunto de stems geram plano válido na faixa confortável")
    func propriedadeSempreValido() async throws {
        let conjuntosDeStems: [Set<String>?] = [
            nil, [], ["vocals"], ["vocals", "drums"], ["vocals", "other"], ["vocals", "harmonia"],
            ["vocals", "instrumental"], ["vocals", "drums", "bass", "other"],
        ]
        await propertyCheck(count: 150, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let analise = gerarAnalise(&g)
            let bpmAlvo = 60.0 + Double(g.inteiro(1401)) / 10.0  // 60.0...200.0
            let stems = g.escolher(conjuntosDeStems)
            let minimoConfortavel = analise.bpm * LimitesDoPlano.razaoConfortavelDoBPM.minimo
            let maximoConfortavel = analise.bpm * LimitesDoPlano.razaoConfortavelDoBPM.maximo

            for estilo in EstiloDeRegras.allCases {
                let plano = PlanejadorPorRegras(bpmAlvo: bpmAlvo, estilo: estilo).planejar(analise, stems: stems)
                let validacao = validarPlano(plano, analise: analise, stems: stems)
                #expect(validacao.erros.isEmpty, "estilo=\(estilo.rawValue) bpmOriginal=\(analise.bpm) bpmAlvo=\(bpmAlvo) erros=\(validacao.erros)")
                let bpm = try #require(plano["bpm"]?.comoNumero)
                #expect(bpm >= minimoConfortavel && bpm <= maximoConfortavel, "BPM \(bpm) fora de [\(minimoConfortavel), \(maximoConfortavel)]")
                // O plano gerado também decodifica sem lançar erro.
                _ = try Plano(json: plano)
            }
        }
    }
}
