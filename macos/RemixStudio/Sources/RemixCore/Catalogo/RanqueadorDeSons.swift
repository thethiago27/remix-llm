import Foundation

/// Parâmetros de consulta ao Ranqueador de Sons (Requisitos 7.1–7.7).
public struct ConsultaDeSons: Sendable {
    public var tipo: TipoDeRecurso?
    public var tipos: Set<TipoDeRecurso>?
    public var papel: PapelDoLoop?
    public var instrumento: String?
    /// Palavras livres da `consulta`: só pontuam, nunca filtram (Requisito 21.2).
    public var termos: [String]
    /// Tags pedidas pelo agente: só pontuam, nunca filtram, e desligam o palpite de gênero do kit (Requisitos 21.2 e 21.5).
    public var tags: [String]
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
        tags: [String] = [],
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
        self.tags = tags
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
    /// As tags e as palavras pedidas que casaram com este som, como o agente escreveu, tags antes das palavras (Requisito 21.6).
    public let casou: [String]

    public init(
        recurso: RecursoDeSom,
        esticamento: Double?,
        transposicao: Int,
        compatibilidadePorSecao: [String: Double],
        compatibilidadeMedia: Double?,
        compatibilidadeIndisponivel: Bool,
        pontuacao: Double,
        casou: [String] = []
    ) {
        self.recurso = recurso
        self.esticamento = esticamento
        self.transposicao = transposicao
        self.compatibilidadePorSecao = compatibilidadePorSecao
        self.compatibilidadeMedia = compatibilidadeMedia
        self.compatibilidadeIndisponivel = compatibilidadeIndisponivel
        self.pontuacao = pontuacao
        self.casou = casou
    }
}

/// Ranqueador determinístico de Recursos de Som (Requisitos 7.1–7.7, Properties 11–13).
/// Ponto único consultado por `buscar_sons`, `ResumoDoCatalogo`, `PlanejadorPorRegras` e resolução automática.
public enum RanqueadorDeSons {
    public static let faixaEsticamento: ClosedRange<Double> = 0.8...1.25

    /// Os recursos que passam nos filtros duros, sem pontuar: tipo, papel, instrumento e, para loops, Esticamento de 0,8 a 1,25
    /// (Requisitos 7.1, 7.2 e 21.2). Tags e palavras da consulta não entram aqui: elas só reordenam (Property 24).
    public static func candidatos(_ c: ConsultaDeSons, no retrato: RetratoDoCatalogo) -> [RecursoDeSom] {
        filtrar(c, no: retrato).map(\.recurso)
    }

    private static func filtrar(_ c: ConsultaDeSons, no retrato: RetratoDoCatalogo) -> [(recurso: RecursoDeSom, esticamento: Double?)] {
        let tiposAceitos: Set<TipoDeRecurso>? = c.tipos ?? c.tipo.map { [$0] }
        return retrato.recursos.compactMap { r -> (recurso: RecursoDeSom, esticamento: Double?)? in
            if let tiposAceitos, !tiposAceitos.contains(r.tipo) { return nil }
            if let papel = c.papel, r.tipo == .loop, !r.papeisPermitidos.contains(papel) { return nil }
            if let inst = c.instrumento, !inst.isEmpty, r.tipo == .inst || r.tipo == .gm, !casaInstrumento(r, instrumento: inst) { return nil }
            guard r.tipo == .loop else { return (recurso: r, esticamento: nil) }
            guard let bpmOrig = r.bpmOriginal, bpmOrig.isFinite, bpmOrig > 0, c.bpmAlvo.isFinite, c.bpmAlvo > 0 else { return nil }
            let est = c.bpmAlvo / bpmOrig
            guard faixaEsticamento.contains(est) else { return nil }
            return (recurso: r, esticamento: est)
        }
    }

    /// Filtra, pontua e ordena deterministicamente os recursos do `retrato`.
    public static func buscar(
        _ c: ConsultaDeSons,
        no retrato: RetratoDoCatalogo,
        indice: IndiceDoCatalogo? = nil,
        provedorDePerfil: ((RecursoDeSom) -> [[Double]]?)? = nil
    ) -> [ResultadoDeSom] {
        let pedidas = PedidasDaConsulta(c)
        let consideraSecoes = !c.secoes.isEmpty

        let candidatos = filtrar(c, no: retrato).map { r, esticamento -> ResultadoDeSom in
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
            // Requisito 21: as tags e as palavras pedidas só somam pontos.
            let (pontosPedidos, casou) = pedidas.pontuar(r)
            score += pontosPedidos
            // Requisito 21.5: com tags pedidas, o gênero é escolha do agente, e o palpite do kit não conta.
            let palpiteDoKit = pedidas.tags.isEmpty ? scoreGenero(r.genero, kit: c.kit.rawValue) : 0.0
            if r.tipo == .loop {
                score += palpiteDoKit
                if let papel = c.papel, r.papelPadrao == papel { score += 5.0 }
            } else {
                if let inst = c.instrumento, !inst.isEmpty {
                    score += pontuacaoDeInstrumento(r, instrumento: inst)
                }
                if r.tipo == .kit {
                    score += palpiteDoKit
                }
            }

            return ResultadoDeSom(
                recurso: r, esticamento: esticamento, transposicao: transposicao,
                compatibilidadePorSecao: compatPorSecao, compatibilidadeMedia: compatMedia,
                compatibilidadeIndisponivel: indisponivel, pontuacao: score, casou: casou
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
            // Requisito 21.7: todo gênero com a palavra "house" (house, tech house, bass house, electro house).
            if TagsDeSom.palavras(g).contains("house") { return 15.0 }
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

    private static func norm(_ texto: String) -> String {
        texto.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }
}

/// As tags e as palavras da consulta já nas formas de busca, para pontuar um som e dizer o que casou (Requisito 21).
struct PedidasDaConsulta {
    struct Pedida {
        /// Como o agente escreveu, sem os espaços das pontas.
        let texto: String
        let formas: [[String]]
    }

    /// Pontos de uma palavra da consulta achada no nome do som.
    static let pontosNoNome = 10.0
    /// Pontos de uma palavra da consulta achada nas outras tags ou no ID.
    static let pontosNasTags = 5.0

    let tags: [Pedida]
    let termos: [Pedida]

    init(_ c: ConsultaDeSons) {
        tags = Self.preparar(c.tags)
        termos = Self.preparar(c.termos)
    }

    /// Todas as pedidas, tags antes das palavras, como o agente escreveu.
    var textos: [String] { Self.semRepetir((tags + termos).map(\.texto)) }

    /// Sem as vazias e sem repetir a mesma forma, na ordem pedida.
    static func preparar(_ textos: [String]) -> [Pedida] {
        var vistas = Set<[String]>()
        return textos.compactMap { texto in
            let limpo = texto.trimmingCharacters(in: .whitespacesAndNewlines)
            let formas = TagsDeSom.formas(limpo)
            guard let base = formas.first, vistas.insert(base).inserted else { return nil }
            return Pedida(texto: limpo, formas: formas)
        }
    }

    /// Os pontos das pedidas para o som e as pedidas que casaram com ele. Uma tag vale pela melhor tag do som (exata ou por palavra);
    /// uma palavra da consulta vale 10 no nome, 5 nas outras tags e no ID, e 0 se não está em lugar nenhum. Nada aqui tira o som da lista.
    func pontuar(_ r: RecursoDeSom) -> (pontos: Double, casou: [String]) {
        guard !tags.isEmpty || !termos.isEmpty else { return (0, []) }
        var pontos = 0.0
        var casou: [String] = []
        if !tags.isEmpty {
            let tagsDoSom = TagsDeSom.doRecurso(r).map(TagsDeSom.palavras)
            for pedida in tags {
                let p = TagsDeSom.pontos(formas: pedida.formas, tagsEmPalavras: tagsDoSom)
                guard p > 0 else { continue }
                pontos += p
                casou.append(pedida.texto)
            }
        }
        if !termos.isEmpty {
            let nome = TagsDeSom.palavras(r.nome).joined(separator: " ")
            let resto = TagsDeSom.palavras(([r.pacote, r.categoria, r.subcategoria, r.genero, r.id] + r.descritores).joined(separator: " "))
                .joined(separator: " ")
            for pedida in termos {
                let alvos = pedida.formas.map { $0.joined(separator: " ") }
                if alvos.contains(where: { nome.contains($0) }) {
                    pontos += Self.pontosNoNome
                    casou.append(pedida.texto)
                } else if alvos.contains(where: { resto.contains($0) }) {
                    pontos += Self.pontosNasTags
                    casou.append(pedida.texto)
                }
            }
        }
        return (pontos, Self.semRepetir(casou))
    }

    static func semRepetir(_ textos: [String]) -> [String] {
        var vistos = Set<String>()
        return textos.filter { vistos.insert($0).inserted }
    }
}
