import Foundation
import Testing
@testable import RemixCore

// Tarefa 40.4 — Property 36: o áudio do LLM nunca decide (Requisito 43.3). A aprovação de uma flag no A/B (Algoritmo 11) não recebe os
// vereditos: `resumir` lê só as respostas do ouvinte.

@Suite("O áudio do LLM nunca decide (Property 36)", .serialized)
struct AudioNaoDecideTests {
    @Test("o resumo do A/B, que decide a aprovação de uma flag, lê só as respostas do ouvinte: a sessão A/B não tem campo para veredito do LLM")
    func resumoDoABSemVeredito() throws {
        let campos = Mirror(reflecting: RespostaAB(preferido: .x, sintomas: [:], comentario: "", segundos: 1)).children.compactMap(\.label)
        #expect(!campos.contains { $0.lowercased().contains("veredito") || $0.lowercased().contains("llm") })
    }
}
