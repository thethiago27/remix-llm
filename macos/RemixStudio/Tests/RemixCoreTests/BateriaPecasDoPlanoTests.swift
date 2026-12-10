import Foundation
import Testing
@testable import RemixCore

// Frente 3C: validação, serialização e schema de `secoes[].bateria_pecas` (F-BATERIA-PECAS).

private func analiseDeTeste() throws -> Analise {
    try Analise(json: [
        "bpm": 128.0,
        "tonalidade": ["tonica": 0, "modo": "maior"],
        "inicios_compasso": [0.0, 1.875, 3.75, 5.625, 7.5],
        "secoes": [[
            "id": "S1", "rotulo": "refrao", "compasso_inicio": 0, "compassos": 4, "energia": 0.9, "vocal": 0.8,
        ]],
        "duracao": 7.5,
        "notas_baixo": [0, 0, 0, 0],
        "acordes": [[0, "maior"], [0, "maior"], [0, "maior"], [0, "maior"]],
    ])
}

private func planoComBateriaPecas(_ valor: JSONValor, fonte: String = "S1", bateriaOriginal: Bool = false) -> JSONValor {
    [
        "bpm": 128.0,
        "kit": "house",
        "secoes": [[
            "nome": "drop_1",
            "compassos": 4,
            "fonte": .texto(fonte),
            "vocal": "normal",
            "bateria_original": .booleano(bateriaOriginal),
            "harmonia_original": false,
            "kick": "",
            "clap": "",
            "hat": "",
            "perc": "",
            "baixo": ["padrao": "", "graus": [1]],
            "sintes": [],
            "fx": [],
            "bateria_pecas": valor,
        ]],
    ]
}

@Suite("bateria_pecas no plano, validação e schema (F-BATERIA-PECAS)")
struct BateriaPecasDoPlanoTests {
    @Test("o catálogo registra bateria_pecas na seção ligado à F-BATERIA-PECAS e o Plano preserva ida e volta")
    func catalogoERoundTrip() throws {
        let campo = try #require(CampoDoFormato2.catalogo.first { $0.nome == "bateria_pecas" })
        #expect(campo.flag == "F-BATERIA-PECAS" && campo.nivel == .secao)
        let bruto = planoComBateriaPecas(["snare", "cymbals"])
        let plano = try Plano(json: bruto)
        #expect(plano.secoes[0].camposDoFormato2["bateria_pecas"] == .lista([.texto("snare"), .texto("cymbals")]))
        let escrito = plano.paraDict()
        #expect(try Plano(json: escrito) == plano)
    }

    @Test("validarPlano aceita peças válidas mesmo sem sub-stems físicos, exige fonte, avisa sobre bateria_original e recusa listas inválidas")
    func validacao() throws {
        let analise = try analiseDeTeste()
        let stemsSemSub: Set<String> = ["vocals", "drums", "bass", "other"]

        // Válido mesmo sem drums_* em stems (portabilidade do plano) e conta como base para o vocal
        let ok = validarPlano(planoComBateriaPecas(["snare", "cymbals"]), analise: analise, stems: stemsSemSub, flags: ["F-BATERIA-PECAS"])
        #expect(ok.ok && ok.avisos.isEmpty, "erros=\(ok.erros) avisos=\(ok.avisos)")

        // Com bateria_original: true junto, emite aviso informando que bateria_pecas prevalece
        let comOriginal = validarPlano(planoComBateriaPecas(["cymbals"], bateriaOriginal: true), analise: analise, stems: stemsSemSub, flags: ["F-BATERIA-PECAS"])
        #expect(comOriginal.ok)
        #expect(comOriginal.avisos.contains { $0.contains("bateria_pecas prevalece sobre bateria_original") }, "\(comOriginal.avisos)")

        // Sem fonte: erro
        let semFonte = validarPlano(planoComBateriaPecas(["kick"], fonte: ""), analise: analise, stems: stemsSemSub, flags: ["F-BATERIA-PECAS"])
        #expect(!semFonte.ok)
        #expect(semFonte.erros.contains { $0.contains("bateria_pecas precisa de uma 'fonte'") }, "\(semFonte.erros)")

        // Valores inválidos: vazio, duplicado, peça desconhecida, não-lista
        for invalido: JSONValor in [[], ["kick", "kick"], ["hihat"], "cymbals", ["snare", 1]] {
            let r = validarPlano(planoComBateriaPecas(invalido), analise: analise, stems: stemsSemSub, flags: ["F-BATERIA-PECAS"])
            #expect(!r.ok, "aceitou \(invalido)")
            #expect(r.erros.contains { $0.contains("bateria_pecas deve ser uma lista não vazia") }, "\(invalido): \(r.erros)")
        }
    }

    @Test("obter_schema_plano só expõe bateria_pecas quando F-BATERIA-PECAS está ativa E os 4 sub-stems drums_* existem em stems")
    func schemaCondicional() throws {
        let analise = try analiseDeTeste()
        let semSub: Set<String> = ["vocals", "drums", "bass", "other"]
        let parcial: Set<String> = ["vocals", "drums", "drums_kick", "drums_snare"]
        let completos = semSub.union(Stems.subStemsDeBateriaDisponiveis)

        func propBateriaPecas(stems: Set<String>?, flags: Set<FlagDoMotor.ID>) -> JSONValor? {
            let s = SchemaDoFormato2.para(analise, stems: stems, flags: flags)
            return s.objeto?["properties"]?.objeto?["secoes"]?.objeto?["items"]?.objeto?["properties"]?.objeto?["bateria_pecas"]
        }

        #expect(propBateriaPecas(stems: completos, flags: []) == nil)
        #expect(propBateriaPecas(stems: nil, flags: ["F-BATERIA-PECAS"]) == nil)
        #expect(propBateriaPecas(stems: semSub, flags: ["F-BATERIA-PECAS"]) == nil)
        #expect(propBateriaPecas(stems: parcial, flags: ["F-BATERIA-PECAS"]) == nil)

        let exposto = try #require(propBateriaPecas(stems: completos, flags: ["F-BATERIA-PECAS"]))
        #expect(exposto.objeto?["items"]?.objeto?["enum"]?.lista?.compactMap(\.texto) == ["kick", "snare", "toms", "cymbals"])
    }
}
