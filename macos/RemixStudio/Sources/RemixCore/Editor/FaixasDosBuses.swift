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
            medida["nome"] == .texto(secao.nome) && medida["compassos"]?.comoNumero == Double(secao.compassos)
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
        guard let lufs = valor?.comoNumero, lufs.isFinite, lufs >= limiarDeSilencio else { return .silencio }
        return .lufs(lufs)
    }

    /// Se o bus soa na seção, pelo que o motor põe nele: os loops pelo papel (sem papel citado, `sintes`, o bus dos loops harmônicos e das
    /// texturas), a bateria e a harmonia originais, os chops com batida no padrão e o vocal que não é `nenhum`.
    private static func soaPeloPlano(_ bus: String, _ secao: ObjetoJSON) -> Bool {
        func temLoop(_ papeis: PapelDoLoop...) -> Bool {
            guard case .lista(let loops)? = secao["loops"] else { return false }
            return loops.contains { loop in
                guard case .texto(let papel)? = campo("papel", de: loop) else { return papeis.contains(.textura) }
                return papeis.contains { $0.rawValue == papel }
            }
        }
        func temMusico(_ tipos: String...) -> Bool {
            guard case .lista(let musicos)? = secao["instrumentos"] else { return false }
            return musicos.contains { if case .texto(let tipo)? = campo("tipo", de: $0) { tipos.contains(tipo) } else { false } }
        }
        switch bus {
        case "bateria":
            if case .lista(let batidas)? = secao["batidas"], !batidas.isEmpty { return true }
            return temLoop(.bateria, .percussao) || temMusico("bateria") || (secao["bateria_original"]?.ehVerdadeiro ?? false) || (secao["bateria_pecas"]?.ehVerdadeiro ?? false)
        case "baixo": return temLoop(.baixo) || temMusico("baixo")
        case "harmonia": return secao["harmonia_original"]?.ehVerdadeiro ?? false
        case "chops": return temBatida(campo("padrao", de: secao["chops"]))
        case "sintes": return temLoop(.harmonico, .textura) || temMusico("teclas", "pad")
        case "vocal":
            guard case .texto(let modo)? = secao["vocal"] else { return false }
            return modo != "nenhum"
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
