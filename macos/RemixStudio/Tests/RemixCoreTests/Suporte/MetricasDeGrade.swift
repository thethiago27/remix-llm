import Foundation
@testable import RemixCore

// Tarefa B1 do plano de 26/12/2026 (grade rítmica): as batidas e os primeiros tempos contra marcações humanas. O F1 é o do mir_eval
// (https://mir-eval.readthedocs.io/latest/api/beat.html), com um acerto por marcação. Os instantes são em segundos do áudio decodificado.

struct MedidasDeGrade: Codable, Equatable, Sendable {
    let acertos: Int
    let falsosPositivos: Int
    let omissoes: Int
    /// Nulo sem marcação na referência: não há o que acertar.
    let f1: Double?
    /// O erro absoluto de cada par, em ms, na ordem da música. Só existe para os acertos, então deve ser lido junto do F1.
    let errosMs: [Double]

    var medianaMs: Double? { ResumoDeMedidas(errosMs, piorEhMaior: true)?.mediana }
    var p90Ms: Double? { ResumoDeMedidas(errosMs, piorEhMaior: true)?.p90 }
}

/// O andamento da previsão em relação ao das marcações, pela mediana dos intervalos.
enum RelacaoDeAndamento: String, Codable, Sendable { case igual, metade, dobro, outra }

enum ErroDaMedicaoDeGrade: Error, Equatable {
    case instanteInvalido
    case foraDeOrdem
    case toleranciaInvalida
}

enum MetricasDeGrade {
    /// A janela do MIREX e do mir_eval: ±70 ms.
    static let tolerancia = 0.07
    /// O arredondamento da subtração de dois instantes não pode tirar um acerto da borda da janela.
    private static let folga = 1e-9

    /// Pareia uma previsão com uma marcação, na ordem da música: primeiro o maior número de acertos, depois a menor soma dos erros.
    static func medir(referencia: [Double], previsao: [Double], tolerancia: Double) throws -> MedidasDeGrade {
        guard tolerancia.isFinite, tolerancia > 0 else { throw ErroDaMedicaoDeGrade.toleranciaInvalida }
        try conferir(referencia)
        try conferir(previsao)
        let erros = parear(referencia, previsao, tolerancia + folga)
        let precisao = previsao.isEmpty ? 0 : Double(erros.count) / Double(previsao.count)
        let cobertura = referencia.isEmpty ? 0 : Double(erros.count) / Double(referencia.count)
        return MedidasDeGrade(acertos: erros.count, falsosPositivos: previsao.count - erros.count, omissoes: referencia.count - erros.count,
                              f1: referencia.isEmpty ? nil : erros.isEmpty ? 0 : 2 * precisao * cobertura / (precisao + cobertura),
                              errosMs: erros.map { $0 * 1000 })
    }

    /// Os instantes que caem nos trechos anotados (`[inicio, fim)`, em segundos) e quantos ficaram de fora.
    static func recortar(_ instantes: [Double], trechos: [Range<Double>]) -> (dentro: [Double], descartados: Int) {
        let dentro = instantes.filter { t in trechos.contains { $0.contains(t) } }
        return (dentro, instantes.count - dentro.count)
    }

    /// Nula com menos de duas marcações ou previsões.
    static func andamento(referencia: [Double], previsao: [Double]) -> RelacaoDeAndamento? {
        func intervalo(_ t: [Double]) -> Double? { ResumoDeMedidas(zip(t.dropFirst(), t).map { $0 - $1 }, piorEhMaior: true)?.mediana }
        guard let certo = intervalo(referencia), let previsto = intervalo(previsao), certo > 0, previsto > 0 else { return nil }
        func perto(_ razao: Double) -> Bool { abs(certo / previsto / razao - 1) <= GradeNeural.discordanciaMaxima }
        return perto(1) ? .igual : perto(0.5) ? .metade : perto(2) ? .dobro : .outra
    }

    private static func conferir(_ instantes: [Double]) throws {
        guard instantes.allSatisfy(\.isFinite) else { throw ErroDaMedicaoDeGrade.instanteInvalido }
        guard zip(instantes, instantes.dropFirst()).allSatisfy({ $0 < $1 }) else { throw ErroDaMedicaoDeGrade.foraDeOrdem }
    }

    /// Os erros dos pares, por programação dinâmica: `melhor[i][j]` é o melhor resultado com as primeiras i marcações e j previsões.
    private static func parear(_ r: [Double], _ p: [Double], _ tolerancia: Double) -> [Double] {
        guard !r.isEmpty, !p.isEmpty else { return [] }
        func ganha(_ a: (acertos: Int, erro: Double), _ b: (acertos: Int, erro: Double)) -> Bool {
            a.acertos != b.acertos ? a.acertos > b.acertos : a.erro < b.erro
        }
        let largura = p.count + 1
        var melhor = [(acertos: Int, erro: Double)](repeating: (0, 0), count: (r.count + 1) * largura)
        func par(_ i: Int, _ j: Int) -> (acertos: Int, erro: Double)? {
            let erro = abs(r[i - 1] - p[j - 1])
            guard erro <= tolerancia else { return nil }
            let antes = melhor[(i - 1) * largura + j - 1]
            return (antes.acertos + 1, antes.erro + erro)
        }
        for i in 1...r.count {
            for j in 1...p.count {
                var escolha = melhor[(i - 1) * largura + j]
                let semPrevisao = melhor[i * largura + j - 1]
                if ganha(semPrevisao, escolha) { escolha = semPrevisao }
                if let comPar = par(i, j), ganha(comPar, escolha) { escolha = comPar }
                melhor[i * largura + j] = escolha
            }
        }
        var erros: [Double] = [], i = r.count, j = p.count
        while i > 0, j > 0 {
            let aqui = melhor[i * largura + j]
            if aqui == melhor[(i - 1) * largura + j] { i -= 1 }
            else if aqui == melhor[i * largura + j - 1] { j -= 1 }
            else { erros.append(abs(r[i - 1] - p[j - 1])); i -= 1; j -= 1 }
        }
        return erros.reversed()
    }
}
