import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefas 10.7, 10.8 e 10.11 — Property 11: schema dinâmico, resumo da análise, pedido, prompts e coerência entre schema e validação.

/// Validador mínimo de JSON Schema (apenas nos testes) cobrindo todas as palavras-chave usadas por `schema_plano.json`:
/// `type`, `required`, `additionalProperties`, `properties`, `items`, `minItems`, `maxItems`, `minLength`, `minimum`, `maximum`, `enum`, `pattern`.
private enum ValidadorDeSchemaJSON {
    static func validar(_ valor: JSONValor, contra schema: JSONValor, caminho: String = "$") -> [String] {
        guard case .objeto(let regras) = schema else { return ["\(caminho): schema precisa ser um objeto"] }
        var erros: [String] = []

        if case .texto(let tipo)? = regras["type"] {
            if !correspondeAoTipo(valor, tipo) {
                erros.append("\(caminho): esperado tipo '\(tipo)', recebido \(reprDoValor(valor))")
                return erros
            }
        }

        if case .lista(let opcoes)? = regras["enum"] {
            if !opcoes.contains(where: { iguaisNoSchema($0, valor) }) {
                erros.append("\(caminho): valor \(reprDoValor(valor)) fora do enum \(reprDoValor(.lista(opcoes)))")
            }
        }

        if let numero = valor.numeroFinitoParaSchema {
            if let minimo = regras["minimum"]?.numeroFinitoParaSchema, numero < minimo {
                erros.append("\(caminho): \(numero) < minimum \(minimo)")
            }
            if let maximo = regras["maximum"]?.numeroFinitoParaSchema, numero > maximo {
                erros.append("\(caminho): \(numero) > maximum \(maximo)")
            }
        }

        if case .texto(let texto) = valor {
            if let minLen = regras["minLength"]?.inteiro, texto.unicodeScalars.count < minLen {
                erros.append("\(caminho): comprimento \(texto.unicodeScalars.count) < minLength \(minLen)")
            }
            if case .texto(let padrao)? = regras["pattern"] {
                if !casaExpressao(texto, padrao: padrao) {
                    erros.append("\(caminho): '\(texto)' não casa com pattern '\(padrao)'")
                }
            }
        }

        if case .lista(let itens) = valor {
            if let minItens = regras["minItems"]?.inteiro, itens.count < minItens {
                erros.append("\(caminho): \(itens.count) itens < minItems \(minItens)")
            }
            if let maxItens = regras["maxItems"]?.inteiro, itens.count > maxItens {
                erros.append("\(caminho): \(itens.count) itens > maxItems \(maxItens)")
            }
            if let schemaItem = regras["items"] {
                for (i, item) in itens.enumerated() {
                    erros += validar(item, contra: schemaItem, caminho: "\(caminho)[\(i)]")
                }
            }
        }

        if case .objeto(let obj) = valor {
            if case .lista(let obrigatorias)? = regras["required"] {
                for req in obrigatorias {
                    if case .texto(let chave) = req, obj[chave] == nil {
                        erros.append("\(caminho): falta propriedade obrigatória '\(chave)'")
                    }
                }
            }
            let props = regras["properties"]?.objeto
            let adicional = regras["additionalProperties"]
            for (chave, val) in obj.pares {
                if let subSchema = props?[chave] {
                    erros += validar(val, contra: subSchema, caminho: "\(caminho).\(chave)")
                } else if case .booleano(false)? = adicional {
                    erros.append("\(caminho): propriedade adicional não permitida '\(chave)'")
                } else if case .objeto? = adicional {
                    erros += validar(val, contra: adicional!, caminho: "\(caminho).\(chave)")
                }
            }
        }

        return erros
    }

    private static func correspondeAoTipo(_ valor: JSONValor, _ tipo: String) -> Bool {
        switch tipo {
        case "object": if case .objeto = valor { return true }
        case "array": if case .lista = valor { return true }
        case "string": if case .texto = valor { return true }
        case "boolean": if case .booleano = valor { return true }
        case "null": if case .nulo = valor { return true }
        case "integer":
            switch valor {
            case .inteiro, .inteiroGrande: return true
            default: return false
            }
        case "number":
            switch valor {
            case .inteiro, .inteiroGrande: return true
            case .real(let x): return x.isFinite
            default: return false
            }
        default: break
        }
        return false
    }

    private static func iguaisNoSchema(_ a: JSONValor, _ b: JSONValor) -> Bool {
        if a == b { return true }
        if let na = a.numeroFinitoParaSchema, let nb = b.numeroFinitoParaSchema { return na == nb }
        return false
    }

    private static func casaExpressao(_ texto: String, padrao: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: padrao) else { return false }
        let faixa = NSRange(texto.startIndex..<texto.endIndex, in: texto)
        return regex.firstMatch(in: texto, range: faixa) != nil
    }
}

private extension JSONValor {
    var numeroFinitoParaSchema: Double? {
        switch self {
        case .inteiro(let i): Double(i)
        case .inteiroGrande(let t): Double(t)
        case .real(let x) where x.isFinite: x
        default: nil
        }
    }
}

private func gerarAnaliseAleatoria(_ g: inout GeradorAleatorio) -> Analise {
    let bpm = 75.0 + Double(g.inteiro(1101)) / 10.0
    let tom = Tonalidade(tonica: g.inteiro(12), modo: g.escolher(Modo.allCases))
    let nSecoes = 1 + g.inteiro(12)
    let rotulos = ["A", "B", "C", "D"]
    var secoes: [Secao] = []
    var cursor = 0
    for i in 0..<nSecoes {
        let compassos = 1 + g.inteiro(16)
        secoes.append(Secao(id: "S\(i + 1)", rotulo: g.escolher(rotulos), compassoInicio: cursor, compassos: compassos,
                            energia: Double(g.inteiro(101)) / 100.0, vocal: Double(g.inteiro(101)) / 100.0))
        cursor += compassos
    }
    let inicios = (0...cursor).map { Double($0) * (240.0 / bpm) }
    let notasBaixo = g.sorte(0.3) ? [] : (0..<cursor).map { _ in g.inteiro(13) - 1 }
    let qualidades: [QualidadeDoAcorde] = [.maior, .menor, .cinco]
    let acordes = g.sorte(0.3) ? [] : (0..<cursor).map { _ -> Acorde in
        let t = g.inteiro(13) - 1
        return t < 0 ? Acorde(tonica: -1, qualidade: .indefinida) : Acorde(tonica: t, qualidade: g.escolher(qualidades))
    }
    return Analise(bpm: bpm, tonalidade: tom, iniciosCompasso: inicios, secoes: secoes, duracao: inicios.last ?? 0, notasBaixo: notasBaixo, acordes: acordes)
}

@Suite("Schema, resumo, prompts e stems (Property 11)")
struct SchemaTests {
    @Test("propriedade (Property 11): coerência entre restrições de stems no schema e validarPlano, e todo plano das regras passa no schema")
    func propriedadeSchemaEStems() async throws {
        let universoStems = ["vocals", "drums", "bass", "other", "harmonia", "instrumental"]
        await propertyCheck(count: 150, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let analise = gerarAnaliseAleatoria(&g)
            let stems: Set<String>? = g.sorte(0.15) ? nil : Set(universoStems.filter { _ in g.sorte(0.45) })
            let schema = schemaParaAnalise(analise, stems: stems)
            let propsSecao = try #require(schema["properties"]?["secoes"]?["items"]?["properties"]?.objeto)

            // 1. Limites de BPM, enum de fonte e restrições de bateria_original / harmonia_original
            #expect(schema["properties"]?["bpm"]?["minimum"] == .real(arredondarEmCasas(analise.bpm * 0.8, casas: 1)))
            #expect(schema["properties"]?["bpm"]?["maximum"] == .real(arredondarEmCasas(analise.bpm * 1.25, casas: 1)))
            let idsEsperados = JSONValor.textos([""] + analise.secoes.map(\.id))
            #expect(propsSecao["fonte"]?["enum"] == idsEsperados)
            #expect(propsSecao["chops"]?["properties"]?["fonte"]?["enum"] == idsEsperados)

            let bateriaRestrita = propsSecao["bateria_original"]?["enum"] == .lista([.booleano(false)])
            let harmoniaRestrita = propsSecao["harmonia_original"]?["enum"] == .lista([.booleano(false)])
            #expect(bateriaRestrita == (stems != nil && !stems!.contains("drums")))
            #expect(harmoniaRestrita == (stems != nil && LimitesDoPlano.stemsDeHarmonia.isDisjoint(with: stems!)))

            // 2. Coerência entre schema e validarPlano para bateria_original e harmonia_original
            let planoComBateria: JSONValor = [
                "justificativa": "teste",
                "bpm": .real(arredondarEmCasas(analise.bpm, casas: 1)),
                "secoes": [[
                    "nome": "drop", "compassos": 8, "fonte": .texto(analise.secoes[0].id),
                    "vocal": "normal", "bateria_original": true, "kick": "x...x...x...x...",
                ]],
            ]
            let schemaAceitaBateria = ValidadorDeSchemaJSON.validar(planoComBateria, contra: schema).isEmpty
            let validadorAceitaBateria = validarPlano(planoComBateria, analise: analise, stems: stems).ok
            #expect(schemaAceitaBateria == !bateriaRestrita)
            #expect(validadorAceitaBateria == !bateriaRestrita)

            let planoComHarmonia: JSONValor = [
                "justificativa": "teste",
                "bpm": .real(arredondarEmCasas(analise.bpm, casas: 1)),
                "secoes": [[
                    "nome": "drop", "compassos": 8, "fonte": .texto(analise.secoes[0].id),
                    "vocal": "normal", "harmonia_original": true, "kick": "x...x...x...x...",
                ]],
            ]
            let schemaAceitaHarmonia = ValidadorDeSchemaJSON.validar(planoComHarmonia, contra: schema).isEmpty
            let validadorAceitaHarmonia = validarPlano(planoComHarmonia, analise: analise, stems: stems).ok
            #expect(schemaAceitaHarmonia == !harmoniaRestrita)
            #expect(validadorAceitaHarmonia == !harmoniaRestrita)

            // 3. Todo plano gerado por PlanejadorPorRegras passa no validador mínimo de JSON Schema
            let bpmAlvo = 60.0 + Double(g.inteiro(1401)) / 10.0
            for estilo in EstiloDeRegras.allCases {
                let gerado = PlanejadorPorRegras(bpmAlvo: bpmAlvo, estilo: estilo).planejar(analise, stems: stems)
                let errosSchema = ValidadorDeSchemaJSON.validar(gerado, contra: schema)
                #expect(errosSchema.isEmpty, "estilo=\(estilo.rawValue) errosSchema=\(errosSchema)")
            }
        }
    }
}
