import Foundation

// Tarefa 39.1 (Componente 11, Algoritmo 9, Função 12, Modelo 11, Requisitos 41.1 a 41.4): o lint musical do planejador v2. Aponta e explica,
// mas não bloqueia: o que bloqueia é a validação. É total (nenhum JSON o derruba), determinístico e só opina sobre planos válidos. Cada regra cita
// uma skill e um título dela (a âncora do `###` no `SKILL.md`) e um limiar de `limiares.json`; um limiar que falta desliga a regra, em vez de virar
// um número padrão.

/// A severidade de um achado, na ordem do Modelo 11: `forte` antes de `aviso`, e `aviso` antes de `sugestao`. Nenhuma bloqueia.
public enum SeveridadeDoLint: String, Sendable, CaseIterable, Comparable {
    case forte, aviso, sugestao

    var ordem: Int {
        switch self {
        case .forte: 0
        case .aviso: 1
        case .sugestao: 2
        }
    }

    public static func < (a: SeveridadeDoLint, b: SeveridadeDoLint) -> Bool { a.ordem < b.ordem }
}

/// Um achado do lint (Modelo 11).
public struct AchadoDoLint: Sendable, Equatable {
    public let regra: String
    public let severidade: SeveridadeDoLint
    /// As seções do plano, contadas de 1 como nas mensagens do validador; vazia num achado do plano inteiro (o `tom`).
    public let secoes: [Int]
    public let explicacao: String
    /// "<skill>#<título em âncora>", como `tensao-e-drop#variedade-entre-builds`.
    public let skill: String
    /// O nível da regra da skill que o achado aplica (`heurística`, `validado`...).
    public let evidencia: String
    /// O id em `limiares.json` com que a regra comparou.
    public let limiar: String

    public init(regra: String, severidade: SeveridadeDoLint, secoes: [Int], explicacao: String, skill: String, evidencia: String, limiar: String) {
        self.regra = regra
        self.severidade = severidade
        self.secoes = secoes
        self.explicacao = explicacao
        self.skill = skill
        self.evidencia = evidencia
        self.limiar = limiar
    }

    /// A primeira seção do achado (0 no achado do plano inteiro), a segunda chave da ordem.
    public var primeiraSecao: Int { secoes.first ?? 0 }

    /// O nome da skill, sem a âncora.
    public var nomeDaSkill: String { String(skill.split(separator: "#", maxSplits: 1).first ?? "") }

    /// A âncora do título, sem o nome da skill: o link do Diagnóstico abre o visualizador nela (tarefa 40.6).
    public var ancoraDaSkill: String? {
        let partes = skill.split(separator: "#", maxSplits: 1)
        return partes.count == 2 ? String(partes[1]) : nil
    }

    /// Um achado do `lint.json` gravado pelo pipeline (o `paraDict()`); nil se faltar campo ou a severidade for desconhecida.
    public init?(json: JSONValor) {
        guard case .objeto(let o) = json, case .texto(let regra)? = o["regra"], case .texto(let nome)? = o["severidade"],
              let severidade = SeveridadeDoLint(rawValue: nome), case .lista(let lista)? = o["secoes"], case .texto(let explicacao)? = o["explicacao"],
              case .texto(let skill)? = o["skill"], case .texto(let evidencia)? = o["evidencia"], case .texto(let limiar)? = o["limiar"] else { return nil }
        var secoes: [Int] = []
        for item in lista {
            guard case .inteiro(let n) = item else { return nil }
            secoes.append(Int(n))
        }
        self.init(regra: regra, severidade: severidade, secoes: secoes, explicacao: explicacao, skill: skill, evidencia: evidencia, limiar: limiar)
    }

    public func paraDict() -> JSONValor {
        .objeto(ObjetoJSON([
            ("regra", .texto(regra)), ("severidade", .texto(severidade.rawValue)), ("secoes", .lista(secoes.map { .inteiro(Int64($0)) })),
            ("explicacao", .texto(explicacao)), ("skill", .texto(skill)), ("evidencia", .texto(evidencia)), ("limiar", .texto(limiar)),
        ]))
    }

    /// A ordem do Algoritmo 9: severidade, primeira seção e regra; depois as seções e a explicação, para a ordem ser total.
    static func vemAntes(_ a: AchadoDoLint, _ b: AchadoDoLint) -> Bool {
        if a.severidade != b.severidade { return a.severidade < b.severidade }
        if a.primeiraSecao != b.primeiraSecao { return a.primeiraSecao < b.primeiraSecao }
        if a.regra != b.regra { return a.regra < b.regra }
        if a.secoes != b.secoes { return a.secoes.lexicographicallyPrecedes(b.secoes) }
        return a.explicacao < b.explicacao
    }
}

/// O que a ferramenta `lint_musical` e o Diagnóstico mostram: `{"achados": [...], "resumo": {"forte": n, "aviso": n, "sugestao": n}}`.
public func lintComoJSON(_ achados: [AchadoDoLint]) -> JSONValor {
    let resumo = SeveridadeDoLint.allCases.map { s in (s.rawValue, JSONValor.inteiro(Int64(achados.filter { $0.severidade == s }.count))) }
    return .objeto(ObjetoJSON([("achados", .lista(achados.map { $0.paraDict() })), ("resumo", .objeto(ObjetoJSON(resumo)))]))
}

/// Os achados de um `lint.json` (o `lintComoJSON`), na ordem gravada; um arquivo de outro formato dá lista vazia (tarefa 40.6).
public func lerLint(_ json: JSONValor) -> [AchadoDoLint] {
    guard case .objeto(let o) = json, case .lista(let itens)? = o["achados"] else { return [] }
    return itens.compactMap { AchadoDoLint(json: $0) }
}

/// O papel de uma seção do remix, lido do nome dela, porque o plano não tem um campo de tipo. A ordem das conferências importa: "breque" antes
/// de "break", e "build" antes de "drop" (um "pre_drop" é um build).
public enum PapelDaSecao: String, Sendable, CaseIterable {
    case intro, build, drop, breakdown, breque, virada, outro, outra

    public static func de(_ nome: String) -> PapelDaSecao {
        let n = nome.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        if n.contains("breque") { return .breque }
        if n.contains("virada") { return .virada }
        if n.contains("build") || n.contains("subida") || n.contains("pre_drop") || n.contains("pre-drop") || n.contains("predrop") { return .build }
        if n.contains("drop") { return .drop }
        if n.contains("break") { return .breakdown }
        if n.contains("intro") { return .intro }
        if n.contains("outro") { return .outro }
        return .outra
    }
}

/// Uma regra do lint: o id, a severidade inicial, a skill e o título que ela aplica, e se depende dos detalhes da análise.
public struct RegraDoLint: Sendable {
    public let id: String
    public let severidade: SeveridadeDoLint
    public let skill: String
    public let ancora: String
    public let evidencia: String
    /// Os limiares que a regra lê; o achado cita um deles.
    public let limiares: [String]
    public let usaDetalhes: Bool
    let avaliar: @Sendable (ContextoDoLint) -> [(secoes: [Int], explicacao: String, limiar: String)]

    /// "<skill>#<âncora>".
    public var referencia: String { "\(skill)#\(ancora)" }
}

/// O que cada regra recebe.
struct ContextoDoLint {
    let plano: Plano
    let analise: Analise
    let detalhes: DetalhesDaAnalise?
    let flags: Set<FlagDoMotor.ID>
    let limiares: Limiares
    let retrato: RetratoDoCatalogo?
    let indiceDeCatalogo: IndiceDoCatalogo?

    func valor(_ id: String) -> Double? { limiares.entrada(id)?.valor }
}

/// Algoritmo 9. `stems` é o conjunto do job, como na validação (nil não restringe nada). Sem `detalhes`, as regras que os leem não rodam.
public func lintMusical(_ dados: JSONValor, analise: Analise, detalhes: DetalhesDaAnalise?, stems: Set<String>?, flags: Set<FlagDoMotor.ID>,
                        limiares: Limiares, retrato: RetratoDoCatalogo? = nil, indiceDeCatalogo: IndiceDoCatalogo? = nil) -> [AchadoDoLint] {
    let ctxValidacao = (flags.contains(LimitesDoPlano.flagDosSons) && retrato != nil) ? ContextoDeValidacaoDeSons(retrato: retrato!) : nil
    guard validarPlano(dados, analise: analise, stems: stems, flags: flags, sons: ctxValidacao).ok,
          let plano = try? Plano(json: dados) else { return [] }
    let contexto = ContextoDoLint(plano: plano, analise: analise, detalhes: detalhes, flags: flags, limiares: limiares,
                                  retrato: retrato, indiceDeCatalogo: indiceDeCatalogo)
    var achados: [AchadoDoLint] = []
    for regra in RegrasDoLint.todas where !regra.usaDetalhes || detalhes != nil {
        for a in regra.avaliar(contexto) {
            achados.append(AchadoDoLint(regra: regra.id, severidade: regra.severidade, secoes: a.secoes, explicacao: a.explicacao,
                                        skill: regra.referencia, evidencia: regra.evidencia, limiar: a.limiar))
        }
    }
    return achados.sorted(by: AchadoDoLint.vemAntes)
}

public enum RegrasDoLint {
    /// As 13 regras iniciais do Algoritmo 9 + as 6 regras do Catálogo de Sons (`F-SONS-DO-CATALOGO`), em ordem fixa por identificador.
    public static let todas: [RegraDoLint] = [
        fonteSemTrava, oitoZeroOitoConfianca, buildsIguais, dropCurto, empilhamento, esticamento, fonteRepetida, frase8, harmoniaEmTudo,
        kick808, roloEBreque, swingVozReta, tomSemMargem,
        loopChoque, loopEsticamento, loopHarmoniaDupla, loopBateriaDupla, loopRepetido, timbreIncoerente,
    ].sorted { $0.id < $1.id }

    // MARK: Regras dos sons (Requisitos 12.1–12.7)

    static let loopChoque = RegraDoLint(
        id: "L-LOOP-CHOQUE", severidade: .forte, skill: "camadas-e-loops", ancora: "compatibilidade-harmonica",
        evidencia: "heurística", limiares: ["L-LOOP-COMPAT-MIN"], usaDetalhes: false
    ) { c in
        guard c.flags.contains(LimitesDoPlano.flagDosSons), let retrato = c.retrato,
              let minimo = c.valor("L-LOOP-COMPAT-MIN") else { return [] }
        let acordes = PerfilHarmonico.acordesPorSecao(
            analise: c.analise, detalhes: c.detalhes, flags: c.flags, transporSemitons: c.plano.transporSemitons
        )
        let tomEfetivo = PerfilHarmonico.tomEfetivo(tomDoPlano: c.plano.tom, analise: c.analise, transporSemitons: c.plano.transporSemitons)
        var achados: [(secoes: [Int], explicacao: String, limiar: String)] = []
        for item in c.secoes {
            guard let secOrig = c.analise.secao(item.secao.fonte) else { continue }
            for loop in item.secao.loops {
                guard let r = retrato.porID[loop.id] else { continue }
                let papel = loop.papel ?? r.papelPadrao ?? .textura
                guard papel.ehTonal,
                      let perfil = PerfilHarmonico.obterOuCalcular(recurso: r, indice: c.indiceDeCatalogo),
                      !perfil.isEmpty else { continue }
                let acs = acordes[secOrig.id] ?? []
                let melhor = PerfilHarmonico.melhorTransposicao(perfil: perfil, acordesPorSecao: [acs], tomEfetivo: tomEfetivo, papel: papel)
                if melhor.compat < minimo {
                    achados.append(([item.numero], "O loop '\(r.nome)' (\(r.id)) tem compatibilidade harmônica \(TextoDoLint.numero(melhor.compat)) na seção \(item.secao.nome) (abaixo de \(TextoDoLint.numero(minimo))). Troque ou remova o loop.", "L-LOOP-COMPAT-MIN"))
                }
            }
        }
        return achados
    }

    static let loopEsticamento = RegraDoLint(
        id: "L-LOOP-ESTICAMENTO", severidade: .aviso, skill: "camadas-e-loops", ancora: "esticamento-confortavel",
        evidencia: "heurística", limiares: ["L-LOOP-ESTIC-MIN", "L-LOOP-ESTIC-MAX"], usaDetalhes: false
    ) { c in
        guard c.flags.contains(LimitesDoPlano.flagDosSons), let retrato = c.retrato,
              let minEst = c.valor("L-LOOP-ESTIC-MIN"), let maxEst = c.valor("L-LOOP-ESTIC-MAX") else { return [] }
        var achados: [(secoes: [Int], explicacao: String, limiar: String)] = []
        for item in c.secoes {
            for loop in item.secao.loops {
                guard let r = retrato.porID[loop.id], let bpmOrig = r.bpmOriginal, bpmOrig > 0 else { continue }
                let est = c.plano.bpm / bpmOrig
                if est < minEst || est > maxEst {
                    let lim = est < minEst ? "L-LOOP-ESTIC-MIN" : "L-LOOP-ESTIC-MAX"
                    achados.append(([item.numero], "O loop '\(r.nome)' (\(r.id)) está com esticamento \(TextoDoLint.numero(est)) na seção \(item.secao.nome) (fora de \(TextoDoLint.numero(minEst))–\(TextoDoLint.numero(maxEst))).", lim))
                }
            }
        }
        return achados
    }

    static let loopHarmoniaDupla = RegraDoLint(
        id: "L-LOOP-HARMONIA-DUPLA", severidade: .aviso, skill: "camadas-e-loops", ancora: "evitar-camadas-duplas",
        evidencia: "heurística", limiares: ["L-LOOP-DUPLO"], usaDetalhes: false
    ) { c in
        guard c.flags.contains(LimitesDoPlano.flagDosSons), c.valor("L-LOOP-DUPLO") != nil else { return [] }
        var achados: [(secoes: [Int], explicacao: String, limiar: String)] = []
        for item in c.secoes where item.secao.harmoniaOriginal {
            for loop in item.secao.loops {
                let papel = loop.papel ?? c.retrato?.porID[loop.id]?.papelPadrao
                if papel == .harmonico {
                    achados.append(([item.numero], "A seção \(item.secao.nome) usa loop harmônico ('\(loop.id)') junto com harmonia_original: true.", "L-LOOP-DUPLO"))
                }
            }
        }
        return achados
    }

    static let loopBateriaDupla = RegraDoLint(
        id: "L-LOOP-BATERIA-DUPLA", severidade: .aviso, skill: "camadas-e-loops", ancora: "evitar-camadas-duplas",
        evidencia: "heurística", limiares: ["L-LOOP-DUPLO"], usaDetalhes: false
    ) { c in
        guard c.flags.contains(LimitesDoPlano.flagDosSons), c.valor("L-LOOP-DUPLO") != nil else { return [] }
        var achados: [(secoes: [Int], explicacao: String, limiar: String)] = []
        for item in c.secoes where !item.secao.kick.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            for loop in item.secao.loops {
                let papel = loop.papel ?? c.retrato?.porID[loop.id]?.papelPadrao
                if papel == .bateria {
                    achados.append(([item.numero], "A seção \(item.secao.nome) combina loop de papel 'bateria' ('\(loop.id)') com kick programado; prefira 'percussao'.", "L-LOOP-DUPLO"))
                }
            }
        }
        return achados
    }

    static let loopRepetido = RegraDoLint(
        id: "L-LOOP-REPETIDO", severidade: .sugestao, skill: "camadas-e-loops", ancora: "variedade-entre-secoes",
        evidencia: "heurística", limiares: ["L-LOOP-REPETIDO-FRAC"], usaDetalhes: false
    ) { c in
        guard c.flags.contains(LimitesDoPlano.flagDosSons), let fracMin = c.valor("L-LOOP-REPETIDO-FRAC"),
              !c.secoes.isEmpty else { return [] }
        var presenca: [String: [Int]] = [:]
        for item in c.secoes {
            for id in Set(item.secao.loops.map(\.id)) {
                presenca[id, default: []].append(item.numero)
            }
        }
        var achados: [(secoes: [Int], explicacao: String, limiar: String)] = []
        for id in presenca.keys.sorted() {
            let secs = presenca[id] ?? []
            let frac = Double(secs.count) / Double(c.secoes.count)
            if frac >= fracMin {
                let pct = Int((frac * 100.0).rounded())
                achados.append((secs, "O loop '\(id)' aparece em \(secs.count) de \(c.secoes.count) seções (\(pct)%); considere variar entre as seções.", "L-LOOP-REPETIDO-FRAC"))
            }
        }
        return achados
    }

    static let timbreIncoerente = RegraDoLint(
        id: "L-TIMBRE-INCOERENTE", severidade: .sugestao, skill: "camadas-e-loops", ancora: "timbres-por-genero",
        evidencia: "heurística", limiares: ["L-TIMBRE-INCOERENTE"], usaDetalhes: false
    ) { c in
        guard c.flags.contains(LimitesDoPlano.flagDosSons), let retrato = c.retrato,
              c.valor("L-TIMBRE-INCOERENTE") != nil, let timbres = c.plano.timbres else { return [] }
        var achados: [(secoes: [Int], explicacao: String, limiar: String)] = []
        func conferir(_ mapa: [String: String]?, prefixo: String) {
            guard let mapa else { return }
            for chave in mapa.keys.sorted() {
                guard let id = mapa[chave], id != "sintese", let r = retrato.porID[id] else { continue }
                if !RanqueadorDeSons.categoriaCombina(recurso: r, instrumento: chave) {
                    achados.append(([], "O timbre '\(id)' (categoria '\(r.categoria)') em timbres.\(prefixo).\(chave) pode não corresponder ao instrumento '\(chave)'.", "L-TIMBRE-INCOERENTE"))
                }
            }
        }
        conferir(timbres.sintes, prefixo: "sintes")
        conferir(timbres.baixo, prefixo: "baixo")
        return achados
    }

    /// Os efeitos de tensão de um build ou breque (os da skill `tensao-e-drop`); o campo `breque` do formato 2 conta como a pausa.
    static let efeitosDeTensao: [Efeito] = [.filtroFechando, .riser, .sirene, .roloDeCaixa, .pausaAntesDoDrop]

    static func recursosDeTensao(_ s: SecaoDoPlano) -> [String] {
        var recursos = efeitosDeTensao.filter(s.fx.contains).map(\.rawValue)
        if s.camposDoFormato2["breque"] != nil { recursos.append("breque") }
        return recursos
    }

    static let frase8 = RegraDoLint(id: "L-FRASE-8", severidade: .aviso, skill: "forma-e-fraseado", ancora: "frases-de-8-compassos",
                                    evidencia: "validado", limiares: ["L-FRASE-COMPASSOS"], usaDetalhes: false) { c in
        guard let n = c.valor("L-FRASE-COMPASSOS"), n >= 1 else { return [] }
        let fora = c.secoes.filter { ![.breque, .virada].contains($0.papel) && $0.secao.compassos % Int(n) != 0 }
        guard !fora.isEmpty else { return [] }
        let lista = TextoDoLint.lista(fora.map { "\($0.secao.nome) (\($0.secao.compassos))" })
        return [(fora.map(\.numero), "Fora de múltiplos de \(TextoDoLint.numero(n)) compassos: \(lista). Dê 8, 16 ou 32 compassos às seções que não "
                    + "são breque nem virada; um breque pode ter 4.", "L-FRASE-COMPASSOS")]
    }

    static let dropCurto = RegraDoLint(id: "L-DROP-CURTO", severidade: .forte, skill: "forma-e-fraseado", ancora: "drop-sustentado",
                                       evidencia: "heurística", limiares: ["L-DROP-MIN"], usaDetalhes: false) { c in
        guard let minimo = c.valor("L-DROP-MIN") else { return [] }
        var achados: [(secoes: [Int], explicacao: String, limiar: String)] = []
        for (k, item) in c.secoes.enumerated() where item.papel == .drop {
            let build = c.secoes[..<k].reversed().prefix { $0.papel != .drop }.first { $0.papel == .build }
            let abaixo = Double(item.secao.compassos) < minimo
            let menorQueOBuild = build.map { item.secao.compassos < $0.secao.compassos } ?? false
            guard abaixo || menorQueOBuild else { continue }
            var motivos: [String] = []
            if abaixo { motivos.append("abaixo de \(TextoDoLint.numero(minimo))") }
            if let build, menorQueOBuild { motivos.append("menos que os \(build.secao.compassos) do \(build.secao.nome)") }
            achados.append(([item.numero], "O \(item.secao.nome) tem \(item.secao.compassos) compassos, \(TextoDoLint.lista(motivos)). Dê ao drop pelo "
                            + "menos \(TextoDoLint.numero(minimo)) compassos e nunca menos que o build antes dele.", "L-DROP-MIN"))
        }
        return achados
    }

    static let empilhamento = RegraDoLint(id: "L-EMPILHAMENTO", severidade: .forte, skill: "tensao-e-drop", ancora: "um-recurso-dominante-por-build",
                                          evidencia: "heurística", limiares: ["L-FX-POR-BUILD"], usaDetalhes: false) { c in
        guard let maximo = c.valor("L-FX-POR-BUILD") else { return [] }
        let cheios = c.secoes.filter { [.build, .breque].contains($0.papel) && Double(recursosDeTensao($0.secao).count) > maximo }
        guard !cheios.isEmpty else { return [] }
        let usos = cheios.map { "\($0.secao.nome) usa \(TextoDoLint.lista(recursosDeTensao($0.secao)))" }
        return [(cheios.map(\.numero), "\(usos.joined(separator: "; ")). Escolha um recurso dominante por build: no máximo "
                    + "\(TextoDoLint.numero(maximo)) efeitos de tensão.", "L-FX-POR-BUILD")]
    }

    static let buildsIguais = RegraDoLint(id: "L-BUILDS-IGUAIS", severidade: .forte, skill: "tensao-e-drop", ancora: "variedade-entre-builds",
                                          evidencia: "heurística", limiares: ["L-BUILDS-IGUAIS-MIN"], usaDetalhes: false) { c in
        guard let minimo = c.valor("L-BUILDS-IGUAIS-MIN") else { return [] }
        let builds = c.secoes.filter { $0.papel == .build }
        guard Double(builds.count) >= minimo, let primeiro = builds.first else { return [] }
        let conjunto = Set(recursosDeTensao(primeiro.secao))
        guard !conjunto.isEmpty, builds.allSatisfy({ Set(recursosDeTensao($0.secao)) == conjunto }) else { return [] }
        return [(builds.map(\.numero), "Os \(builds.count) builds usam o mesmo conjunto: \(TextoDoLint.lista(recursosDeTensao(primeiro.secao))). "
                    + "Dê a cada build um recurso dominante diferente.", "L-BUILDS-IGUAIS-MIN")]
    }

    static let roloEBreque = RegraDoLint(id: "L-ROLO-E-BREQUE", severidade: .aviso, skill: "tensao-e-drop", ancora: "o-que-nao-combinar",
                                         evidencia: "heurística", limiares: ["L-ROLO-SEMICOLCHEIAS"], usaDetalhes: false) { c in
        guard let minimo = c.valor("L-ROLO-SEMICOLCHEIAS") else { return [] }
        let com = c.secoes.filter { item in
            let pausa = item.secao.fx.contains(.pausaAntesDoDrop) || item.secao.camposDoFormato2["breque"] != nil
            return pausa && Double(TextoDoLint.maiorSequencia(TextoDoLint.passos(item.secao.kick, compasso: item.secao.compassos - 1))) >= minimo
        }
        guard !com.isEmpty else { return [] }
        return [(com.map(\.numero), "Rolo de kick em semicolcheias no último compasso junto com a pausa antes do drop em "
                    + "\(TextoDoLint.lista(com.map(\.secao.nome))): o rolo prepara um ataque que a pausa corta. Escolha um dos dois.",
                 "L-ROLO-SEMICOLCHEIAS")]
    }

    static let fonteRepetida = RegraDoLint(id: "L-FONTE-REPETIDA", severidade: .aviso, skill: "forma-e-fraseado", ancora: "escolha-e-rodizio-das-fontes",
                                           evidencia: "heurística", limiares: ["L-FONTE-MAX"], usaDetalhes: false) { c in
        guard let maximo = c.valor("L-FONTE-MAX") else { return [] }
        var porFonte: [(fonte: String, itens: [ContextoDoLint.Item])] = []
        for item in c.secoes where item.secao.vocal != .nenhum && !item.secao.fonte.isEmpty {
            if let i = porFonte.firstIndex(where: { $0.fonte == item.secao.fonte }) { porFonte[i].itens.append(item) }
            else { porFonte.append((item.secao.fonte, [item])) }
        }
        return porFonte.filter { Double($0.itens.count) > maximo }.map { grupo -> (secoes: [Int], explicacao: String, limiar: String) in
            (grupo.itens.map(\.numero), "A fonte \(grupo.fonte) entra com voz em \(grupo.itens.count) seções "
                + "(\(TextoDoLint.lista(grupo.itens.map(\.secao.nome)))). Use a mesma fonte vocal em no máximo \(TextoDoLint.numero(maximo)) "
                + "e alterne refrão e verso.", "L-FONTE-MAX")
        }
    }

    static let kick808 = RegraDoLint(id: "L-KICK-808", severidade: .forte, skill: "grave-808-e-kick", ancora: "padroes-do-kick-e-do-808",
                                     evidencia: "heurística", limiares: ["L-KICK-808-COINCIDENCIA"], usaDetalhes: false) { c in
        guard let minimo = c.valor("L-KICK-808-COINCIDENCIA"), !c.flags.contains("F-GRAVE-DUCK") else { return [] }
        let juntos = c.secoes.filter { item in
            let s = item.secao
            guard s.baixo.timbre == .b808, !TextoDoLint.temDonoDoGrave(s) else { return false }
            let baixo = TextoDoLint.batidas(s.baixo.padrao), kick = TextoDoLint.batidas(s.kick)
            let notas = baixo.indices.filter { baixo[$0] }
            guard !notas.isEmpty, kick.count == baixo.count else { return false }
            return Double(notas.filter { kick[$0] }.count) / Double(notas.count) >= minimo
        }
        guard !juntos.isEmpty else { return [] }
        return [(juntos.map(\.numero), "O 808 toca junto com o kick em toda nota em \(TextoDoLint.lista(juntos.map(\.secao.nome))), sem dono do "
                    + "grave. Ponha o 808 entre os kicks, ou diga grave.dono com a flag F-GRAVE-DUCK e baixe o que não é dono.",
                 "L-KICK-808-COINCIDENCIA")]
    }

    static let oitoZeroOitoConfianca = RegraDoLint(id: "L-808-CONFIANCA", severidade: .forte, skill: "grave-808-e-kick", ancora: "volume-do-808",
                                                   evidencia: "heurística", limiares: ["L-808-VOL", "L-BAIXO-CONFIANCA-MIN"], usaDetalhes: true) { c in
        guard let detalhes = c.detalhes, let volumeMaximo = c.valor("L-808-VOL"), let confiancaMinima = c.valor("L-BAIXO-CONFIANCA-MIN") else { return [] }
        let confianca = Dictionary(detalhes.baixo.map { ($0.compasso, $0.confianca) }, uniquingKeysWith: { a, _ in a })
        var achados: [(secoes: [Int], explicacao: String, limiar: String)] = []
        for item in c.secoes {
            let s = item.secao
            guard s.baixo.timbre == .b808, s.baixo.seguirOriginal, !s.baixo.padrao.isEmpty, s.baixo.volume > volumeMaximo,
                  let fonte = c.analise.secao(s.fonte) else { continue }
            let fracos = TextoDoLint.compassosDaFonte(s, fonte).filter { k in (confianca[k] ?? nil).map { $0 < confiancaMinima } ?? false }
            guard !fracos.isEmpty else { continue }
            achados.append(([item.numero], "O 808 do \(s.nome) está a \(TextoDoLint.numero(s.baixo.volume)) (acima de \(TextoDoLint.numero(volumeMaximo))) "
                            + "e segue o baixo original em \(fracos.count) compassos de \(fonte.id) com confiança abaixo de "
                            + "\(TextoDoLint.numero(confiancaMinima)). Baixe o volume, ou use graus na tônica e na quinta.", "L-808-VOL"))
        }
        return achados
    }

    static let harmoniaEmTudo = RegraDoLint(id: "L-HARMONIA-EM-TUDO", severidade: .aviso, skill: "espaco-da-voz", ancora: "harmonia_original-como-cama",
                                            evidencia: "heurística", limiares: ["L-HARM-FRAC"], usaDetalhes: false) { c in
        guard let maximo = c.valor("L-HARM-FRAC"), !c.secoes.isEmpty else { return [] }
        let com = c.secoes.filter { $0.secao.harmoniaOriginal }
        let fracao = Double(com.count) / Double(c.secoes.count)
        guard com.contains(where: { $0.papel == .build }), com.contains(where: { $0.papel == .breakdown }), fracao > maximo else { return [] }
        return [(com.map(\.numero), "harmonia_original está em \(com.count) de \(c.secoes.count) seções (\(TextoDoLint.numero(fracao)), acima de "
                    + "\(TextoDoLint.numero(maximo))), inclusive em build e break. Tire-a dos builds e do break, onde as camadas novas já fazem "
                    + "a harmonia.", "L-HARM-FRAC")]
    }

    static let tomSemMargem = RegraDoLint(id: "L-TOM-SEM-MARGEM", severidade: .aviso, skill: "harmonia-e-afinacao", ancora: "quando-corrigir-tom",
                                          evidencia: "heurística", limiares: ["L-TOM-MARGEM"], usaDetalhes: true) { c in
        guard let detalhes = c.detalhes, let minimo = c.valor("L-TOM-MARGEM"), let tom = c.plano.tom, tom != c.analise.tonalidade,
              detalhes.margemDoTom < minimo else { return [] }
        return [([], "O plano troca o tom para \(tom.nome), mas a margem do tom da análise é \(TextoDoLint.numero(detalhes.margemDoTom, casas: 3)) "
                    + "(abaixo de \(TextoDoLint.numero(minimo))): o modo não é confiável. Deixe o tom da análise (\(c.analise.tonalidade.nome)) e use "
                    + "voicing \"5\" nos acordes.", "L-TOM-MARGEM")]
    }

    static let swingVozReta = RegraDoLint(id: "L-SWING-VOZ-RETA", severidade: .sugestao, skill: "tempo-e-groove", ancora: "swing-contra-voz-reta",
                                          evidencia: "heurística", limiares: ["L-SWING-MAX"], usaDetalhes: false) { c in
        guard let maximo = c.valor("L-SWING-MAX"), c.plano.swing > maximo else { return [] }
        let retas = c.secoes.filter { $0.secao.vocal == .normal }
        guard !retas.isEmpty else { return [] }
        return [(retas.map(\.numero), "swing \(TextoDoLint.numero(c.plano.swing)) (acima de \(TextoDoLint.numero(maximo))) com a voz reta em "
                    + "\(TextoDoLint.lista(retas.map(\.secao.nome))): as partes novas balançam e a voz não.", "L-SWING-MAX")]
    }

    static let fonteSemTrava = RegraDoLint(id: "L-FONTE-SEM-TRAVA", severidade: .aviso, skill: "tempo-e-groove", ancora: "trava-da-grade",
                                           evidencia: "heurística", limiares: ["L-GRADE-LOCAL-CONTRASTE-MIN"], usaDetalhes: true) { c in
        guard let detalhes = c.detalhes, let minimo = c.valor("L-GRADE-LOCAL-CONTRASTE-MIN") else { return [] }
        var usadas: [ContextoDoLint.Item] = []
        var fontes: [(id: String, contraste: Double)] = []
        for item in c.secoes {
            let s = item.secao
            guard s.vocal != .nenhum || s.bateriaOriginal || s.harmoniaOriginal, let fonte = c.analise.secao(s.fonte) else { continue }
            let compassos = fonte.compassoInicio...(fonte.compassoInicio + max(fonte.compassos, 1) - 1)
            guard let pior = detalhes.blocos.filter({ $0.compassos.overlaps(compassos) && $0.contraste < minimo }).map(\.contraste).min() else { continue }
            usadas.append(item)
            if !fontes.contains(where: { $0.id == fonte.id }) { fontes.append((fonte.id, pior)) }
        }
        guard !usadas.isEmpty else { return [] }
        let lista = TextoDoLint.lista(fontes.map { "\($0.id) (contraste \(TextoDoLint.numero($0.contraste)))" })
        return [(usadas.map(\.numero), "A grade não trava em blocos de \(lista), abaixo de \(TextoDoLint.numero(minimo)), e essas fontes entram em "
                    + "\(TextoDoLint.lista(usadas.map(\.secao.nome))): a voz e a bateria cortadas ali saem fora da grade. Prefira outra fonte.",
                 "L-GRADE-LOCAL-CONTRASTE-MIN")]
    }

    static let esticamento = RegraDoLint(id: "L-ESTICAMENTO", severidade: .aviso, skill: "voz-esticada-e-artefatos", ancora: "razao-de-esticamento",
                                         evidencia: "validado", limiares: ["L-ESTICAMENTO-MIN", "L-ESTICAMENTO-MAX"], usaDetalhes: false) { c in
        guard let minimo = c.valor("L-ESTICAMENTO-MIN"), let maximo = c.valor("L-ESTICAMENTO-MAX") else { return [] }
        var abaixo: [(item: ContextoDoLint.Item, razao: Double)] = [], acima: [(item: ContextoDoLint.Item, razao: Double)] = []
        for item in c.secoes where item.secao.vocal == .normal || item.secao.vocal == .loop {
            guard let fonte = c.analise.secao(item.secao.fonte) else { continue }
            let razao = c.plano.bpm / TextoDoLint.bpmDaSecao(fonte, c.analise)
            if razao < minimo { abaixo.append((item, razao)) } else if razao > maximo { acima.append((item, razao)) }
        }
        func achado(_ grupo: [(item: ContextoDoLint.Item, razao: Double)], _ limiar: String) -> [(secoes: [Int], explicacao: String, limiar: String)] {
            guard let pior = grupo.max(by: { abs($0.razao - 1) < abs($1.razao - 1) }) else { return [] }
            return [(grupo.map(\.item.numero), "Com bpm \(TextoDoLint.numero(c.plano.bpm)), a voz de \(TextoDoLint.lista(grupo.map(\.item.secao.nome))) "
                        + "estica até \(TextoDoLint.numero(pior.razao))× (fora de \(TextoDoLint.numero(minimo)) a \(TextoDoLint.numero(maximo))). "
                        + "Prefira o BPM mais perto da original dentro do gênero.", limiar)]
        }
        return achado(abaixo, "L-ESTICAMENTO-MIN") + achado(acima, "L-ESTICAMENTO-MAX")
    }
}

extension ContextoDoLint {
    struct Item {
        let numero: Int
        let secao: SecaoDoPlano
        let papel: PapelDaSecao
    }

    /// As seções do plano, contadas de 1, com o papel de cada uma.
    var secoes: [Item] { plano.secoes.enumerated().map { Item(numero: $0 + 1, secao: $1, papel: PapelDaSecao.de($1.nome)) } }
}

/// Contas e textos das regras.
enum TextoDoLint {
    /// O número como nas skills: até `casas` casas, sem zeros à direita, com vírgula.
    static func numero(_ x: Double, casas: Int = 2) -> String {
        var texto = String(format: "%.\(casas)f", x)
        if texto.contains(".") {
            while texto.hasSuffix("0") { texto.removeLast() }
            if texto.hasSuffix(".") { texto.removeLast() }
        }
        return texto.replacingOccurrences(of: ".", with: ",")
    }

    /// "a", "a e b", "a, b e c".
    static func lista(_ itens: [String]) -> String {
        guard itens.count > 1, let ultimo = itens.last else { return itens.first ?? "" }
        return itens.dropLast().joined(separator: ", ") + " e " + ultimo
    }

    /// O padrão sem o "\n" final que o validador aceita (o `$` do regex).
    static func limpo(_ padrao: String) -> [Character] {
        var p = Array(padrao)
        if p.last == "\n" { p.removeLast() }
        return p
    }

    /// Os 16 passos que um compasso toca: o padrão de 16, ou a metade de um de 32 (a primeira nos compassos pares, contando de 0).
    static func passos(_ padrao: String, compasso: Int) -> [Character] {
        let p = limpo(padrao)
        guard p.count == 32 else { return p }
        return compasso % 2 == 0 ? Array(p[0..<16]) : Array(p[16..<32])
    }

    /// As batidas ("x" ou "o") de um padrão em 32 passos: um de 16 repete nos dois compassos; vazio dá nenhum passo.
    static func batidas(_ padrao: String) -> [Bool] {
        let p = limpo(padrao)
        guard !p.isEmpty else { return [] }
        return (p.count == 16 ? p + p : p).map { $0 == "x" || $0 == "o" }
    }

    /// A maior sequência de passos seguidos com batida.
    static func maiorSequencia(_ passos: [Character]) -> Int {
        var maior = 0, atual = 0
        for passo in passos {
            atual = passo == "x" || passo == "o" ? atual + 1 : 0
            maior = max(maior, atual)
        }
        return maior
    }

    /// A seção tem `grave.dono` definido (kick, 808 ou baixo), o "dono definido" do Modelo 9.
    static func temDonoDoGrave(_ s: SecaoDoPlano) -> Bool {
        guard case .objeto(let grave)? = s.camposDoFormato2["grave"], case .texto(let dono)? = grave["dono"] else { return false }
        return ["kick", "808", "baixo"].contains(dono)
    }

    /// Os compassos da original que a seção toca: o ciclo do motor (`cicloDaSecao`), loop e stutter repetem o começo da fonte.
    static func compassosDaFonte(_ s: SecaoDoPlano, _ fonte: Secao) -> [Int] {
        let ciclo: Int
        switch s.vocal {
        case .loop: ciclo = min(s.loopCompassos, fonte.compassos)
        case .stutter: ciclo = min(2, fonte.compassos)
        default: ciclo = fonte.compassos
        }
        return Array(Set((0..<s.compassos).map { fonte.compassoInicio + $0 % max(ciclo, 1) })).sorted()
    }

    /// O BPM da seção da original pelos inícios de compasso dela (4/4: 240 / duração do compasso); o da análise quando faltam inícios.
    static func bpmDaSecao(_ s: Secao, _ analise: Analise) -> Double {
        let inicio = s.compassoInicio, fim = s.compassoInicio + s.compassos
        guard s.compassos > 0, inicio >= 0, fim < analise.iniciosCompasso.count else { return analise.bpm }
        let duracao = analise.iniciosCompasso[fim] - analise.iniciosCompasso[inicio]
        return duracao > 0 ? 240 * Double(s.compassos) / duracao : analise.bpm
    }
}
