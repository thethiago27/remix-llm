import Foundation

// Tarefa 33.2 (D22, Componente 12, Requisitos 31.4 e 36.4): as flags de correção do motor, como o catálogo dele as declara
// (`MotorNativo.catalogoDeFlags`). Desde a R9 (decisão do usuário em 01/12/2026) o motor tem um perfil só: o perfil v1 saiu, e a linha de
// base do A/B de cada flag é o render sem flags.

/// O estado de uma flag: nasce `experimental`, vira `aprovada` depois do A/B dela e `padrão do v2` na Q5 (Componente 13). O nome "padrão do v2"
/// ficou do tempo dos dois perfis: é a flag que a Q5 liga por padrão.
public enum EstadoDaFlag: String, Codable, Sendable, CaseIterable {
    case experimental, aprovada
    case padraoDoV2 = "padrao_do_v2"

    public var rotulo: String {
        switch self {
        case .experimental: "experimental"
        case .aprovada: "aprovada"
        case .padraoDoV2: "padrão do v2"
        }
    }
}

/// Uma flag de correção do motor, como ele a declara.
public struct FlagDoMotor: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    /// Os sintomas-alvo, de 1 a 6, na ordem da triagem.
    public let sintomas: [Int]
    /// Os buses que a flag pode mudar, com o `master`.
    public let busesAlterados: Set<String>
    public let alteraAnalise: Bool
    public var estado: EstadoDaFlag

    public init(id: String, sintomas: [Int], busesAlterados: Set<String>, alteraAnalise: Bool = false, estado: EstadoDaFlag = .experimental) {
        self.id = id
        self.sintomas = sintomas
        self.busesAlterados = busesAlterados
        self.alteraAnalise = alteraAnalise
        self.estado = estado
    }

    enum CodingKeys: String, CodingKey {
        case id, sintomas, estado
        case busesAlterados = "buses"
        case alteraAnalise = "altera_analise"
    }

    /// Os seis sintomas da triagem, pelo número (os títulos da seção "Qualidade: triagem" do design, encurtados para a Saída).
    public static let nomesDosSintomas = [1: "vocal fora do tempo", 2: "desafinado", 3: "grave embolado ou distorcido", 4: "artefatos na voz",
                                          5: "arranjo repetitivo", 6: "voz sumida na mixagem"]

    /// "3 (grave embolado ou distorcido)", um por sintoma-alvo.
    public var rotuloDosSintomas: String {
        sintomas.map { "\($0) (\(Self.nomesDosSintomas[$0] ?? "sintoma desconhecido"))" }.joined(separator: ", ")
    }
}

extension FlagDoMotor {
    /// As flags escolhidas que valem, na ordem do catálogo, como o motor as resolve. Flag fora do catálogo é erro, com a mensagem do motor.
    /// O pré-requisito de uma flag o motor só confere no render, que guarda as efetivas dele; nenhuma flag da Q2 tem pré-requisito.
    public static func efetivas(_ escolhidas: Set<ID>, catalogo: [FlagDoMotor]) throws -> [ID] {
        if let desconhecida = foraDoCatalogo(escolhidas, catalogo: catalogo).first { throw ErroDoMotor.entrada("Flag desconhecida: \(desconhecida).") }
        return catalogo.map(\.id).filter(escolhidas.contains)
    }

    /// As flags fixas (decisão do usuário em 22/12/2026): as do catálogo com o estado `padraoDoV2`, que o app liga em todo job e que não
    /// aparecem mais no inspetor. Sem flags, o render continua a linha de base contra o original em Python, que os testes de referência usam.
    public static func fixas(catalogo: [FlagDoMotor]) -> Set<ID> {
        Set(catalogo.filter { $0.estado == .padraoDoV2 }.map(\.id))
    }

    /// As flags escolhidas que o catálogo do motor não tem (por exemplo, uma removida depois do A/B), em ordem alfabética.
    public static func foraDoCatalogo(_ escolhidas: Set<ID>, catalogo: [FlagDoMotor]) -> [ID] {
        let conhecidas = Set(catalogo.map(\.id))
        return escolhidas.filter { !conhecidas.contains($0) }.sorted()
    }
}
