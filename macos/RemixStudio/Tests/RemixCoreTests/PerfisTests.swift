import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.2 (D22, Componente 12, Requisitos 31.4 e 36.4): `PerfilDoMotor`, `FlagDoMotor` e o catálogo do motor no Swift, o perfil e as
// flags no `OpcoesDoJob` e no projeto.json, e a versão do plano com o perfil e as flags efetivas. O registro que o pipeline faz no render e
// na versão está em `PipelineTests`.

/// Um catálogo sintético, na ordem do motor: o real nasce vazio e só ganha a F-GRAVE-DUCK na 34.1.
private let catalogo = [
    FlagDoMotor(id: "F-B", sintomas: [3], busesAlterados: ["baixo", "master"]),
    FlagDoMotor(id: "F-A", sintomas: [5, 6], busesAlterados: ["fx", "vocal", "master"], estado: .aprovada),
    FlagDoMotor(id: "F-G", sintomas: [1], busesAlterados: ["vocal", "master"], alteraAnalise: true, estado: .padraoDoV2),
]

@Suite("Perfis e flags no Swift (tarefa 33.2)")
struct PerfisTests {
    @Test("o v1 não tem flags efetivas, com qualquer escolha; o v2 tem as escolhidas, na ordem do catálogo")
    func flagsEfetivas() throws {
        #expect(PerfilDoMotor.v1 == PerfilDoMotor(nome: "v1", flags: []))
        #expect(try PerfilDoMotor.v1.flagsEfetivas(catalogo: catalogo) == [])
        #expect(try PerfilDoMotor(nome: "v1", flags: ["F-A", "F-B"]).flagsEfetivas(catalogo: catalogo) == [])
        #expect(try PerfilDoMotor(nome: "v2").flagsEfetivas(catalogo: catalogo) == [])
        #expect(try PerfilDoMotor(nome: "v2", flags: ["F-A", "F-B"]).flagsEfetivas(catalogo: catalogo) == ["F-B", "F-A"])
    }

    @Test("flag fora do catálogo e perfil fora de v1 e v2 são erros com a mensagem do motor; a Saída lista as flags fora do catálogo")
    func recusas() {
        for nome in ["v1", "v2"] {
            #expect(throws: ErroDoMotor.entrada("Flag desconhecida: F-Z."), "perfil \(nome)") {
                try PerfilDoMotor(nome: nome, flags: ["F-A", "F-Z"]).flagsEfetivas(catalogo: catalogo)
            }
        }
        #expect(throws: ErroDoMotor.entrada(#"opcoes_render.json: 'perfil' aceita "v1" ou "v2", não "v3"."#)) {
            try PerfilDoMotor(nome: "v3").flagsEfetivas(catalogo: catalogo)
        }
        #expect(PerfilDoMotor(nome: "v2", flags: ["F-Z", "F-A", "F-Y"]).foraDoCatalogo(catalogo) == ["F-Y", "F-Z"])
        #expect(PerfilDoMotor(nome: "v2", flags: ["F-A"]).foraDoCatalogo(catalogo).isEmpty)
    }

    @Test("FlagDoMotor lê o JSON do catálogo do motor, e a Saída mostra cada sintoma-alvo com o nome da triagem e o estado")
    func decodificacao() throws {
        let json = #"{"id": "F-X", "sintomas": [3, 6], "buses": ["baixo", "master"], "altera_analise": false, "estado": "padrao_do_v2"}"#
        let flag = try JSONDecoder().decode(FlagDoMotor.self, from: Data(json.utf8))
        #expect(flag == FlagDoMotor(id: "F-X", sintomas: [3, 6], busesAlterados: ["baixo", "master"], estado: .padraoDoV2))
        #expect(flag.rotuloDosSintomas == "3 (grave embolado ou distorcido), 6 (voz sumida na mixagem)")
        #expect(FlagDoMotor.nomesDosSintomas.keys.sorted() == Array(1...6))
        #expect(EstadoDaFlag.allCases.map(\.rotulo) == ["experimental", "aprovada", "padrão do v2"])
    }

    @Test("o catálogo do motor chega ao Swift e é íntegro: ids únicos, sintomas da triagem e buses com o master")
    func catalogoDoMotor() throws {
        let doMotor = try MotorNativo.catalogoDeFlags()
        #expect(Set(doMotor.map(\.id)).count == doMotor.count)
        for flag in doMotor {
            #expect(flag.id.hasPrefix("F-") && !flag.sintomas.isEmpty && flag.sintomas.allSatisfy { FlagDoMotor.nomesDosSintomas[$0] != nil },
                    "\(flag.id): \(flag.sintomas)")
            #expect(flag.busesAlterados.contains("master"), "\(flag.id): \(flag.busesAlterados)")
        }
        print("CATÁLOGO NO SWIFT: \(doMotor.map(\.id))")
    }

    @Test("o perfil e as flags vão do OpcoesDoJob para o projeto.json e voltam; um projeto de antes da Q2 abre no v1 sem flags")
    func opcoesNoProjeto() throws {
        var opcoes = OpcoesDoJob()
        #expect(opcoes.perfil == .v1)
        opcoes.perfil = PerfilDoMotor(nome: "v2", flags: ["F-B", "F-A"])
        let salvas = opcoes.paraProjeto
        #expect(salvas.perfil == "v2" && salvas.flags == ["F-A", "F-B"])
        #expect(OpcoesDoJob(salvas) == opcoes)
        #expect(OpcoesDoJob(try JSONDecoder().decode(OpcoesDoProjeto.self, from: JSONEncoder().encode(salvas))) == opcoes)

        // as opções de um projeto.json de antes da Q2, sem "perfil" nem "flags"
        var antigo = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(salvas)) as? [String: Any])
        antigo["perfil"] = nil
        antigo["flags"] = nil
        let lidas = try JSONDecoder().decode(OpcoesDoProjeto.self, from: JSONSerialization.data(withJSONObject: antigo))
        #expect(lidas.perfil == nil && lidas.flags == nil)
        #expect(OpcoesDoJob(lidas).perfil == .v1)
    }

    @Test("a versão do plano guarda o perfil e as flags efetivas; uma de antes da Q2 abre no v1 sem flags")
    func versaoDoPlano() throws {
        let versao = VersaoDoPlano(numero: 3, arquivo: "planos/0003-regras.json", origem: .regras, perfil: "v2", flagsEfetivas: ["F-A"],
                                   criadoEm: Date(timeIntervalSince1970: 1_764_600_000))
        let codificador = JSONEncoder()
        codificador.dateEncodingStrategy = .iso8601
        let decodificador = JSONDecoder()
        decodificador.dateDecodingStrategy = .iso8601
        let dados = try codificador.encode(versao)
        let texto = String(decoding: dados, as: UTF8.self)
        #expect(texto.contains(#""flags_efetivas":["F-A"]"#) && texto.contains(#""perfil":"v2""#), Comment(rawValue: texto))
        #expect(try decodificador.decode(VersaoDoPlano.self, from: dados) == versao)
        let antiga = #"{"numero": 1, "arquivo": "planos/0001-gemini.json", "origem": "gemini", "criado_em": "2026-12-02T14:10:02Z"}"#
        let lida = try decodificador.decode(VersaoDoPlano.self, from: Data(antiga.utf8))
        #expect(lida.perfil == "v1" && lida.flagsEfetivas.isEmpty)
    }
}
