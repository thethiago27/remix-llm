import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 33.5 (Modelo 9, Requisitos 37.1 e 37.5), com o formato 2 como padrão (R9): o motor aceita "formato" só como o inteiro 2 e, para cada
// flag do catálogo que não está ligada, avisa os campos do formato 2 que ela honraria e que o plano traz: "Campos do formato 2 ignorados sem a
// flag <id>: secoes[<i>].<campo>, …." (um aviso por flag, na ordem do catálogo). O catálogo do motor nasce vazio; os campos de verdade entram
// com as flags (`grave` na 34.1, `breque` na 34.12). Até lá, o aviso é testado num catálogo sintético pelo `rm_diagnostico("resolver_flags")`,
// que roda a mesma função do render. Que o plano formato 2 sem flags dá o render de antes da Q2 é a Propriedade 27.

/// F-A honra `grave`; F-B honra `breque` e `pausa`; F-C não declara campo.
private let catalogoComCampos = #"[{"id": "F-A", "campos": ["grave"]}, {"id": "F-B", "campos": ["breque", "pausa"]}, {"id": "F-C"}]"#

/// Seção 0 sem campo; a 1 com `grave` e `breque` nulo (nulo é como ausente); a 2 com `breque` e `grave`; a 3 com `pausa`.
private let planoComCampos = #"""
{"formato": 2, "secoes": [{"nome": "a"}, {"nome": "b", "grave": {"dono": "808"}, "breque": null},
 {"nome": "c", "breque": {"tempos": 2, "cauda": true}, "grave": {"dono": "kick"}}, {"nome": "d", "pausa": true}]}
"""#

private func avisos(flags: String) throws -> [String] {
    let r = try diagnosticar("resolver_flags", #"{"opcoes": {"flags": \#(flags)}, "catalogo": \#(catalogoComCampos), "plano": \#(planoComCampos)}"#)
    return try #require(r["avisos"] as? [String])
}

@Suite("Formato 2 no motor (tarefa 33.5)", .serialized)
struct Formato2MotorTests {
    @Test("catálogo sintético: os campos do formato 2 de cada flag desligada viram um aviso com os caminhos; ligar a flag tira o aviso dela")
    func avisosDosCampos() throws {
        #expect(try avisos(flags: "[]") == [
            "Campos do formato 2 ignorados sem a flag F-A: secoes[1].grave, secoes[2].grave.",
            "Campos do formato 2 ignorados sem a flag F-B: secoes[2].breque, secoes[3].pausa.",
        ])
        #expect(try avisos(flags: #"["F-A"]"#) == ["Campos do formato 2 ignorados sem a flag F-B: secoes[2].breque, secoes[3].pausa."])
        #expect(try avisos(flags: #"["F-B", "F-A", "F-C"]"#) == [])
        // sem "plano", o diagnóstico só resolve as flags, como antes
        let semPlano = try diagnosticar("resolver_flags", #"{"opcoes": {"flags": []}, "catalogo": \#(catalogoComCampos)}"#)
        #expect(semPlano["avisos"] as? [String] == [])
    }
}
