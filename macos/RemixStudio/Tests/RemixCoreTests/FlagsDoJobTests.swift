import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.2 (Componente 12, Requisitos 31.4 e 36.4), com o perfil único da R9 (decisão do usuário em 01/12/2026: o perfil v1 saiu): `FlagDoMotor`
// e o catálogo do motor no Swift, as flags no `OpcoesDoJob` e no projeto.json, e a versão do plano com as flags efetivas. Projetos, versões e
// renders gravados antes, com "perfil": "v1" ou sem flags, abrem sem quebrar, sem migração no disco. O registro que o pipeline faz no render e na
// versão está em `PipelineTests`.

/// Um catálogo sintético, na ordem do motor: o real nasce vazio e só ganha a F-GRAVE-DUCK na 34.1.
private let catalogo = [
    FlagDoMotor(id: "F-B", sintomas: [3], busesAlterados: ["baixo", "master"]),
    FlagDoMotor(id: "F-A", sintomas: [5, 6], busesAlterados: ["fx", "vocal", "master"], estado: .aprovada),
    FlagDoMotor(id: "F-G", sintomas: [1], busesAlterados: ["vocal", "master"], alteraAnalise: true, estado: .padraoDoV2),
]

private func codificadores() -> (JSONEncoder, JSONDecoder) {
    let codificador = JSONEncoder()
    codificador.dateEncodingStrategy = .iso8601
    let decodificador = JSONDecoder()
    decodificador.dateDecodingStrategy = .iso8601
    return (codificador, decodificador)
}

@Suite("Flags no Swift (tarefa 33.2, perfil único desde a R9)")
struct FlagsDoJobTests {
    @Test("as flags efetivas são as escolhidas, na ordem do catálogo; sem escolha, nenhuma")
    func flagsEfetivas() throws {
        #expect(try FlagDoMotor.efetivas([], catalogo: catalogo) == [])
        #expect(try FlagDoMotor.efetivas(["F-A", "F-B"], catalogo: catalogo) == ["F-B", "F-A"])
    }

    @Test("flag fora do catálogo é erro com a mensagem do motor; a Saída lista as flags fora do catálogo")
    func recusas() {
        #expect(throws: ErroDoMotor.entrada("Flag desconhecida: F-Z.")) { try FlagDoMotor.efetivas(["F-A", "F-Z"], catalogo: catalogo) }
        #expect(FlagDoMotor.foraDoCatalogo(["F-Z", "F-A", "F-Y"], catalogo: catalogo) == ["F-Y", "F-Z"])
        #expect(FlagDoMotor.foraDoCatalogo(["F-A"], catalogo: catalogo).isEmpty)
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

    @Test("as flags vão do OpcoesDoJob para o projeto.json e voltam, sem \"perfil\"; um projeto de antes, sem flags ou com \"perfil\", abre sem quebrar")
    func opcoesNoProjeto() throws {
        var opcoes = OpcoesDoJob()
        #expect(opcoes.flags.isEmpty)
        opcoes.flags = ["F-B", "F-A"]
        let salvas = opcoes.paraProjeto
        #expect(salvas.flags == ["F-A", "F-B"])
        let texto = String(decoding: try JSONEncoder().encode(salvas), as: UTF8.self)
        #expect(!texto.contains(#""perfil""#), Comment(rawValue: texto))
        #expect(OpcoesDoJob(salvas) == opcoes)
        #expect(OpcoesDoJob(try JSONDecoder().decode(OpcoesDoProjeto.self, from: Data(texto.utf8))) == opcoes)

        // as opções de um projeto.json de antes da Q2, sem "flags", e de um da R8, com "perfil"
        var antigo = try #require(try JSONSerialization.jsonObject(with: Data(texto.utf8)) as? [String: Any])
        antigo["flags"] = nil
        #expect(OpcoesDoJob(try JSONDecoder().decode(OpcoesDoProjeto.self, from: JSONSerialization.data(withJSONObject: antigo))).flags.isEmpty)
        for (perfil, flags) in [("v1", [String]()), ("v2", ["F-A"])] {
            antigo["perfil"] = perfil
            antigo["flags"] = flags
            let lidas = try JSONDecoder().decode(OpcoesDoProjeto.self, from: JSONSerialization.data(withJSONObject: antigo))
            #expect(OpcoesDoJob(lidas).flags == Set(flags), "perfil \(perfil)")
        }
    }

    @Test("a versão do plano guarda as flags efetivas, sem \"perfil\"; uma de antes da Q2 e uma com \"perfil\": \"v1\" abrem sem flags")
    func versaoDoPlano() throws {
        let (codificador, decodificador) = codificadores()
        let versao = VersaoDoPlano(numero: 3, arquivo: "planos/0003-regras.json", origem: .regras, flagsEfetivas: ["F-A"],
                                   criadoEm: Date(timeIntervalSince1970: 1_764_600_000))
        let dados = try codificador.encode(versao)
        let texto = String(decoding: dados, as: UTF8.self)
        #expect(texto.contains(#""flags_efetivas":["F-A"]"#) && !texto.contains(#""perfil""#), Comment(rawValue: texto))
        #expect(try decodificador.decode(VersaoDoPlano.self, from: dados) == versao)
        for antiga in [#"{"numero": 1, "arquivo": "planos/0001-gemini.json", "origem": "gemini", "criado_em": "2026-12-02T14:10:02Z"}"#,
                       #"{"numero": 1, "arquivo": "planos/0001-gemini.json", "origem": "gemini", "perfil": "v1", "flags_efetivas": [], "criado_em": "2026-12-02T14:10:02Z"}"#] {
            let lida = try decodificador.decode(VersaoDoPlano.self, from: Data(antiga.utf8))
            #expect(lida.numero == 1 && lida.flagsEfetivas.isEmpty, Comment(rawValue: antiga))
        }
    }

    @Test("o render nativo diz \"v2\"; um render antigo com \"perfil\": \"v1\" ou sem \"perfil\" abre como v2, e um perfil de fora continua o mesmo")
    func renderDoProjeto() throws {
        let (_, decodificador) = codificadores()
        #expect(RenderDoProjeto(job: "a1", pasta: "renders/a1", versaoDoPlano: 1).perfil == "v2")
        for (perfil, lido) in [(#""perfil": "v1", "#, "v2"), ("", "v2"), (#""perfil": "importado", "#, "importado")] {
            let json = #"{"job": "c1a2", "pasta": "renders/c1a2", "versao_do_plano": 1, \#(perfil)"arquivos": ["remix.wav"]}"#
            #expect(try decodificador.decode(RenderDoProjeto.self, from: Data(json.utf8)).perfil == lido, Comment(rawValue: json))
        }
    }
}
