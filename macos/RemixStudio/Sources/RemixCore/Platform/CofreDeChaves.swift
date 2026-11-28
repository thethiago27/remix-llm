import Foundation
import Security

// Tarefa 11.4 — Cofre de chaves do Gemini (Componente 5, Error Scenario 13, Reqs 33.1–33.5).
// Item `kSecClassGenericPassword` com serviço `RemixStudio.Gemini` e conta `GEMINI_API_KEY`;
// fallback para `GEMINI_API_KEY` e `GOOGLE_API_KEY` do ambiente; importação de `.env` apenas
// dessas duas chaves, sem nunca exibir ou registrar o valor.

public protocol CofreDeChaves: Sendable {
    /// Lê a chave no Keychain; se não existir, cai para `GEMINI_API_KEY` ou `GOOGLE_API_KEY` do ambiente.
    func chaveGemini() throws -> String
    func salvarChaveGemini(_ chave: String) throws
    func removerChaveGemini() throws
    /// Importa apenas `GEMINI_API_KEY` ou `GOOGLE_API_KEY` de um arquivo `.env`, sem exibir o valor.
    /// Devolve `true` se encontrou e salvou uma chave; `false` se o arquivo não continha nenhuma das duas.
    func importarDeArquivoEnv(_ url: URL) throws -> Bool
}

public extension CofreDeChaves {
    /// Indica se existe chave disponível no cofre ou no ambiente (equivalente a `tem_chave_gemini()`).
    func temChaveGemini() -> Bool {
        guard let chave = try? chaveGemini() else { return false }
        return !chave.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public enum ErroDoCofreDeChaves: Error, Sendable, Equatable, LocalizedError {
    case falhaAoLerKeychain(status: OSStatus)
    case falhaAoSalvarKeychain(status: OSStatus)
    case falhaAoRemoverKeychain(status: OSStatus)
    case chaveVazia
    case erroAoLerArquivoEnv(String)

    public var errorDescription: String? {
        switch self {
        case .falhaAoLerKeychain(let status):
            return "Não foi possível ler a chave do Gemini no Keychain (\(status))."
        case .falhaAoSalvarKeychain(let status):
            return "Não foi possível salvar a chave do Gemini no Keychain (\(status))."
        case .falhaAoRemoverKeychain(let status):
            return "Não foi possível remover a chave do Gemini no Keychain (\(status))."
        case .chaveVazia:
            return "A chave do Gemini não pode ser vazia."
        case .erroAoLerArquivoEnv(let motivo):
            return "Não foi possível ler o arquivo .env: \(motivo)"
        }
    }
}

/// Leitor mínimo de `.env` restrito exclusivamente às chaves `GEMINI_API_KEY` e `GOOGLE_API_KEY`.
public enum LeitorDeEnvGemini {
    public static let chavesPermitidas = ["GEMINI_API_KEY", "GOOGLE_API_KEY"]

    public static func extrairChave(de url: URL) throws -> String? {
        let conteudo: String
        do {
            conteudo = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw ErroDoCofreDeChaves.erroAoLerArquivoEnv(error.localizedDescription)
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
        return encontradas["GEMINI_API_KEY"] ?? encontradas["GOOGLE_API_KEY"]
    }
}

/// Implementação real apoiada no Keychain de login do macOS (`kSecClassGenericPassword`).
public final class CofreDeChavesKeychain: CofreDeChaves, @unchecked Sendable {
    public static let servicoPadrao = "RemixStudio.Gemini"
    public static let contaPadrao = "GEMINI_API_KEY"

    public let servico: String
    public let conta: String
    private let lerAmbiente: @Sendable () -> [String: String]

    public init(
        servico: String = CofreDeChavesKeychain.servicoPadrao,
        conta: String = CofreDeChavesKeychain.contaPadrao,
        ambiente: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
    ) {
        self.servico = servico
        self.conta = conta
        self.lerAmbiente = ambiente
    }

    public func chaveGemini() throws -> String {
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
            throw ErroDoCofreDeChaves.falhaAoLerKeychain(status: status)
        }

        if let doAmbiente = chaveDoAmbiente(lerAmbiente()) {
            return doAmbiente
        }
        throw ErroGemini.semChave
    }

    public func salvarChaveGemini(_ chave: String) throws {
        let limpa = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpa.isEmpty else { throw ErroDoCofreDeChaves.chaveVazia }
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
            throw ErroDoCofreDeChaves.falhaAoSalvarKeychain(status: statusAdd)
        }

        throw ErroDoCofreDeChaves.falhaAoSalvarKeychain(status: statusUpdate)
    }

    public func removerChaveGemini() throws {
        let filtro: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: servico,
            kSecAttrAccount as String: conta,
        ]
        let status = SecItemDelete(filtro as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ErroDoCofreDeChaves.falhaAoRemoverKeychain(status: status)
        }
    }

    public func importarDeArquivoEnv(_ url: URL) throws -> Bool {
        guard let encontrada = try LeitorDeEnvGemini.extrairChave(de: url) else {
            return false
        }
        try salvarChaveGemini(encontrada)
        return true
    }
}

/// Cofre em memória seguro para concorrência, usado pelos testes automáticos (nunca toca no Keychain real).
public final class CofreDeChavesEmMemoria: CofreDeChaves, @unchecked Sendable {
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

    public func chaveGemini() throws -> String {
        trava.lock()
        let erro = erroSimuladoDeLeitura
        let armazenada = chaveArmazenada
        let env = ambiente
        trava.unlock()

        if let erro {
            throw ErroDoCofreDeChaves.falhaAoLerKeychain(status: erro)
        }
        if let armazenada, !armazenada.isEmpty {
            return armazenada
        }
        if let doAmbiente = chaveDoAmbiente(env) {
            return doAmbiente
        }
        throw ErroGemini.semChave
    }

    public func salvarChaveGemini(_ chave: String) throws {
        let limpa = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpa.isEmpty else { throw ErroDoCofreDeChaves.chaveVazia }
        trava.lock()
        chaveArmazenada = limpa
        trava.unlock()
    }

    public func removerChaveGemini() throws {
        trava.lock()
        chaveArmazenada = nil
        trava.unlock()
    }

    public func importarDeArquivoEnv(_ url: URL) throws -> Bool {
        guard let encontrada = try LeitorDeEnvGemini.extrairChave(de: url) else {
            return false
        }
        try salvarChaveGemini(encontrada)
        return true
    }
}

private func chaveDoAmbiente(_ ambiente: [String: String]) -> String? {
    for nome in LeitorDeEnvGemini.chavesPermitidas {
        if let valor = ambiente[nome]?.trimmingCharacters(in: .whitespacesAndNewlines), !valor.isEmpty {
            return valor
        }
    }
    return nil
}
