import Foundation
import Security

// Cofre de chaves da Meta Model API (Keychain + ambiente + importação restrita de `.env`).
// Item `kSecClassGenericPassword` com serviço `RemixStudio.Meta` e conta `MODEL_API_KEY`;
// fallback para `MODEL_API_KEY` e `META_API_KEY` no ambiente.

public protocol CofreDeChavesMeta: Sendable {
    /// Lê a chave no Keychain; se não existir, cai para `MODEL_API_KEY` ou `META_API_KEY` do ambiente.
    func chaveMeta() throws -> String
    func salvarChaveMeta(_ chave: String) throws
    func removerChaveMeta() throws
    /// Importa apenas `MODEL_API_KEY` ou `META_API_KEY` de um arquivo `.env`, sem exibir o valor.
    func importarDeArquivoEnv(_ url: URL) throws -> Bool
}

public extension CofreDeChavesMeta {
    func temChaveMeta() -> Bool {
        guard let chave = try? chaveMeta() else { return false }
        return !chave.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public enum ErroDoCofreDeChavesMeta: Error, Sendable, Equatable, LocalizedError {
    case falhaAoLerKeychain(status: OSStatus)
    case falhaAoSalvarKeychain(status: OSStatus)
    case falhaAoRemoverKeychain(status: OSStatus)
    case chaveVazia
    case erroAoLerArquivoEnv(String)

    public var errorDescription: String? {
        switch self {
        case .falhaAoLerKeychain(let status):
            return "Não foi possível ler a chave da Meta no Keychain (\(status))."
        case .falhaAoSalvarKeychain(let status):
            return "Não foi possível salvar a chave da Meta no Keychain (\(status))."
        case .falhaAoRemoverKeychain(let status):
            return "Não foi possível remover a chave da Meta no Keychain (\(status))."
        case .chaveVazia:
            return "A chave da Meta não pode ser vazia."
        case .erroAoLerArquivoEnv(let motivo):
            return "Não foi possível ler o arquivo .env: \(motivo)"
        }
    }
}

/// Leitor mínimo de `.env` restrito exclusivamente às chaves `MODEL_API_KEY` e `META_API_KEY`.
public enum LeitorDeEnvMeta {
    public static let chavesPermitidas = ["MODEL_API_KEY", "META_API_KEY"]

    public static func extrairChave(de url: URL) throws -> String? {
        let conteudo: String
        do {
            conteudo = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw ErroDoCofreDeChavesMeta.erroAoLerArquivoEnv(error.localizedDescription)
        }
        return extrairChave(deConteudo: conteudo)
    }

    public static func extrairChave(deConteudo conteudo: String) -> String? {
        var encontradas: [String: String] = [:]
        for linhaBruta in conteudo.split(whereSeparator: \.isNewline) {
            var limpa = linhaBruta.trimmingCharacters(in: .whitespacesAndNewlines)
            if limpa.isEmpty || limpa.hasPrefix("#") { continue }
            if limpa.hasPrefix("export ") {
                limpa = String(limpa.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let igual = limpa.firstIndex(of: "=") else { continue }
            let nome = limpa[..<igual].trimmingCharacters(in: .whitespacesAndNewlines)
            guard chavesPermitidas.contains(nome) else { continue }

            var valor = limpa[limpa.index(after: igual)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if valor.count >= 2,
               (valor.hasPrefix("\"") && valor.hasSuffix("\"")) || (valor.hasPrefix("'") && valor.hasSuffix("'")) {
                valor = String(valor.dropFirst().dropLast())
            }
            valor = valor.trimmingCharacters(in: .whitespacesAndNewlines)
            if !valor.isEmpty, encontradas[nome] == nil {
                encontradas[nome] = valor
            }
        }
        return encontradas["MODEL_API_KEY"] ?? encontradas["META_API_KEY"]
    }
}

/// Implementação apoiada no Keychain de login do macOS (`kSecClassGenericPassword`).
public final class CofreDeChavesMetaKeychain: CofreDeChavesMeta, @unchecked Sendable {
    public static let servicoPadrao = "RemixStudio.Meta"
    public static let contaPadrao = "MODEL_API_KEY"

    public let servico: String
    public let conta: String
    private let lerAmbiente: @Sendable () -> [String: String]

    public init(
        servico: String = CofreDeChavesMetaKeychain.servicoPadrao,
        conta: String = CofreDeChavesMetaKeychain.contaPadrao,
        ambiente: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
    ) {
        self.servico = servico
        self.conta = conta
        self.lerAmbiente = ambiente
    }

    public func chaveMeta() throws -> String {
        let consulta: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: servico,
            kSecAttrAccount as String: conta,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var resultado: AnyObject?
        let status = SecItemCopyMatching(consulta as CFDictionary, &resultado)
        if status == errSecSuccess, let dados = resultado as? Data {
            let valor = String(decoding: dados, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !valor.isEmpty { return valor }
        } else if status != errSecItemNotFound {
            throw ErroDoCofreDeChavesMeta.falhaAoLerKeychain(status: status)
        }

        if let doAmbiente = chaveMetaDoAmbiente(lerAmbiente()) {
            return doAmbiente
        }
        throw ErroMeta.semChave
    }

    public func salvarChaveMeta(_ chave: String) throws {
        let limpa = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpa.isEmpty else { throw ErroDoCofreDeChavesMeta.chaveVazia }
        let dados = Data(limpa.utf8)

        let filtro: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: servico,
            kSecAttrAccount as String: conta,
        ]
        let atualizacao: [String: Any] = [
            kSecValueData as String: dados,
        ]

        let statusUpdate = SecItemUpdate(filtro as CFDictionary, atualizacao as CFDictionary)
        if statusUpdate == errSecSuccess { return }

        if statusUpdate == errSecItemNotFound {
            var novo = filtro
            novo[kSecValueData as String] = dados
            let statusAdd = SecItemAdd(novo as CFDictionary, nil)
            if statusAdd == errSecSuccess { return }
            throw ErroDoCofreDeChavesMeta.falhaAoSalvarKeychain(status: statusAdd)
        }

        throw ErroDoCofreDeChavesMeta.falhaAoSalvarKeychain(status: statusUpdate)
    }

    public func removerChaveMeta() throws {
        let filtro: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: servico,
            kSecAttrAccount as String: conta,
        ]
        let status = SecItemDelete(filtro as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ErroDoCofreDeChavesMeta.falhaAoRemoverKeychain(status: status)
        }
    }

    public func importarDeArquivoEnv(_ url: URL) throws -> Bool {
        guard let encontrada = try LeitorDeEnvMeta.extrairChave(de: url) else {
            return false
        }
        try salvarChaveMeta(encontrada)
        return true
    }
}

/// Cofre em memória seguro para concorrência, usado pelos testes automáticos.
public final class CofreDeChavesMetaEmMemoria: CofreDeChavesMeta, @unchecked Sendable {
    private let trava = NSLock()
    private var chaveArmazenada: String?
    private var ambiente: [String: String]
    private var erroSimuladoDeLeitura: OSStatus?

    public init(
        chaveInicial: String? = nil,
        ambiente: [String: String] = [:],
        erroSimuladoDeLeitura: OSStatus? = nil
    ) {
        let limpa = chaveInicial?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.chaveArmazenada = (limpa?.isEmpty == false) ? limpa : nil
        self.ambiente = ambiente
        self.erroSimuladoDeLeitura = erroSimuladoDeLeitura
    }

    public func definirErroSimuladoDeLeitura(_ status: OSStatus?) {
        trava.lock()
        erroSimuladoDeLeitura = status
        trava.unlock()
    }

    public func definirAmbiente(_ novo: [String: String]) {
        trava.lock()
        ambiente = novo
        trava.unlock()
    }

    public func chaveMeta() throws -> String {
        trava.lock()
        let erro = erroSimuladoDeLeitura
        let armazenada = chaveArmazenada
        let env = ambiente
        trava.unlock()

        if let erro {
            throw ErroDoCofreDeChavesMeta.falhaAoLerKeychain(status: erro)
        }
        if let armazenada, !armazenada.isEmpty {
            return armazenada
        }
        if let doAmbiente = chaveMetaDoAmbiente(env) {
            return doAmbiente
        }
        throw ErroMeta.semChave
    }

    public func salvarChaveMeta(_ chave: String) throws {
        let limpa = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpa.isEmpty else { throw ErroDoCofreDeChavesMeta.chaveVazia }
        trava.lock()
        chaveArmazenada = limpa
        trava.unlock()
    }

    public func removerChaveMeta() throws {
        trava.lock()
        chaveArmazenada = nil
        trava.unlock()
    }

    public func importarDeArquivoEnv(_ url: URL) throws -> Bool {
        guard let encontrada = try LeitorDeEnvMeta.extrairChave(de: url) else {
            return false
        }
        try salvarChaveMeta(encontrada)
        return true
    }
}

private func chaveMetaDoAmbiente(_ ambiente: [String: String]) -> String? {
    for nome in LeitorDeEnvMeta.chavesPermitidas {
        if let valor = ambiente[nome]?.trimmingCharacters(in: .whitespacesAndNewlines), !valor.isEmpty {
            return valor
        }
    }
    return nil
}
