import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 39.2 — Property 30: lint determinístico e referenciado (Requisitos 41.1, 41.2 e 41.5). Para todo JSON, `lintMusical` termina, devolve a
// mesma lista para a mesma entrada, não muda o resultado de `validarPlano` e só tem achados em planos válidos; todo achado aponta uma skill e um
// título que existem no bundle e um limiar de `limiares.json`. Os planos de 27/11 são os casos dourados. As âncoras e os níveis de evidência são
// conferidos aqui de novo, lendo o corpo das skills, sem usar o código do lint.

/// O título de um `#` do SKILL.md em âncora: minúsculas, sem acento, espaços viram hífen, e só letras, dígitos, `_` e `-` ficam.
private func ancora(_ titulo: String) -> String {
    let base = titulo.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    var saida = ""
    for ch in base {
        if ch == " " || ch == "-" { if !saida.hasSuffix("-") { saida.append("-") } }
        else if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_") { saida.append(ch) }
    }
    return saida
}

/// Por skill: cada âncora de título e os níveis das marcas das linhas debaixo dele (até o próximo título).
private func titulosDoBundle() throws -> [String: [String: Set<String>]] {
    var saida: [String: [String: Set<String>]] = [:]
    for skill in try CatalogoDeSkills.carregarDoBundle().skills {
        var titulos: [String: Set<String>] = [:]
        var atual: String?
        for linha in skill.corpo.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if linha.hasPrefix("#") {
                let id = ancora(String(linha.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces))
                atual = id
                titulos[id, default: []] = titulos[id] ?? []
            } else if let atual, linha.hasPrefix("- "), let m = linha.firstMatch(of: /\[([^\[\]]+)\]\s*$/) {
                let nivel = m.1.split(separator: "·").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                titulos[atual, default: []].insert(nivel)
            }
        }
        saida[skill.id] = titulos
    }
    return saida
}

/// Confere um achado contra o bundle; devolve os problemas.
private func problemas(_ a: AchadoDoLint, _ titulos: [String: [String: Set<String>]], _ limiares: Limiares, secoes: Int) -> [String] {
    var p: [String] = []
    let partes = a.skill.split(separator: "#", maxSplits: 1).map(String.init)
    if partes.count != 2 { p.append("\(a.regra): skill sem título: \(a.skill)") }
    else if let daSkill = titulos[partes[0]] {
        if let niveis = daSkill[partes[1]] {
            if !niveis.contains(a.evidencia) { p.append("\(a.regra): \(a.skill) não tem regra \(a.evidencia) (tem \(niveis.sorted()))") }
        } else { p.append("\(a.regra): o título \(partes[1]) não existe em \(partes[0])") }
    } else { p.append("\(a.regra): a skill \(partes[0]) não está no bundle") }
    if limiares.entrada(a.limiar) == nil { p.append("\(a.regra): o limiar \(a.limiar) não está em limiares.json") }
    if a.secoes.contains(where: { $0 < 1 || $0 > secoes }) || a.secoes != a.secoes.sorted() { p.append("\(a.regra): seções \(a.secoes)") }
    if a.explicacao.isEmpty { p.append("\(a.regra): sem explicação") }
    return p
}

/// A ordem do Algoritmo 9: severidade, primeira seção e regra.
private func emOrdem(_ achados: [AchadoDoLint]) -> Bool {
    zip(achados, achados.dropFirst()).allSatisfy { a, b in
        (a.severidade.ordem, a.primeiraSecao, a.regra) <= (b.severidade.ordem, b.primeiraSecao, b.regra)
    }
}

private final class Contagem: @unchecked Sendable {
    private let trava = NSLock()
    private var regras: [String: Int] = [:]
    private var validos = 0
    func anotar(_ achados: [AchadoDoLint], valido: Bool) {
        trava.lock()
        if valido { validos += 1 }
        for a in achados { regras[a.regra, default: 0] += 1 }
        trava.unlock()
    }
    var porRegra: [String: Int] { trava.lock(); defer { trava.unlock() }; return regras }
    var planosValidos: Int { trava.lock(); defer { trava.unlock() }; return validos }
}

/// `GeradoresDePlano` para o lint: planos musicais (quase sempre válidos) com os campos que as regras leem, e detalhes que ora pedem, ora não
/// pedem correção.
enum GeradoresDeLint {
    static let nomes = ["intro", "verso", "build", "drop", "break", "breque", "virada", "outro", "refrao", "pre_drop"]
    static let kicks = ["", PlanosDeLint.quatro, "x..x..x...x..x..", "x...x...x...x...x.x.x.x.xxxxxxxx", "x.x.x.x.xxxxxxxxx...x...x...x..."]
    static let baixos = ["", PlanosDeLint.contratempo, PlanosDeLint.quatro, "x..x..x...x..x.."]
    static let efeitos = LimitesDoPlano.efeitos

    static func plano(_ g: inout GeradorAleatorio) -> JSONValor {
        var secoes: [JSONValor] = []
        var total = 0
        // às vezes todos os builds levam o mesmo conjunto de efeitos (o L-BUILDS-IGUAIS)
        let buildsIguais = g.sorte(0.3)
        var fxDosBuilds = Set<String>()
        for _ in 0..<(1 + g.inteiro(4)) { fxDosBuilds.insert(g.escolher(efeitos)) }
        for i in 0..<(2 + g.inteiro(9)) {
            let compassos = g.escolher([4, 8, 8, 12, 16, 16, 24, 32])
            guard total + compassos <= 160 else { break }
            total += compassos
            let vocal = g.escolher(["nenhum", "normal", "normal", "loop", "stutter"])
            let harmonia = g.sorte(0.4)
            let nome = "\(g.escolher(nomes))_\(i + 1)"
            var s = ObjetoJSON([("nome", .texto(nome)), ("compassos", .inteiro(Int64(compassos))), ("vocal", .texto(vocal))])
            if vocal != "nenhum" || harmonia || g.sorte(0.3) { s["fonte"] = .texto(g.escolher(["S1", "S2", "S3", "S4", "S5"])) }
            if vocal == "loop" { s["loop_compassos"] = .inteiro(Int64(g.escolher([1, 2, 4]))) }
            if harmonia { s["harmonia_original"] = true }
            s["kick"] = .texto(g.escolher(kicks))
            if g.sorte(0.5) { s["clap"] = .texto(PlanosDeLint.palmas) }
            var baixo = ObjetoJSON([("padrao", .texto(g.escolher(baixos))), ("timbre", .texto(g.escolher(["sintetizado", "808", "808", "slap"]))),
                                    ("volume", .real(g.escolher([0.5, 1.0, 1.2, 1.45])))])
            if s["fonte"] != nil, g.sorte(0.5) { baixo["seguir_original"] = true }
            s["baixo"] = .objeto(baixo)
            var fx = Set<String>()
            for _ in 0..<g.inteiro(6) { fx.insert(g.escolher(efeitos)) }
            if buildsIguais, PapelDaSecao.de(nome) == .build { fx = fxDosBuilds }
            else if g.sorte(0.15), !fx.contains("pausa_antes_do_drop") { s["breque"] = ["tempos": 1, "cauda": true] }
            if g.sorte(0.15) { s["grave"] = ["dono": .texto(g.escolher(["kick", "808", "compartilhado"]))] }
            s["fx"] = .textos(fx.sorted())
            secoes.append(.objeto(s))
        }
        var raiz = ObjetoJSON([("bpm", .inteiro(Int64(g.escolher([100, 106, 112, 118, 124, 128, 132, 140])))), ("secoes", .lista(secoes)),
                               ("kit", .texto(g.escolher(["house", "funk"]))), ("swing", .real(g.escolher([0.0, 0.05, 0.1, 0.12, 0.2, 0.3])))])
        if g.sorte(0.3) { raiz["tom"] = ["tonica": .texto(g.escolher(["Dó", "Lá"])), "modo": .texto(g.escolher(["maior", "menor"]))] }
        return .objeto(raiz)
    }

    static func detalhes(_ g: inout GeradorAleatorio, _ analise: Analise) throws -> DetalhesDaAnalise? {
        guard g.sorte(0.7) else { return nil }
        var d = DetalhesSinteticos()
        d.margem = g.escolher([0.006, 0.04, 0.5])
        let soltos = Set((0..<7).filter { _ in g.sorte(0.3) }.map { $0 * 8 })
        d.contraste = { soltos.contains($0) ? 1.3 : 6.0 }
        let fracos = Set((0..<analise.nCompassos).filter { _ in g.sorte(0.3) })
        d.confianca = { fracos.contains($0) ? 0.2 : 1.0 }
        return try d.detalhes(para: analise)
    }

    static func flags(_ g: inout GeradorAleatorio) -> Set<FlagDoMotor.ID> {
        Set(["F-GRAVE-DUCK", "F-BREQUE-COM-CAUDA", "F-SWING-VOCAL"].filter { _ in g.sorte(0.3) })
    }
}

@Suite("Lint (Property 30)")
struct LintTests {
    @Test("toda regra cita uma skill e um título do bundle, com uma regra do mesmo nível de evidência, e limiares de limiares.json")
    func regrasReferenciadas() throws {
        let titulos = try titulosDoBundle()
        let limiares = try Limiares.doBundle()
        #expect(RegrasDoLint.todas.count == 13)
        #expect(RegrasDoLint.todas.map(\.id) == RegrasDoLint.todas.map(\.id).sorted())
        for regra in RegrasDoLint.todas {
            let niveis = titulos[regra.skill]?[regra.ancora]
            #expect(niveis != nil, "\(regra.id): \(regra.referencia) não existe")
            #expect(niveis?.contains(regra.evidencia) == true, "\(regra.id): \(regra.referencia) sem regra \(regra.evidencia)")
            for id in regra.limiares { #expect(limiares.entrada(id) != nil, "\(regra.id): \(id)") }
        }
        #expect(Set(RegrasDoLint.todas.filter(\.usaDetalhes).map(\.id)) == ["L-808-CONFIANCA", "L-TOM-SEM-MARGEM", "L-FONTE-SEM-TRAVA"])
    }

    @Test("propriedade: qualquer JSON, plano mutado ou plano gerado: total, determinístico, puro, só planos válidos, achados referenciados e em ordem")
    func propriedade30() async throws {
        let analise = try PlanosDeLint.analise()
        let limiares = try Limiares.doBundle()
        let titulos = try titulosDoBundle()
        let contagem = Contagem()
        let stems: Set<String> = ["vocals", "drums", "bass", "other"]
        await propertyCheck(count: 400, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let dados: JSONValor
            switch g.inteiro(4) {
            case 0: dados = GeradoresDePlano.jsonQualquer(&g)
            case 1: dados = GeradoresDePlano.mutar(PlanosDeLint.base, &g, vezes: 1 + g.inteiro(3))
            default: dados = GeradoresDeLint.plano(&g)
            }
            let detalhes = try GeradoresDeLint.detalhes(&g, analise)
            let flags = GeradoresDeLint.flags(&g)
            let validacao = validarPlano(dados, analise: analise, stems: stems)
            let achados = lintMusical(dados, analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares)
            #expect(lintMusical(dados, analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares) == achados)
            #expect(validarPlano(dados, analise: analise, stems: stems) == validacao)
            contagem.anotar(achados, valido: validacao.ok)
            guard validacao.ok, case .objeto(let o) = dados, case .lista(let secoes)? = o["secoes"] else {
                #expect(achados.isEmpty, "plano inválido com achados: \(achados.map(\.regra))")
                return
            }
            #expect(emOrdem(achados), "fora de ordem: \(achados.map { "\($0.severidade) \($0.primeiraSecao) \($0.regra)" })")
            for a in achados {
                let p = problemas(a, titulos, limiares, secoes: secoes.count)
                #expect(p.isEmpty, "\(p)")
            }
            if detalhes == nil {
                #expect(!achados.contains { ["L-808-CONFIANCA", "L-TOM-SEM-MARGEM", "L-FONTE-SEM-TRAVA"].contains($0.regra) })
            }
        }
        // os geradores chegam a todas as regras, e a planos válidos de sobra
        let porRegra = contagem.porRegra
        print("LINT P30: \(contagem.planosValidos) planos válidos; achados por regra: \(porRegra.sorted { $0.key < $1.key })")
        #expect(contagem.planosValidos >= 100)
        for regra in RegrasDoLint.todas { #expect((porRegra[regra.id] ?? 0) > 0, "\(regra.id) nunca disparou nos planos gerados") }
    }

    @Test("casos dourados: nos planos de 27/11 de \"Guess\" e \"Hot & Sexy\", o lint aponta pelo menos L-EMPILHAMENTO, L-KICK-808 e L-FRASE-8",
          .enabled(if: Referencias.locaisDisponiveis))
    func planosDe2711() throws {
        let limiares = try Limiares.doBundle()
        let titulos = try titulosDoBundle()
        for (musica, job) in [("guess", "5be1a1ff214444f2"), ("hot-sexy", "e1358f4eed6c4985")] {
            let analise = try Analise(json: LeitorJSON.ler(String(contentsOf: Referencias.locais.appendingPathComponent("\(musica)/analise/analise.json"),
                                                                   encoding: .utf8)))
            let arquivo = Referencias.repositorio.appendingPathComponent(".stems/gui/jobs/\(job)/plano.json")
            let plano = try LeitorJSON.ler(String(contentsOf: arquivo, encoding: .utf8))
            #expect(validarPlano(plano, analise: analise, stems: nil).ok)
            let achados = lintMusical(plano, analise: analise, detalhes: nil, stems: nil, flags: [], limiares: limiares)
            for a in achados { print("LINT 27/11 \(musica): \(a.severidade.rawValue) \(a.regra) seções \(a.secoes): \(a.explicacao)") }
            for regra in ["L-EMPILHAMENTO", "L-KICK-808", "L-FRASE-8"] {
                #expect(achados.contains { $0.regra == regra }, "\(musica): falta \(regra)")
            }
            guard case .lista(let secoes)? = plano["secoes"] else { continue }
            for a in achados { #expect(problemas(a, titulos, limiares, secoes: secoes.count).isEmpty) }
            #expect(emOrdem(achados))
            // com a F-GRAVE-DUCK, o kick e o 808 juntos deixam de ser achado
            #expect(!lintMusical(plano, analise: analise, detalhes: nil, stems: nil, flags: ["F-GRAVE-DUCK"], limiares: limiares).contains { $0.regra == "L-KICK-808" })
        }
    }
}
