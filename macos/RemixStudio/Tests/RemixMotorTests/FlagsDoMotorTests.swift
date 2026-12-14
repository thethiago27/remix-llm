import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 33.1 (D22, Modelo 7, Requisitos 36.5 e 36.6): "flags" no opcoes_render.json, o catálogo de flags do motor (`rm_catalogo_de_flags`)
// e o render.json com as flags efetivas e os avisos. Desde a R9 (decisão do usuário em 01/12/2026) o motor tem um perfil só: o perfil v1
// saiu, "perfil" no opcoes_render.json é erro e o render.json não traz mais "perfil" (ABI 5). O catálogo do motor só ganha a primeira flag
// na 34.1; até lá, os casos com flags conhecidas e com pré-requisito usam um catálogo sintético pelo `rm_diagnostico("resolver_flags")`,
// que roda a mesma resolução do render.

/// O catálogo sintético do `resolver_flags`: F-A e F-B valem sempre; F-C fica de fora porque falta o pré-requisito dela.
private let catalogoSintetico = #"[{"id": "F-A"}, {"id": "F-B"}, {"id": "F-C", "ignorar": "a análise não tem os detalhes"}]"#

private func resolver(_ opcoes: String) throws -> [String: Any] {
    try diagnosticar("resolver_flags", #"{"opcoes": \#(opcoes), "catalogo": \#(catalogoSintetico)}"#)
}

/// Os nomes que um item de `buses` do catálogo pode ter: os buses do render, o master e o MIDI (as flags do baixo e do tom, Componente 12).
private let busesConhecidos: Set<String> = ["baixo", "bateria", "chops", "fx", "harmonia", "sintes", "vocal", "master", "midi"]

@Suite("Flags no motor (tarefa 33.1, perfil único desde a R9)", .serialized)
struct FlagsDoMotorTests {
    @Test("catálogo sintético: as flags pedidas valem, na ordem do catálogo e sem repetição; sem flags, nenhuma")
    func resolverEfetivas() throws {
        let r = try resolver(#"{"flags": ["F-B", "F-A", "F-B"]}"#)
        #expect(r["perfil"] == nil)
        #expect(r["flags_efetivas"] as? [String] == ["F-A", "F-B"])
        #expect(r["avisos"] as? [String] == [])
        for opcoes in [#"{"flags": []}"#, "{}"] {
            let semFlags = try resolver(opcoes)
            #expect(semFlags["flags_efetivas"] as? [String] == [], "\(opcoes)")
            #expect(semFlags["avisos"] as? [String] == [], "\(opcoes)")
        }
    }

    @Test("catálogo sintético: a flag sem o pré-requisito fica fora das efetivas, com o aviso \"Flag <id> ignorada: <motivo>.\"")
    func resolverPreRequisito() throws {
        let r = try resolver(#"{"flags": ["F-C", "F-A"]}"#)
        #expect(r["flags_efetivas"] as? [String] == ["F-A"])
        #expect(r["avisos"] as? [String] == ["Flag F-C ignorada: a análise não tem os detalhes."])
    }

    @Test("catálogo sintético: a flag desconhecida também é RM_ERRO_ENTRADA, e \"perfil\" também")
    func resolverDesconhecida() {
        for (opcoes, mensagem) in [(#"{"flags": ["F-A", "F-Z"]}"#, "Flag desconhecida: F-Z."),
                                   (#"{"perfil": "v1", "flags": ["F-A"]}"#, "opcoes_render.json: 'perfil' saiu; o motor tem um perfil só, e as correções vão em 'flags'.")] {
            var erro: OpaquePointer?
            let status = rm_diagnostico_para_teste("resolver_flags", #"{"opcoes": \#(opcoes), "catalogo": \#(catalogoSintetico)}"#, &erro)
            #expect(status == Int32(RM_ERRO_ENTRADA.rawValue), "\(opcoes)")
            #expect(consumir(erro) == mensagem, "\(opcoes)")
        }
    }

    @Test("rm_catalogo_de_flags devolve o catálogo do motor: ids únicos, sintomas de 1 a 6, buses conhecidos com o master e estado válido")
    func catalogoDoMotor() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        let status = rm_catalogo_de_flags(&texto, &erro)
        let mensagem = consumir(erro)
        #expect(status == RM_OK, Comment(rawValue: mensagem))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        let flags = try #require(json?["flags"] as? [Any], "o catálogo precisa de uma lista \"flags\"")
        var ids: Set<String> = []
        for item in flags {
            let flag = try #require(item as? [String: Any])
            let id = try #require(flag["id"] as? String)
            #expect(id.hasPrefix("F-") && ids.insert(id).inserted, "id repetido ou fora do padrão: \(id)")
            let sintomas = try #require(flag["sintomas"] as? [Int], "\(id): sintomas")
            #expect(!sintomas.isEmpty && sintomas.allSatisfy { (1...6).contains($0) }, "\(id): sintomas \(sintomas)")
            let buses = Set(try #require(flag["buses"] as? [String], "\(id): buses"))
            #expect(buses.isSubset(of: busesConhecidos) && buses.contains("master"), "\(id): buses \(buses)")
            #expect(flag["altera_analise"] is Bool, "\(id): altera_analise")
            #expect(["experimental", "aprovada", "padrao_do_v2"].contains(flag["estado"] as? String ?? ""), "\(id): estado")
        }
        print("CATÁLOGO DE FLAGS: \(flags.count) flag(s): \(ids.sorted())")

        #expect(rm_catalogo_de_flags(nil, &erro) == RM_ERRO_ENTRADA)
        #expect(consumir(erro) == "rm_catalogo_de_flags: argumento ausente.")
    }

    @Test("a ABI está na versão 6: o catálogo de flags, o render.json com as flags efetivas e os avisos, sem \"perfil\", e o rm_exportar_midi com as flags e os detalhes")
    func versaoDaABI() {
        #expect(rm_versao_abi() == 7)
    }
}
