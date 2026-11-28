import Foundation
import Security
import Testing
@testable import RemixCore

// Tarefa 11.4 — Cofre de chaves (Reqs 33.1–33.5, Error Scenario 13).
// Todos os testes usam `CofreDeChavesEmMemoria` e arquivos `.env` temporários; nenhum teste lê o Keychain real nem o `.env` do repositório.

@Suite("Cofre de chaves do Gemini")
struct CofreDeChavesTests {
    @Test("constantes do Keychain seguem o Requirement 33.1")
    func constantesDoKeychain() {
        #expect(CofreDeChavesKeychain.servicoPadrao == "RemixStudio.Gemini")
        #expect(CofreDeChavesKeychain.contaPadrao == "GEMINI_API_KEY")
    }

    @Test("cofre em memória: salvar, ler, sobrescrever, remover e rejeitar chave vazia")
    func cicloDeVidaEmMemoria() throws {
        let cofre = CofreDeChavesEmMemoria()
        #expect(!cofre.temChaveGemini())
        #expect(throws: ErroGemini.semChave) {
            _ = try cofre.chaveGemini()
        }
        #expect(ErroGemini.semChave.errorDescription == "Configure a chave do Gemini em Ajustes ▸ Gemini (crie em https://aistudio.google.com/app/api-keys)")

        #expect(throws: ErroDoCofreDeChaves.chaveVazia) {
            try cofre.salvarChaveGemini("   \n\t ")
        }

        try cofre.salvarChaveGemini("  chave-teste-1  \n")
        #expect(cofre.temChaveGemini())
        #expect(try cofre.chaveGemini() == "chave-teste-1")

        try cofre.salvarChaveGemini("chave-teste-2")
        #expect(try cofre.chaveGemini() == "chave-teste-2")

        try cofre.removerChaveGemini()
        #expect(!cofre.temChaveGemini())
        #expect(throws: ErroGemini.semChave) {
            _ = try cofre.chaveGemini()
        }
    }

    @Test("fallback de ambiente: chave salva > GEMINI_API_KEY > GOOGLE_API_KEY > semChave")
    func fallbackDeAmbiente() throws {
        let cofre = CofreDeChavesEmMemoria(
            ambiente: [
                "GOOGLE_API_KEY": "chave-google",
                "GEMINI_API_KEY": "chave-gemini",
            ]
        )
        #expect(try cofre.chaveGemini() == "chave-gemini")

        cofre.definirAmbiente(["GOOGLE_API_KEY": "  chave-google  "])
        #expect(try cofre.chaveGemini() == "chave-google")

        // Chave salva no cofre prevalece sobre o ambiente.
        try cofre.salvarChaveGemini("chave-cofre")
        #expect(try cofre.chaveGemini() == "chave-cofre")

        // Removida do cofre, volta ao ambiente.
        try cofre.removerChaveGemini()
        #expect(try cofre.chaveGemini() == "chave-google")

        // Sem chave no cofre e sem ambiente -> semChave.
        cofre.definirAmbiente(["OUTRA_VAR": "qualquer"])
        #expect(throws: ErroGemini.semChave) {
            _ = try cofre.chaveGemini()
        }
    }

    @Test("erro simulado no Keychain devolve a mensagem exata do Error Scenario 13")
    func erroNoKeychain() {
        let cofre = CofreDeChavesEmMemoria(erroSimuladoDeLeitura: errSecAuthFailed)
        do {
            _ = try cofre.chaveGemini()
            Issue.record("esperava ErroDoCofreDeChaves.falhaAoLerKeychain")
        } catch let erro as ErroDoCofreDeChaves {
            #expect(erro == .falhaAoLerKeychain(status: errSecAuthFailed))
            #expect(erro.errorDescription == "Não foi possível ler a chave do Gemini no Keychain (\(errSecAuthFailed)).")
        } catch {
            Issue.record("erro inesperado: \(error)")
        }

        cofre.definirErroSimuladoDeLeitura(errSecUserCanceled)
        do {
            _ = try cofre.chaveGemini()
            Issue.record("esperava ErroDoCofreDeChaves.falhaAoLerKeychain")
        } catch let erro as ErroDoCofreDeChaves {
            #expect(erro.errorDescription == "Não foi possível ler a chave do Gemini no Keychain (\(errSecUserCanceled)).")
        } catch {
            Issue.record("erro inesperado: \(error)")
        }
    }

    @Test("importarDeArquivoEnv lê apenas GEMINI_API_KEY e GOOGLE_API_KEY de arquivo temporário")
    func importarDeArquivoEnvTemporario() throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("remix-cofre-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }

        // 1. Comentários, export, aspas duplas e preferência de GEMINI_API_KEY sobre GOOGLE_API_KEY
        let env1 = pasta.appendingPathComponent("completo.env")
        try """
        # comentário
        OUTRO_SEGREDO="nao-importar"
        GOOGLE_API_KEY='chave-google-env'
        export GEMINI_API_KEY="chave-gemini-env"
        """.write(to: env1, atomically: true, encoding: .utf8)

        let cofre = CofreDeChavesEmMemoria()
        #expect(try cofre.importarDeArquivoEnv(env1) == true)
        #expect(try cofre.chaveGemini() == "chave-gemini-env")

        // 2. Apenas GOOGLE_API_KEY presente
        let env2 = pasta.appendingPathComponent("so-google.env")
        try "GOOGLE_API_KEY = 'chave-so-google'\n".write(to: env2, atomically: true, encoding: .utf8)
        let cofre2 = CofreDeChavesEmMemoria()
        #expect(try cofre2.importarDeArquivoEnv(env2) == true)
        #expect(try cofre2.chaveGemini() == "chave-so-google")

        // 3. Arquivo sem nenhuma das duas chaves permitidas devolve false e não altera o cofre
        let env3 = pasta.appendingPathComponent("outras.env")
        try "OPENAI_API_KEY=sk-ignorado\nAPP_ENV=dev\n".write(to: env3, atomically: true, encoding: .utf8)
        #expect(try cofre2.importarDeArquivoEnv(env3) == false)
        #expect(try cofre2.chaveGemini() == "chave-so-google")

        // 4. Arquivo inexistente lança erroAoLerArquivoEnv sem vazar segredos
        let inexistente = pasta.appendingPathComponent("nao-existe.env")
        #expect(throws: ErroDoCofreDeChaves.self) {
            _ = try cofre2.importarDeArquivoEnv(inexistente)
        }
    }
}
