import Foundation

/// O JSON Schema do plano (o `input_schema` da ferramenta que o LLM é obrigado a chamar), especializado para uma música. O modelo base é o
/// `SCHEMA_PLANO` do Python, copiado para `Recursos/Prompts/schema_plano.json`.
public enum SchemaDoPlano {
    public static let base: JSONValor = {
        do { return try LeitorJSON.ler(Prompts.texto("schema_plano", extensao: "json")) } catch {
            preconditionFailure("Recursos/Prompts/schema_plano.json inválido: \(error)")
        }
    }()
}

/// `schema_para_analise`: o schema com os limites exatos de BPM (0,8× e 1,25× o da música, com `round(x, 1)` do Python), os ids das seções como `enum` de
/// `fonte` (da seção e dos chops) e, conforme os stems, `bateria_original` e `harmonia_original` restritos a `false`. Com `stems == nil` nada é restringido.
public func schemaParaAnalise(_ analise: Analise, stems: Set<String>?) -> JSONValor {
    var schema = SchemaDoPlano.base
    let razao = LimitesDoPlano.razaoDoBPM
    schema = schema.atualizando(["properties", "bpm"]) {
        $0.comChave("minimum", .real(arredondarPython(analise.bpm * razao.minimo, casas: 1)))
            .comChave("maximum", .real(arredondarPython(analise.bpm * razao.maximo, casas: 1)))
    }
    let idsDeFonte = JSONValor.textos([""] + analise.secoes.map(\.id))
    let secao = ["properties", "secoes", "items", "properties"]
    schema = schema.atualizando(secao + ["fonte"]) { $0.comChave("enum", idsDeFonte) }
    schema = schema.atualizando(secao + ["chops", "properties", "fonte"]) { $0.comChave("enum", idsDeFonte) }
    if let stems {
        if !stems.contains("drums") { schema = schema.atualizando(secao + ["bateria_original"]) { $0.comChave("enum", [false]) } }
        if LimitesDoPlano.stemsDeHarmonia.isDisjoint(with: stems) { schema = schema.atualizando(secao + ["harmonia_original"]) { $0.comChave("enum", [false]) } }
    }
    return schema
}
