import Foundation
import Security

// O cofre da chave de um provedor (Componente 5, Error Scenario 13, Reqs 33.1–33.5): o item `kSecClassGenericPassword` do Keychain de
// login com o serviço e a conta do provedor; sem ele, as variáveis de ambiente aceitas, na ordem do `DescritorDaChave`; e a importação de
// um `.env` restrita a essas variáveis, sem nunca exibir ou registrar o valor. O Gemini e a Meta usam o mesmo cofre, cada um com o seu
// descritor; `CofreDeChaves` e `CofreDeChavesMeta` são este protocolo com o provedor de cada um.

public protocol CofreDeChave<Provedor>: Sendable {
    associatedtype Provedor: ProvedorDeLLM
    /// A chave do Keychain; sem ela, a primeira variável de ambiente aceita com valor; sem nenhuma, `ErroDoProvedor.semChave`.
    func chave() throws -> String
    func salvar(_ chave: String) throws
    func remover() throws
    /// Importa só as variáveis aceitas de um arquivo `.env`, sem exibir o valor. `true` se achou e salvou uma chave; `false` se o arquivo
    /// não tinha nenhuma delas.
    func importarDeArquivoEnv(_ url: URL) throws -> Bool
}

public extension CofreDeChave {
    /// Se há chave no cofre ou no ambiente.
    func temChave() -> Bool {
        guard let chave = try? chave() else { return false }
        return !chave.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func importarDeArquivoEnv(_ url: URL) throws -> Bool {
        guard let encontrada = try LeitorDeEnv<Provedor>.extrairChave(de: url) else { return false }
        try salvar(encontrada)
        return true
    }
}

public enum ErroDoCofre<Provedor: ProvedorDeLLM>: Error, Sendable, Equatable, LocalizedError {
    case falhaAoLerKeychain(status: OSStatus)
    case falhaAoSalvarKeychain(status: OSStatus)
    case falhaAoRemoverKeychain(status: OSStatus)
    case chaveVazia
    case erroAoLerArquivoEnv(String)

    public var errorDescription: String? {
        switch self {
        case .falhaAoLerKeychain(let status):
            return "Não foi possível ler a chave \(Provedor.nome(.de)) no Keychain (\(status))."
        case .falhaAoSalvarKeychain(let status):
            return "Não foi possível salvar a chave \(Provedor.nome(.de)) no Keychain (\(status))."
        case .falhaAoRemoverKeychain(let status):
            return "Não foi possível remover a chave \(Provedor.nome(.de)) no Keychain (\(status))."
        case .chaveVazia:
            return "A chave \(Provedor.nome(.de)) não pode ser vazia."
        case .erroAoLerArquivoEnv(let motivo):
            return "Não foi possível ler o arquivo .env: \(motivo)"
        }
    }
}

/// Leitor mínimo de `.env` restrito às variáveis aceitas pelo provedor.
public enum LeitorDeEnv<Provedor: ProvedorDeLLM> {
    public static var chavesPermitidas: [String] { Provedor.chave.variaveis }

    public static func extrairChave(de url: URL) throws -> String? {
        let conteudo: String
        do {
            conteudo = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw ErroDoCofre<Provedor>.erroAoLerArquivoEnv(error.localizedDescription)
        }
        return extrairChave(deConteudo: conteudo)
    }

    /// A primeira variável aceita, na ordem de precedência, que aparece com valor (a primeira ocorrência de cada nome vale).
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
        return chavesPermitidas.lazy.compactMap { encontradas[$0] }.first
    }

    /// A primeira variável aceita com valor no ambiente dado.
    static func chaveDoAmbiente(_ ambiente: [String: String]) -> String? {
        for nome in chavesPermitidas {
            if let valor = ambiente[nome]?.trimmingCharacters(in: .whitespacesAndNewlines), !valor.isEmpty {
                return valor
            }
        }
        return nil
    }
}

/// O cofre real, no Keychain de login do macOS (`kSecClassGenericPassword`).
public final class CofreNoKeychain<Provedor: ProvedorDeLLM>: CofreDeChave, Sendable {
    public static var servicoPadrao: String { Provedor.chave.servico }
    public static var contaPadrao: String { Provedor.chave.conta }

    public let servico: String
    public let conta: String
    private let lerAmbiente: @Sendable () -> [String: String]

    public init(
        servico: String = Provedor.chave.servico,
        conta: String = Provedor.chave.conta,
        ambiente: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
    ) {
        self.servico = servico
        self.conta = conta
        self.lerAmbiente = ambiente
    }

    private var filtro: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: servico,
            kSecAttrAccount as String: conta,
        ]
    }

    public func chave() throws -> String {
        var consulta = filtro
        consulta[kSecReturnData as String] = true
        consulta[kSecMatchLimit as String] = kSecMatchLimitOne

        var resultado: AnyObject?
        let status = SecItemCopyMatching(consulta as CFDictionary, &resultado)
        if status == errSecSuccess, let dados = resultado as? Data {
            let valor = String(decoding: dados, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !valor.isEmpty { return valor }
        } else if status != errSecItemNotFound {
            throw ErroDoCofre<Provedor>.falhaAoLerKeychain(status: status)
        }

        if let doAmbiente = LeitorDeEnv<Provedor>.chaveDoAmbiente(lerAmbiente()) {
            return doAmbiente
        }
        throw ErroDoProvedor<Provedor>.semChave
    }

    public func salvar(_ chave: String) throws {
        let limpa = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpa.isEmpty else { throw ErroDoCofre<Provedor>.chaveVazia }
        let dados = Data(limpa.utf8)

        let statusUpdate = SecItemUpdate(filtro as CFDictionary, [kSecValueData as String: dados] as CFDictionary)
        if statusUpdate == errSecSuccess { return }

        if statusUpdate == errSecItemNotFound {
            var novo = filtro
            novo[kSecValueData as String] = dados
            let statusAdd = SecItemAdd(novo as CFDictionary, nil)
            if statusAdd == errSecSuccess { return }
            throw ErroDoCofre<Provedor>.falhaAoSalvarKeychain(status: statusAdd)
        }

        throw ErroDoCofre<Provedor>.falhaAoSalvarKeychain(status: statusUpdate)
    }

    public func remover() throws {
        let status = SecItemDelete(filtro as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ErroDoCofre<Provedor>.falhaAoRemoverKeychain(status: status)
        }
    }
}

/// Cofre em memória seguro para concorrência, usado pelos testes automáticos (nunca toca no Keychain real).
public final class CofreEmMemoria<Provedor: ProvedorDeLLM>: CofreDeChave, @unchecked Sendable {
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
        trava.withLock { erroSimuladoDeLeitura = status }
    }

    public func definirAmbiente(_ novo: [String: String]) {
        trava.withLock { ambiente = novo }
    }

    public func chave() throws -> String {
        let (erro, armazenada, env) = trava.withLock { (erroSimuladoDeLeitura, chaveArmazenada, ambiente) }
        if let erro {
            throw ErroDoCofre<Provedor>.falhaAoLerKeychain(status: erro)
        }
        if let armazenada, !armazenada.isEmpty {
            return armazenada
        }
        if let doAmbiente = LeitorDeEnv<Provedor>.chaveDoAmbiente(env) {
            return doAmbiente
        }
        throw ErroDoProvedor<Provedor>.semChave
    }

    public func salvar(_ chave: String) throws {
        let limpa = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpa.isEmpty else { throw ErroDoCofre<Provedor>.chaveVazia }
        trava.withLock { chaveArmazenada = limpa }
    }

    public func remover() throws {
        trava.withLock { chaveArmazenada = nil }
    }
}
