import Foundation

/// As aberturas dos acordes: quais notas soam, em que oitava, e como cada acorde sai do anterior mexendo o mínimo.
struct RegraDasVozes: Sendable {
    let contexto: ContextoMusical
    let aberturas: [[Int]]
    let maximo: Int
    let tessitura: ClosedRange<Int>
    let centro: Int

    /// Uma abertura por compasso, do grave ao agudo; o mesmo acorde repete a abertura.
    func conduzir(_ sorteio: inout Pcg64) -> [[Int]] {
        let preferida = aberturas.isEmpty ? 0 : sorteio.inteiro(abaixoDe: aberturas.count)
        var anterior: [Int] = [], acordeAnterior: ContextoMusical.AcordeDoCompasso?
        return (0..<contexto.compassos).map { k in
            let acorde = contexto.acorde(noCompasso: k)
            if acorde == acordeAnterior { return anterior }
            acordeAnterior = acorde
            let escolhida = candidatas(acorde, escala: contexto.escala(em: k * Pulso.compasso)).min { a, b in
                (custo(a.notas, a.abertura, preferida, anterior), a.notas.first ?? 0) < (custo(b.notas, b.abertura, preferida, anterior), b.notas.first ?? 0)
            }
            anterior = escolhida?.notas ?? []
            return anterior
        }
    }

    /// Toda abertura em todas as inversões e oitavas que cabem na extensão.
    private func candidatas(_ acorde: ContextoMusical.AcordeDoCompasso, escala: Escala) -> [(abertura: Int, notas: [Int])] {
        var saida: [(abertura: Int, notas: [Int])] = []
        for (i, abertura) in aberturas.enumerated() {
            let intervalos = abertura.map { grau -> Int in
                let dentro = (abs(grau) - 1) % 7 + 1, oitavas = (abs(grau) - 1) / 7
                return ConcretizadorHarmonico.intervalo(dentro, no: acorde, escala: escala) + 12 * oitavas
            }
            var notas = Array(Set(intervalos)).sorted().map { $0 + acorde.tonica }
            for _ in notas.indices {
                for oitava in stride(from: 24, through: 96, by: 12) {
                    let alturas = notas.map { $0 + oitava }
                    guard let grave = alturas.first, let agudo = alturas.last, tessitura.contains(grave), tessitura.contains(agudo) else { continue }
                    saida.append((i, Self.reduzir(alturas, a: maximo)))
                }
                // a próxima inversão: a mais grave sobe até passar da mais aguda
                var sobe = notas.removeFirst()
                while sobe <= (notas.last ?? sobe - 1) { sobe += 12 }
                notas = (notas + [sobe]).sorted()
            }
        }
        return saida
    }

    /// Tira as notas de dentro até caber em `maximo`; as pontas ficam, porque são elas que o ouvido segue.
    private static func reduzir(_ notas: [Int], a maximo: Int) -> [Int] {
        var restam = notas
        while restam.count > max(1, maximo) { restam.remove(at: restam.count / 2) }
        return restam
    }

    private func custo(_ notas: [Int], _ abertura: Int, _ preferida: Int, _ anterior: [Int]) -> Double {
        let media = Double(notas.reduce(0, +)) / Double(max(1, notas.count))
        var total = 0.35 * abs(media - Double(centro)) + (abertura == preferida ? 0 : 1.5)
        // intervalos apertados no grave embolam
        for (a, b) in zip(notas, notas.dropFirst()) where a < 52 && b - a < 5 { total += 4 }
        guard let topo = anterior.last, let novoTopo = notas.last else { return total }
        total += notas.reduce(0.0) { soma, nota in soma + Double(anterior.map { abs($0 - nota) }.min() ?? 0) }
        return total + 0.5 * Double(abs(novoTopo - topo))
    }
}
