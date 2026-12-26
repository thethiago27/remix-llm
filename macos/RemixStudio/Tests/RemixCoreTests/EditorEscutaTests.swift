import Foundation
import Testing
@testable import RemixCore

@Suite("Escuta e mixer do editor")
struct EditorEscutaTests {
    private func plano(voz: Double = 1, harmonia: Double = 1, bateria: Double = 1, nome: String = "drop") -> DocumentoDoPlano {
        DocumentoDoPlano(texto: """
        {"bpm": 120, "secoes": [
          {"nome": "intro", "compassos": 4},
          {"nome": "\(nome)", "compassos": 8, "volumes": {"voz": \(voz), "harmonia": \(harmonia), "bateria": \(bateria)}, "chops": {"padrao": "", "volume": 0.5}}
        ]}
        """)
    }

    private func marco(_ nome: String, _ inicio: Double, _ compassos: Int) -> MarcoDoRemix {
        MarcoDoRemix(nome: nome, inicioS: inicio, compassos: compassos, fonte: "", vocal: "")
    }

    @Test("solo isola os buses, o mudo vence o solo, e o segundo clique desfaz")
    func muteESolo() {
        var m = MixagemDaEscuta()
        #expect(m.neutra && Pipeline.buses.allSatisfy(m.toca))
        m.alternarSolo("vocal")
        m.alternarSolo("fx")
        #expect(Pipeline.buses.filter(m.toca) == ["vocal", "fx"] && !m.neutra)
        m.alternarMudo("fx")
        #expect(Pipeline.buses.filter(m.toca) == ["vocal"])
        m.alternarMudo("fx")
        m.alternarSolo("vocal")
        m.alternarSolo("fx")
        #expect(m.neutra)
    }

    @Test("o ganho é a razão entre o volume pedido e o gravado; a bateria espera a próxima prévia")
    func ganhos() {
        let gravado = plano(voz: 0.8, harmonia: 1)
        let ganhos = GanhosDaEscuta.porTrecho(tocado: gravado, secoes: [0, 1], editado: plano(voz: 1.2, harmonia: 0.5, bateria: 0.3))
        #expect(ganhos.count == 2 && ganhos[0].isEmpty)
        #expect(abs((ganhos[1]["vocal"] ?? 0) - 1.5) < 1e-9 && ganhos[1]["harmonia"] == 0.5 && ganhos[1]["bateria"] == nil && ganhos[1]["chops"] == nil)
        #expect(GanhosDaEscuta.porTrecho(tocado: gravado, secoes: [1], editado: gravado) == [[:]])
        // outra seção no lugar: não há com quem comparar
        #expect(GanhosDaEscuta.porTrecho(tocado: gravado, secoes: [1, 9], editado: plano(voz: 0.2, nome: "ponte")) == [[:], [:]])
    }

    @Test("o nivelamento segue o RMS, com teto e piso, e ignora o silêncio")
    func nivelamento() {
        #expect(GanhosDaEscuta.nivelamento(rmsDoMaster: 0.2, rmsDosBuses: 0.1) == 2)
        #expect(GanhosDaEscuta.nivelamento(rmsDoMaster: 1, rmsDosBuses: 0.001) == 32)
        #expect(GanhosDaEscuta.nivelamento(rmsDoMaster: 0, rmsDosBuses: 0.1) == 1)
        #expect(GanhosDaEscuta.nivelamento(rmsDoMaster: .nan, rmsDosBuses: 0.1) == 1)
    }

    @Test("a cabeça da prévia anda no arranjo, também quando as seções dela não são vizinhas, e o clique na régua volta ao instante certo")
    func mapa() throws {
        // a 120 BPM um compasso dura 2 s: a prévia tem a seção 0 (4 compassos) e a 2 (8 compassos)
        let documento = DocumentoDoPlano(texto: #"{"bpm": 120, "secoes": [{"nome": "a", "compassos": 4}, {"nome": "b", "compassos": 16}, {"nome": "c", "compassos": 8}]}"#)
        let mapa = MapaDaEscuta(secoes: [0, 2], marcos: [marco("a", 0, 4), marco("c", 8, 8)], bpm: 120)
        #expect(mapa.trecho(em: 0) == 0 && mapa.trecho(em: 7.9) == 0 && mapa.trecho(em: 8) == 1 && mapa.trecho(em: 30) == 1)
        #expect(abs(try #require(mapa.compasso(em: 2, no: documento.secoes)) - 1) < 1e-6)
        #expect(abs(try #require(mapa.compasso(em: 10, no: documento.secoes)) - 21) < 1e-6)
        #expect(abs(try #require(mapa.segundos(doCompasso: 21, no: documento.secoes)) - 10) < 1e-6)
        #expect(mapa.segundos(doCompasso: 10, no: documento.secoes) == nil)
        #expect(mapa.compasso(em: 10, no: Array(documento.secoes.prefix(2))) == nil, "a seção saiu do plano")
    }

    @Test("um render inteiro usa os marcos dele e, sem marcos que casem, os compassos do plano")
    func mapaDoRender() throws {
        let documento = DocumentoDoPlano(texto: #"{"bpm": 120, "secoes": [{"nome": "a", "compassos": 4}, {"nome": "b", "compassos": 8}]}"#)
        let comMarcos = MapaDaEscuta(render: documento, marcos: [marco("a", 0, 4), marco("b", 8.5, 8)], bpm: 120)
        #expect(comMarcos.iniciosEmSegundos == [0, 8.5] && comMarcos.secoes == [0, 1])
        #expect(MapaDaEscuta(render: documento, marcos: [], bpm: 120).iniciosEmSegundos == [0, 8])
        #expect(MapaDaEscuta(render: documento, marcos: [marco("b", 0, 8)], bpm: 120).iniciosEmSegundos == [0, 8])
    }

    @Test("o loop entra no próximo compasso, e pula um quando ele está perto demais")
    func proximoCompasso() {
        let mapa = MapaDaEscuta(secoes: [0], marcos: [marco("a", 0, 8)], bpm: 120)
        #expect(abs(mapa.esperaDoProximoCompasso(em: 0.5, folga: 0.1) - 1.5) < 1e-6)
        #expect(abs(mapa.esperaDoProximoCompasso(em: 1.95, folga: 0.1) - 2.05) < 1e-6)
        #expect(mapa.esperaDoProximoCompasso(em: 15.99, folga: 0.1) >= 0.1)
    }
}
