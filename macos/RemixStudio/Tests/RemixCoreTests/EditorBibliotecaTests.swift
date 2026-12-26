import Foundation
import Testing
@testable import RemixCore

// Fase 3 do editor completo (26/12/2026): a biblioteca de loops filtra pelo texto e pelos menus, ordena pelo ranqueador do `buscar_sons` e mostra
// apagado, com o motivo, o loop que não cabe no BPM do remix.

private func recurso(_ nome: String, bpm: Double? = 124, tipo: TipoDeRecurso = .loop, papel: PapelDoLoop = .bateria, genero: String = "House",
                     sub: String = "Kick", pacote: String = "Pack A") -> RecursoDeSom {
    RecursoDeSom(id: "\(tipo.rawValue):apple/\(nome.lowercased().replacingOccurrences(of: " ", with: "-"))", tipo: tipo, fonte: .appleLoops,
                 raiz: URL(fileURLWithPath: "/tmp/nada"), caminhoRelativo: nome, nome: nome, pacote: pacote, categoria: "Drums", subcategoria: sub, genero: genero,
                 compassos: 4, bpmOriginal: bpm, papelPadrao: papel, papeisPermitidos: [papel])
}

private let biblioteca = BibliotecaDeLoops(retrato: RetratoDoCatalogo(recursos: [
    recurso("Deep Drummer"), recurso("Bright Shaker", bpm: 118, papel: .percussao, sub: "Shaker"), recurso("Slow Kit", bpm: 80, genero: "Hip Hop", pacote: "Pack B"),
    recurso("Dark Bass", papel: .baixo, genero: "Techno", sub: "Synth Bass"), recurso("Crash", bpm: nil, tipo: .batida, sub: "Cymbal"),
]))

private let contexto = ContextoDaBiblioteca(documento: DocumentoDoPlano(texto: #"{"bpm": 124, "kit": "house", "secoes": []}"#), secao: nil, analise: nil)

private func nomes(_ filtro: FiltroDaBiblioteca) -> [String] { biblioteca.listar(filtro, contexto: contexto).itens.map(\.recurso.nome) }

@Suite("Biblioteca de loops do editor")
struct EditorBibliotecaTests {
    @Test("o texto escolhe pelo começo das palavras, em português também, e todas as palavras precisam casar")
    func texto() {
        #expect(Set(nomes(.init())) == ["Deep Drummer", "Bright Shaker", "Slow Kit", "Dark Bass"])
        #expect(nomes(.init(texto: "sha")) == ["Bright Shaker"])
        #expect(nomes(.init(texto: "escuro")) == ["Dark Bass"], "a tradução para o vocabulário da Apple")
        #expect(nomes(.init(texto: "dark shaker")).isEmpty)
        #expect(nomes(.init(tipo: .batida)) == ["Crash"])
    }

    @Test("os menus somam, e as opções trazem a contagem de cada valor")
    func menus() {
        #expect(nomes(.init(papel: .baixo)) == ["Dark Bass"])
        #expect(nomes(.init(genero: "House", instrumento: "Kick")) == ["Deep Drummer"])
        #expect(nomes(.init(fonte: .pastaDoUsuario)).isEmpty)
        #expect(biblioteca.opcoes(.genero, tipo: .loop).map(\.valor) == ["Hip Hop", "House", "Techno"])
        #expect(biblioteca.opcoes(.genero, tipo: .loop).map(\.quantidade) == [1, 2, 1])
        var filtro = FiltroDaBiblioteca(texto: "kit", papel: .bateria, pacote: "Pack B")
        #expect(filtro.temFiltro)
        filtro.limpar()
        #expect(filtro == FiltroDaBiblioteca(texto: "kit"))
    }

    @Test("a ordem é a do ranqueador, e o que não cabe no BPM vem no fim com o motivo")
    func ordemEMotivo() {
        let (itens, total) = biblioteca.listar(.init(), contexto: contexto)
        let doRanqueador = RanqueadorDeSons.buscar(ConsultaDeSons(tipo: .loop, bpmAlvo: 124, limite: 0), no: biblioteca.retrato).map(\.recurso.id)
        #expect(itens.prefix(3).map(\.id) == doRanqueador && total == 4)
        #expect(itens.last?.recurso.nome == "Slow Kit")
        #expect(itens.last?.motivoDeNaoCaber?.contains("64 a 100 BPM") == true, "\(itens.last?.motivoDeNaoCaber ?? "")")
        #expect(itens.dropLast().allSatisfy { $0.motivoDeNaoCaber == nil })
        #expect(biblioteca.listar(.init(), contexto: contexto, limite: 2).itens.count == 2)
        #expect(biblioteca.listar(.init(), contexto: .vazio).itens.allSatisfy { $0.motivoDeNaoCaber?.contains("Sem o BPM") == true })
    }

    @Test("os itens por ID seguem a ordem pedida, sem os que não existem")
    func porID() {
        let itens = biblioteca.itens(ids: ["loop:apple/slow-kit", "loop:nada", "loop:apple/deep-drummer", "loop:apple/slow-kit"], contexto: contexto)
        #expect(itens.map(\.recurso.nome) == ["Slow Kit", "Deep Drummer"])
        #expect(itens[0].motivoDeNaoCaber != nil && itens[1].motivoDeNaoCaber == nil)
    }
}

// Fase 4: as contas dos gestos da timeline, sem interface.

private let arranjo = DocumentoDoPlano(texto: """
{"bpm": 124, "secoes": [
  {"nome": "intro", "compassos": 8, "loops": [{"id": "a"}, {"id": "b", "entra": 5}]},
  {"nome": "drop", "compassos": 16, "loops": [{"id": "c"}, {"id": "a", "entra": 1, "sai": 4}, {"id": "a", "entra": 9}]},
  {"nome": "fim", "compassos": 8}
]}
""").secoes

@Suite("Gestos da timeline")
struct EditorGestosTests {
    @Test("o mesmo loop em seções vizinhas fica na mesma linha, e as linhas não se repetem na seção")
    func linhas() {
        let blocos = GestosDaTimeline.blocos(arranjo)
        #expect(blocos.map { "\($0.recurso)\($0.linha)" } == ["a0", "b1", "c1", "a0", "a0"])
        #expect(blocos.map(\.inicio) == [0, 4, 8, 8, 16])
        #expect(blocos.map(\.compassos) == [8, 4, 16, 4, 8])
        #expect(blocos.map(\.inteiro) == [true, false, true, false, false])
    }

    @Test("arrastar o corpo leva o loop, preso ao compasso e à seção; as bordas mudam a entrada e a saída")
    func arrastarLoop() {
        let blocos = GestosDaTimeline.blocos(arranjo)
        func arrastar(_ i: Int, _ parte: GestosDaTimeline.ParteDoLoop, _ de: Double, _ ate: Double) -> OperacaoDoPlano? {
            GestosDaTimeline.arrastar(blocos[i], parte: parte, de: de, ate: ate, secoes: arranjo)
        }
        #expect(arrastar(1, .corpo, 5, 3.4) == .moverLoop(secao: 0, loop: 1, paraSecao: 0, entra: 3, sai: 6))
        #expect(arrastar(1, .corpo, 5, 5.4) == nil, "menos de meio compasso não muda nada")
        #expect(arrastar(1, .corpo, 5, 30) == .moverLoop(secao: 0, loop: 1, paraSecao: 2, entra: 5, sai: 8))
        #expect(arrastar(0, .corpo, 1, 12) == .moverLoop(secao: 0, loop: 0, paraSecao: 1, entra: 1, sai: 16), "o inteiro continua inteiro")
        #expect(arrastar(0, .fim, 8, 4.2) == .moverLoop(secao: 0, loop: 0, paraSecao: 0, entra: 1, sai: 4))
        #expect(arrastar(1, .comeco, 4, -9) == .moverLoop(secao: 0, loop: 1, paraSecao: 0, entra: 1, sai: 8))
        #expect(arrastar(1, .fim, 8, 0) == .moverLoop(secao: 0, loop: 1, paraSecao: 0, entra: 5, sai: 5), "sobra um compasso")
        #expect(arrastar(1, .fim, 8, 20) == nil, "a borda não sai da seção")
    }

    @Test("soltar um loop entra no compasso do ponteiro, no passo do zoom, e vai até o fim da seção")
    func soltar() {
        #expect(GestosDaTimeline.soltar("x", papel: .baixo, em: 14.7, passo: 1, secoes: arranjo) == .adicionarLoop(secao: 1, id: "x", papel: .baixo, entra: 7))
        #expect(GestosDaTimeline.soltar("x", papel: nil, em: 14.7, passo: 4, secoes: arranjo) == .adicionarLoop(secao: 1, id: "x", entra: 5))
        #expect(GestosDaTimeline.soltar("x", papel: nil, em: 0.2, passo: 1, secoes: arranjo) == .adicionarLoop(secao: 0, id: "x"))
        #expect(GestosDaTimeline.soltar("x", papel: nil, em: 99, passo: 1, secoes: arranjo) == .adicionarLoop(secao: 2, id: "x", entra: 8))
        #expect(GestosDaTimeline.soltar("x", papel: nil, em: 1, passo: 1, secoes: []) == nil)
        #expect([8, 14, 40].map { GestosDaTimeline.passoDoEncaixe(pontosPorCompasso: $0) } == [4, 2, 1])
    }

    @Test("seções: reordenar pelo meio das vizinhas, redimensionar de 4 em 4 dentro dos limites e os cortes possíveis")
    func secoes() {
        #expect(GestosDaTimeline.moverSecao(0, ate: 17, secoes: arranjo) == .moverSecao(0, para: 1))
        #expect(GestosDaTimeline.moverSecao(0, ate: 40, secoes: arranjo) == .moverSecao(0, para: 2))
        #expect(GestosDaTimeline.moverSecao(2, ate: 1, secoes: arranjo) == .moverSecao(2, para: 0))
        #expect(GestosDaTimeline.moverSecao(1, ate: 15, secoes: arranjo) == nil)
        #expect(GestosDaTimeline.redimensionar(arranjo[0], de: 8, ate: 13, secoes: arranjo) == .redimensionarSecao(0, compassos: 12))
        #expect(GestosDaTimeline.redimensionar(arranjo[0], de: 8, ate: 9, secoes: arranjo) == nil)
        #expect(GestosDaTimeline.redimensionar(arranjo[0], de: 8, ate: -20, secoes: arranjo) == .redimensionarSecao(0, compassos: 4))
        let cheio = DocumentoDoPlano(texto: #"{"secoes": [\#((0..<4).map { #"{"nome": "s\#($0)", "compassos": 32}"# }.joined(separator: ",")), {"nome": "x", "compassos": 24}]}"#).secoes
        #expect(GestosDaTimeline.redimensionar(cheio[4], de: 0, ate: 30, secoes: cheio) == .redimensionarSecao(4, compassos: 32))
        #expect(GestosDaTimeline.compassosLivres(cheio) == 8)
        #expect(GestosDaTimeline.cortes(arranjo[1]) == [4, 8, 12] && GestosDaTimeline.cortes(DocumentoDoPlano(texto: #"{"secoes":[{"nome":"a","compassos":4}]}"#).secoes[0]) == [])
    }
}
