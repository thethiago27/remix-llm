import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 33.1 (D22, Modelo 7, Requisitos 36.1, 36.2, 36.5 e 36.6): "perfil" e "flags" no opcoes_render.json, o catálogo de flags do motor
// (`rm_catalogo_de_flags`, ABI 4) e o render.json com o perfil, as flags efetivas e os avisos. O catálogo do motor só ganha a primeira flag
// na 34.1; até lá, os casos com flags conhecidas e com pré-requisito usam um catálogo sintético pelo `rm_diagnostico("resolver_flags")`,
// que roda a mesma resolução do render.

/// Um plano de 2 compassos com voz, kick e baixo: um render curto que passa por todas as etapas do motor.
private func planoCurto(_ musica: MusicaSinteticaDeRender) throws -> Plano {
    var secao = SecaoDoPlano(nome: "a", compassos: 2)
    secao.fonte = try #require(musica.analise.secoes.last).id
    secao.vocal = .normal
    secao.kick = "x...x...x...x..."
    secao.baixo.padrao = "x...x...x...x..."
    return Plano(bpm: 118, secoes: [secao])
}

/// O resultado de um render pelo C cru: o status, o render.json lido e a mensagem de erro.
private struct RenderCru {
    let status: RMStatus
    let json: [String: Any]
    let erro: String
}

/// Renderiza pelo `rm_renderizar`, com o opcoes_render.json escrito à mão (o `MotorNativo` só manda o que o Swift sabe montar).
private func renderizarCru(_ musica: MusicaSinteticaDeRender, _ plano: Plano, opcoes: String) throws -> RenderCru {
    let analiseJSON = EscritorJSON.escrever(musica.analise.paraDict(), indentacao: nil)
    let planoJSON = EscritorJSON.escrever(plano.paraDict(), indentacao: nil)
    let motorC = rm_motor_criar(#"{"threads": 2, "cache_compassos_mb": 64}"#)
    defer { rm_motor_destruir(motorC) }
    var render: OpaquePointer?, erro: OpaquePointer?
    let status = withExtendedLifetime(musica.stems) {
        var stems = RMStemsDoRender(vocal: musica.stems.vocal.handle, bateria: musica.stems.bateria?.handle, harmonia: musica.stems.harmonia?.handle,
                                    samples: (nil, nil, nil, nil))
        return rm_renderizar(motorC, nil, analiseJSON, planoJSON, &stems, opcoes, &render, &erro)
    }
    defer { rm_render_destruir(render) }
    let texto = render.map { String(cString: rm_render_json($0)) } ?? "{}"
    let json = try JSONDecoder().decode(JSONExato.self, from: Data(texto.utf8)).comoAny as? [String: Any] ?? [:]
    return RenderCru(status: status, json: json, erro: consumir(erro))
}

/// O catálogo sintético do `resolver_flags`: F-A e F-B valem sempre; F-C fica de fora porque falta o pré-requisito dela.
private let catalogoSintetico = #"[{"id": "F-A"}, {"id": "F-B"}, {"id": "F-C", "ignorar": "a análise não tem os detalhes"}]"#

private func resolver(_ opcoes: String) throws -> [String: Any] {
    try diagnosticar("resolver_flags", #"{"opcoes": \#(opcoes), "catalogo": \#(catalogoSintetico)}"#)
}

/// Os nomes que um item de `buses` do catálogo pode ter: os buses do render, o master e o MIDI (as flags do baixo e do tom, Componente 12).
private let busesConhecidos: Set<String> = ["baixo", "bateria", "chops", "fx", "harmonia", "sintes", "vocal", "master", "midi"]

@Suite("Perfis e flags no motor (tarefa 33.1)", .serialized)
struct FlagsDoMotorTests {
    @Test("sem perfil e sem flags, o render.json registra o perfil v1, nenhuma flag efetiva e nenhum aviso")
    func semPerfil() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let r = try renderizarCru(musica, try planoCurto(musica), opcoes: #"{"taxa": 44100}"#)
        #expect(r.status == RM_OK, Comment(rawValue: r.erro))
        #expect(r.json["perfil"] as? String == "v1")
        #expect(r.json["flags_efetivas"] as? [String] == [])
        #expect(r.json["avisos"] as? [String] == [])
    }

    @Test("o perfil v2 sem flags renderiza e registra o v2; o v1 e a lista vazia registram o v1")
    func perfisAceitos() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = try planoCurto(musica)
        for (opcoes, perfil) in [(#"{"perfil": "v2"}"#, "v2"), (#"{"perfil": "v2", "flags": []}"#, "v2"), (#"{"perfil": "v1", "flags": []}"#, "v1"),
                                 (#"{"flags": []}"#, "v1")] {
            let r = try renderizarCru(musica, plano, opcoes: opcoes)
            #expect(r.status == RM_OK, "\(opcoes): \(r.erro)")
            #expect(r.json["perfil"] as? String == perfil, "\(opcoes)")
            #expect(r.json["flags_efetivas"] as? [String] == [], "\(opcoes)")
            #expect(r.json["avisos"] as? [String] == [], "\(opcoes)")
        }
    }

    @Test("perfil fora de \"v1\" e \"v2\" é RM_ERRO_ENTRADA com a mensagem, antes de renderizar")
    func perfilRecusado() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = try planoCurto(musica)
        for valor in [#""v3""#, #""V2""#, #""""#, "2", "null", "[]"] {
            let r = try renderizarCru(musica, plano, opcoes: #"{"perfil": \#(valor)}"#)
            #expect(r.status == RM_ERRO_ENTRADA, "perfil = \(valor) passou")
            #expect(r.erro == "opcoes_render.json: 'perfil' aceita \"v1\" ou \"v2\", não \(valor).", Comment(rawValue: r.erro))
        }
    }

    @Test("\"flags\" que não é uma lista de identificadores é RM_ERRO_ENTRADA com a mensagem")
    func flagsMalFormadas() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = try planoCurto(musica)
        for valor in [#""F-GRAVE-DUCK""#, "[1]", "{}", "null", #"[["F-A"]]"#] {
            let r = try renderizarCru(musica, plano, opcoes: #"{"perfil": "v2", "flags": \#(valor)}"#)
            #expect(r.status == RM_ERRO_ENTRADA, "flags = \(valor) passou")
            #expect(r.erro == "opcoes_render.json: 'flags' precisa ser uma lista de identificadores, não \(valor).", Comment(rawValue: r.erro))
        }
    }

    @Test("flag desconhecida é RM_ERRO_ENTRADA no v2, no v1 e sem perfil: nunca é ignorada em silêncio")
    func flagDesconhecida() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = try planoCurto(musica)
        for opcoes in [#"{"perfil": "v2", "flags": ["F-NAO-EXISTE"]}"#, #"{"perfil": "v1", "flags": ["F-NAO-EXISTE"]}"#, #"{"flags": ["F-NAO-EXISTE"]}"#] {
            let r = try renderizarCru(musica, plano, opcoes: opcoes)
            #expect(r.status == RM_ERRO_ENTRADA, "\(opcoes) passou")
            #expect(r.erro == "Flag desconhecida: F-NAO-EXISTE.", Comment(rawValue: r.erro))
        }
    }

    @Test("catálogo sintético: no v2 as flags efetivas saem na ordem do catálogo e sem repetição; no v1 e sem perfil, nenhuma")
    func resolverEfetivas() throws {
        let v2 = try resolver(#"{"perfil": "v2", "flags": ["F-B", "F-A", "F-B"]}"#)
        #expect(v2["perfil"] as? String == "v2")
        #expect(v2["flags_efetivas"] as? [String] == ["F-A", "F-B"])
        #expect(v2["avisos"] as? [String] == [])
        for opcoes in [#"{"perfil": "v1", "flags": ["F-A", "F-C"]}"#, #"{"flags": ["F-A"]}"#, "{}"] {
            let v1 = try resolver(opcoes)
            #expect(v1["perfil"] as? String == "v1", "\(opcoes)")
            #expect(v1["flags_efetivas"] as? [String] == [], "\(opcoes)")
            #expect(v1["avisos"] as? [String] == [], "\(opcoes): o v1 não liga nenhuma flag, então não tem pré-requisito a avisar")
        }
    }

    @Test("catálogo sintético: no v2, a flag sem o pré-requisito fica fora das efetivas, com o aviso \"Flag <id> ignorada: <motivo>.\"")
    func resolverPreRequisito() throws {
        let r = try resolver(#"{"perfil": "v2", "flags": ["F-C", "F-A"]}"#)
        #expect(r["flags_efetivas"] as? [String] == ["F-A"])
        #expect(r["avisos"] as? [String] == ["Flag F-C ignorada: a análise não tem os detalhes."])
    }

    @Test("catálogo sintético: a flag desconhecida também é RM_ERRO_ENTRADA, nos dois perfis")
    func resolverDesconhecida() {
        for perfil in ["v1", "v2"] {
            var erro: OpaquePointer?
            let status = rm_diagnostico_para_teste("resolver_flags",
                                                   #"{"opcoes": {"perfil": "\#(perfil)", "flags": ["F-A", "F-Z"]}, "catalogo": \#(catalogoSintetico)}"#, &erro)
            #expect(status == Int32(RM_ERRO_ENTRADA.rawValue), "perfil \(perfil)")
            #expect(consumir(erro) == "Flag desconhecida: F-Z.", "perfil \(perfil)")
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

    @Test("a ABI está na versão 4: o catálogo de flags e o perfil, as flags efetivas e os avisos no render.json")
    func versaoDaABI() {
        #expect(rm_versao_abi() == 4)
    }
}
