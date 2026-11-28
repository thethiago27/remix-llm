import Foundation

/// Os nomes das 12 classes de altura (Dó = 0) e o reconhecimento de nomes de nota, como `dominio.py`.
public enum Notas {
    public static let nomes = ["Dó", "Dó#", "Ré", "Ré#", "Mi", "Fá", "Fá#", "Sol", "Sol#", "Lá", "Lá#", "Si"]
    /// Os bemóis que o schema aceita em `tom.tonica`, na ordem de `BEMOIS` do Python.
    public static let bemois = ["Réb", "Mib", "Solb", "Láb", "Sib"]

    static let classesDosBemois: [String: Int] = ["Réb": 1, "Mib": 3, "Solb": 6, "Láb": 8, "Sib": 10]
    static let aliases: [String: Int] = [
        "Do": 0, "Do#": 1, "Reb": 1, "Re": 2, "Re#": 3, "Mib": 3, "Mi": 4,
        "Fa": 5, "Fa#": 6, "Solb": 6, "Sol": 7, "Sol#": 8, "Lab": 8, "La": 9, "La#": 10, "Sib": 10, "Si": 11,
        "C": 0, "C#": 1, "Db": 1, "D": 2, "D#": 3, "Eb": 3, "E": 4,
        "F": 5, "F#": 6, "Gb": 6, "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11,
    ]
}

/// `classe_da_nota`: "Dó#" → 1, "Láb" → 8, "C#" → 1; `nil` se não for uma nota. Espaços nas pontas são ignorados; maiúsculas e minúsculas contam.
public func classeDaNota(_ nome: String) -> Int? {
    let limpo = nome.trimmingCharacters(in: .whitespacesAndNewlines)
    if let i = Notas.nomes.firstIndex(of: limpo) { return i }
    if let c = Notas.classesDosBemois[limpo] { return c }
    return Notas.aliases[limpo]
}

/// O mesmo para um valor do JSON: qualquer coisa que não seja texto não é nota.
public func classeDaNota(_ valor: JSONValor?) -> Int? {
    if case .texto(let t)? = valor { return classeDaNota(t) }
    return nil
}
