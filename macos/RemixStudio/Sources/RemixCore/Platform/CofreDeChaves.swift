import Foundation

// Tarefa 11.4 — o cofre de chaves do Gemini é o `CofreDeChave` com o `ProvedorGemini`: serviço `RemixStudio.Gemini`, conta
// `GEMINI_API_KEY`, e `GEMINI_API_KEY` e `GOOGLE_API_KEY` no ambiente e no `.env`. Os nomes abaixo são os que o resto do app usa.

public typealias CofreDeChaves = CofreDeChave<ProvedorGemini>
public typealias CofreDeChavesKeychain = CofreNoKeychain<ProvedorGemini>
public typealias CofreDeChavesEmMemoria = CofreEmMemoria<ProvedorGemini>
public typealias ErroDoCofreDeChaves = ErroDoCofre<ProvedorGemini>
public typealias LeitorDeEnvGemini = LeitorDeEnv<ProvedorGemini>

public extension CofreDeChave where Provedor == ProvedorGemini {
    func chaveGemini() throws -> String { try chave() }
    func salvarChaveGemini(_ chave: String) throws { try salvar(chave) }
    func removerChaveGemini() throws { try remover() }
    /// Equivalente a `tem_chave_gemini()`.
    func temChaveGemini() -> Bool { temChave() }
}
