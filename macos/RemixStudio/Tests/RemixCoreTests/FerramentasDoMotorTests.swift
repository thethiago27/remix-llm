import Foundation
import Testing
@testable import RemixCore

// Tarefa 39.4 (Componente 11, Requisitos 39.1, 39.3, 39.5 e 43.2): previa_secoes, verificar_plano e ouvir_previa com o motor simulado (formato,
// recusas e orçamento) e uma vez com o motor nativo na música de teste; o orçamento e o registro `sessao-llm.jsonl`.

@Suite("Ferramentas do motor do v2 (39.4)", .serialized)
struct FerramentasDoMotorTests {
    @Test("o function_result com áudio tem o texto e o bloco de áudio; semAudio tira o bloco; o WAV tem o cabeçalho e 2 bytes por amostra")
    func resultadoComAudio() throws {
        let trecho = TrechoParaLLM.wav([0, 0.5, -0.5, 1, 2], taxa: 16000)
        #expect(trecho.dados.count == 44 + 10 && trecho.dados.prefix(4) == Data("RIFF".utf8))
        let bloco = JSONValor.resultadoDeFuncao(id: "c1", nome: "ouvir_previa", texto: "contexto", audio: trecho)
        #expect(bloco.temAudio && bloco["result"]?.lista?.count == 2)
        #expect(bloco["result"]?.lista?.last?["mime_type"] == "audio/wav" && bloco["result"]?.lista?.last?["data"] == .texto(trecho.dados.base64EncodedString()))
        #expect(!bloco.semAudio().temAudio && bloco.semAudio()["result"]?.lista?.count == 1)
        #expect(JSONValor.resultadoDeFuncao(id: "c1", nome: "x", texto: "t", audio: nil) == JSONValor.resultadoDeFuncao(id: "c1", nome: "x", texto: "t"))
    }
}
