import Foundation
import Testing

/// Um pacote `sat-bnns-v3` sintético: o modelo com estado dos testes em cada perfil, com os metadados que tools/treino-bnns/exportar.py grava.
enum PacoteDaSaturacaoV3 {
    static let completo: [String: [String: String]?] = ["calor": metadados("calor"), "fita": metadados("fita"), "clube": metadados("clube")]

    static func metadados(_ perfil: String, variante: String = "longa") -> [String: String] {
        ["pesos": "sat-bnns-v3", "variante": variante, "perfil": perfil]
    }

    /// `perfis`: os modelos da pasta e os metadados de cada um; sem metadados, o modelo fica como o de um pacote v2.
    static func criar(_ perfis: [String: [String: String]?] = completo, em raiz: URL) throws -> URL {
        let pasta = raiz.appendingPathComponent("pacote-\(UUID().uuidString)/sat-bnns-v3", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        for (perfil, metadados) in perfis {
            let modelo = pasta.appendingPathComponent("\(perfil).mlmodelc", isDirectory: true)
            try FileManager.default.copyItem(at: Referencias.versionada("saturacao-neural-v2/stateful-v2.mlmodelc"), to: modelo)
            guard let metadados else { continue }
            let url = modelo.appendingPathComponent("metadata.json")
            var lista = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
            lista[0]["userDefinedMetadata"] = metadados
            try JSONSerialization.data(withJSONObject: lista).write(to: url)
        }
        return pasta
    }
}
