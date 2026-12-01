import Foundation

// Tarefa 33.2 (D22, Componente 12, Requisitos 31.4 e 36.4): o perfil do motor e as flags de correção do perfil v2, como o catálogo do
// motor as declara (`MotorNativo.catalogoDeFlags`).

/// O estado de uma flag: nasce `experimental`, vira `aprovada` depois do A/B dela e `padrão do v2` na Q5 (Componente 13).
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

/// Uma flag de correção do perfil v2, como o motor a declara.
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

/// O perfil de um render: `v1` (a paridade, sem flag nenhuma) ou `v2` (o v1 mais as flags escolhidas).
public struct PerfilDoMotor: Codable, Sendable, Equatable, Hashable {
    public var nome: String
    public var flags: Set<FlagDoMotor.ID>

    public static let v1 = PerfilDoMotor(nome: "v1")

    public init(nome: String, flags: Set<FlagDoMotor.ID> = []) {
        self.nome = nome
        self.flags = flags
    }

    /// As flags que valem neste perfil, na ordem do catálogo, como o motor as resolve: nenhuma no v1 e as escolhidas no v2. Perfil fora de
    /// "v1" e "v2" e flag fora do catálogo são erros, com a mensagem do motor, nos dois perfis. O pré-requisito de uma flag o motor só confere
    /// no render, que guarda as efetivas dele; nenhuma flag da Q2 tem pré-requisito.
    public func flagsEfetivas(catalogo: [FlagDoMotor]) throws -> [FlagDoMotor.ID] {
        guard nome == "v1" || nome == "v2" else {
            throw ErroDoMotor.entrada("opcoes_render.json: 'perfil' aceita \"v1\" ou \"v2\", não \"\(nome)\".")
        }
        if let desconhecida = foraDoCatalogo(catalogo).first { throw ErroDoMotor.entrada("Flag desconhecida: \(desconhecida).") }
        guard nome == "v2" else { return [] }
        return catalogo.map(\.id).filter(flags.contains)
    }

    /// As flags escolhidas que o catálogo do motor não tem (por exemplo, uma removida depois do A/B), em ordem alfabética.
    public func foraDoCatalogo(_ catalogo: [FlagDoMotor]) -> [FlagDoMotor.ID] {
        let conhecidas = Set(catalogo.map(\.id))
        return flags.filter { !conhecidas.contains($0) }.sorted()
    }
}
