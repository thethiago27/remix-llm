import Foundation

/// Leva os padrões, que são sempre de compassos 4/4 inteiros, para o tamanho real da seção: o suingue da grade, o corte no silêncio do fim e as
/// notas que passariam dele.
struct AdaptacaoMetrica: Sendable {
    let suingue: Double
    /// Nada começa nem soa a partir daqui.
    let limite: Int

    init(_ contexto: ContextoMusical) {
        suingue = contexto.suingue
        limite = contexto.fimMusical
    }

    /// O pulso de um passo de semicolcheia contado do começo da seção; os ímpares atrasam.
    func pulso(passo: Int) -> Int {
        passo * Pulso.passo + (passo % 2 != 0 ? Int((suingue * Double(Pulso.passo)).rounded()) : 0)
    }

    /// O começo e a duração de um toque que ocupa `passos` semicolcheias, ou `nil` se ele cai no silêncio.
    func janela(passo: Int, passos: Int) -> (inicio: Int, duracao: Int)? {
        let inicio = pulso(passo: passo)
        guard inicio < limite else { return nil }
        return (inicio, max(1, min(limite, pulso(passo: passo + max(1, passos))) - inicio))
    }
}
