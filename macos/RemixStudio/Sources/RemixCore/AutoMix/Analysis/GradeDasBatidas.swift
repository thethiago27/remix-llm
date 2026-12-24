import Foundation

/// A grade de batidas a partir do que o Beat This! mediu:
///   - `retificar`: os inícios de compasso encaixam em picos de quadros de 20 ms e balançam até 80 ms em volta do andamento real; numa música de
///     andamento constante, a reta que passa por eles é a grade certa, e a rampa da transição não herda o balanço;
///   - `montar`: a grade inteira saída dos picos de beat, para a música cujo compasso a análise do motor errou (Padam Padam: 3 tempos tomados por
///     um compasso, 173 BPM no lugar de 128).
enum GradeDasBatidas {
    /// Os mesmos pontos sobre a reta deles, quando o andamento é constante (metade a até 15 ms da reta e 80% a até 30 ms). Senão, como estavam.
    static func retificar(_ pontos: [Double]) -> [Double] {
        let numeros = Array(pontos.indices)
        guard pontos.count >= 8, let reta = retaRobusta(numeros, pontos) else { return pontos }
        let residuos = numeros.map { abs(pontos[$0] - reta.inicio - reta.periodo * Double($0)) }.sorted()
        guard residuos[residuos.count / 2] <= 0.015, residuos[residuos.count * 4 / 5] <= 0.03 else { return pontos }
        return numeros.map { max(0, reta.inicio + reta.periodo * Double($0)) }
    }

    /// `nil` com menos de 16 batidas. Com andamento constante (resíduo mediano até 25 ms), uma grade regular do começo ao fim da música; senão,
    /// as próprias batidas, com as que faltam preenchidas.
    static func montar(batidas: [Double], downbeats: [Double], duracao: Double) -> BeatGrid? {
        let intervalos = zip(batidas.dropFirst(), batidas).map { $0 - $1 }.sorted()
        guard batidas.count >= 16, let mediana = intervalos.isEmpty ? nil : intervalos[intervalos.count / 2], mediana > 0.2 else { return nil }
        // o número de cada batida: um intervalo de dois períodos é uma batida que o modelo não marcou
        var numeros = [0]
        for (t1, t0) in zip(batidas.dropFirst(), batidas) { numeros.append(numeros.last! + max(1, Int(((t1 - t0) / mediana).rounded()))) }
        guard let reta = retaRobusta(numeros, batidas) else { return nil }
        let residuos = batidas.indices.map { abs(batidas[$0] - reta.inicio - reta.periodo * Double(numeros[$0])) }.sorted()

        var tempos: [Double]
        if residuos[residuos.count / 2] <= 0.025 {
            let primeira = reta.inicio.truncatingRemainder(dividingBy: reta.periodo)
            let inicio = primeira < 0 ? primeira + reta.periodo : primeira
            tempos = (0...max(1, Int((duracao - inicio) / reta.periodo))).map { inicio + Double($0) * reta.periodo }
        } else {
            tempos = [batidas[0]]
            for i in 1..<batidas.count {
                let passos = numeros[i] - numeros[i - 1]
                for j in 1...passos { tempos.append(batidas[i - 1] + (batidas[i] - batidas[i - 1]) * Double(j) / Double(passos)) }
            }
        }
        // o tempo 1: cada downbeat vota na posição do compasso em que cai
        let bpb = AutoMixTrackAnalyzer.temposPorCompasso
        var votos = [Int](repeating: 0, count: bpb)
        for d in downbeats {
            guard let k = tempos.indices.min(by: { abs(tempos[$0] - d) < abs(tempos[$1] - d) }), abs(tempos[k] - d) <= 0.07 else { continue }
            votos[k % bpb] += 1
        }
        let fase = votos.indices.max { votos[$0] < votos[$1] || (votos[$0] == votos[$1] && $0 > $1) } ?? 0
        return try? BeatGrid(times: tempos, downbeats: Array(stride(from: fase, to: tempos.count, by: bpb)), beatsPerBar: bpb)
    }

    /// A reta dos mínimos quadrados, refeita sem os pontos a mais de 70 ms dela.
    private static func retaRobusta(_ n: [Int], _ t: [Double]) -> (inicio: Double, periodo: Double)? {
        guard let reta = ajuste(n, t) else { return nil }
        let perto = t.indices.filter { abs(t[$0] - reta.inicio - reta.periodo * Double(n[$0])) < 0.07 }
        guard perto.count >= t.count / 2 else { return reta }
        return ajuste(perto.map { n[$0] }, perto.map { t[$0] }) ?? reta
    }

    /// Mínimos quadrados de t = início + período · n.
    private static func ajuste(_ n: [Int], _ t: [Double]) -> (inicio: Double, periodo: Double)? {
        let m = Double(n.count)
        guard m >= 2 else { return nil }
        let (mn, mt) = (Double(n.reduce(0, +)) / m, t.reduce(0, +) / m)
        var (sxx, sxy) = (0.0, 0.0)
        for (a, b) in zip(n, t) { sxx += (Double(a) - mn) * (Double(a) - mn); sxy += (Double(a) - mn) * (b - mt) }
        guard sxx > 0, sxy > 0 else { return nil }
        return (mt - sxy / sxx * mn, sxy / sxx)
    }
}
