import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Decisão do usuário em 24/12/2026: o remix só toca a voz, os chops, os stems originais e os loops. O motor não sintetiza mais nada, e um plano
// de antes com partes programadas é erro de entrada, no render, no MIDI e no eco, com o pedido de um plano novo.

private func recusa(_ secao: String, raiz: String = "") throws -> String? {
    do {
        _ = try diagnosticar("eco_plano", #"{"bpm": 120, \#(raiz)"secoes": [{"nome": "drop", "compassos": 4\#(secao)}]}"#)
        return nil
    } catch let erro as ErroDeDiagnostico {
        #expect(erro.status == RM_ERRO_ENTRADA)
        return erro.mensagem
    }
}

@Suite("O motor sem instrumentos programados (24/12/2026)", .serialized)
struct PartesRemovidasMotorTests {
    @Test("cada parte removida que pede som é recusada pelo nome", arguments: [
        (#", "kick": "x...x...x...x...""#, "kick"), (#", "clap": "....x.......x...""#, "clap"), (#", "hat": "..x...x...x...x.""#, "hat"),
        (#", "perc": "x...............""#, "perc"), (#", "baixo": {"padrao": "x..............."}"#, "baixo"),
        (#", "sintes": [{"instrumento": "piano", "padrao": "x..............."}]"#, "sintes"),
        (#", "fx": ["riser"]"#, "riser"), (#", "fx": ["impacto"]"#, "impacto"),
    ])
    func parteRecusada(secao: String, nome: String) throws {
        let mensagem = try #require(try recusa(secao), "\(nome) passou")
        #expect(mensagem.contains(nome) && mensagem.contains("Gere um plano novo"), "\(mensagem)")
    }

    @Test("os campos antigos vazios não pedem som e passam")
    func vazioPassa() throws {
        #expect(try recusa(#", "kick": "", "clap": "", "baixo": {"padrao": ""}, "sintes": [], "fx": []"#) == nil)
    }

    @Test("o motor e o Swift concordam sobre o que foi removido")
    func mesmaRegraNoSwift() throws {
        for secao in [#", "hat": "x...............""#, #", "sintes": null"#, #", "baixo": {}"#, #", "fx": ["sirene"]"#, #", "fx": ["filtro_fechando"]"#] {
            let plano = try LeitorJSON.ler(#"{"bpm": 120, "secoes": [{"nome": "drop", "compassos": 4\#(secao)}]}"#)
            #expect(try (recusa(secao) != nil) == !PartesRemovidas.citadas(em: plano).isEmpty, "\(secao)")
        }
    }

    @Test("os campos do formato 2 são os mesmos no motor e no Swift, cada um com a flag que o honra")
    func camposDoFormato2() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        #expect(rm_catalogo_de_flags(&texto, &erro) == RM_OK, Comment(rawValue: consumir(erro)))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        var doMotor: [String: String] = [:]
        for f in try #require(json?["flags"] as? [[String: Any]]) { for campo in f["campos"] as? [String] ?? [] { doMotor[campo] = f["id"] as? String } }
        let doSwift = Dictionary(uniqueKeysWithValues: CampoDoFormato2.catalogo.map { ($0.nome, $0.flag) })
        #expect(doSwift == doMotor, "Swift \(doSwift), motor \(doMotor)")
    }
}
