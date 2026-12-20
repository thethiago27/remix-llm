import Foundation

/// Parâmetros de consulta ao Ranqueador de Sons (Requisitos 7.1–7.7).
public struct ConsultaDeSons: Sendable {
    public var tipo: TipoDeRecurso?
    public var tipos: Set<TipoDeRecurso>?
    public var papel: PapelDoLoop?
    public var instrumento: String?
    public var termos: [String]
    public var secoes: [Secao]
    public var bpmAlvo: Double
    public var acordesPorSecao: [String: [Acorde]]
    public var tomEfetivo: Tonalidade?
    public var kit: Kit
    public var transpor: Int
    public var limite: Int

    public init(
        tipo: TipoDeRecurso? = .loop,
        tipos: Set<TipoDeRecurso>? = nil,
        papel: PapelDoLoop? = nil,
        instrumento: String? = nil,
        termos: [String] = [],
        secoes: [Secao] = [],
        bpmAlvo: Double = 120.0,
        acordesPorSecao: [String: [Acorde]] = [:],
        tomEfetivo: Tonalidade? = nil,
        kit: Kit = .house,
        transpor: Int = 0,
        limite: Int = 5
    ) {
        self.tipo = tipo
        self.tipos = tipos
        self.papel = papel
        self.instrumento = instrumento
        self.termos = termos
        self.secoes = secoes
        self.bpmAlvo = bpmAlvo
        self.acordesPorSecao = acordesPorSecao
        self.tomEfetivo = tomEfetivo
        self.kit = kit
        self.transpor = transpor
        self.limite = limite
    }
}

/// Um item devolvido pelo Ranqueador de Sons com suas métricas pré-calculadas.
public struct ResultadoDeSom: Sendable, Equatable {
    public let recurso: RecursoDeSom
    public let esticamento: Double?
    public let transposicao: Int
    public let compatibilidadePorSecao: [String: Double]
    public let compatibilidadeMedia: Double?
    public let compatibilidadeIndisponivel: Bool
    public let pontuacao: Double

    public init(
        recurso: RecursoDeSom,
        esticamento: Double?,
        transposicao: Int,
        compatibilidadePorSecao: [String: Double],
        compatibilidadeMedia: Double?,
        compatibilidadeIndisponivel: Bool,
        pontuacao: Double
    ) {
        self.recurso = recurso
        self.esticamento = esticamento
        self.transposicao = transposicao
        self.compatibilidadePorSecao = compatibilidadePorSecao
        self.compatibilidadeMedia = compatibilidadeMedia
        self.compatibilidadeIndisponivel = compatibilidadeIndisponivel
        self.pontuacao = pontuacao
    }
}

/// Ranqueador determinístico de Recursos de Som (Requisitos 7.1–7.7, Properties 11–13).
/// Ponto único consultado por `buscar_sons`, `ResumoDoCatalogo`, `PlanejadorPorRegras` e resolução automática.
public enum RanqueadorDeSons {
    public static let faixaEsticamento: ClosedRange<Double> = 0.8...1.25

    /// Filtra, pontua e ordena deterministicamente os recursos do `retrato`.
    public static func buscar(
        _ c: ConsultaDeSons,
        no retrato: RetratoDoCatalogo,
        indice: IndiceDoCatalogo? = nil,
        provedorDePerfil: ((RecursoDeSom) -> [[Double]]?)? = nil
    ) -> [ResultadoDeSom] {
        let tiposAceitos: Set<TipoDeRecurso>? = c.tipos ?? c.tipo.map { [$0] }
        let termosNorm = c.termos.map(norm).filter { !$0.isEmpty }
        let consideraSecoes = !c.secoes.isEmpty

        let candidatos = retrato.recursos.compactMap { r -> ResultadoDeSom? in
            if let tiposAceitos, !tiposAceitos.contains(r.tipo) { return nil }

            // Filtro de papel (para loops).
            if let papel = c.papel, r.tipo == .loop {
                guard r.papeisPermitidos.contains(papel) else { return nil }
            }

            // Filtro de instrumento (para inst/gm).
            if let inst = c.instrumento, !inst.isEmpty, (r.tipo == .inst || r.tipo == .gm) {
                guard casaInstrumento(r, instrumento: inst) else { return nil }
            }

            // Filtro de termos de busca em nome, pacote, categoria, subcategoria, gênero e descritores.
            if !termosNorm.isEmpty {
                let alvo = textoDeBusca(r)
                guard termosNorm.allSatisfy({ alvo.contains($0) }) else { return nil }
            }

            // Requisito 7.2: loops só dentro de Esticamento [0.8, 1.25].
            var esticamento: Double?
            if r.tipo == .loop {
                guard let bpmOrig = r.bpmOriginal, bpmOrig.isFinite, bpmOrig > 0, c.bpmAlvo.isFinite, c.bpmAlvo > 0 else {
                    return nil
                }
                let est = c.bpmAlvo / bpmOrig
                guard faixaEsticamento.contains(est) else { return nil }
                esticamento = est
            }

            // Compatibilidade harmônica por seção e melhor transposição (para loops tonais com seções).
            let papelEfetivo = c.papel ?? r.papelPadrao ?? .textura
            var transposicao = 0
            var compatPorSecao: [String: Double] = [:]
            var compatMedia: Double?
            var indisponivel = false

            if r.tipo == .loop && consideraSecoes && papelEfetivo.ehTonal {
                let perfil = provedorDePerfil.map { $0(r) } ?? PerfilHarmonico.obterOuCalcular(recurso: r, indice: indice)
                if let perfil, !perfil.isEmpty {
                    let listas = c.secoes.map { c.acordesPorSecao[$0.id] ?? [] }
                    let melhor = PerfilHarmonico.melhorTransposicao(
                        perfil: perfil, acordesPorSecao: listas, tomEfetivo: c.tomEfetivo, papel: papelEfetivo
                    )
                    transposicao = melhor.shift
                    let perfilT = PerfilHarmonico.transporPerfil(perfil, semitons: transposicao)
                    var soma = 0.0
                    for sec in c.secoes {
                        let acordes = c.acordesPorSecao[sec.id] ?? []
                        let comp = PerfilHarmonico.compatibilidade(perfil: perfilT, acordesPorCompasso: acordes, tomEfetivo: c.tomEfetivo)
                        compatPorSecao[sec.id] = comp
                        soma += comp
                    }
                    compatMedia = soma / Double(c.secoes.count)
                } else {
                    indisponivel = true
                }
            }

            // Pontuação determinística (Requisito 7.3).
            var score = 0.0
            if let compatMedia {
                score += compatMedia * 50.0
            }
            if let est = esticamento {
                let prox = 1.0 - min(1.0, abs(est - 1.0) / 0.25)
                score += prox * 20.0
            }
            if !termosNorm.isEmpty {
                let nomeNorm = norm(r.nome)
                for termo in termosNorm {
                    score += nomeNorm.contains(termo) ? 10.0 : 5.0
                }
            }
            if r.tipo == .loop {
                score += scoreGenero(r.genero, kit: c.kit.rawValue)
                if let papel = c.papel, r.papelPadrao == papel { score += 5.0 }
            } else {
                if let inst = c.instrumento, !inst.isEmpty {
                    score += pontuacaoDeInstrumento(r, instrumento: inst)
                }
                if r.tipo == .kit {
                    score += scoreGenero(r.genero, kit: c.kit.rawValue)
                }
            }

            return ResultadoDeSom(
                recurso: r, esticamento: esticamento, transposicao: transposicao,
                compatibilidadePorSecao: compatPorSecao, compatibilidadeMedia: compatMedia,
                compatibilidadeIndisponivel: indisponivel, pontuacao: score
            )
        }

        let ordenados = candidatos.sorted { a, b in
            // Requisito 7.5: com seções pedidas, indisponível vai por último.
            if consideraSecoes && a.compatibilidadeIndisponivel != b.compatibilidadeIndisponivel {
                return !a.compatibilidadeIndisponivel
            }
            // Requisito 7.7: em timbres (inst/gm/kit), Logic sempre antes de Banco Livre.
            if a.recurso.tipo != .loop && b.recurso.tipo != .loop {
                let pA = prioridadeFonteTimbre(a.recurso.fonte)
                let pB = prioridadeFonteTimbre(b.recurso.fonte)
                if pA != pB { return pA < pB }
            }
            if abs(a.pontuacao - b.pontuacao) > 1e-12 {
                return a.pontuacao > b.pontuacao
            }
            return a.recurso.id < b.recurso.id
        }

        if c.limite > 0 && ordenados.count > c.limite {
            return Array(ordenados.prefix(c.limite))
        }
        return ordenados
    }

    /// Requisito 7.7: devolve candidatos de timbre (`.inst`/`.gm` para instrumentos/baixo, `.kit` para `"bateria"`),
    /// com Fonte Instrumentos do Logic antes de Fonte Banco Livre.
    public static func candidatosDeTimbre(instrumento: String, kit: Kit = .house, no retrato: RetratoDoCatalogo) -> [RecursoDeSom] {
        let alvo = instrumento.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if alvo == "bateria" || alvo == "drums" || alvo == "kit" {
            return candidatosDeKit(kit: kit, no: retrato)
        }
        let consulta = ConsultaDeSons(
            tipo: nil, tipos: [.inst, .gm], instrumento: alvo,
            kit: kit, limite: 0
        )
        return buscar(consulta, no: retrato).map(\.recurso)
    }

    /// Candidatos de kit de bateria para um `Kit` (`house`, `funk`, `rock`), Logic antes de Banco Livre.
    public static func candidatosDeKit(kit: Kit, no retrato: RetratoDoCatalogo) -> [RecursoDeSom] {
        let candidatos = retrato.recursos.filter { $0.tipo == .kit }
        return candidatos.sorted { a, b in
            let pA = prioridadeFonteTimbre(a.fonte)
            let pB = prioridadeFonteTimbre(b.fonte)
            if pA != pB { return pA < pB }
            let sA = scoreKit(a, estilo: kit.rawValue)
            let sB = scoreKit(b, estilo: kit.rawValue)
            if sA != sB { return sA > sB }
            return a.id < b.id
        }
    }

    /// Verifica se a categoria de um recurso `.inst`/`.gm` corresponde ao instrumento (usado em `L-TIMBRE-INCOERENTE`, 12.6).
    public static func categoriaCombina(recurso: RecursoDeSom, instrumento: String) -> Bool {
        if casaInstrumento(recurso, instrumento: instrumento) { return true }
        let cat = norm(recurso.categoria)
        let inst = norm(instrumento)
        switch inst {
        case "piano", "orgao": return cat.contains("keyboard") || cat.contains("piano") || cat.contains("organ")
        case "guitarra": return cat.contains("guitar")
        case "baixo_eletrico", "slap", "808", "reese", "sintetizado": return cat.contains("bass") || cat.contains("synth")
        case "pad", "lead", "acid", "supersaw": return cat.contains("synth") || cat.contains("string") || cat.contains("pad") || cat.contains("brass")
        case "stab": return cat.contains("brass") || cat.contains("synth") || cat.contains("keyboard")
        case "sino": return cat.contains("mallet") || cat.contains("bell") || cat.contains("keyboard") || cat.contains("percuss")
        case "pluck": return cat.contains("string") || cat.contains("harp") || cat.contains("guitar") || cat.contains("mallet") || cat.contains("synth")
        default: return true
        }
    }

    // MARK: Regras de matching (espelham IndiceLogicPro e BancoLivre)

    private static func regrasInstrumento(_ alvo: String) -> (incluir: [String], excluir: [String])? {
        switch alvo.lowercased() {
        case "piano":
            return (["acoustic piano", "steinway", "grand piano", "yamaha", "electric piano", "rhodes", "wurlitzer", "suitcase", "upright piano", "piano"],
                    ["warbly", "toy", "broken", "horror", "detuned"])
        case "orgao":
            return (["organ", "hammond", "b3", "drawbar", "rotary"], ["toy"])
        case "guitarra":
            return (["electric guitar", "acoustic guitar", "clean guitar", "guitar", "strat", "tele", "nylon", "steel string"], ["bass", "fx"])
        case "pad":
            return (["floating flugels", "worn tape", "warm pad", "pad", "string swell", "swell", "strings"], ["bell", "perc"])
        case "sino":
            return (["fm bell", "creepy bells", "bell", "chime", "celesta", "glockenspiel", "vibraphone"], [])
        case "lead":
            return (["big horn", "vocal star", "saw lead", "lead"], ["pad", "bass"])
        case "stab":
            return (["stab", "synth brass", "brass", "horn", "chord"], ["bass"])
        case "pluck":
            return (["pluck", "harp", "marimba", "kalimba", "pizzicato"], [])
        case "baixo_eletrico":
            return (["electric bass", "finger bass", "picked bass", "p-bass", "j-bass", "jazz bass", "precision bass"], ["synth", "808", "sub"])
        case "slap":
            return (["slap bass", "snappy bass", "slap"], [])
        case "supersaw":
            return (["supersaw", "super saw"], [])
        case "acid":
            return (["acid", "tb-303", "303"], [])
        case "808":
            return (["808 bass", "tr-808"], [])
        case "reese":
            return (["reese"], [])
        case "sintetizado":
            return nil
        default:
            return nil
        }
    }

    static func casaInstrumento(_ r: RecursoDeSom, instrumento: String) -> Bool {
        let alvo = instrumento.lowercased()
        if r.tipo == .gm && r.descritores.contains(where: { $0.lowercased() == alvo }) {
            return true
        }
        guard let regras = regrasInstrumento(alvo) else { return false }
        let pathLow = r.caminhoRelativo.lowercased()
        if pathLow.contains("drums & percussion") || pathLow.contains("drum kit") { return false }
        let nomeLow = r.nome.lowercased()
        if regras.excluir.contains(where: { nomeLow.contains($0) || pathLow.contains($0) }) { return false }
        return regras.incluir.contains { nomeLow.contains($0) || pathLow.contains($0) }
    }

    private static func pontuacaoDeInstrumento(_ r: RecursoDeSom, instrumento: String) -> Double {
        let alvo = instrumento.lowercased()
        if r.tipo == .gm && r.descritores.contains(where: { $0.lowercased() == alvo }) { return 100.0 }
        guard let regras = regrasInstrumento(alvo) else { return 0.0 }
        let nomeLow = r.nome.lowercased()
        let pathLow = r.caminhoRelativo.lowercased()
        for (idx, palavra) in regras.incluir.enumerated() {
            let bonus = Double(max(1, regras.incluir.count - idx))
            if nomeLow.contains(palavra) { return 100.0 + bonus }
            if pathLow.contains(palavra) { return 50.0 + bonus }
        }
        return 0.0
    }

    private static func scoreKit(_ r: RecursoDeSom, estilo: String) -> Int {
        let n = (r.nome + " " + r.genero).lowercased()
        let acustico = ["acoustic", "rock", "studio", "vintage", "drum kit", "live", "roots", "so cal", "brooklyn", "liverpool", "heavy", "power"]
            .contains { n.contains($0) }
        switch estilo {
        case "house":
            if ["lunar bump", "green lights", "phantoms", "house", "club", "tech", "electronic"].contains(where: { n.contains($0) }) { return 20 }
            return acustico ? 0 : 10
        case "funk":
            if ["linndrum", "funk", "groove", "pucker pop", "rose", "tr-808", "808"].contains(where: { n.contains($0) }) { return 20 }
            return acustico ? 0 : 10
        case "rock":
            return acustico ? 20 : 0
        default:
            return 0
        }
    }

    static func scoreGenero(_ genero: String, kit: String) -> Double {
        let g = genero.lowercased()
        switch kit.lowercased() {
        case "house":
            if g == "house" || g == "tech house" { return 15.0 }
            if g.contains("electronic") || g.contains("techno") { return 10.0 }
            if g.contains("funk") { return 5.0 }
            return 0.0
        case "funk":
            if g == "funk" { return 15.0 }
            if g.contains("rnb") || g.contains("hip hop") { return 9.0 }
            if g.contains("electronic") { return 5.0 }
            return 0.0
        case "rock":
            if g.contains("rock") || g.contains("indie") { return 15.0 }
            if g == "funk" { return 6.0 }
            return 0.0
        default:
            return 0.0
        }
    }

    private static func prioridadeFonteTimbre(_ fonte: FonteDeSons) -> Int {
        switch fonte {
        case .logic: 0
        case .bancoLivre: 1
        case .pastaDoUsuario: 2
        case .appleLoops: 3
        }
    }

    private static func textoDeBusca(_ r: RecursoDeSom) -> String {
        norm(([r.nome, r.pacote, r.categoria, r.subcategoria, r.genero, r.id] + r.descritores).joined(separator: " "))
    }

    private static func norm(_ texto: String) -> String {
        texto.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }
}
