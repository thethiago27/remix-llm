import Foundation

/// Estatística exata da binomial, para os ensaios de um único ouvinte (Algoritmo 11). Sem aproximação normal: as sessões têm dezenas de ensaios.
public enum Binomial {
    /// `P(X ≥ k)` para `X ~ Binomial(n, p)`: a cauda superior exata. Com p = 0,5 é `Σ_{j ≥ k} C(n, j) / 2^n`.
    public static func caudaSuperior(_ k: Int, n: Int, p: Double = 0.5) -> Double {
        precondition(n >= 0 && p >= 0 && p <= 1, "parâmetros inválidos")
        if k <= 0 { return 1 }
        if k > n { return 0 }
        if p == 0 { return 0 }
        if p == 1 { return 1 }
        if p == 0.5 && n <= 1000 {  // termos C(n, j)/2^n por recorrência: exato até o arredondamento do double
            var termo = pow(2.0, -Double(n))  // j = 0
            var soma = 0.0
            for j in 0...n {
                if j >= k { soma += termo }
                termo *= Double(n - j) / Double(j + 1)
            }
            return min(1, soma)
        }
        return min(1, (k...n).reduce(0.0) { $0 + massa($1, n: n, p: p) })
    }

    /// `P(X ≤ k)`.
    public static func caudaInferior(_ k: Int, n: Int, p: Double = 0.5) -> Double {
        if k < 0 { return 0 }
        if k >= n { return 1 }
        return 1 - caudaSuperior(k + 1, n: n, p: p)
    }

    /// `P(X = j)`, em escala logarítmica para não estourar com n grande.
    static func massa(_ j: Int, n: Int, p: Double) -> Double {
        exp(lgamma(Double(n + 1)) - lgamma(Double(j + 1)) - lgamma(Double(n - j + 1)) + Double(j) * log(p) + Double(n - j) * log1p(-p))
    }

    /// Intervalo de Clopper-Pearson (exato) para a proporção `k/n` com confiança `nivel` (0,95 → 95%). `nil` com n = 0.
    public static func clopperPearson(_ k: Int, n: Int, nivel: Double = 0.95) -> ClosedRange<Double>? {
        guard n > 0, k >= 0, k <= n else { return nil }
        let alfa = (1 - nivel) / 2
        // inferior: o p em que P(X ≥ k) = α/2 (cresce com p); superior: o p em que P(X ≤ k) = α/2 (decresce com p)
        let inferior = k == 0 ? 0.0 : bissecao(0, 1) { caudaSuperior(k, n: n, p: $0) - alfa }
        let superior = k == n ? 1.0 : bissecao(0, 1) { alfa - caudaInferior(k, n: n, p: $0) }
        return inferior...superior
    }

    /// Raiz de uma função crescente `f` em [baixo, alto] (f(baixo) < 0 < f(alto)), por bisseção.
    private static func bissecao(_ baixo: Double, _ alto: Double, _ f: (Double) -> Double) -> Double {
        var (b, a) = (baixo, alto)
        for _ in 0..<80 {
            let meio = (b + a) / 2
            if f(meio) < 0 { b = meio } else { a = meio }
        }
        return (b + a) / 2
    }
}
