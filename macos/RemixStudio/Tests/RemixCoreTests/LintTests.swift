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
        #expect(RegrasDoLint.todas.count == 19)
        #expect(RegrasDoLint.todas.map(\.id) == RegrasDoLint.todas.map(\.id).sorted())
        for regra in RegrasDoLint.todas {
            let niveis = titulos[regra.skill]?[regra.ancora]
            #expect(niveis != nil, "\(regra.id): \(regra.referencia) não existe")
            #expect(niveis?.contains(regra.evidencia) == true, "\(regra.id): \(regra.referencia) sem regra \(regra.evidencia)")
            for id in regra.limiares { #expect(limiares.entrada(id) != nil, "\(regra.id): \(id)") }
        }
        #expect(Set(RegrasDoLint.todas.filter(\.usaDetalhes).map(\.id)) == ["L-808-CONFIANCA", "L-TOM-SEM-MARGEM", "L-FONTE-SEM-TRAVA"])
    }
}
