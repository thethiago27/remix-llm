import Foundation

public enum MusicalMode: String, Codable, Hashable, Sendable, CaseIterable {
    case major
    case minor
}

public enum CamelotLetter: String, Codable, Hashable, Sendable {
    case A
    case B
}

public let automixPitchClasses: [String] = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

private let noteToPC: [String: Int] = [
    "C": 0, "B#": 0,
    "C#": 1, "DB": 1,
    "D": 2,
    "D#": 3, "EB": 3,
    "E": 4, "FB": 4,
    "F": 5, "E#": 5,
    "F#": 6, "GB": 6,
    "G": 7,
    "G#": 8, "AB": 8,
    "A": 9,
    "A#": 10, "BB": 10,
    "B": 11, "CB": 11,
]

/// Tonalidade musical (altura 0..11 + modo major/minor) do domínio DJ. A notação Camelot vem da `Tonalidade` do remix-llm.
public struct MusicalKey: Codable, Equatable, Hashable, Sendable, CustomStringConvertible {
    public let tonic: Int
    public let mode: MusicalMode

    public init(tonic: Int, mode: MusicalMode) throws {
        guard (0...11).contains(tonic) else {
            throw AutoMixDomainError.invalidValue("tônica inválida: \(tonic) (esperado 0..11)")
        }
        self.tonic = tonic
        self.mode = mode
    }

    /// Aceita formatos como "8A", "11B", "A minor", "Am", "F# minor", "C major", "Bb".
    public static func parse(_ text: String) throws -> MusicalKey {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = trimmed.wholeMatch(of: #/(1[0-2]|[1-9])\s*([AaBb])/#) {
            let alvo = "\(Int(m.1)!)\(String(m.2).uppercased())"
            let modo: Modo = alvo.hasSuffix("A") ? .menor : .maior
            guard let tonica = (0..<12).first(where: { Tonalidade(tonica: $0, modo: modo).camelot == alvo }) else {
                throw AutoMixDomainError.invalidValue("Camelot inválido: '\(trimmed)'")
            }
            return try MusicalKey(tonic: tonica, mode: modo == .menor ? .minor : .major)
        }
        if let k = trimmed.wholeMatch(of: #/(?i)([A-G][#b]?)\s*(major|maj|minor|min|m)?/#) {
            let note = String(k.1).uppercased()
            guard let pc = noteToPC[note] else {
                throw AutoMixDomainError.invalidValue("nota desconhecida: '\(note)'")
            }
            let suffix = k.2.map { String($0).lowercased() } ?? ""
            let mode: MusicalMode = (suffix == "m" || suffix == "min" || suffix == "minor") ? .minor : .major
            return try MusicalKey(tonic: pc, mode: mode)
        }
        throw AutoMixDomainError.invalidValue("tonalidade não reconhecida: '\(text)'")
    }

    public var name: String { "\(automixPitchClasses[tonic]) \(mode.rawValue)" }
    public var shortName: String { "\(automixPitchClasses[tonic])\(mode == .minor ? "m" : "")" }
    /// A mesma tonalidade no modelo do remix-llm (o da análise do motor).
    public var tonalidade: Tonalidade { Tonalidade(tonica: tonic, modo: mode == .minor ? .menor : .maior) }
    public var camelot: String { tonalidade.camelot }
    public var camelotNumber: Int { Int(camelot.dropLast())! }
    public var camelotLetter: CamelotLetter { mode == .minor ? .A : .B }
    public var description: String { "\(camelot) (\(shortName))" }

    /// A tonalidade estimada pelo motor (`Analise.tonalidade`).
    public init(_ tonalidade: Tonalidade) {
        self.tonic = ((tonalidade.tonica % 12) + 12) % 12
        self.mode = tonalidade.modo == .menor ? .minor : .major
    }

    public func transposed(by semitones: Int) -> MusicalKey {
        let next = ((tonic + semitones) % 12 + 12) % 12
        return try! MusicalKey(tonic: next, mode: mode)
    }
}

public struct HarmonicMatch: Equatable, Hashable, Sendable {
    /// Abaixo deste valor o auditor sinaliza conflito e as variações ficam restritas a cortes.
    static let minimumBlendScore = 0.55

    public let score: Double
    public let relation: String
    public let pitchShift: Int

    public init(score: Double, relation: String, pitchShift: Int = 0) {
        self.score = score
        self.relation = relation
        self.pitchShift = pitchShift
    }
}

/// Distância circular assinada no relógio Camelot em [-5, +6].
public func camelotWheelSteps(from n1: Int, to n2: Int) -> Int {
    let diff = ((n2 - n1) % 12 + 12) % 12
    return diff > 6 ? diff - 12 : diff
}

private func rawCompatibility(_ k1: MusicalKey, _ k2: MusicalKey) -> (Double, String) {
    let steps = camelotWheelSteps(from: k1.camelotNumber, to: k2.camelotNumber)
    let absSteps = abs(steps)
    let sameMode = k1.mode == k2.mode

    if absSteps == 0 && sameMode { return (1.00, "exact") }
    if absSteps == 0 && !sameMode { return (0.94, "relative") }
    if absSteps == 1 && sameMode { return (0.92, "adjacent_fifth") }
    if steps == 2 && sameMode { return (0.80, "energy_boost") }
    if absSteps == 1 && !sameMode { return (0.76, "diagonal") }
    if steps == -2 && sameMode { return (0.72, "energy_drop") }
    if absSteps == 5 && sameMode { return (0.65, "semitone_modulation") }
    if absSteps == 2 && !sameMode { return (0.58, "distant_relative") }
    if absSteps == 3 { return (0.45, "minor_third_shift") }
    return (max(0.15, 0.50 - 0.06 * Double(absSteps) - (sameMode ? 0.0 : 0.08)), "clash")
}

/// Avalia compatibilidade harmônica entre `k1` (saindo) e `k2` (entrando).
public func harmonicCompatibility(
    _ k1: MusicalKey,
    _ k2: MusicalKey,
    allowPitchShift: Bool = true,
    maxPitchShift: Int = 1
) -> HarmonicMatch {
    let (baseScore, baseRel) = rawCompatibility(k1, k2)
    var best = HarmonicMatch(score: baseScore, relation: baseRel, pitchShift: 0)
    guard allowPitchShift, baseScore < 0.90, maxPitchShift >= 1 else { return best }

    for step in 1...maxPitchShift {
        for shift in [-step, step] {
            let (sScore, sRel) = rawCompatibility(k1, k2.transposed(by: shift))
            let penalized = sScore - 0.07 * Double(abs(shift))
            if penalized > best.score + 0.04 {
                let signStr = shift >= 0 ? "+\(shift)" : "\(shift)"
                best = HarmonicMatch(score: (penalized * 10000.0).rounded() / 10000.0,
                                     relation: "pitch_shift(\(signStr)):\(sRel)",
                                     pitchShift: shift)
            }
        }
    }
    return best
}

// Matriz Tonnetz 6×12 (Harte, Sandler & Gasser, 2006)
private let tonnetzMatrix: [[Double]] = {
    let r: [Double] = [1.0, 1.0, 0.5]
    let freqs: [Double] = [7.0 * .pi / 6.0, 3.0 * .pi / 2.0, 2.0 * .pi / 3.0]
    var mat: [[Double]] = []
    for k in 0..<3 {
        mat.append((0..<12).map { r[k] * sin(Double($0) * freqs[k]) })
        mat.append((0..<12).map { r[k] * cos(Double($0) * freqs[k]) })
    }
    return mat
}()

/// Projeta um vetor de croma (12 classes) no espaço harmônico Tonnetz (6 coordenadas).
public func chromaToTonnetz(_ chroma: [Double]) -> [Double] {
    precondition(chroma.count == 12, "esperado 12 classes de altura")
    let norm = chroma.reduce(0.0) { $0 + abs($1) } + 1e-8
    return tonnetzMatrix.map { row in
        zip(row, chroma).reduce(0.0) { $0 + $1.0 * ($1.1 / norm) }
    }
}

/// Distância euclidiana normalizada [0, 1] no espaço Tonnetz entre dois quadros de croma.
public func tonnetzDistance(_ chromaA: [Double], _ chromaB: [Double]) -> Double {
    let ta = chromaToTonnetz(chromaA)
    let tb = chromaToTonnetz(chromaB)
    let sq = zip(ta, tb).reduce(0.0) { let d = $1.0 - $1.1; return $0 + d * d }
    return min(max(sqrt(sq) / 3.0, 0.0), 1.0)
}

// Pesos perceptuais dos Vetores de Intervalos Tonais (Bernardes et al. 2016)
private let tivWeights: [Double] = [3.0, 8.0, 11.5, 15.0, 14.5, 7.5]

/// Calcula o Vetor de Intervalos Tonais complexo (6 componentes: real/imag) via DFT-12 sobre croma L1-normalizado.
public func chromaToTIV(_ chroma: [Double]) -> [(re: Double, im: Double)] {
    precondition(chroma.count == 12, "esperado 12 classes de altura")
    let clamped = chroma.map { max($0, 0.0) }
    let l1 = clamped.reduce(0.0, +)
    let cNorm = l1 > 1e-12 ? clamped.map { $0 / l1 } : Array(repeating: 0.0, count: 12)
    return (1...6).map { k in
        var re = 0.0
        var im = 0.0
        for n in 0..<12 {
            let angle = -2.0 * .pi * Double(k * n) / 12.0
            re += cNorm[n] * cos(angle)
            im += cNorm[n] * sin(angle)
        }
        let w = tivWeights[k - 1]
        return (w * re, w * im)
    }
}

/// Similaridade harmônica [0, 1] entre dois quadros de croma via espaço complexo TIV (Bernardes 2016).
public func tivBeatwiseSimilarity(_ chromaA: [Double], _ chromaB: [Double]) -> Double {
    let ta = chromaToTIV(chromaA)
    let tb = chromaToTIV(chromaB)
    var num = 0.0, na = 0.0, nb = 0.0
    for i in 0..<6 {
        num += ta[i].re * tb[i].re + ta[i].im * tb[i].im
        na += ta[i].re * ta[i].re + ta[i].im * ta[i].im
        nb += tb[i].re * tb[i].re + tb[i].im * tb[i].im
    }
    let denom = sqrt(na * nb)
    let cosSim: Double
    if denom > 1e-12 {
        cosSim = num / denom
    } else if na <= 1e-12 && nb <= 1e-12 {
        cosSim = 1.0
    } else {
        cosSim = 0.0
    }
    return min(max(0.5 * (cosSim + 1.0), 0.0), 1.0)
}

private let erbRoughnessMatrix: [[Double]] = {
    func erbHz(_ f: Double) -> Double { 24.673 * (0.004368 * f + 1.0) }
    func gebhardtG(_ y: Double) -> Double {
        guard y > 0.0, y < 1.2 else { return 0.0 }
        let val = exp(1.0) * (y / 0.25) * exp(-y / 0.25)
        return val * val
    }
    let registers: [(Double, Double)] = [(130.8128, 0.25), (261.6256, 0.50), (523.2511, 0.25)]
    var mat = Array(repeating: Array(repeating: 0.0, count: 12), count: 12)
    for i in 0..<12 {
        for j in 0..<12 {
            let d = min((i - j + 12) % 12, (j - i + 12) % 12)
            if d == 0 { continue }
            var acc = 0.0
            for (fRef, weight) in registers {
                let f2 = fRef * pow(2.0, Double(d) / 12.0)
                let fMean = 0.5 * (fRef + f2)
                let y = abs(f2 - fRef) / erbHz(fMean)
                acc += weight * gebhardtG(y)
            }
            mat[i][j] = acc
        }
    }
    return mat
}()

/// Rugosidade psicoacústica inter-pista em [0, 1] (Gebhardt et al., DAFx-15).
public func erbRoughnessProxy(_ chromaA: [Double], _ chromaB: [Double]) -> Double {
    precondition(chromaA.count == 12 && chromaB.count == 12, "esperado 12 classes de altura")
    let ca = chromaA.map { max($0, 0.0) }
    let cb = chromaB.map { max($0, 0.0) }
    let sa = ca.reduce(0.0, +)
    let sb = cb.reduce(0.0, +)
    let pa = sa > 1e-12 ? ca.map { $0 / sa } : Array(repeating: 0.0, count: 12)
    let pb = sb > 1e-12 ? cb.map { $0 / sb } : Array(repeating: 0.0, count: 12)
    var rough = 0.0
    for i in 0..<12 {
        for j in 0..<12 {
            rough += pa[i] * erbRoughnessMatrix[i][j] * pb[j]
        }
    }
    return min(max(rough, 0.0), 1.0)
}
