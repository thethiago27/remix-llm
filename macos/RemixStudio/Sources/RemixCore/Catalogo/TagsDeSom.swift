import Foundation

/// As tags de um Recurso de Som e o casamento delas com as tags e as palavras que o agente pede (Requisito 21, Properties 24 a 26).
/// As tags são os metadados que o catálogo já lê: gênero, categoria, subcategoria, descritores e pacote. Elas só pontuam: nenhuma tira
/// resultado de uma busca.
public enum TagsDeSom {
    /// Pontos de uma tag pedida igual a uma tag do som.
    public static let pontosTagExata = 20.0
    /// Pontos de uma tag pedida cujas palavras estão todas numa tag do som ("house" em "Bass House").
    public static let pontosTagPorPalavra = 14.0
    /// Quantas tags cada faceta mostra em `tags_disponiveis`.
    public static let limitePorFaceta = 12
    /// Os descritores da Apple são um vocabulário curto e fixo: a faceta mostra todos, até este teto.
    public static let limiteDosDescritores = 20

    /// As facetas de `tags_disponiveis`, na ordem da resposta.
    public enum Faceta: String, CaseIterable, Sendable {
        case genero, categoria, subcategoria, descritores, pacote
    }

    /// Os valores do recurso numa faceta, como estão nos metadados, sem os vazios.
    static func valores(_ r: RecursoDeSom, _ faceta: Faceta) -> [String] {
        let brutos: [String] = switch faceta {
        case .genero: [r.genero]
        case .categoria: [r.categoria]
        case .subcategoria: [r.subcategoria]
        case .descritores: r.descritores
        case .pacote: [r.pacote]
        }
        return brutos.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// As tags do recurso: gênero, categoria, subcategoria, descritores e pacote, nessa ordem, sem vazios e sem repetir
    /// (sem diferença de maiúsculas, acentos e pontuação).
    public static func doRecurso(_ r: RecursoDeSom) -> [String] {
        var vistas = Set<String>()
        var tags: [String] = []
        for faceta in Faceta.allCases {
            for valor in valores(r, faceta) {
                let chave = palavras(valor).joined(separator: " ")
                guard !chave.isEmpty, vistas.insert(chave).inserted else { continue }
                tags.append(valor)
            }
        }
        return tags
    }

    /// O texto em minúsculas, sem acentos, partido em palavras por tudo o que não é letra nem dígito ("Hi-hat" vira `["hi", "hat"]`).
    public static func palavras(_ texto: String) -> [String] {
        texto.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// Duas palavras são a mesma com ou sem um "s" no fim ("drum" e "drums").
    static func mesmaPalavra(_ a: String, _ b: String) -> Bool {
        a == b || a + "s" == b || a == b + "s"
    }

    /// As formas de busca de um termo pedido, em palavras: o próprio e, quando é português comum, a tradução para o vocabulário da Apple,
    /// inteira ou palavra por palavra ("piano elétrico" também vira `["piano", "electric"]`). Sem repetir; vazio para um termo vazio.
    static func formas(_ termo: String) -> [[String]] {
        let base = palavras(termo)
        guard !base.isEmpty else { return [] }
        var formas = [base]
        if let inteiras = traducoes[base.joined(separator: " ")] {
            formas += inteiras.map(palavras)
        }
        formas.append(base.flatMap { palavra in traducoes[palavra]?.first.map(palavras) ?? [palavra] })
        var vistas = Set<[String]>()
        return formas.filter { vistas.insert($0).inserted }
    }

    /// Pontos de uma forma pedida contra uma tag do som, as duas já em palavras.
    static func pontos(forma: [String], tag: [String]) -> Double {
        guard !forma.isEmpty, !tag.isEmpty else { return 0 }
        if forma.count == tag.count && zip(forma, tag).allSatisfy(mesmaPalavra) { return pontosTagExata }
        if forma.allSatisfy({ pedida in tag.contains { mesmaPalavra(pedida, $0) } }) { return pontosTagPorPalavra }
        return 0
    }

    /// A melhor pontuação entre as formas pedidas e as tags do som (0 quando nada casa).
    static func pontos(formas: [[String]], tagsEmPalavras: [[String]]) -> Double {
        var melhor = 0.0
        for forma in formas {
            for tag in tagsEmPalavras {
                melhor = max(melhor, pontos(forma: forma, tag: tag))
            }
        }
        return melhor
    }

    /// Pontos da melhor tag do recurso para uma tag pedida (0 quando nenhuma casa).
    public static func pontos(pedida: String, recurso: RecursoDeSom) -> Double {
        pontos(formas: formas(pedida), tagsEmPalavras: doRecurso(recurso).map(palavras))
    }

    /// As tags mais comuns entre os recursos, por faceta (Property 26). Cada recurso conta uma vez por tag; a ordem é a da contagem
    /// decrescente e, no empate, a do nome; cada faceta mostra até `limitePorFaceta` tags (os descritores, até `limiteDosDescritores`).
    /// O nome mostrado é a grafia do recurso de menor ID. Faceta sem nenhuma tag fica de fora.
    public static func facetas(_ recursos: [RecursoDeSom]) -> [(faceta: Faceta, contagens: [(tag: String, quantidade: Int)])] {
        let ordenados = recursos.sorted { $0.id < $1.id }
        var saida: [(faceta: Faceta, contagens: [(tag: String, quantidade: Int)])] = []
        for faceta in Faceta.allCases {
            var quantidade: [String: Int] = [:]
            var rotulo: [String: String] = [:]
            for r in ordenados {
                var doRecurso = Set<String>()
                for valor in valores(r, faceta) {
                    let chave = palavras(valor).joined(separator: " ")
                    guard !chave.isEmpty, doRecurso.insert(chave).inserted else { continue }
                    quantidade[chave, default: 0] += 1
                    if rotulo[chave] == nil { rotulo[chave] = valor }
                }
            }
            guard !quantidade.isEmpty else { continue }
            let teto = faceta == .descritores ? limiteDosDescritores : limitePorFaceta
            let contagens = quantidade
                .map { (tag: rotulo[$0.key] ?? $0.key, quantidade: $0.value) }
                .sorted { $0.quantidade != $1.quantidade ? $0.quantidade > $1.quantidade : $0.tag < $1.tag }
                .prefix(teto)
            saida.append((faceta: faceta, contagens: Array(contagens)))
        }
        return saida
    }

    /// Português comum para o vocabulário da Apple, com as chaves já sem acento. Curta de propósito: o agente vê as tags reais em
    /// `tags_disponiveis` e pode pedi-las em inglês.
    static let traducoes: [String: [String]] = [
        // descritores da Apple, aos pares
        "escuro": ["dark"], "escura": ["dark"], "sombrio": ["dark"], "sombria": ["dark"],
        "alegre": ["cheerful"], "feliz": ["cheerful"], "animado": ["cheerful"], "animada": ["cheerful"],
        "intenso": ["intense"], "intensa": ["intense"], "forte": ["intense"], "pesado": ["intense"], "pesada": ["intense"],
        "agressivo": ["intense"], "agressiva": ["intense"],
        "calmo": ["relaxed"], "calma": ["relaxed"], "relaxado": ["relaxed"], "relaxada": ["relaxed"], "suave": ["relaxed"],
        "tranquilo": ["relaxed"], "tranquila": ["relaxed"],
        "limpo": ["clean"], "limpa": ["clean"],
        "distorcido": ["distorted"], "distorcida": ["distorted"], "sujo": ["distorted"], "suja": ["distorted"],
        "seco": ["dry"], "seca": ["dry"],
        "processado": ["processed"], "processada": ["processed"],
        "acustico": ["acoustic"], "acustica": ["acoustic"],
        "eletrico": ["electric"], "eletrica": ["electric"],
        "virada": ["fill"], "viradas": ["fill"],
        "conjunto": ["ensemble"],
        "suingado": ["grooving"], "suingada": ["grooving"], "dancante": ["grooving"],
        "melodico": ["melodic"], "melodica": ["melodic"],
        "dissonante": ["dissonant"],
        "arritmico": ["arrhythmic"], "arritmica": ["arrhythmic"],
        // gêneros
        "eletronico": ["electronic"], "eletronica": ["electronic"],
        // categorias, subcategorias e instrumentos
        "percussao": ["percussion"], "bateria": ["drums"], "baixo": ["bass"], "teclado": ["keyboards"], "teclados": ["keyboards"],
        "guitarra": ["guitar"], "guitarras": ["guitar"], "violao": ["acoustic guitar"],
        "metais": ["brass", "horn"], "sopro": ["wind", "horn"], "sopros": ["wind", "horn"],
        "trompete": ["trumpet"], "saxofone": ["saxophone"], "flauta": ["flute"], "cordas": ["strings"],
        "sintetizador": ["synthesizer"], "sintetizadores": ["synthesizer"], "orgao": ["organ"], "sino": ["bell"], "sinos": ["bell"],
        "efeito": ["effect"], "efeitos": ["effect"], "transicao": ["transition"], "transicoes": ["transition"],
        "textura": ["texture"], "atmosfera": ["atmosphere"], "ambiente": ["ambient", "atmosphere"],
        "chimbal": ["hi-hat"], "prato": ["cymbal"], "pratos": ["cymbal"], "caixa": ["snare"], "bumbo": ["kick"],
        "palma": ["clap"], "palmas": ["clap"], "pandeiro": ["tambourine"], "chocalho": ["shaker"], "ganza": ["shaker"],
        "agogo": ["cowbell"], "cincerro": ["cowbell"],
    ]
}
