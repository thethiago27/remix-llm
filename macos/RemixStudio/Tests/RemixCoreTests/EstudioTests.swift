import AVFoundation
import Foundation
import Testing
@testable import RemixCore

@Suite("Lógica das telas do estúdio (tarefas 22.2 a 22.5)")
struct EstudioTests {
    @Test("os chips da Direção têm os textos, os estilos e os BPM esperados, na mesma ordem")
    func chips() throws {
        #expect(ChipDeDirecao.todos.map(\.rotulo) == ["Brazilian Bass", "Piano House", "Big Room", "Funk de Baile", "UK Garage", "Deep House",
                                                         "Pop", "Synth-pop", "Punk Rock"])
        #expect(ChipDeDirecao.todos.map(\.estilo) == ["brazilian_bass", "piano_house", "big_room", "funk", "garage", "house", "pop", "synth_pop", "house"])
        #expect(ChipDeDirecao.todos.map(\.bpm) == [124, 124, 128, 120, 130, 122, 124, 120, 160])
        #expect(Set(ChipDeDirecao.todos.map(\.estilo)) == Set(PlanejadorPorRegras.estilos))
        #expect(Set(ChipDeDirecao.todos.map(\.id)).count == ChipDeDirecao.todos.count)
        var opcoes = OpcoesDoJob()
        ChipDeDirecao.todos[3].aplicar(em: &opcoes)
        #expect(opcoes.estilo == "funk" && opcoes.bpmAlvo == 120 && opcoes.pedido.hasPrefix("Funk de baile a 120 BPM"))
    }

    @Test("a forma de onda é o pico absoluto de cada coluna, somando os canais pelo maior")
    func formaDeOnda() throws {
        let audio = try AudioNativo.construir(canais: 2, amostras: 1000, taxa: 44100) { canal, b in
            for i in b.indices { b[i] = canal == 0 ? (i < 500 ? 0.25 : -0.5) : (i == 999 ? 0.75 : 0) }
        }
        #expect(FormaDeOnda.picos(audio, colunas: 4) == [0.25, 0.25, 0.5, 0.75])
        #expect(FormaDeOnda.picos(audio, colunas: 0).isEmpty)
        #expect(FormaDeOnda.picos(audio, colunas: 2000).count == 1000, "mais colunas do que amostras")
    }

    @Test("as opções do job vão para o projeto.json e voltam iguais; um projeto antigo abre com os padrões da GUI")
    func opcoesNoProjeto() {
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .gemini
        opcoes.modelo = "gemini-3.8-flash"
        opcoes.nivel = .low
        opcoes.estilo = "garage"
        opcoes.bpmAlvo = 130
        opcoes.pedido = "UK garage"
        opcoes.promptExtra = "mais swing"
        opcoes.secoes = "2,3"
        opcoes.revisar = true
        opcoes.exportarMIDI = false
        opcoes.exportarStems = true
        opcoes.exportarAtmos = true
        opcoes.recalcularAnalise = true
        opcoes.separador = .stemsProntos
        #expect(OpcoesDoJob(opcoes.paraProjeto) == opcoes)
        var padrao = OpcoesDoJob(OpcoesDoProjeto())
        padrao.modelo = nil
        padrao.nivel = nil
        #expect(padrao == OpcoesDoJob())
        // o Atmos (48.8): gravado só quando ligado, para os projeto.json antigos continuarem iguais; sem a chave, desligado
        let codificador = JSONEncoder()
        codificador.outputFormatting = .sortedKeys
        let desligado = String(decoding: try! codificador.encode(OpcoesDoJob().paraProjeto), as: UTF8.self)
        #expect(!desligado.contains("exportar_atmos"))
        #expect(String(decoding: try! codificador.encode(opcoes.paraProjeto), as: UTF8.self).contains("\"exportar_atmos\":true"))
        let antigo = try! JSONDecoder().decode(OpcoesDoProjeto.self, from: Data(desligado.utf8))
        #expect(antigo.exportarAtmos == nil && !OpcoesDoJob(antigo).exportarAtmos)
    }
}
