import Foundation

/// Parâmetros de consulta ao Ranqueador de Sons (Requisitos 7.1–7.7).
public struct ConsultaDeSons: Sendable {
    public var tipo: TipoDeRecurso?
    public var papel: PapelDoLoop?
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
        papel: PapelDoLoop? = nil,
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
        self.papel = papel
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

    /// Os recursos que passam nos filtros duros, sem pontuar: tipo, papel e Esticamento de 0,8 a 1,25
    /// (Requisitos 7.1, 7.2 e 21.2). Tags e palavras da consulta não entram aqui: elas só reordenam (Property 24).
    public static func candidatos(_ c: ConsultaDeSons, no retrato: RetratoDoCatalogo) -> [RecursoDeSom] {
        filtrar(c, em: retrato.recursos).map(\.recurso)
    }

    private static func filtrar(_ c: ConsultaDeSons, em recursos: [RecursoDeSom]) -> [(recurso: RecursoDeSom, esticamento: Double?)] {
        return recursos.compactMap { r -> (recurso: RecursoDeSom, esticamento: Double?)? in
            if let tipo = c.tipo, r.tipo != tipo { return nil }
            if let papel = c.papel, !r.papeisPermitidos.contains(papel) { return nil }
            if r.tipo == .batida { return (recurso: r, esticamento: nil) }  // toca uma vez: não tem BPM nem esticamento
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
        buscar(c, em: retrato.recursos, indice: indice, provedorDePerfil: provedorDePerfil)
    }

    /// O mesmo, numa lista já filtrada (a biblioteca de loops do editor), sem montar um retrato novo a cada busca.
    static func buscar(
        _ c: ConsultaDeSons,
        em recursos: [RecursoDeSom],
        indice: IndiceDoCatalogo? = nil,
        provedorDePerfil: ((RecursoDeSom) -> [[Double]]?)? = nil
    ) -> [ResultadoDeSom] {
        let pedidas = PedidasDaConsulta(c)
        let consideraSecoes = !c.secoes.isEmpty

        // A compatibilidade harmônica por seção vale para os loops tonais, e só com seções pedidas.
        func pedePerfil(_ r: RecursoDeSom) -> Bool { consideraSecoes && r.tipo == .loop && (c.papel ?? r.papelPadrao ?? .textura).ehTonal }
        let filtrados = filtrar(c, em: recursos)
        let tonais = filtrados.map(\.recurso).filter(pedePerfil)
        let perfis = Dictionary(zip(tonais.map(\.id), provedorDePerfil.map { tonais.map($0) }
            ?? PerfilHarmonico.obterOuCalcular(recursos: tonais, indice: indice)), uniquingKeysWith: { a, _ in a })

        let candidatos = filtrados.map { r, esticamento -> ResultadoDeSom in
            // Compatibilidade harmônica por seção e melhor transposição (para loops tonais com seções).
            let papelEfetivo = c.papel ?? r.papelPadrao ?? .textura
            var transposicao = 0
            var compatPorSecao: [String: Double] = [:]
            var compatMedia: Double?
            var indisponivel = false

            if pedePerfil(r) {
                if let perfil = perfis[r.id] ?? nil, !perfil.isEmpty {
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
            if pedidas.tags.isEmpty { score += scoreGenero(r.genero, kit: c.kit.rawValue) }
            if let papel = c.papel, r.papelPadrao == papel { score += 5.0 }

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
