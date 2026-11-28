import Foundation
@testable import RemixCore

/// As análises e os conjuntos de stems usados pelas fixtures de planejamento da tarefa 2.8.
enum AnalisesDeReferencia {
    static func carregar(_ nome: String) throws -> Analise {
        switch nome {
        case "sintetica": return try Analise(json: LeitorJSON.ler(Referencias.texto("analise/sintetica-completa/analise.json")))
        case "demo": return try Analise(json: LeitorJSON.ler(Referencias.texto("planejamento/analise_demo.json")))
        default: throw ErroDeModelo("análise de referência desconhecida: \(nome)")
        }
    }

    /// `STEMS_COMBINACOES` da captura: nome → conjunto (`nil` = não informado).
    static let stems: [String: Set<String>?] = [
        "todos": ["bass", "drums", "other", "vocals"], "so_voz": ["vocals"], "voz_e_other": ["other", "vocals"],
        "voz_e_instrumental": ["instrumental", "vocals"], "voz_e_harmonia": ["harmonia", "vocals"], "nenhum_informado": .none,
    ]
    static let nomesDosStems = ["todos", "so_voz", "voz_e_other", "voz_e_instrumental", "voz_e_harmonia", "nenhum_informado"]

    static func conjunto(_ nome: String) throws -> Set<String>? {
        guard let valor = stems[nome] else { throw ErroDeModelo("combinação de stems desconhecida: \(nome)") }
        return valor
    }
}

extension JSONValor {
    var objeto: ObjetoJSON? { if case .objeto(let o) = self { o } else { nil } }
    var lista: [JSONValor]? { if case .lista(let l) = self { l } else { nil } }
    var texto: String? { if case .texto(let t) = self { t } else { nil } }
    var inteiro: Int? { if case .inteiro(let i) = self { Int(i) } else { nil } }
    subscript(chave: String) -> JSONValor? { objeto?[chave] }
}
