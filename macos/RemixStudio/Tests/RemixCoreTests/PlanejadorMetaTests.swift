import Foundation
import Testing
@testable import RemixCore

private enum TurnosMeta {
    static func chamadas(_ itens: [(String, JSONValor)], texto: String = "", numero: Int) -> TurnoDoModelo {
        let chamadas = itens.enumerated().map { k, item in
            ChamadaDeFuncao(id: "call_\(numero)_\(k + 1)", nome: item.0, argumentos: item.1)
        }
        var passos: [JSONValor] = [
            ["type": "reasoning", "id": .texto("rs_\(numero)"), "summary": .lista([]), "encrypted_content": .texto("enc_\(numero)")],
        ]
        if !texto.isEmpty {
            passos.append([
                "type": "message",
                "role": "assistant",
                "phase": "commentary",
                "content": [["type": "output_text", "text": .texto(texto)]],
            ])
        }
        for c in chamadas {
            passos.append([
                "type": "function_call",
                "call_id": .texto(c.id),
                "name": .texto(c.nome),
                "arguments": .texto(EscritorJSON.escrever(c.argumentos, indentacao: nil)),
            ])
        }
        return TurnoDoModelo(
            idDaInteracao: "resp_\(numero)",
            passosBrutos: passos,
            chamadas: chamadas,
            texto: texto,
            uso: ["input_tokens": .inteiro(Int64(100 * numero)), "output_tokens": 50]
        )
    }

    static func texto(_ t: String, numero: Int, comReasoningOrfao: Bool = false) -> TurnoDoModelo {
        var passos: [JSONValor] = [
            ["type": "reasoning", "id": .texto("rs_\(numero)"), "summary": .lista([]), "encrypted_content": .texto("enc_\(numero)")],
        ]
        if !comReasoningOrfao {
            passos.append(["type": "message", "role": "assistant", "content": [["type": "output_text", "text": .texto(t)]]])
        }
        return TurnoDoModelo(idDaInteracao: "resp_\(numero)", passosBrutos: passos, texto: t)
    }
}

@Suite("Planejador Meta (Muse Wonder + Muse Ember)", .serialized)
struct PlanejadorMetaTests {
    @Test("HistoricoMeta remove item reasoning órfão antes de anexar mensagem do usuário")
    func historicoEvitaReasoningOrfao() {
        var historico = HistoricoMeta()
        historico.anexarUsuario("oi")
        historico.registrarTurno(TurnosMeta.texto("", numero: 1, comReasoningOrfao: true))
        #expect(historico.entradas.last?["type"] == "reasoning")

        historico.anexarUsuario("corrija")
        // O reasoning órfão foi removido antes da nova mensagem do usuário
        #expect(historico.entradas.count == 2)
        #expect(historico.entradas[0]["role"] == "user")
        #expect(historico.entradas[1]["role"] == "user")
    }
}
