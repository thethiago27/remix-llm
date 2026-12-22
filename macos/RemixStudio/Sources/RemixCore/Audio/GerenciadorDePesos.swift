import CryptoKit
import Foundation
import Synchronization

// Componente 9 e Função 10: os pesos ggml do htdemucs em `~/Library/Application Support/RemixStudio/Modelos/`. O arquivo só é usado
// (e só chega ao parser C++ do demucs.cpp) depois de conferidos o tamanho e o SHA-256 fixados aqui (Requisitos 18.5 e 18.6).

/// Um arquivo de pesos com o tamanho e o SHA-256 esperados. `base` só muda nos testes (download simulado).
public struct PesoDoModelo: Sendable, Equatable {
    public static let baseDoHuggingFace = URL(string: "https://huggingface.co/datasets/Retrobear/demucs.cpp/resolve/main/")!

    public let arquivo: String
    public let tamanho: Int64
    public let sha256: String
    public let base: URL
    /// Tarefa 47.8 (os modelos CoreML opcionais): quando o arquivo é um `.mlmodelc.zip`, a pasta do modelo compilado que ele traz
    /// ("beat-this.mlmodelc"), extraída ao lado dele depois de conferido o zip; nula nos pesos de arquivo único (o htdemucs).
    public let pastaDoModelo: String?

    public init(arquivo: String, tamanho: Int64, sha256: String, base: URL = PesoDoModelo.baseDoHuggingFace, pastaDoModelo: String? = nil) {
        self.arquivo = arquivo
        self.tamanho = tamanho
        self.sha256 = sha256
        self.base = base
        self.pastaDoModelo = pastaDoModelo
    }

    public var url: URL { base.appendingPathComponent(arquivo) }
}

/// Outro tamanho e SHA-256 aceitos para o mesmo arquivo (os registrados no `Vendor/VENDOR.md`).
public struct HashRegistrado: Sendable, Hashable {
    public let tamanho: Int64
    public let sha256: String
    public init(tamanho: Int64, sha256: String) {
        self.tamanho = tamanho
        self.sha256 = sha256.lowercased()
    }
}

public enum SituacaoDoPeso: String, Sendable, Equatable {
    case ausente, verificado, corrompido
}

/// Os erros do Error Scenario 4, com o texto que a interface mostra.
public enum ErroDosPesos: Error, Sendable, Equatable, LocalizedError {
    case naoConferem
    case semConexao
    case download(status: Int)
    case falhaDeRede(String)
    /// `arquivo`: o arquivo que o gerenciador esperava (`PesoDoModelo.arquivo`). Só o do htdemucs tem a tabela do VENDOR.md.
    case arquivoLocalRecusado(arquivo: String)
    case gravacao(String)

    public var errorDescription: String? {
        switch self {
        case .naoConferem: "Os pesos baixados não conferem (SHA-256). Nada foi salvo."
        case .semConexao: "Sem conexão para baixar os pesos. Use stems prontos ou tente de novo."
        case .download(let status): "Não foi possível baixar os pesos (HTTP \(status)). Use stems prontos ou tente de novo."
        case .falhaDeRede(let motivo): "Não foi possível baixar os pesos (\(motivo)). Use stems prontos ou tente de novo."
        case .arquivoLocalRecusado(let arquivo) where arquivo == GerenciadorDePesos.htdemucs.arquivo:
            "O arquivo escolhido não é o dos pesos do htdemucs: o SHA-256 não é o fixado nem um dos registrados no VENDOR.md."
        case .arquivoLocalRecusado(let arquivo):
            "O arquivo escolhido não é o \(arquivo): o tamanho ou o SHA-256 não confere."
        case .gravacao(let motivo): "Não foi possível gravar os pesos: \(motivo)."
        }
    }
}

/// Roda na própria fila serial, e não no pool cooperativo do Swift Concurrency. Conferir o SHA-256 lê o arquivo inteiro (até 185 MB),
/// e o arquivo local é copiado e o `.mlmodelc.zip` é extraído pelo `ditto`, tudo de forma síncrona: no pool cooperativo, cada conferência
/// prenderia uma das poucas threads dele. Como os métodos continuam síncronos, nenhuma outra chamada ao gerenciador entra no meio.
public actor GerenciadorDePesos {
    /// A sessão dos downloads de todos os gerenciadores. Ajustes ▸ Modelos e o `Pipeline` criam um gerenciador a cada conferência, e
    /// uma sessão nova em cada um ficava viva até o fim do processo. Esta nunca é invalidada.
    public static let sessaoPadrao = URLSession.efemeraSemEstado()
    public static let htdemucs = PesoDoModelo(
        arquivo: "ggml-model-htdemucs-4s-f16.bin", tamanho: 83_994_361,
        sha256: "72b17c42d308982ddb5069bc3bf48b81a5aac4cb6516e4366c0fa7cef6df0064")
    /// A tabela "Hashes aceitos para os pesos do htdemucs" do `Vendor/VENDOR.md` (um teste confere que as duas são iguais).
    public static let registradosNoVendor = [
        HashRegistrado(tamanho: 83_994_361, sha256: "72b17c42d308982ddb5069bc3bf48b81a5aac4cb6516e4366c0fa7cef6df0064"),
    ]
    public static let perguntaDoDownload = "Baixar os pesos do htdemucs, 84 MB, do Hugging Face?"
    public static var pastaPadrao: URL {
        URL.applicationSupportDirectory.appending(path: "RemixStudio/Modelos", directoryHint: .isDirectory)
    }
    static let bloco = 1 << 20

    public nonisolated let peso: PesoDoModelo
    public nonisolated let pasta: URL
    nonisolated let sessao: URLSession
    private let aceitos: Set<HashRegistrado>
    nonisolated let fila: DispatchSerialQueue

    public nonisolated var unownedExecutor: UnownedSerialExecutor { fila.asUnownedSerialExecutor() }

    /// `registrados`: os hashes do VENDOR.md quando o peso é o htdemucs; nos testes, os que o teste quiser. `sessao`: a compartilhada,
    /// salvo nos testes (download simulado ou rede desligada).
    public init(peso: PesoDoModelo = GerenciadorDePesos.htdemucs, pasta: URL = GerenciadorDePesos.pastaPadrao,
                sessao: URLSession = GerenciadorDePesos.sessaoPadrao, registrados: [HashRegistrado]? = nil) {
        self.peso = peso
        self.pasta = pasta
        self.sessao = sessao
        self.fila = DispatchSerialQueue(label: "RemixStudio.pesos.\(peso.arquivo)")
        let extras = registrados ?? (peso == Self.htdemucs ? Self.registradosNoVendor : [])
        self.aceitos = Set(extras + [HashRegistrado(tamanho: peso.tamanho, sha256: peso.sha256)])
    }

    public nonisolated var caminho: URL { pasta.appendingPathComponent(peso.arquivo) }

    /// O que se abre: a pasta do modelo compilado quando o peso é um `.mlmodelc.zip`, o próprio arquivo nos outros.
    public nonisolated var caminhoDoModelo: URL {
        peso.pastaDoModelo.map { pasta.appendingPathComponent($0, isDirectory: true) } ?? caminho
    }

    public func situacao() -> SituacaoDoPeso {
        guard FileManager.default.fileExists(atPath: caminho.path) else { return .ausente }
        return confere(caminho) ? .verificado : .corrompido
    }

    /// Devolve o caminho dos pesos verificados (o do modelo, num `.mlmodelc.zip`), baixando se faltarem (só depois de o usuário confirmar o
    /// download). Com o zip conferido e a pasta do modelo apagada, extrai de novo.
    public func garantir(progresso: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        if situacao() == .verificado {
            if peso.pastaDoModelo != nil && !FileManager.default.fileExists(atPath: caminhoDoModelo.path) { try extrair() }
            return caminhoDoModelo
        }
        _ = try await baixar(progresso: progresso)
        return caminhoDoModelo
    }

    /// Baixa para um temporário em `Modelos/`, confere tamanho e SHA-256 e só então põe no lugar. Qualquer falha apaga o temporário;
    /// os pesos que já estavam lá só são trocados por um arquivo verificado.
    public func baixar(progresso: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        try criarPasta()
        let temporario = pasta.appendingPathComponent(".\(peso.arquivo).\(UUID().uuidString).baixando")
        defer { try? FileManager.default.removeItem(at: temporario) }
        let baixado: URL
        let resposta: URLResponse
        do {
            (baixado, resposta) = try await sessao.download(for: URLRequest(url: peso.url), delegate: AcompanhamentoDoDownload(progresso))
        } catch let erro as URLError {
            throw Self.traduzir(erro)
        }
        defer { try? FileManager.default.removeItem(at: baixado) }
        if let http = resposta as? HTTPURLResponse, http.statusCode != 200 { throw ErroDosPesos.download(status: http.statusCode) }
        do { try FileManager.default.moveItem(at: baixado, to: temporario) } catch { throw ErroDosPesos.gravacao(error.localizedDescription) }
        guard confere(temporario) else { throw ErroDosPesos.naoConferem }
        try colocarNoLugar(temporario)
        try extrair()
        progresso(1.0)
        return caminho
    }

    /// Ajustes ▸ Separação ▸ "Usar um arquivo local…": aceita só o hash fixado ou um registrado; copia (clone no APFS) e confere a cópia.
    public func usarArquivoLocal(_ origem: URL) throws -> URL {
        guard confere(origem) else { throw ErroDosPesos.arquivoLocalRecusado(arquivo: peso.arquivo) }
        try criarPasta()
        let temporario = pasta.appendingPathComponent(".\(peso.arquivo).\(UUID().uuidString).copiando")
        defer { try? FileManager.default.removeItem(at: temporario) }
        do { try FileManager.default.copyItem(at: origem, to: temporario) } catch { throw ErroDosPesos.gravacao(error.localizedDescription) }
        guard confere(temporario) else { throw ErroDosPesos.naoConferem }
        try colocarNoLugar(temporario)
        try extrair()
        return caminho
    }

    public func apagar() throws {
        for alvo in Set([caminho, caminhoDoModelo]) where FileManager.default.fileExists(atPath: alvo.path) {
            do { try FileManager.default.removeItem(at: alvo) } catch { throw ErroDosPesos.gravacao(error.localizedDescription) }
        }
    }

    /// Num `.mlmodelc.zip` já conferido: extrai com o `ditto` numa pasta temporária e põe a pasta do modelo no lugar da antiga. Um zip sem a
    /// pasta esperada não deixa nada (o zip conferido fica, e a pasta antiga também).
    private func extrair() throws {
        guard let nome = peso.pastaDoModelo else { return }
        let temporaria = pasta.appendingPathComponent(".\(nome).\(UUID().uuidString).extraindo", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaria) }
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", caminho.path, temporaria.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        // O fim chega pelo terminationHandler (numa thread do Foundation), e a espera prende só a fila deste gerenciador. O
        // `waitUntilExit()` girava o run loop da thread. Esta função continua síncrona: a espera não pode ir para uma função async.
        let fim = DispatchSemaphore(value: 0)
        ditto.terminationHandler = { _ in fim.signal() }
        do { try ditto.run() } catch { throw ErroDosPesos.gravacao("não extraiu \(peso.arquivo) (\(error.localizedDescription))") }
        fim.wait()
        let extraida = temporaria.appendingPathComponent(nome, isDirectory: true)
        var pastaDeVerdade: ObjCBool = false
        guard ditto.terminationStatus == 0, FileManager.default.fileExists(atPath: extraida.path, isDirectory: &pastaDeVerdade), pastaDeVerdade.boolValue else {
            throw ErroDosPesos.gravacao("\(peso.arquivo) não traz a pasta \(nome)")
        }
        do {
            if FileManager.default.fileExists(atPath: caminhoDoModelo.path) {
                _ = try FileManager.default.replaceItemAt(caminhoDoModelo, withItemAt: extraida)
            } else {
                try FileManager.default.moveItem(at: extraida, to: caminhoDoModelo)
            }
        } catch {
            throw ErroDosPesos.gravacao(error.localizedDescription)
        }
    }

    // MARK: Conferência

    /// Tamanho e SHA-256 (CryptoKit, lendo em blocos de 1 MiB) contra os aceitos.
    private func confere(_ arquivo: URL) -> Bool {
        guard let atributos = try? FileManager.default.attributesOfItem(atPath: arquivo.path),
              let tamanho = (atributos[.size] as? NSNumber)?.int64Value,
              aceitos.contains(where: { $0.tamanho == tamanho }),
              let hex = Self.sha256ComMemoria(de: arquivo, atributos: atributos) else { return false }
        return aceitos.contains(HashRegistrado(tamanho: tamanho, sha256: hex))
    }

    /// O hash já calculado neste processo, enquanto o arquivo for o mesmo (caminho, inode, tamanho e data de modificação). Cada job confere cada
    /// modelo duas vezes (`situacao()` e `garantir()`), e reler 65 a 185 MB a cada uma atrasava o começo da separação.
    private static let conhecidos = Mutex<[String: String]>([:])

    private static func sha256ComMemoria(de arquivo: URL, atributos: [FileAttributeKey: Any]) -> String? {
        guard let data = atributos[.modificationDate] as? Date, let inode = atributos[.systemFileNumber] as? NSNumber,
              let tamanho = atributos[.size] as? NSNumber else { return sha256(de: arquivo) }
        let chave = "\(arquivo.path)|\(inode)|\(tamanho)|\(data.timeIntervalSinceReferenceDate.bitPattern)"
        if let hex = conhecidos.withLock({ $0[chave] }) { return hex }
        guard let hex = sha256(de: arquivo) else { return nil }
        conhecidos.withLock { $0[chave] = hex }
        return hex
    }

    static func sha256(de arquivo: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: arquivo) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let dados: Data?
            do { dados = try handle.read(upToCount: bloco) } catch { return nil }
            guard let dados, !dados.isEmpty else { break }  // nil ou vazio: fim do arquivo
            hasher.update(data: dados)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func criarPasta() throws {
        do { try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true) }
        catch { throw ErroDosPesos.gravacao(error.localizedDescription) }
    }

    /// Troca atômica: `replaceItemAt` quando já existe um arquivo, `moveItem` quando não.
    private func colocarNoLugar(_ temporario: URL) throws {
        do {
            if FileManager.default.fileExists(atPath: caminho.path) {
                _ = try FileManager.default.replaceItemAt(caminho, withItemAt: temporario)
            } else {
                try FileManager.default.moveItem(at: temporario, to: caminho)
            }
        } catch {
            throw ErroDosPesos.gravacao(error.localizedDescription)
        }
    }

    static func traduzir(_ erro: URLError) -> ErroDosPesos {
        switch erro.code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .timedOut, .dnsLookupFailed,
             .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            .semConexao
        default:
            .falhaDeRede(erro.localizedDescription)
        }
    }
}

/// O progresso do download (bytes escritos sobre o total esperado), entregue a quem pediu.
private final class AcompanhamentoDoDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progresso: @Sendable (Double) -> Void
    init(_ progresso: @escaping @Sendable (Double) -> Void) { self.progresso = progresso }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progresso(min(0.999, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
