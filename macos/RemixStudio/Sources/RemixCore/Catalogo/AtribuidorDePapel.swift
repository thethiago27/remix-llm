import Foundation

/// Atribuição determinística de papel padrão, papéis permitidos e elegibilidade de loops no Retrato do Catálogo.
/// Cumpre os Requisitos 4.8 e 4.9 (Property 5).
public enum AtribuidorDePapel {
    public static let temposValidos: Set<Int> = [4, 8, 16, 32]

    /// Devolve `(padrao, permitidos)` para um loop a partir da categoria, subcategoria e descritores.
    /// Invariante garantida: `permitidos.contains(padrao)`.
    public static func papel(
        categoria: String,
        subcategoria: String,
        descritores: [String]
    ) -> (padrao: PapelDoLoop, permitidos: [PapelDoLoop]) {
        let cat = norm(categoria)
        let sub = norm(subcategoria)
        let desc = descritores.map(norm)
        let tudo = ([cat, sub] + desc).joined(separator: " ")

        if cat == "percussion" || cat.contains("percuss") {
            return (.percussao, [.percussao, .bateria, .textura])
        }
        if cat == "drums" || cat.contains("drum") {
            if contemAlgum(sub, ["shaker", "tambourine", "clave", "cowbell", "conga", "bongo", "topper", "top loop", "hi-hat", "hihat", "percuss"])
                || contemAlgum(tudo, ["percussion", "shaker", "tambourine", "top loop"]) {
                return (.percussao, [.percussao, .bateria])
            }
            return (.bateria, [.bateria, .percussao])
        }
        if cat == "bass" || cat.contains("baixo") {
            return (.baixo, [.baixo, .harmonico, .textura])
        }
        if contemAlgum(cat, ["sound effect", "fx", "texture", "ambient", "cinematic", "foley"]) {
            return (.textura, [.textura, .percussao, .harmonico])
        }
        if contemAlgum(cat, ["keyboard", "guitar", "string", "brass", "woodwind", "mallet", "synth", "horn", "orchestral", "piano", "organ"]) {
            if contemAlgum(desc.joined(separator: " "), ["atmosphere", "ambient", "drone", "soundscape", "texture", "riser", "sweep", "fx"])
                && !contemAlgum(tudo, ["chord", "melod", "riff", "arpeggi"]) {
                return (.textura, [.textura, .harmonico])
            }
            if contemAlgum(sub, ["bass"]) || contemAlgum(desc.joined(separator: " "), ["bassline", "sub bass"]) {
                return (.baixo, [.baixo, .harmonico, .textura])
            }
            return (.harmonico, [.harmonico, .textura])
        }
        // Fallback para loops sem categoria conhecida (ex.: arquivos soltos em Pasta do Usuário).
        if contemAlgum(tudo, ["kick", "snare", "drum", "bateria", "breakbeat", "beat"]) {
            return (.bateria, [.bateria, .percussao])
        }
        if contemAlgum(tudo, ["shaker", "tambourine", "hat", "hihat", "clap", "conga", "bongo", "perc", "clave", "cowbell"]) {
            return (.percussao, [.percussao, .bateria, .textura])
        }
        if contemAlgum(tudo, ["bass", "baixo", "808", "sub"]) {
            return (.baixo, [.baixo, .harmonico, .textura])
        }
        if contemAlgum(tudo, ["pad", "ambient", "drone", "atmosphere", "texture", "textura", "fx", "riser"]) {
            return (.textura, [.textura, .harmonico, .percussao])
        }
        if contemAlgum(tudo, ["piano", "chord", "acorde", "guitar", "synth", "keys", "organ", "melody", "riff", "arp", "string", "brass"]) {
            return (.harmonico, [.harmonico, .textura])
        }
        return (.textura, [.textura, .harmonico, .percussao, .bateria, .baixo])
    }

    /// A peça, o papel e os papéis de uma batida avulsa, pela pasta do Logic ("01 Kicks", "09 FX"). Toda batida soa no bus da bateria; o papel só
    /// organiza a busca e escolhe o corte do grave.
    public static func batida(pasta: String) -> (peca: String, padrao: PapelDoLoop, permitidos: [PapelDoLoop]) {
        let nome = pasta.drop { $0.isNumber || $0 == " " }
        switch nome {
        case "Kicks": return ("Kick", .bateria, [.bateria])
        case "Snares": return ("Snare", .bateria, [.bateria])
        case "Claps": return ("Clap", .bateria, [.bateria, .percussao])
        case "Toms": return ("Tom", .bateria, [.bateria, .percussao])
        case "Hi-Hats": return ("Hi-hat", .percussao, [.percussao])
        case "Cymbals": return ("Cymbal", .percussao, [.percussao])
        case "Shakers": return ("Shaker", .percussao, [.percussao])
        case "FX": return ("FX", .textura, [.textura])
        default: return (nome.isEmpty ? "Percussion" : String(nome), .percussao, [.percussao])
        }
    }

    /// Requisito 4.9: loops fora do Retrato (Vocals, fora de 4/4, sem BPM ou tempos fora de {4, 8, 16, 32}).
    public static func elegivelParaRetrato(_ recurso: RecursoDeSom) -> Bool {
        guard recurso.tipo == .loop else { return true }
        let cat = norm(recurso.categoria)
        guard cat != "vocals" && cat != "vocal" else { return false }
        guard recurso.timeSignature.trimmingCharacters(in: .whitespacesAndNewlines) == "4/4" else { return false }
        guard let bpm = recurso.bpmOriginal, bpm.isFinite, bpm > 0 else { return false }
        guard temposValidos.contains(recurso.beatCount) else { return false }
        return true
    }

    private static func norm(_ texto: String) -> String {
        texto.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    private static func contemAlgum(_ texto: String, _ termos: [String]) -> Bool {
        termos.contains { texto.contains($0) }
    }
}
