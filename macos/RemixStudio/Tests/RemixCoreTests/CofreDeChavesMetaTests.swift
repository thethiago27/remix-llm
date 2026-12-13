import Foundation
import Testing
@testable import RemixCore

@Suite("Cofre de Chaves Meta")
struct CofreDeChavesMetaTests {
    @Test("lê do cofre em memória, cai para MODEL_API_KEY e META_API_KEY, e lança ErroMeta.semChave quando vazio")
    func fallbackEPrioridade() throws {
        let cofre = CofreDeChavesMetaEmMemoria()
        #expect(!cofre.temChaveMeta())
        #expect(throws: ErroMeta.semChave) {
            _ = try cofre.chaveMeta()
        }

        cofre.definirAmbiente(["META_API_KEY": "LLM_meta_env"])
        #expect(try cofre.chaveMeta() == "LLM_meta_env")

        cofre.definirAmbiente(["META_API_KEY": "LLM_meta_env", "MODEL_API_KEY": "LLM_model_env"])
        #expect(try cofre.chaveMeta() == "LLM_model_env")

        try cofre.salvarChaveMeta("  LLM_keychain_123  ")
        #expect(try cofre.chaveMeta() == "LLM_keychain_123")
        #expect(cofre.temChaveMeta())

        try cofre.removerChaveMeta()
        #expect(try cofre.chaveMeta() == "LLM_model_env")
    }

    @Test("rejeita chave vazia ao salvar")
    func chaveVazia() {
        let cofre = CofreDeChavesMetaEmMemoria()
        #expect(throws: ErroDoCofreDeChavesMeta.chaveVazia) {
            try cofre.salvarChaveMeta("   \n ")
        }
    }

    @Test("importa apenas MODEL_API_KEY ou META_API_KEY de arquivo .env")
    func importacaoEnv() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cofre-meta-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let envSemMeta = dir.appendingPathComponent("sem-meta.env")
        try "GEMINI_API_KEY=abc\nOUTRA=123\n".write(to: envSemMeta, atomically: true, encoding: .utf8)
        let cofre = CofreDeChavesMetaEmMemoria()
        #expect(try cofre.importarDeArquivoEnv(envSemMeta) == false)

        let envComMeta = dir.appendingPathComponent("com-meta.env")
        try """
        # comentário
        export META_API_KEY='LLM_fallback'
        MODEL_API_KEY="LLM_principal_999"
        """.write(to: envComMeta, atomically: true, encoding: .utf8)
        #expect(try cofre.importarDeArquivoEnv(envComMeta) == true)
        #expect(try cofre.chaveMeta() == "LLM_principal_999")
    }
}
