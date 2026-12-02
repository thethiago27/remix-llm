/// Como um bus aparece numa seção da timeline: o LUFS medido no Render de Referência, silêncio, ou a estimativa pelo plano (soa ou não).
public enum PresencaNaSecao: Sendable, Equatable {
    case lufs(Double)
    case silencio
    case peloPlano(Bool)
}

/// Uma faixa da timeline: o bus, a presença em cada seção do documento e se ela veio da medida do render ou da estimativa pelo plano.
public struct FaixaDeBus: Sendable, Equatable {
    public let bus: String
    public let secoes: [PresencaNaSecao]
    public let medida: Bool
}

/// As faixas por bus da timeline (Requisito 3): medidas no `metricas-v2.json` do Render de Referência, ou estimadas pelo plano.
public enum FaixasDosBuses {
    public static let ordem = Pipeline.buses  // bateria, baixo, harmonia, chops, sintes, vocal, fx
    /// LUFS; abaixo disso, a faixa mostra silêncio (R1-M2): um bus quase mudo pode vir com -52 a -58 LUFS (metricas/v2/render.cpp:634-638).
    public static let limiarDeSilencio = -45.0

    /// Uma faixa por bus de `ordem` que aparece no `lufs_por_bus` de alguma seção, com o LUFS de cada seção; `null`, valor que não é número
    /// finito e LUFS abaixo do limiar são silêncio. `nil` quando as seções do metricas-v2.json (nome e compassos, na ordem) não batem com as do
    /// documento.
    public static func doRender(_ metricas: MetricasV2, documento: DocumentoDoPlano) -> [FaixaDeBus]? {
        let medidas = metricas.secoes
        let batem = medidas.count == documento.secoes.count && zip(medidas, documento.secoes).allSatisfy { medida, secao in
            medida["nome"] == .texto(secao.nome) && medida["compassos"]?.comoDoublePython == Double(secao.compassos)
        }
        guard batem else { return nil }
        let lufsPorSecao: [ObjetoJSON] = medidas.map { if case .objeto(let porBus)? = $0["lufs_por_bus"] { porBus } else { ObjetoJSON() } }
        return ordem.filter { bus in lufsPorSecao.contains { $0[bus] != nil } }.map { bus in
            FaixaDeBus(bus: bus, secoes: lufsPorSecao.map { presenca($0[bus]) }, medida: true)
        }
    }

    /// A estimativa pelo plano (Requisito 3.5): só os buses que soam em alguma seção.
    public static func peloPlano(_ documento: DocumentoDoPlano) -> [FaixaDeBus] {
        ordem.compactMap { bus in
            let soa = documento.secoes.map { soaPeloPlano(bus, $0.objeto) }
            return soa.contains(true) ? FaixaDeBus(bus: bus, secoes: soa.map { .peloPlano($0) }, medida: false) : nil
        }
    }

    private static func presenca(_ valor: JSONValor?) -> PresencaNaSecao {
        guard let lufs = valor?.comoDoublePython, lufs.isFinite, lufs >= limiarDeSilencio else { return .silencio }
        return .lufs(lufs)
    }

    /// Se o bus soa na seção, pelo que o motor põe nele: a bateria (renderizador.cpp:475-477, programacao_render.cpp:55-73), o baixo, os chops e
    /// os sintes com batida no padrão (programacao_render.cpp:93-160), a harmonia original, o vocal que não é `nenhum` e o fx com riser, sirene
    /// ou impacto (mix.cpp:244-251).
    private static func soaPeloPlano(_ bus: String, _ secao: ObjetoJSON) -> Bool {
        let efeitos: [JSONValor] = if case .lista(let lista)? = secao["fx"] { lista } else { [] }
        func temEfeito(_ nomes: String...) -> Bool { nomes.contains { efeitos.contains(.texto($0)) } }
        switch bus {
        case "bateria":
            return ["kick", "clap", "hat", "perc"].contains { temBatida(secao[$0]) } || (secao["bateria_original"]?.ehVerdadeiro ?? false)
                || temEfeito("virada", "rolo_de_caixa")
        case "baixo": return temBatida(campo("padrao", de: secao["baixo"]))
        case "harmonia": return secao["harmonia_original"]?.ehVerdadeiro ?? false
        case "chops": return temBatida(campo("padrao", de: secao["chops"]))
        case "sintes":
            guard case .lista(let camadas)? = secao["sintes"] else { return false }
            return camadas.contains { temBatida(campo("padrao", de: $0)) }
        case "vocal":
            guard case .texto(let modo)? = secao["vocal"] else { return false }
            return modo != "nenhum"
        case "fx": return temEfeito("riser", "sirene", "impacto")
        default: return false
        }
    }

    /// Um padrão de passos com alguma batida, `x` ou `o`.
    private static func temBatida(_ padrao: JSONValor?) -> Bool {
        guard case .texto(let passos)? = padrao else { return false }
        return passos.contains("x") || passos.contains("o")
    }

    private static func campo(_ chave: String, de valor: JSONValor?) -> JSONValor? {
        guard case .objeto(let objeto)? = valor else { return nil }
        return objeto[chave]
    }
}
