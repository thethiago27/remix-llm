import Foundation
import Testing
@testable import RemixCore

// Tarefa 1.2 do editor de remix (Requisitos 2.2, 2.3, 2.4, 2.6, 2.8 e 2.11): a `LayoutDaTimeline` põe as seções em pontos (blocos, régua e
// zoom) e o `RelogioDoArranjo` converte segundos do render em compassos, com o BPM do `plano.json` e os marcos do `render.json` do render que
// toca, nunca com o `bpm` do texto editado (R1-M3).

private func documentoDoFunk() throws -> DocumentoDoPlano {
    DocumentoDoPlano(texto: try String(contentsOf: Referencias.repositorio.appendingPathComponent("exemplos/plano_funk.json"), encoding: .utf8))
}

private let secoesDoFunk: [(nome: String, compassos: Int)] = [
    ("intro", 8), ("verso", 16), ("breque", 4), ("drop", 16), ("respiro", 8), ("breque", 4), ("drop", 16), ("outro", 8),
]

/// Os marcos que o motor grava para o plano_funk.json: o começo de cada seção em amostras arredondadas, como `Grade::amostra`, mais um
/// deslocamento opcional, para separar o `inicio_s` da conta pelos compassos.
private func marcosDoFunk(bpm: Double = 120, deslocamento: Double = 0) -> [MarcoDoRemix] {
    var inicio = 0
    return secoesDoFunk.map { secao in
        defer { inicio += secao.compassos }
        let amostra = (Double(inicio) * 240 / bpm * 44100).rounded(.toNearestOrEven)
        return MarcoDoRemix(nome: secao.nome, inicioS: deslocamento + amostra / 44100, compassos: secao.compassos, fonte: "S8", vocal: "normal")
    }
}

private func perto(_ a: Double, _ b: Double, _ tolerancia: Double = 1e-9) -> Bool { abs(a - b) <= tolerancia }

@Suite("LayoutDaTimeline e RelogioDoArranjo: blocos, régua, zoom e o relógio do render (tarefa 1.2 do editor)")
struct EditorLayoutTests {
    // MARK: LayoutDaTimeline

    @Test("os blocos têm x e largura proporcionais aos compassos, e temFiltro nas seções com filtro_abrindo ou filtro_fechando")
    func blocosDoFunk() throws {
        let documento = try documentoDoFunk()
        let layout = LayoutDaTimeline(secoes: documento.secoes, pontosPorCompasso: 10)

        #expect(layout.pontosPorCompasso == 10)
        #expect(layout.largura == 800)
        #expect(layout.blocos.map(\.indice) == Array(0..<8))
        #expect(layout.blocos.map(\.x) == [0, 80, 240, 280, 440, 520, 560, 720])
        #expect(layout.blocos.map(\.largura) == [80, 160, 40, 160, 80, 40, 160, 80])
        #expect(layout.blocos.map(\.temFiltro) == [true, false, false, false, false, true, false, true])

        for zoom in [4.0, 80.0] {
            let nasBordas = LayoutDaTimeline(secoes: documento.secoes, pontosPorCompasso: zoom)
            #expect(nasBordas.pontosPorCompasso == zoom)
            #expect(nasBordas.largura == 80 * zoom)
            #expect(nasBordas.blocos.map(\.x) == documento.secoes.map { Double($0.inicio) * zoom })
        }
    }

    @Test("temFiltro só olha os dois filtros: outros efeitos, fx nulo ou ausente não contam")
    func temFiltroNosVizinhos() {
        let texto = #"""
        {"bpm": 120, "secoes": [
          {"nome": "a", "compassos": 4, "fx": ["parada_de_fita", "reverb_no_vocal"]},
          {"nome": "b", "compassos": 4, "fx": null},
          {"nome": "c", "compassos": 4},
          {"nome": "d", "compassos": 4, "fx": ["reverb_no_vocal", "filtro_fechando"]},
          {"nome": "e", "compassos": 4, "fx": "filtro_abrindo"}
        ]}
        """#
        let layout = LayoutDaTimeline(secoes: DocumentoDoPlano(texto: texto).secoes, pontosPorCompasso: 10)
        #expect(layout.blocos.map(\.temFiltro) == [false, false, false, true, false])
    }

    @Test("a régua tem uma marca por compasso, com o rótulo a partir de 1 no passo do zoom")
    func reguaDoFunk() throws {
        let documento = try documentoDoFunk()

        let dez = LayoutDaTimeline(secoes: documento.secoes, pontosPorCompasso: 10)
        #expect(dez.marcas.map(\.compasso) == Array(0..<80))
        #expect(dez.marcas.map(\.x) == (0..<80).map { Double($0) * 10 })
        #expect(dez.marcas.compactMap(\.rotulo) == stride(from: 1, through: 77, by: 4).map(String.init))
        #expect(dez.marcas.filter { $0.rotulo != nil }.map(\.compasso) == Array(stride(from: 0, through: 76, by: 4)))

        let quatro = LayoutDaTimeline(secoes: documento.secoes, pontosPorCompasso: 4)
        #expect(quatro.marcas.compactMap(\.rotulo) == stride(from: 1, through: 73, by: 8).map(String.init))

        let oitenta = LayoutDaTimeline(secoes: documento.secoes, pontosPorCompasso: 80)
        #expect(oitenta.marcas.compactMap(\.rotulo) == (1...80).map(String.init))
    }

    @Test("o passo dos rótulos é o menor de 1, 2, 4, 8 e 16 com 30 pontos ou mais entre rótulos, e 16 quando nenhum chega lá",
          arguments: [(80.0, 1), (30, 1), (29.9, 2), (15, 2), (14.9, 4), (10, 4), (7.5, 4), (7.4, 8), (4, 8), (3.75, 8), (3.7, 16),
                      (1.875, 16), (1, 16)])
    func passoDosRotulos(pontosPorCompasso: Double, passo: Int) {
        #expect(LayoutDaTimeline.passoDosRotulos(pontosPorCompasso: pontosPorCompasso) == passo)
    }

    @Test("o zoom fica entre 4 e 80 pontos por compasso", arguments: [(2.0, 4.0), (3.99, 4), (4, 4), (4.01, 4.01), (79.99, 79.99), (80, 80),
                                                                       (100, 80), (-10, 4), (.nan, 4)])
    func zoomLimitado(pedido: Double, aplicado: Double) {
        #expect(LayoutDaTimeline.zoom == 4...80)
        let layout = LayoutDaTimeline(secoes: DocumentoDoPlano(texto: #"{"secoes": [{"nome": "a", "compassos": 8}]}"#).secoes, pontosPorCompasso: pedido)
        #expect(layout.pontosPorCompasso == aplicado)
        #expect(layout.largura == 8 * aplicado)
    }

    @Test("ajustar dá a largura visível dividida pelos compassos, dentro do zoom; sem compassos, o zoom máximo")
    func ajustar() {
        let casos: [(larguraVisivel: Double, compassos: Int, esperado: Double)] = [
            (800, 80, 10), (8000, 80, 80), (100, 80, 4), (330, 80, 4.125), (800, 0, 80), (800, -8, 80), (0, 80, 4), (-5, 80, 4),
        ]
        for caso in casos {
            #expect(LayoutDaTimeline.ajustar(larguraVisivel: caso.larguraVisivel, compassos: caso.compassos) == caso.esperado, "\(caso)")
        }
    }

    @Test("x(doCompasso:) e compasso(emX:) são inversos dentro do arranjo; fora dele, ficam no começo ou no fim da música")
    func conversoes() throws {
        let documento = try documentoDoFunk()
        for zoom in [4.0, 7.3, 10, 80] {
            let layout = LayoutDaTimeline(secoes: documento.secoes, pontosPorCompasso: zoom)
            for compasso in [0, 0.5, 13.25, 52, 79.99, 80] {
                #expect(perto(layout.x(doCompasso: compasso), compasso * zoom))
                #expect(perto(layout.compasso(emX: layout.x(doCompasso: compasso)), compasso))
            }
            for x in [0, 1, layout.largura / 3, layout.largura] {
                #expect(perto(layout.x(doCompasso: layout.compasso(emX: x)), x, 1e-9 * zoom))
            }
            #expect(layout.compasso(emX: layout.largura) == 80)
            #expect(layout.compasso(emX: layout.largura + 50) == 80)
            #expect(layout.compasso(emX: -3) == 0)
            #expect(layout.x(doCompasso: 81) == layout.largura)
            #expect(layout.x(doCompasso: -1) == 0)
        }
    }

    @Test("sem seções, a timeline fica vazia e o zoom continua limitado")
    func semSecoes() {
        let layout = LayoutDaTimeline(secoes: [], pontosPorCompasso: 100)
        #expect(layout.pontosPorCompasso == 80)
        #expect(layout.blocos.isEmpty && layout.marcas.isEmpty && layout.largura == 0)
        #expect(layout.compasso(emX: 50) == 0 && layout.x(doCompasso: 3) == 0)
    }

    // MARK: RelogioDoArranjo

    @Test("sem marcos, o compasso dura 240/bpm segundos")
    func relogioSemMarcos() {
        let a120 = RelogioDoArranjo(bpmDoRender: 120, marcos: [])
        #expect(a120.segundos(doCompasso: 1) == 2)
        #expect(a120.segundos(doCompasso: 10.5) == 21)
        #expect(a120.compasso(emSegundos: 3) == 1.5)

        let a124 = RelogioDoArranjo(bpmDoRender: 124, marcos: [])
        #expect(perto(a124.segundos(doCompasso: 31), 31 * 240 / 124))
        #expect(perto(a124.compasso(emSegundos: 60), 60 * 124 / 240))
    }

    @Test("com marcos, o começo de cada seção vem de inicio_s, e dentro dela vale a conta de 240/bpm")
    func relogioComMarcos() {
        let marcos = marcosDoFunk(deslocamento: 0.5)
        let relogio = RelogioDoArranjo(bpmDoRender: 120, marcos: marcos)

        #expect(relogio.segundos(doCompasso: 0) == 0.5)
        #expect(relogio.segundos(doCompasso: 8) == marcos[1].inicioS)
        #expect(perto(relogio.segundos(doCompasso: 10), 20.5))
        #expect(perto(relogio.compasso(emSegundos: 20.5), 10))
        #expect(relogio.compasso(emSegundos: marcos[3].inicioS) == 28)
        for compasso in [0, 3.5, 8, 23.9, 52, 79.5] {
            #expect(perto(relogio.compasso(emSegundos: relogio.segundos(doCompasso: compasso)), compasso))
        }
    }

    @Test("uma seção que o render começou mais tarde vale pelo inicio_s, e a cabeça espera no fim da anterior sem voltar")
    func secaoDeslocada() {
        let marcos = [
            MarcoDoRemix(nome: "intro", inicioS: 0, compassos: 8, fonte: "S8", vocal: "loop"),
            MarcoDoRemix(nome: "verso", inicioS: 17, compassos: 16, fonte: "S3", vocal: "normal"),
        ]
        let relogio = RelogioDoArranjo(bpmDoRender: 120, marcos: marcos)

        #expect(relogio.segundos(doCompasso: 8) == 17)
        #expect(relogio.segundos(doCompasso: 9) == 19)
        #expect(relogio.compasso(emSegundos: 16) == 8)
        #expect(relogio.compasso(emSegundos: 16.5) == 8)
        #expect(relogio.compasso(emSegundos: 17) == 8)
        #expect(relogio.compasso(emSegundos: 19) == 9)
    }

    @Test("um bpm editado no texto não muda o relógio: ele segue o bpm do plano.json e os marcos do render.json do render que toca (R1-M3)")
    func bpmEditadoNoTexto() throws {
        let doRender = try String(contentsOf: Referencias.repositorio.appendingPathComponent("exemplos/plano_funk.json"), encoding: .utf8)
        let editado = doRender.replacingOccurrences(of: #""bpm": 120"#, with: #""bpm": 130"#)
        #expect(DocumentoDoPlano(texto: editado).json?.objeto?["bpm"] == 130, "o texto editado tem outro bpm")

        let marcos = marcosDoFunk()
        let renderJSON: JSONValor = ["marcos": .lista(marcos.map { marco -> JSONValor in
            ["nome": .texto(marco.nome), "inicio_s": .real(marco.inicioS), "compassos": .inteiro(Int64(marco.compassos)), "fonte": "S8", "vocal": "normal"]
        })]
        let relogio = RelogioDoArranjo(bpmDoRender: try Plano(json: try LeitorJSON.ler(doRender)).bpm, marcos: MarcoDoRemix.lista(renderJSON: renderJSON))

        #expect(perto(relogio.segundos(doCompasso: 10), marcos[1].inicioS + 2 * 240 / 120))
        #expect(!perto(relogio.segundos(doCompasso: 10), marcos[1].inicioS + 2 * 240 / 130, 1e-3))
        #expect(perto(relogio.compasso(emSegundos: 20), 10))
    }

    @Test("andar vai ao começo do compasso: para a frente, o próximo; para trás no meio de um compasso, o começo dele; no começo, o anterior")
    func andar() {
        // a 120 BPM o compasso dura 2 s, e o compasso k (a partir de 0) começa em 2k s
        let relogio = RelogioDoArranjo(bpmDoRender: 120, marcos: marcosDoFunk())
        let meioDoQuarto = 7.0

        #expect(relogio.andar(1, de: meioDoQuarto) == 8)
        #expect(relogio.andar(-1, de: meioDoQuarto) == 6)
        #expect(relogio.andar(0, de: meioDoQuarto) == 6)
        #expect(relogio.andar(2, de: meioDoQuarto) == 10)
        #expect(relogio.andar(-1, de: 6) == 4)
        #expect(relogio.andar(1, de: 6) == 8)
        // a um fio do começo do compasso 3 (amostras arredondadas), andar conta como no começo dele
        #expect(relogio.andar(1, de: 6 - 1e-9) == 8)
        #expect(relogio.andar(-1, de: 6 + 1e-9) == 4)
        #expect(relogio.andar(1, de: 15) == 16, "a próxima seção começa no inicio_s dela")
    }

    @Test("andar não passa do fim do arranjo nem do começo; sem marcos, o fim não é conhecido e só o começo limita")
    func andarNosLimites() {
        let relogio = RelogioDoArranjo(bpmDoRender: 120, marcos: marcosDoFunk(deslocamento: 0.5))
        let fim = relogio.segundos(doCompasso: 80)

        #expect(perto(fim, 160.5))
        #expect(relogio.andar(100, de: relogio.segundos(doCompasso: 70)) == fim)
        #expect(relogio.andar(1, de: fim) == fim)
        #expect(relogio.andar(1, de: fim + 3) == fim)
        #expect(relogio.andar(-100, de: relogio.segundos(doCompasso: 5)) == 0.5)
        #expect(relogio.andar(-1, de: 0) == 0.5)
        #expect(relogio.andar(1, de: 0) == 0.5, "antes do primeiro marco, o próximo compasso é o primeiro")

        let semMarcos = RelogioDoArranjo(bpmDoRender: 120, marcos: [])
        #expect(semMarcos.andar(-5, de: 4) == 0)
        #expect(semMarcos.andar(3, de: 4) == 10)
    }

    @Test("sem marcos (render importado do Python), andar para no total de compassos do plano.json do render; com marcos, valem os marcos (R4-M5)")
    func andarSemMarcosParaNoFimDoPlano() {
        // a 120 BPM o compasso dura 2 s; o plano_funk.json tem 80 compassos, então o fim musical fica em 160 s
        let relogio = RelogioDoArranjo(bpmDoRender: 120, marcos: [], compassosDoRender: 80)

        #expect(relogio.andar(100, de: relogio.segundos(doCompasso: 70)) == 160)
        #expect(relogio.andar(1, de: 159) == 160)
        #expect(relogio.andar(1, de: 160) == 160)
        #expect(relogio.andar(1, de: 163) == 160, "na cauda do remix.wav, depois do fim musical")
        #expect(relogio.andar(-1, de: 163) == 160)
        #expect(relogio.andar(-5, de: 4) == 0)
        #expect(relogio.andar(3, de: 4) == 10, "dentro do arranjo, o total não muda nada")
        #expect(RelogioDoArranjo(bpmDoRender: 120, marcos: [], compassosDoRender: 0).andar(1, de: 0) == 0)

        let comMarcos = RelogioDoArranjo(bpmDoRender: 120, marcos: marcosDoFunk(deslocamento: 0.5), compassosDoRender: 40)
        #expect(comMarcos.andar(100, de: comMarcos.segundos(doCompasso: 70)) == comMarcos.segundos(doCompasso: 80))
    }
}
