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

@Suite("Lint (Property 30)")
struct LintTests {
    @Test("toda regra cita uma skill e um título do bundle, com uma regra do mesmo nível de evidência, e limiares de limiares.json")
    func regrasReferenciadas() throws {
        let titulos = try titulosDoBundle()
        let limiares = try Limiares.doBundle()
        #expect(RegrasDoLint.todas.count == 16)
        #expect(RegrasDoLint.todas.map(\.id) == RegrasDoLint.todas.map(\.id).sorted())
        for regra in RegrasDoLint.todas {
            let niveis = titulos[regra.skill]?[regra.ancora]
            #expect(niveis != nil, "\(regra.id): \(regra.referencia) não existe")
            #expect(niveis?.contains(regra.evidencia) == true, "\(regra.id): \(regra.referencia) sem regra \(regra.evidencia)")
            for id in regra.limiares { #expect(limiares.entrada(id) != nil, "\(regra.id): \(id)") }
        }
        #expect(Set(RegrasDoLint.todas.filter(\.usaDetalhes).map(\.id)) == ["L-TOM-SEM-MARGEM", "L-FONTE-SEM-TRAVA"])
    }

    /// Um break cantado e um build da `fonte` sem voz, com `harmonia_original` e o que `mudar` puser por cima.
    private func achadosDaVozNaHarmonia(fonte: String = "S2", harmonia: Bool = true, vocal: String = "nenhum",
                                        mudar: (inout ObjetoJSON) -> Void = { _ in }) throws -> [AchadoDoLint] {
        let analise = try Analise(json: [
            "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": .lista((0...12).map { .real(Double($0) * 2) }),
            "secoes": [
                ["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.5, "vocal": 0.25],
                ["id": "S2", "rotulo": "b", "compasso_inicio": 4, "compassos": 8, "energia": 0.5, "vocal": 1.0],
            ],
            "duracao": 24.0, "notas_baixo": .lista((0..<12).map { _ in 0 }), "acordes": .lista((0..<12).map { _ in [0, "maior"] }),
        ])
        var build = ObjetoJSON([("nome", "build_2"), ("compassos", 8), ("fonte", .texto(fonte)), ("vocal", .texto(vocal)),
                                ("harmonia_original", .booleano(harmonia))])
        mudar(&build)
        let plano: JSONValor = ["bpm": 120.0, "secoes": [["nome": "break_2", "compassos": 8, "fonte": "S2", "vocal": "normal"], .objeto(build)]]
        let flags: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDosSons, "F-BATERIA-PECAS"]
        #expect(validarPlano(plano, analise: analise, stems: nil, flags: flags).erros == [])
        return lintMusical(plano, analise: analise, detalhes: nil, stems: nil, flags: flags, limiares: try Limiares.doBundle())
            .filter { $0.regra == "L-VOZ-NA-HARMONIA" }
    }

    @Test("L-VOZ-NA-HARMONIA avisa quando a harmonia de um trecho cantado toca sozinha, e indica a fonte com pouca voz")
    func vozNaHarmoniaExposta() throws {
        let achados = try achadosDaVozNaHarmonia()
        #expect(achados.count == 1)
        let achado = try #require(achados.first)
        #expect(achado.severidade == .aviso && achado.secoes == [2] && achado.limiar == "L-VOZ-NA-HARMONIA-FRAC")
        #expect(achado.explicacao.contains("build_2") && achado.explicacao.contains("trecho cantado (S2)"))
        #expect(achado.explicacao.contains("fonte com pouca voz (S1)"))
    }

    @Test("L-VOZ-NA-HARMONIA não avisa com pouca voz na fonte, com a voz tocando, sem a harmonia ou com outra camada por cima")
    func vozNaHarmoniaCoberta() throws {
        #expect(try achadosDaVozNaHarmonia(fonte: "S1").isEmpty)
        #expect(try achadosDaVozNaHarmonia(vocal: "normal").isEmpty)
        #expect(try achadosDaVozNaHarmonia(harmonia: false) { $0["bateria_original"] = true }.isEmpty)
        #expect(try achadosDaVozNaHarmonia { $0["bateria_original"] = true }.isEmpty)
        #expect(try achadosDaVozNaHarmonia { $0["bateria_pecas"] = ["snare"] }.isEmpty)
        #expect(try achadosDaVozNaHarmonia { $0["loops"] = [["id": "loop:teste/subida", "papel": "bateria"]] }.isEmpty)
    }
}
