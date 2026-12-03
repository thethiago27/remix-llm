import Foundation
import Testing
@testable import RemixCore

// Tarefa 4.3 do editor de remix (Requisitos 4.2 a 4.8): a `GradeDePassos` cicla os passos, cria e desliga a linha, alterna 16 e 32 passos e diz
// o que cada célula desenha. Todo padrão que sai passa na regra do validador (`Validacao.swift:325-332`).

/// A regra de `padraoValido` (`re.match(r"^([xo.]{16}|[xo.]{32})?$")`), escrita de novo aqui, porque a do validador é `private`.
private func passaNoValidador(_ padrao: String) -> Bool {
    guard let regra = try? Regex("^([xo.]{16}|[xo.]{32})?$") else { return false }
    return (try? regra.wholeMatch(in: padrao)) != nil
}

@Suite("GradeDePassos (tarefa 4.3 do editor)")
struct EditorGradeTests {
    @Test("o clique cicla . → x → o → . e só no passo clicado")
    func ciclo() {
        let base = "x...x...x...x..."
        let um = GradeDePassos.clicar(base, passo: 2)
        #expect(um == "x.x.x...x...x...")
        let dois = GradeDePassos.clicar(um, passo: 2)
        #expect(dois == "x.o.x...x...x...")
        #expect(GradeDePassos.clicar(dois, passo: 2) == base)
    }

    @Test("a linha desligada vira 16 passos com o clique aplicado, e a linha toda em . vira \"\"")
    func ligarEDesligar() {
        #expect(GradeDePassos.clicar("", passo: 4) == "....x...........")
        let soUm = "....x..........."
        #expect(GradeDePassos.clicar(GradeDePassos.clicar(soUm, passo: 4), passo: 4) == "")
        #expect(GradeDePassos.clicar("", passo: 20) == "", "um passo B numa linha desligada não liga nada")
    }

    @Test("16 → 32 repete o compasso, 32 → 16 fica com A, e \"\" não muda")
    func tamanho() {
        let a = "x..x..x...x..x.."
        #expect(GradeDePassos.alternarTamanho(a) == a + a)
        #expect(GradeDePassos.alternarTamanho(a + "x.x.x.x.x.x.x.x.") == a)
        #expect(GradeDePassos.alternarTamanho("") == "")
        #expect(GradeDePassos.alternarTamanho(String(repeating: ".", count: 16) + "x...............") == "", "A todo em . vira \"\"")
    }

    @Test("as células com 16 e 32 colunas: forte, fraca e silêncio; as colunas B repetem numa linha de 16; a linha desligada")
    func celulas() throws {
        let a = "xo.............."
        #expect(GradeDePassos.celulas(a, colunas: 16) == [.forte, .fraca] + Array(repeating: .silencio, count: 14))
        let com32 = GradeDePassos.celulas(a, colunas: 32)
        try #require(com32.count == 32)
        #expect(Array(com32[16...]) == Array(repeating: .repete, count: 16))
        let b = String(repeating: ".", count: 16) + "o..............x"
        let deB = GradeDePassos.celulas(b, colunas: 32)
        try #require(deB.count == 32)
        #expect(Array(deB[16...]) == [.fraca] + Array(repeating: .silencio, count: 14) + [.forte])
        #expect(GradeDePassos.celulas("", colunas: 16) == Array(repeating: .desligada, count: 16))
        #expect(GradeDePassos.celulas("", colunas: 32) == Array(repeating: .desligada, count: 32))
    }

    @Test("o clique numa coluna B de uma linha de 16 não muda nada")
    func colunaB() {
        let a = "x...x...x...x..."
        #expect(GradeDePassos.clicar(a, passo: 16) == a)
        #expect(GradeDePassos.clicar(a, passo: 31) == a)
        #expect(GradeDePassos.clicar(a, passo: -1) == a)
    }

    @Test("um padrão fora da regra não é editado, e valido diz isso")
    func foraDaRegra() {
        #expect(!GradeDePassos.valido("x..."))
        #expect(!GradeDePassos.valido("x...x...x...x..y"))
        #expect(GradeDePassos.valido(""))
        #expect(GradeDePassos.valido("x...x...x...x..."))
        #expect(GradeDePassos.clicar("x...", passo: 1) == "x...")
        #expect(GradeDePassos.alternarTamanho("x...") == "x...")
    }

    @Test("propriedade: cliques e trocas de tamanho em padrões válidos sempre dão um padrão que passa no validador")
    func propriedade() {
        var gerador = GeradorAleatorio(semente: 4_3)
        let simbolos: [Character] = ["x", "o", "."]
        for _ in 0..<500 {
            var padrao = gerador.escolher([0, 16, 32]) == 0 ? "" : String((0..<gerador.escolher([16, 32])).map { _ in gerador.escolher(simbolos) })
            #expect(passaNoValidador(padrao))
            for _ in 0..<20 {
                padrao = gerador.sorte(0.2) ? GradeDePassos.alternarTamanho(padrao) : GradeDePassos.clicar(padrao, passo: gerador.inteiro(32))
                #expect(passaNoValidador(padrao), "saiu \(padrao)")
                #expect(GradeDePassos.valido(padrao))
                #expect(!padrao.isEmpty == padrao.contains { $0 != "." }, "uma linha toda em . vira \"\"")
            }
        }
    }
}
