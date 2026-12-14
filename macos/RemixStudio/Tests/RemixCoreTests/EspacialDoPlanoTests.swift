import Foundation
import Testing
@testable import RemixCore

// Tarefa 48.2 (design de 10/12/2026, seção 5.4): o campo opcional nativo `espacial` (`abertura`, `movimento`, `altura`, de 0 a 1) na raiz do
// plano e em cada seção, que sobrescreve só as chaves presentes. Não é campo do formato 2 nem pede flag; o JSON que vai ao motor não o leva.

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

/// Todas as chaves `espacial` do JSON, em qualquer profundidade.
private func temEspacial(_ json: JSONValor) -> Bool {
    switch json {
    case .objeto(let o): o.chaves.contains("espacial") || o.pares.contains { temEspacial($0.valor) }
    case .lista(let itens): itens.contains(where: temEspacial)
    default: false
    }
}

@Suite("O campo espacial do plano, para o master Atmos (tarefa 48.2)")
struct EspacialDoPlanoTests {
    @Test("a resolução: cada chave da seção, senão a da raiz, senão a do padrão do kit (funk 0.55/0.40/0.50, house 0.72/0.55/0.65)")
    func resolucao() throws {
        #expect(EspacialResolvido.padrao(kit: .funk) == EspacialResolvido(abertura: 0.55, movimento: 0.40, altura: 0.50))
        #expect(EspacialResolvido.padrao(kit: .house) == EspacialResolvido(abertura: 0.72, movimento: 0.55, altura: 0.65))
        var plano = Plano(bpm: 124, secoes: [SecaoDoPlano(nome: "verso", compassos: 8), SecaoDoPlano(nome: "drop", compassos: 8)])
        #expect(plano.espacialResolvido(secao: 0) == .padrao(kit: .house))
        plano.kit = .funk
        #expect(plano.espacialResolvido(secao: 1) == .padrao(kit: .funk))
        plano.espacial = EspacialDoPlano(abertura: 0.6)
        plano.secoes[1].espacial = EspacialDoPlano(movimento: 0.9, altura: 0.95)
        #expect(plano.espacialResolvido(secao: 0) == EspacialResolvido(abertura: 0.6, movimento: 0.40, altura: 0.50))
        #expect(plano.espacialResolvido(secao: 1) == EspacialResolvido(abertura: 0.6, movimento: 0.9, altura: 0.95))
        plano.secoes[1].espacial = EspacialDoPlano(abertura: 0.0)
        #expect(plano.espacialResolvido(secao: 1) == EspacialResolvido(abertura: 0.0, movimento: 0.40, altura: 0.50))
        #expect(plano.espacialResolvido(secao: 7) == EspacialResolvido(abertura: 0.6, movimento: 0.40, altura: 0.50))
    }
}
