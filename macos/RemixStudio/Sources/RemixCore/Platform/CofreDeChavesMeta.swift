import Foundation

// O cofre de chaves da Meta Model API é o `CofreDeChave` com o `ProvedorMeta`: serviço `RemixStudio.Meta`, conta `MODEL_API_KEY`, e
// `MODEL_API_KEY` e `META_API_KEY` no ambiente e no `.env`. Os nomes abaixo são os que o resto do app usa.

public typealias CofreDeChavesMeta = CofreDeChave<ProvedorMeta>
public typealias CofreDeChavesMetaKeychain = CofreNoKeychain<ProvedorMeta>
public typealias CofreDeChavesMetaEmMemoria = CofreEmMemoria<ProvedorMeta>
public typealias ErroDoCofreDeChavesMeta = ErroDoCofre<ProvedorMeta>
public typealias LeitorDeEnvMeta = LeitorDeEnv<ProvedorMeta>

public extension CofreDeChave where Provedor == ProvedorMeta {
    func chaveMeta() throws -> String { try chave() }
    func salvarChaveMeta(_ chave: String) throws { try salvar(chave) }
    func removerChaveMeta() throws { try remover() }
    func temChaveMeta() -> Bool { temChave() }
}
