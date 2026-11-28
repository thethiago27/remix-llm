import Foundation

// Porta do julgamento de `remixer/critica.py` (`analisar_render`) a partir das métricas que o motor devolve no `render.json` (Modelo 4): números
// brutos, `null` onde o Python usa `None`. O arredondamento, os problemas e os textos ficam aqui, em Swift, e saem iguais aos do Python:
// `paraDict()` é o `para_dict()` que o LLM recebe na revisão e `resumoTexto()` é o `resumo_texto()`.

public struct MetricasDeSecao: Sendable, Equatable {
    public var inicioS: Double
    public var fimS: Double
    /// `nil` quando o trecho tem menos de 0,45 s, é silencioso ou não existe (o bus de vocal numa seção sem vocal).
    public var lufsMix: Double?
    public var lufsVocal: Double?
    public var lufsBase: Double?
    /// Fração dos blocos de 100 ms com voz ativa em que a base fica mais de 20 dB abaixo, em [0, 1].
    public var vocalExpostoFrac: Double

    public init(inicioS: Double, fimS: Double, lufsMix: Double?, lufsVocal: Double?, lufsBase: Double?, vocalExpostoFrac: Double) {
        self.inicioS = inicioS
        self.fimS = fimS
        self.lufsMix = lufsMix
        self.lufsVocal = lufsVocal
        self.lufsBase = lufsBase
        self.vocalExpostoFrac = vocalExpostoFrac
    }
}

public struct MetricasDoRender: Sendable, Equatable {
    public var lufsIntegrado: Double?
    public var lufsAlvo: Double
    public var picoDBFS: Double
    /// Uma por seção do plano, na mesma ordem.
    public var secoes: [MetricasDeSecao]

    public init(lufsIntegrado: Double?, lufsAlvo: Double, picoDBFS: Double, secoes: [MetricasDeSecao]) {
        self.lufsIntegrado = lufsIntegrado
        self.lufsAlvo = lufsAlvo
        self.picoDBFS = picoDBFS
        self.secoes = secoes
    }

    /// Lê as métricas de um `render.json` (campos `lufs_alvo` e `metricas`) ou, dado o objeto `metricas` e o alvo, do bloco de métricas sozinho.
    public init(renderJSON: JSONValor) throws {
        guard case .objeto(let render) = renderJSON, let alvo = render["lufs_alvo"]?.comoDoublePython, let metricas = render["metricas"] else {
            throw ErroDeModelo("render.json: faltam 'lufs_alvo' e 'metricas'.")
        }
        try self.init(metricas: metricas, lufsAlvo: alvo)
    }

    public init(metricas: JSONValor, lufsAlvo: Double) throws {
        guard case .objeto(let m) = metricas, let pico = m["pico_dbfs"]?.comoDoublePython, case .lista(let itens)? = m["secoes"] else {
            throw ErroDeModelo("render.json: 'metricas' precisa de 'pico_dbfs' e 'secoes'.")
        }
        func opcional(_ v: JSONValor?, _ campo: String) throws -> Double? {
            switch v {
            case nil, .nulo?: return nil
            default:
                guard let x = v?.comoDoublePython else { throw ErroDeModelo("render.json: '\(campo)' precisa ser número ou null.") }
                return x
            }
        }
        var secoes: [MetricasDeSecao] = []
        for (i, item) in itens.enumerated() {
            guard case .objeto(let s) = item, let inicio = s["inicio_s"]?.comoDoublePython, let fim = s["fim_s"]?.comoDoublePython,
                  let exposto = s["vocal_exposto_frac"]?.comoDoublePython else { throw ErroDeModelo("render.json: metricas.secoes[\(i)] incompleta.") }
            secoes.append(MetricasDeSecao(inicioS: inicio, fimS: fim, lufsMix: try opcional(s["lufs_mix"], "lufs_mix"),
                                          lufsVocal: try opcional(s["lufs_vocal"], "lufs_vocal"), lufsBase: try opcional(s["lufs_base"], "lufs_base"),
                                          vocalExpostoFrac: exposto))
        }
        self.init(lufsIntegrado: try opcional(m["lufs_integrado"], "lufs_integrado"), lufsAlvo: lufsAlvo, picoDBFS: pico, secoes: secoes)
    }
}

public struct MetricaSecao: Sendable, Equatable {
    public var nome: String
    public var compassos: Int
    public var inicioS: Double
    public var fimS: Double
    public var lufsMix: Double?
    public var lufsVocal: Double?
    public var lufsBase: Double?
    /// `lufsVocal - lufsBase` quando os dois existem.
    public var diferencaVocalBaseLU: Double?
    public var vocalExpostoFrac: Double
}

public struct RelatorioCritica: Sendable, Equatable {
    public var lufsIntegrado: Double?
    public var lufsAlvo: Double
    public var picoDBFS: Double
    public var secoes: [MetricaSecao]
    public var problemas: [String]

    public var ok: Bool { problemas.isEmpty }

    /// `RelatorioCritica.para_dict()`: o relatório que o LLM recebe, com os arredondamentos do Python.
    public func paraDict() -> JSONValor {
        func arredondado(_ x: Double?, _ casas: Int) -> JSONValor { x.map { .real(arredondarPython($0, casas: casas)) } ?? .nulo }
        return [
            "lufs_integrado": arredondado(lufsIntegrado, 1),
            "lufs_alvo": arredondado(lufsAlvo, 1),
            "pico_dbfs": arredondado(picoDBFS, 2),
            "secoes": .lista(secoes.map { s in
                [
                    "nome": .texto(s.nome), "compassos": .inteiro(Int64(s.compassos)), "inicio_s": arredondado(s.inicioS, 1), "fim_s": arredondado(s.fimS, 1),
                    "lufs_mix": arredondado(s.lufsMix, 1), "lufs_vocal": arredondado(s.lufsVocal, 1), "lufs_base": arredondado(s.lufsBase, 1),
                    "diferenca_vocal_base_lu": arredondado(s.diferencaVocalBaseLU, 1), "vocal_exposto_frac": arredondado(s.vocalExpostoFrac, 2),
                ]
            }),
            "problemas": .textos(problemas),
        ]
    }

    /// `RelatorioCritica.resumo_texto()`.
    public func resumoTexto() -> String {
        let lufs = lufsIntegrado.map { formatarComoPython($0, casas: 1) } ?? "-inf"
        var linhas = ["Relatório pós-render: \(lufs) LUFS (alvo \(formatarComoPython(lufsAlvo, casas: 1))) · pico \(formatarComoPython(picoDBFS, casas: 2)) dBFS"]
        for s in secoes {
            let mix = s.lufsMix.map { Self.alinhado(formatarComoPython($0, casas: 1), 5) } ?? "  -  "
            let diff = s.diferencaVocalBaseLU.map { Self.alinhado(formatarComSinalComoPython($0, casas: 1), 5) + " LU" } ?? "    -   "
            let exposto = Self.alinhado(formatarPercentualComoPython(s.vocalExpostoFrac), 4)
            linhas.append("  \(Self.preenchido(s.nome, 10)) \(Self.alinhado(formatarComoPython(s.inicioS, casas: 1), 5))–\(Self.alinhado(formatarComoPython(s.fimS, casas: 1), 5))s"
                          + "  mix \(mix) LUFS  voz/base \(diff)  exposto \(exposto)")
        }
        if problemas.isEmpty {
            linhas.append("  Nenhum problema relevante detectado.")
        } else {
            linhas.append("  Pontos de atenção:")
            linhas += problemas.map { "  - \($0)" }
        }
        return linhas.joined(separator: "\n")
    }

    /// `{texto:>largura}`: alinha à direita, contando pontos de código como o Python.
    private static func alinhado(_ texto: String, _ largura: Int) -> String {
        String(repeating: " ", count: max(0, largura - texto.unicodeScalars.count)) + texto
    }

    /// `{texto:<largura}`.
    private static func preenchido(_ texto: String, _ largura: Int) -> String {
        texto + String(repeating: " ", count: max(0, largura - texto.unicodeScalars.count))
    }
}

/// `f"{x:+.{casas}f}"`: reproduz o sinal explícito do Python também em `nan` e `±inf`.
private func formatarComSinalComoPython(_ x: Double, casas: Int = 1) -> String {
    if x.isNaN { return "+nan" }
    if x.isInfinite { return x < 0 ? "-inf" : "+inf" }
    return String(format: "%+.\(casas)f", x)
}

/// `_medir_lufs` do Python converte valores não finitos em `None`.
private func lufsFinito(_ x: Double?) -> Double? {
    x.flatMap { $0.isFinite ? $0 : nil }
}

private func limitarFracao(_ x: Double) -> Double {
    guard x.isFinite else { return x == .infinity ? 1 : 0 }
    return x <= 0 ? 0 : (x >= 1 ? 1 : x)
}

/// `analisar_render` sem o áudio: julga as métricas do render contra o plano e a análise.
public func julgarCritica(_ metricas: MetricasDoRender, plano: Plano, analise: Analise) -> RelatorioCritica {
    var problemas: [String] = []
    var secoes: [MetricaSecao] = []
    let lufsGlobal = lufsFinito(metricas.lufsIntegrado)
    for (i, (secao, m)) in zip(plano.secoes, metricas.secoes).enumerated() {
        let idx = i + 1
        let lufsMix = lufsFinito(m.lufsMix)
        let lufsVocal = secao.vocal == .nenhum ? nil : lufsFinito(m.lufsVocal)
        let lufsBase = lufsFinito(m.lufsBase)
        let diff: Double? = if let v = lufsVocal, let b = lufsBase, (v - b).isFinite { v - b } else { nil }
        let exposto = secao.vocal == .nenhum ? 0 : limitarFracao(m.vocalExpostoFrac)
        secoes.append(MetricaSecao(nome: secao.nome, compassos: secao.compassos, inicioS: m.inicioS, fimS: m.fimS, lufsMix: lufsMix, lufsVocal: lufsVocal,
                                   lufsBase: lufsBase, diferencaVocalBaseLU: diff, vocalExpostoFrac: exposto))
        if let diff, diff < -5.5 {
            problemas.append("Seção \(idx) (\(secao.nome)): vocal está muito abaixo da base (\(formatarComSinalComoPython(diff, casas: 1)) LU); alivie camadas nessa seção.")
        } else if let diff, diff > 6.5 {
            problemas.append("Seção \(idx) (\(secao.nome)): vocal está muito acima da base (\(formatarComSinalComoPython(diff, casas: 1)) LU); adicione base ou harmonia.")
        }
        if exposto > 0.35 && !secao.fx.contains(.reverbNoVocal) {
            problemas.append("Seção \(idx) (\(secao.nome)): vocal fica exposto sem base em \(formatarPercentualComoPython(exposto)) do trecho; "
                             + "adicione harmonia_original, sintes ou reverb_no_vocal.")
        }
        if let choque = checarChoqueHarmonico(secao, plano, analise) { problemas.append("Seção \(idx) (\(secao.nome)): \(choque)") }
    }

    // Dinâmica entre drops e breaks/versos
    let drops = zip(plano.secoes, secoes).filter { $0.0.nome.lowercased().contains("drop") }.compactMap(\.1.lufsMix)
    let breaks = zip(plano.secoes, secoes).filter { s, _ in ["break", "respiro", "ponte"].contains { s.nome.lowercased().contains($0) } }.compactMap(\.1.lufsMix)
    if let menorDrop = drops.min(), let maiorBreak = breaks.max(), menorDrop <= maiorBreak + 0.5 {
        problemas.append("Dinâmica fraca: o drop (\(formatarComoPython(menorDrop, casas: 1)) LUFS) não está mais forte que o break (\(formatarComoPython(maiorBreak, casas: 1)) LUFS).")
    }
    if let global = lufsGlobal, abs(global - metricas.lufsAlvo) > 2.5 {
        problemas.append("Loudness integrado (\(formatarComoPython(global, casas: 1)) LUFS) ficou distante do alvo (\(formatarComoPython(metricas.lufsAlvo, casas: 1)) LUFS).")
    }
    return RelatorioCritica(lufsIntegrado: lufsGlobal, lufsAlvo: metricas.lufsAlvo, picoDBFS: metricas.picoDBFS, secoes: secoes, problemas: problemas)
}

private let escalas: [Modo: [Int]] = [.maior: [0, 2, 4, 5, 7, 9, 11], .menor: [0, 2, 3, 5, 7, 8, 10]]

/// `render._ciclo`: quantos compassos da fonte se repetem; harmonia e baixo seguem o mesmo ciclo do vocal.
func cicloDaSecao(_ secao: SecaoDoPlano, compassosDaFonte: Int) -> Int {
    switch secao.vocal {
    case .loop: min(secao.loopCompassos, compassosDaFonte)
    case .stutter: min(2, compassosDaFonte)
    default: compassosDaFonte
    }
}

/// `_checar_choque_harmonico`: melodias ou chops que caem repetidamente meio tom acima de uma nota do acorde da fonte.
private func checarChoqueHarmonico(_ secao: SecaoDoPlano, _ plano: Plano, _ analise: Analise) -> String? {
    guard !secao.fonte.isEmpty, !analise.acordes.isEmpty, let fonte = analise.secao(secao.fonte) else { return nil }
    let tom = plano.tom ?? analise.tonalidade
    let escala = escalas[tom.modo]!
    let ciclo = cicloDaSecao(secao, compassosDaFonte: fonte.compassos)
    guard ciclo > 0, secao.compassos > 0 else { return nil }

    var notasDoAcorde = Set<Int>()
    for k in 0..<min(secao.compassos, ciclo) {
        let origem = fonte.compassoInicio + k % ciclo
        if origem >= 0, origem < analise.acordes.count, analise.acordes[origem].tonica >= 0 {
            let acorde = analise.acordes[origem]
            let intervalos = acorde.qualidade == .cinco ? [0, 7] : acorde.qualidade == .maior ? [0, 4, 7] : [0, 3, 7]
            for iv in intervalos { notasDoAcorde.insert((acorde.tonica + iv) % 12) }
        }
    }
    if notasDoAcorde.isEmpty { return nil }

    var graus: [Int] = []
    if let chops = secao.chops, !chops.padrao.isEmpty { graus += chops.graus }
    for sinte in secao.sintes where sinte.papel == .melodia && !sinte.graus.isEmpty { graus += sinte.graus }
    if graus.isEmpty { return nil }

    func modulo(_ x: Int, _ n: Int) -> Int { ((x % n) + n) % n }
    let classes = graus.map { modulo(tom.tonica + escala[modulo($0 - 1, 7)], 12) }
    // nota fora do conjunto de notas dos acordes e a 1 semitom acima de alguma nota do acorde (b9)
    let choques = classes.filter { !notasDoAcorde.contains($0) && notasDoAcorde.contains(modulo($0 - 1, 12)) }
    if Double(choques.count) / Double(classes.count) >= 0.4 {
        return "\(choques.count)/\(classes.count) notas de melodia/chops caem meio tom acima de notas dos acordes da fonte; ajuste o campo 'tom' ou use a pentatônica."
    }
    return nil
}
