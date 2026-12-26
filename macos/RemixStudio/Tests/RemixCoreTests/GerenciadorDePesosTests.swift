import CryptoKit
import Foundation
import Testing
@testable import RemixCore

// Tarefa 25.3: gerenciador dos pesos do htdemucs (Função 10, Error Scenario 4, Requisitos 18.5 e 18.6). O download é sempre simulado por
// `URLProtocol`, com um host por teste: nenhum teste usa a rede.

private enum RespostaSimulada: Sendable {
    case dados(status: Int, corpo: Data)
    case falha(URLError.Code)
}

private final class CentralDePesosSimulada: @unchecked Sendable {
    static let compartilhada = CentralDePesosSimulada()
    private let trava = NSLock()
    private var respostas: [String: RespostaSimulada] = [:]
    private var pedidos: [String: Int] = [:]

    func registrar(_ host: String, _ resposta: RespostaSimulada) { trava.lock(); respostas[host] = resposta; trava.unlock() }
    func resposta(_ host: String) -> RespostaSimulada? { trava.lock(); defer { trava.unlock() }; pedidos[host, default: 0] += 1; return respostas[host] }
    func pedidos(_ host: String) -> Int { trava.lock(); defer { trava.unlock() }; return pedidos[host, default: 0] }
}

private final class ProtocoloDePesosSimulado: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let host = url.host, let resposta = CentralDePesosSimulada.compartilhada.resposta(host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        switch resposta {
        case .dados(let status, let corpo):
            let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Length": "\(corpo.count)"])!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: corpo)
            client?.urlProtocolDidFinishLoading(self)
        case .falha(let codigo):
            client?.urlProtocol(self, didFailWithError: URLError(codigo))
        }
    }
}

private func sessaoSimulada() -> URLSession {
    let configuracao = URLSessionConfiguration.ephemeral
    configuracao.protocolClasses = [ProtocoloDePesosSimulado.self]
    return URLSession(configuration: configuracao)
}

/// Bytes determinísticos de mais de 1 MiB (o hash passa por vários blocos) e o PesoDoModelo deles num host próprio.
private func pesoDeTeste(_ nome: String, bytes: Int = 3 * 1_048_576 + 12_345) -> (peso: PesoDoModelo, conteudo: Data, host: String) {
    var gerador = UInt64(bytes)
    let conteudo = Data((0..<bytes).map { _ -> UInt8 in
        gerador = gerador &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return UInt8(truncatingIfNeeded: gerador >> 56)
    })
    let host = "pesos-\(nome)-\(UUID().uuidString.lowercased()).teste"
    let hex = SHA256.hash(data: conteudo).map { String(format: "%02x", $0) }.joined()
    let peso = PesoDoModelo(arquivo: "modelo-\(nome).bin", tamanho: Int64(bytes), sha256: hex, base: URL(string: "https://\(host)/pesos/")!)
    return (peso, conteudo, host)
}

private func pastaTemporaria() throws -> URL {
    let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("pesos-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
    return pasta
}

private func conteudo(de pasta: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: pasta.path)) ?? []).sorted()
}

@Suite("Gerenciador de pesos do htdemucs")
struct GerenciadorDePesosTests {
    @Test("o peso fixado é o do htdemucs no dataset do Hugging Face, com 84 MB, e a pergunta do download diz isso")
    func pesoFixado() {
        let peso = GerenciadorDePesos.htdemucs
        #expect(peso.arquivo == "ggml-model-htdemucs-4s-f16.bin")
        #expect(peso.tamanho == 83_994_361)
        #expect(peso.sha256 == "72b17c42d308982ddb5069bc3bf48b81a5aac4cb6516e4366c0fa7cef6df0064")
        #expect(peso.url.absoluteString == "https://huggingface.co/datasets/Retrobear/demucs.cpp/resolve/main/ggml-model-htdemucs-4s-f16.bin")
        #expect(GerenciadorDePesos.perguntaDoDownload == "Baixar os pesos do htdemucs, 84 MB, do Hugging Face?")
        #expect(GerenciadorDePesos.pastaPadrao.path.hasSuffix("Library/Application Support/RemixStudio/Modelos"))
    }

    @Test("situação: ausente sem arquivo, corrompido com tamanho ou hash errado, verificado com o arquivo certo")
    func situacao() async throws {
        let (peso, dados, _) = pesoDeTeste("situacao")
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let gerenciador = GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada())
        #expect(await gerenciador.situacao() == .ausente)
        try dados.dropLast().write(to: pasta.appendingPathComponent(peso.arquivo))
        #expect(await gerenciador.situacao() == .corrompido)
        var trocado = dados
        trocado[1_500_000] ^= 0xFF  // mesmo tamanho, um byte do segundo bloco de 1 MiB trocado
        try trocado.write(to: pasta.appendingPathComponent(peso.arquivo))
        #expect(await gerenciador.situacao() == .corrompido)
        try dados.write(to: pasta.appendingPathComponent(peso.arquivo))
        #expect(await gerenciador.situacao() == .verificado)
    }

    @Test("o download verificado vai para Modelos/ e não deixa temporário; garantir não baixa de novo")
    func downloadVerificado() async throws {
        let (peso, dados, host) = pesoDeTeste("ok")
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: dados))
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let gerenciador = GerenciadorDePesos(peso: peso, pasta: pasta.appendingPathComponent("Modelos"), sessao: sessaoSimulada())
        let caixa = CaixaDeProgressoDosPesos()
        let url = try await gerenciador.baixar { caixa.anotar($0) }
        #expect(url == pasta.appendingPathComponent("Modelos/\(peso.arquivo)"))
        #expect(try Data(contentsOf: url) == dados)
        #expect(conteudo(de: pasta.appendingPathComponent("Modelos")) == [peso.arquivo])
        #expect(await gerenciador.situacao() == .verificado)
        #expect(caixa.valores.last == 1.0)
        #expect(try await gerenciador.garantir() == url)
        #expect(CentralDePesosSimulada.compartilhada.pedidos(host) == 1, "garantir baixou de novo um arquivo já verificado")
    }

    @Test("hash errado: \"Os pesos baixados não conferem (SHA-256). Nada foi salvo.\", sem arquivo nem temporário em Modelos/")
    func hashErrado() async throws {
        let (peso, dados, host) = pesoDeTeste("hash")
        var errado = dados
        errado[0] ^= 0x01
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: errado))
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let gerenciador = GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada())
        let erro = await #expect(throws: ErroDosPesos.self) { _ = try await gerenciador.baixar() }
        #expect(erro?.errorDescription == "Os pesos baixados não conferem (SHA-256). Nada foi salvo.")
        #expect(conteudo(de: pasta).isEmpty, "sobrou \(conteudo(de: pasta))")
        // tamanho errado também não confere
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: dados.dropLast(10)))
        await #expect(throws: ErroDosPesos.naoConferem) { _ = try await gerenciador.baixar() }
        #expect(conteudo(de: pasta).isEmpty)
    }

    @Test("sem rede: \"Sem conexão para baixar os pesos. Use stems prontos ou tente de novo.\"; HTTP 404 vira erro de download; nada fica")
    func semRede() async throws {
        let (peso, _, host) = pesoDeTeste("rede")
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let gerenciador = GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada())
        for codigo in [URLError.Code.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .timedOut] {
            CentralDePesosSimulada.compartilhada.registrar(host, .falha(codigo))
            let erro = await #expect(throws: ErroDosPesos.self) { _ = try await gerenciador.baixar() }
            #expect(erro?.errorDescription == "Sem conexão para baixar os pesos. Use stems prontos ou tente de novo.", "\(codigo)")
        }
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 404, corpo: Data("não achado".utf8)))
        let erro = await #expect(throws: ErroDosPesos.self) { _ = try await gerenciador.baixar() }
        #expect(erro?.errorDescription == "Não foi possível baixar os pesos (HTTP 404). Use stems prontos ou tente de novo.")
        #expect(conteudo(de: pasta).isEmpty)
        #expect(await gerenciador.situacao() == .ausente)
    }

    @Test("um download que falha não apaga os pesos verificados que já estavam lá")
    func falhaNaoApagaOsBons() async throws {
        let (peso, dados, host) = pesoDeTeste("bons")
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        try dados.write(to: pasta.appendingPathComponent(peso.arquivo))
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: Data(repeating: 7, count: dados.count)))
        let gerenciador = GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada())
        await #expect(throws: ErroDosPesos.naoConferem) { _ = try await gerenciador.baixar() }
        #expect(await gerenciador.situacao() == .verificado)
        #expect(conteudo(de: pasta) == [peso.arquivo])
    }

    @Test("arquivo local: aceito com o hash fixado ou um registrado; outro hash é recusado e nada é copiado; apagar remove")
    func arquivoLocal() async throws {
        let (peso, dados, _) = pesoDeTeste("local")
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let origem = pasta.appendingPathComponent("origem.bin")
        try dados.write(to: origem)
        let modelos = pasta.appendingPathComponent("Modelos")
        let gerenciador = GerenciadorDePesos(peso: peso, pasta: modelos, sessao: sessaoSimulada())
        let url = try await gerenciador.usarArquivoLocal(origem)
        #expect(try Data(contentsOf: url) == dados && conteudo(de: modelos) == [peso.arquivo])
        #expect(FileManager.default.fileExists(atPath: origem.path), "o arquivo de origem não pode sumir")
        try await gerenciador.apagar()
        #expect(await gerenciador.situacao() == .ausente && conteudo(de: modelos).isEmpty)

        // um hash registrado (no VENDOR.md, para o htdemucs) também vale, com o tamanho registrado
        let outro = Data(repeating: 9, count: 2_000_000)
        try outro.write(to: origem)
        let hexDoOutro = SHA256.hash(data: outro).map { String(format: "%02x", $0) }.joined()
        let comRegistro = GerenciadorDePesos(peso: peso, pasta: modelos, sessao: sessaoSimulada(),
                                             registrados: [HashRegistrado(tamanho: Int64(outro.count), sha256: hexDoOutro)])
        _ = try await comRegistro.usarArquivoLocal(origem)
        #expect(await comRegistro.situacao() == .verificado)
        #expect(await gerenciador.situacao() == .corrompido, "sem o registro, o mesmo arquivo não confere")

        // nem o fixado nem um registrado: recusado, sem copiar
        try await comRegistro.apagar()
        try Data(repeating: 3, count: 1000).write(to: origem)
        let erro = await #expect(throws: ErroDosPesos.self) { _ = try await gerenciador.usarArquivoLocal(origem) }
        #expect(erro == .arquivoLocalRecusado(arquivo: peso.arquivo))
        #expect(erro?.errorDescription == "O arquivo escolhido não é o modelo-local.bin: o tamanho ou o SHA-256 não confere.")
        #expect(conteudo(de: modelos).isEmpty)
    }

    @Test("arquivo local recusado: a mensagem do htdemucs cita o VENDOR.md, a de um modelo opcional cita o arquivo dele, e nada é copiado")
    func arquivoLocalRecusadoPorModelo() async throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let origem = pasta.appendingPathComponent("outro.bin")
        try Data(repeating: 3, count: 1000).write(to: origem)
        let modelos = pasta.appendingPathComponent("Modelos")

        let htdemucs = GerenciadorDePesos(pasta: modelos, sessao: sessaoSimulada())
        let doHtdemucs = await #expect(throws: ErroDosPesos.self) { _ = try await htdemucs.usarArquivoLocal(origem) }
        #expect(doHtdemucs == .arquivoLocalRecusado(arquivo: "ggml-model-htdemucs-4s-f16.bin"))
        #expect(doHtdemucs?.errorDescription
                == "O arquivo escolhido não é o dos pesos do htdemucs: o SHA-256 não é o fixado nem um dos registrados no VENDOR.md.")

        let separacao = try #require(ModelosOpcionais.separacao.pesos(pasta: modelos))
        let doOpcional = await #expect(throws: ErroDosPesos.self) { _ = try await separacao.usarArquivoLocal(origem) }
        #expect(doOpcional == .arquivoLocalRecusado(arquivo: "htdemucs-4s-fp16-v1.mlmodelc.zip"))
        #expect(doOpcional?.errorDescription == "O arquivo escolhido não é o htdemucs-4s-fp16-v1.mlmodelc.zip: o tamanho ou o SHA-256 não confere.")
        #expect(conteudo(de: pasta) == ["outro.bin"], "nada copiado, nem a pasta Modelos criada")
    }

    @Test("uma sessão só para todos os gerenciadores, sem cache, cookies nem credenciais; Ajustes ▸ Modelos a usa; a injetada vale")
    func sessaoCompartilhada() {
        let padrao = GerenciadorDePesos.sessaoPadrao
        let pasta = FileManager.default.temporaryDirectory
        #expect(GerenciadorDePesos(pasta: pasta).sessao === padrao)
        #expect(GerenciadorDePesos(pasta: pasta).sessao === GerenciadorDePesos(peso: pesoDeTeste("sessao", bytes: 10).peso, pasta: pasta).sessao)
        let gerenciadores = ModelosOpcionais.catalogo.compactMap { $0.pesos(pasta: pasta) }
        #expect(gerenciadores.count == ModelosOpcionais.catalogo.count)
        #expect(gerenciadores.allSatisfy { $0.sessao === padrao })
        let injetada = sessaoSimulada()
        defer { injetada.invalidateAndCancel() }
        #expect(GerenciadorDePesos(pasta: pasta, sessao: injetada).sessao === injetada)

        let configuracao = padrao.configuration
        #expect(configuracao.urlCache == nil)
        #expect(configuracao.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(configuracao.httpCookieStorage == nil)
        #expect(!configuracao.httpShouldSetCookies && configuracao.httpCookieAcceptPolicy == .never)
        #expect(configuracao.urlCredentialStorage == nil)
    }

    @Test("o gerenciador roda na própria fila serial, e não no pool cooperativo; conferir e baixar continuam funcionando nela")
    func filaPropria() async throws {
        let (peso, dados, host) = pesoDeTeste("fila")
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: dados))
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let gerenciador = GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada())
        #expect(await gerenciador.rotuloDaFilaEmUso() == "RemixStudio.pesos.modelo-fila.bin")
        // vários ao mesmo tempo, cada um na sua fila
        let rotulos = await withTaskGroup(of: String.self) { grupo in
            for i in 0..<4 {
                grupo.addTask { await GerenciadorDePesos(peso: pesoDeTeste("fila-\(i)", bytes: 10).peso, pasta: pasta).rotuloDaFilaEmUso() }
            }
            return await grupo.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(rotulos == Set((0..<4).map { "RemixStudio.pesos.modelo-fila-\($0).bin" }))
        _ = try await gerenciador.baixar()
        #expect(await gerenciador.situacao() == .verificado)
    }

    @Test("os hashes aceitos no código são os da tabela \"Hashes aceitos\" do Vendor/VENDOR.md")
    func hashesDoVendor() throws {
        let vendor = try String(contentsOf: Referencias.versionadas.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Vendor/VENDOR.md"), encoding: .utf8)
        let secao = try #require(vendor.components(separatedBy: "### Hashes aceitos para os pesos do htdemucs").dropFirst().first)
        var daTabela: Set<HashRegistrado> = []
        for linha in secao.split(separator: "\n") where linha.hasPrefix("| `ggml-model-htdemucs-4s-f16.bin`") {
            let colunas = linha.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            let bytes = try #require(Int64(colunas[1].replacingOccurrences(of: ".", with: "")))
            daTabela.insert(HashRegistrado(tamanho: bytes, sha256: colunas[2].trimmingCharacters(in: CharacterSet(charactersIn: "`"))))
        }
        #expect(!daTabela.isEmpty)
        #expect(Set(GerenciadorDePesos.registradosNoVendor) == daTabela)
        #expect(daTabela.contains(HashRegistrado(tamanho: GerenciadorDePesos.htdemucs.tamanho, sha256: GerenciadorDePesos.htdemucs.sha256)))
    }

    @Test("os pesos gerados na tarefa 2.10 são aceitos como arquivo local e ficam verificados", .enabled(if: Referencias.locaisDisponiveis))
    func pesosDaFase1() async throws {
        let local = Referencias.locais.appendingPathComponent("pesos/ggml-model-htdemucs-4s-f16.bin")
        try #require(FileManager.default.fileExists(atPath: local.path))
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let gerenciador = GerenciadorDePesos(pasta: pasta, sessao: sessaoSimulada())
        #expect(await gerenciador.situacao() == .ausente)
        let url = try await gerenciador.usarArquivoLocal(local)
        #expect(url.lastPathComponent == "ggml-model-htdemucs-4s-f16.bin")
        #expect(await gerenciador.situacao() == .verificado)
    }
}

extension GerenciadorDePesos {
    /// O rótulo da fila de despacho em que o código isolado do gerenciador roda.
    fileprivate func rotuloDaFilaEmUso() -> String { String(cString: __dispatch_queue_get_label(nil)) }
}

private final class CaixaDeProgressoDosPesos: @unchecked Sendable {
    private let trava = NSLock()
    private var lista: [Double] = []
    func anotar(_ v: Double) { trava.lock(); lista.append(v); trava.unlock() }
    var valores: [Double] { trava.lock(); defer { trava.unlock() }; return lista }
}

// Tarefa 47.8: os modelos CoreML opcionais vêm num `.mlmodelc.zip`, conferido como os pesos do htdemucs e extraído ao lado dele.
@Suite("Gerenciador de pesos com o .mlmodelc.zip (tarefa 47.8)")
struct GerenciadorDeModelosCompiladosTests {
    /// O zip de uma pasta (com a pasta dentro), o PesoDoModelo dele num host próprio e o conteúdo.
    private func zipDe(_ pasta: URL, nome: String, pastaDoModelo: String = "grade-sintetica.mlmodelc") throws -> (peso: PesoDoModelo, conteudo: Data, host: String) {
        let destino = FileManager.default.temporaryDirectory.appendingPathComponent("\(nome)-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: destino) }
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", pasta.path, destino.path]
        try ditto.run()
        ditto.waitUntilExit()
        let bytes = try Data(contentsOf: destino)
        let host = "modelos-\(nome)-\(UUID().uuidString.lowercased()).teste"
        let hex = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let peso = PesoDoModelo(arquivo: "\(nome).mlmodelc.zip", tamanho: Int64(bytes.count), sha256: hex, base: URL(string: "https://\(host)/m/")!,
                                pastaDoModelo: pastaDoModelo)
        return (peso, bytes, host)
    }

    @Test("os modelos de saturação (47.9): o zip com a pasta dos três perfis instala a pasta, e só conferida ela vai ao motor; sem descritor, nada")
    func saturacao() async throws {
        let modelos = Referencias.versionada("saturacao-neural")
        let (peso, bytes, host) = try zipDe(modelos, nome: "sat-bnns-v1", pastaDoModelo: "saturacao-neural")
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: bytes))
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        #expect(try await ModelosOpcionais.saturacaoInstalada(descritor: peso, pasta: pasta) == nil, "instalou sem baixar")
        #expect(try await ModelosOpcionais.saturacaoInstalada(descritor: nil, pasta: pasta) == nil)
        _ = try await GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada()).garantir()
        let instalada = try #require(try await ModelosOpcionais.saturacaoInstalada(descritor: peso, pasta: pasta))
        #expect(instalada.lastPathComponent == "saturacao-neural")
        #expect(conteudo(de: instalada) == ["calor.mlmodelc", "clube.mlmodelc", "fita.mlmodelc"], "\(conteudo(de: instalada))")
        #expect(ModelosOpcionais.identificadorDaSaturacao == "sat-bnns-v2")
        // Fallback automático de sat-bnns-v2 para sat-bnns-v1 quando apenas o v1 está instalado localmente
        let pastaFallback = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pastaFallback) }
        _ = try await GerenciadorDePesos(peso: peso, pasta: pastaFallback, sessao: sessaoSimulada()).garantir()
        let viaFallback = try #require(try await ModelosOpcionais.saturacaoInstalada(fallback: peso, pasta: pastaFallback))
        #expect(viaFallback.lastPathComponent == "saturacao-neural")
    }

    @Test("os três descritores opcionais apontam para o GitHub Releases modelos-v1 com tamanho, SHA-256 e pasta exatos, e não baixam sozinhos")
    func descritoresPublicadosNoGitHubReleases() async throws {
        let base = "https://github.com/thethiago27/remix-llm/releases/download/modelos-v1/"

        let grade = ModelosOpcionais.gradeNeuralSmall
        #expect(grade.url.absoluteString == base + "beat-this-small-fp32-v1.mlmodelc.zip")
        #expect(grade.tamanho == 8_033_993)
        #expect(grade.sha256 == "c46179323b161ed275ee0a65c67fe3ff366923e85cf6bb95882d02b940342cca")
        #expect(grade.pastaDoModelo == "beat-this-small-fp32-v1.mlmodelc")

        let saturacaoV1 = ModelosOpcionais.saturacaoNeuralV1
        #expect(saturacaoV1.url.absoluteString == base + "sat-bnns-v1.mlmodelc.zip")
        #expect(saturacaoV1.tamanho == 425_741)
        #expect(saturacaoV1.sha256 == "c0ac3ca4008ebb2c9a47729b00921273070dfcffdaf19391ab22a6eaf359003d")
        #expect(saturacaoV1.pastaDoModelo == "sat-bnns-v1")

        let baseV4 = "https://github.com/thethiago27/remix-llm/releases/download/modelos-v4/"
        let saturacao = try #require(ModelosOpcionais.saturacaoNeural)
        #expect(saturacao.url.absoluteString == baseV4 + "sat-bnns-v2.mlmodelc.zip")
        #expect(saturacao.tamanho == 711_207)
        #expect(saturacao.sha256 == "4dda124f14c36ad08fa0701f85e23ffda247cd35767100783baa364c5a35aba7")
        #expect(saturacao.pastaDoModelo == "sat-bnns-v2")

        let separacao = try #require(ModelosOpcionais.separacaoCoreML)
        #expect(separacao.url.absoluteString == base + "htdemucs-4s-fp16-v1.mlmodelc.zip")
        #expect(separacao.tamanho == 110_324_027)
        #expect(separacao.sha256 == "e3c7ec1319dc9ff68f57cb96b0ade96cbc83673d85b8478dddc27737d53e06a2")
        #expect(separacao.pastaDoModelo == "htdemucs-4s-fp16-v1.mlmodelc")

        let baseV2 = "https://github.com/thethiago27/remix-llm/releases/download/modelos-v2/"
        let pitchVocal = try #require(ModelosOpcionais.pitchVocal)
        #expect(pitchVocal.url.absoluteString == baseV2 + "swift-f0-fp32-v1.mlmodelc.zip")
        #expect(pitchVocal.tamanho == 120_708)
        #expect(pitchVocal.sha256 == "b57b0e4f3166146417d866bd54d1acf7d80ccac67b5be978831c1b97fcf6023e")
        #expect(pitchVocal.pastaDoModelo == "swift-f0-fp32-v1.mlmodelc")

        let refinoVocal = ModelosOpcionais.refinoVocalV1
        #expect(refinoVocal.url.absoluteString == baseV2 + "melband-roformer-vocals-fp16-v1.mlmodelc.zip")
        #expect(refinoVocal.tamanho == 65_308_243)
        #expect(refinoVocal.sha256 == "b8a67d35a512910e0c72290becc901b52f254e06b6e8ecde22b12a1321061015")
        #expect(refinoVocal.pastaDoModelo == "melband-roformer-vocals-fp16-v1.mlmodelc")

        let drumSplitter = try #require(ModelosOpcionais.drumSplitter)
        #expect(drumSplitter.url.absoluteString == baseV2 + "drumsep-4s-fp16-v1.mlmodelc.zip")
        #expect(drumSplitter.tamanho == 185_298_344)
        #expect(drumSplitter.sha256 == "efc4fdeb06e629044f95c013b4cbfcfa08a3bc3f1c20ac0527d7b5878fd107a1")
        #expect(drumSplitter.pastaDoModelo == "drumsep-4s-fp16-v1.mlmodelc")

        // Em pasta vazia, nenhum dos helpers de consulta dispara download
        let pastaVazia = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pastaVazia) }
        #expect(try await ModelosOpcionais.gradeInstalada(pasta: pastaVazia) == nil)
        #expect(try await ModelosOpcionais.saturacaoInstalada(pasta: pastaVazia) == nil)
        #expect(try await ModelosOpcionais.separacaoInstalada(pasta: pastaVazia) == nil)
        #expect(try await ModelosOpcionais.pitchVocalInstalado(pasta: pastaVazia) == nil)
        #expect(try await ModelosOpcionais.refinoVocalInstalado(pasta: pastaVazia) == nil)
        #expect(try await ModelosOpcionais.drumSplitterInstalado(pasta: pastaVazia) == nil)
        #expect(conteudo(de: pastaVazia).isEmpty)
    }

    @Test("a grade usa o Beat This! final e o refino, o RoFormer v2: descritores exatos, com o small e o v1 de reserva")
    func modelosTrocadosEmDezembro() async throws {
        let base = "https://github.com/thethiago27/remix-llm/releases/download/modelos-v5/"
        let grade = try #require(ModelosOpcionais.gradeNeural)
        #expect(grade.url.absoluteString == base + "beat-this-final-fp32-v1.mlmodelc.zip")
        #expect(grade.tamanho == 75_403_806)
        #expect(grade.sha256 == "6b5740d5b25a5c17be809cbf19bea78490637f409189f77af423f4cfb5919c0b")
        #expect(grade.pastaDoModelo == "beat-this-final-fp32-v1.mlmodelc")
        let refino = try #require(ModelosOpcionais.refinoVocal)
        #expect(refino.url.absoluteString == base + "melband-roformer-vocals-gpu-v2.mlmodelc.zip")
        #expect(refino.tamanho == 71_561_505)
        #expect(refino.sha256 == "7c46fcf7068e5b2933dfa6ff75cdf271f6983f3ce09d8b5dc6fd297f73708250")
        #expect(ModelosOpcionais.grade.reserva == ModelosOpcionais.gradeNeuralSmall)
        #expect(ModelosOpcionais.refino.reserva == ModelosOpcionais.refinoVocalV1)
    }

    @Test("quem só tem o modelo de reserva não recebe o aviso de modelo faltando")
    func reservaConta() async throws {
        let (peso, bytes, host) = try zipDe(Referencias.versionada("grade-neural/grade-sintetica.mlmodelc"), nome: "reserva")
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: bytes))
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let modelo = ModeloOpcional(id: "x", nome: "X", usadoPor: "teste", descritor: ModelosOpcionais.gradeNeural, reserva: peso)
        #expect(await !modelo.pronto(pasta: pasta))
        _ = try await GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada()).garantir()
        #expect(await modelo.pronto(pasta: pasta))
        #expect(await !ModeloOpcional(id: "x", nome: "X", usadoPor: "teste", descritor: ModelosOpcionais.gradeNeural).pronto(pasta: pasta))
    }

    @Test("o diretor espacial (tarefa 48.7): só depois de baixado e conferido abre no CoreML, com o identificador do descritor")
    func diretorEspacialInstalado() async throws {
        let modelo = Referencias.versionada("espacial-atmos/coreml/espacial-sintetico.mlmodelc")
        let (peso, bytes, host) = try zipDe(modelo, nome: "espacial", pastaDoModelo: "espacial-sintetico.mlmodelc")
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: bytes))
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        #expect(try await ModelosOpcionais.diretorEspacialInstalado(descritor: peso, pasta: pasta) == nil)  // nunca baixa
        #expect(CentralDePesosSimulada.compartilhada.pedidos(host) == 0)
        _ = try await GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada()).garantir()
        let diretor = try #require(try await ModelosOpcionais.diretorEspacialInstalado(descritor: peso, pasta: pasta))
        #expect(diretor.identificador == "espacial-atmos-v1-" + peso.sha256.prefix(12))
    }

    @Test("o zip baixado e conferido é extraído: a pasta do modelo abre no CoreML; um zip sem a pasta esperada não deixa nada além do zip; apagar tira os dois")
    func zip() async throws {
        let modelo = Referencias.versionada("grade-neural/grade-sintetica.mlmodelc")
        let (peso, bytes, host) = try zipDe(modelo, nome: "grade")
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: bytes))
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let pesos = GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada())
        #expect(await pesos.situacao() == .ausente)
        let caminho = try await pesos.garantir()
        #expect(caminho == pesos.caminhoDoModelo && caminho.lastPathComponent == "grade-sintetica.mlmodelc")
        #expect(conteudo(de: pasta) == ["grade-sintetica.mlmodelc", "grade.mlmodelc.zip"], "\(conteudo(de: pasta))")
        let grade = try ModeloDeGradeCoreML(compilado: caminho, identificador: "baixado")
        #expect(try grade.logits(janela: [Float](repeating: 0, count: 1500 * 128)).beat.allSatisfy { $0 == -4 })
        // a pasta apagada volta do zip conferido, sem baixar de novo
        try FileManager.default.removeItem(at: caminho)
        let pedidos = CentralDePesosSimulada.compartilhada.pedidos(host)
        #expect(try await pesos.garantir() == caminho && FileManager.default.fileExists(atPath: caminho.appendingPathComponent("model.mil").path))
        #expect(CentralDePesosSimulada.compartilhada.pedidos(host) == pedidos)
        // instalado e conferido, o catálogo dos opcionais abre o modelo
        let instalado = try #require(try await ModelosOpcionais.gradeInstalada(descritor: peso, pasta: pasta))
        #expect(instalado.identificador == "beat-this-final-fp32-v1-" + peso.sha256.prefix(12))
        // com o descritor padrão ausente, vale o small de reserva, com o nome dele (que entra na chave do cache); com outro descritor, não
        let reserva = try #require(try await ModelosOpcionais.gradeInstalada(reserva: peso, pasta: pasta))
        #expect(reserva.identificador == "beat-this-small-fp32-v1-" + peso.sha256.prefix(12))
        #expect(try await ModelosOpcionais.gradeInstalada(descritor: nil, pasta: pasta) == nil)
        try await pesos.apagar()
        #expect(conteudo(de: pasta).isEmpty)

        // um zip conferido que não traz a pasta do modelo
        let outra = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: outra) }
        let vazia = outra.appendingPathComponent("outra-coisa", isDirectory: true)
        try FileManager.default.createDirectory(at: vazia, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: vazia.appendingPathComponent("a.txt"))
        let (pesoRuim, bytesRuins, hostRuim) = try zipDe(vazia, nome: "ruim")
        CentralDePesosSimulada.compartilhada.registrar(hostRuim, .dados(status: 200, corpo: bytesRuins))
        let pastaRuim = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pastaRuim) }
        let ruim = GerenciadorDePesos(peso: pesoRuim, pasta: pastaRuim, sessao: sessaoSimulada())
        await #expect(throws: ErroDosPesos.gravacao("ruim.mlmodelc.zip não traz a pasta grade-sintetica.mlmodelc")) { _ = try await ruim.garantir() }
        #expect(conteudo(de: pastaRuim) == ["ruim.mlmodelc.zip"], "\(conteudo(de: pastaRuim))")
    }

    @Test("um .mlmodelc.zip conferido que o ditto não abre (não é um zip): erro de gravação, e só o zip fica")
    func zipQueODittoRecusa() async throws {
        let bytes = Data("isto não é um zip".utf8)
        let host = "modelos-quebrado-\(UUID().uuidString.lowercased()).teste"
        let peso = PesoDoModelo(arquivo: "quebrado.mlmodelc.zip", tamanho: Int64(bytes.count),
                                sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                                base: URL(string: "https://\(host)/m/")!, pastaDoModelo: "quebrado.mlmodelc")
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: bytes))
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let pesos = GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada())
        await #expect(throws: ErroDosPesos.gravacao("quebrado.mlmodelc.zip não traz a pasta quebrado.mlmodelc")) { _ = try await pesos.garantir() }
        #expect(conteudo(de: pasta) == ["quebrado.mlmodelc.zip"], "\(conteudo(de: pasta))")
        #expect(await pesos.situacao() == .verificado, "o zip conferido fica")
    }

    @Test("o modelo de pitch vocal (Frente 2): o zip instala o .mlmodelc, abre no CoreML com identificador versionado e sem descritor devolve nil")
    func pitchVocal() async throws {
        let modelo = Referencias.versionada("pitch-vocal/pitch-sintetico.mlmodelc")
        let (peso, bytes, host) = try zipDe(modelo, nome: "swift-f0-teste", pastaDoModelo: "pitch-sintetico.mlmodelc")
        CentralDePesosSimulada.compartilhada.registrar(host, .dados(status: 200, corpo: bytes))
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        #expect(try await ModelosOpcionais.pitchVocalInstalado(descritor: peso, pasta: pasta) == nil)
        #expect(try await ModelosOpcionais.pitchVocalInstalado(descritor: nil, pasta: pasta) == nil)
        _ = try await GerenciadorDePesos(peso: peso, pasta: pasta, sessao: sessaoSimulada()).garantir()
        let instalado = try #require(try await ModelosOpcionais.pitchVocalInstalado(descritor: peso, pasta: pasta))
        #expect(instalado.identificador == "swift-f0-fp32-v1-" + peso.sha256.prefix(12))
    }

    @Test("os modelos da Frente 3 (Mel-Band RoFormer e DrumSep): o zip instala o .mlmodelc, devolve a pasta verificada e sem descritor devolve nil")
    func frente3() async throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let (pesoRF, bytesRF, hostRF) = try zipDe(Referencias.versionada("roformer/roformer-fp16.mlmodelc"), nome: "roformer-teste", pastaDoModelo: "roformer-fp16.mlmodelc")
        CentralDePesosSimulada.compartilhada.registrar(hostRF, .dados(status: 200, corpo: bytesRF))
        #expect(try await ModelosOpcionais.refinoVocalInstalado(descritor: pesoRF, pasta: pasta) == nil)
        #expect(try await ModelosOpcionais.refinoVocalInstalado(descritor: nil, pasta: pasta) == nil)
        _ = try await GerenciadorDePesos(peso: pesoRF, pasta: pasta, sessao: sessaoSimulada()).garantir()
        let urlRF = try #require(try await ModelosOpcionais.refinoVocalInstalado(descritor: pesoRF, pasta: pasta))
        #expect(try ModeloDeRefinoVocalCoreML(compilado: urlRF, identificador: "rf").bloco == 4096)

        let (pesoDS, bytesDS, hostDS) = try zipDe(Referencias.versionada("separacao-coreml/separacao-fp16.mlmodelc"), nome: "drumsep-teste", pastaDoModelo: "separacao-fp16.mlmodelc")
        CentralDePesosSimulada.compartilhada.registrar(hostDS, .dados(status: 200, corpo: bytesDS))
        #expect(try await ModelosOpcionais.drumSplitterInstalado(descritor: pesoDS, pasta: pasta) == nil)
        #expect(try await ModelosOpcionais.drumSplitterInstalado(descritor: nil, pasta: pasta) == nil)
        _ = try await GerenciadorDePesos(peso: pesoDS, pasta: pasta, sessao: sessaoSimulada()).garantir()
        let urlDS = try #require(try await ModelosOpcionais.drumSplitterInstalado(descritor: pesoDS, pasta: pasta))
        #expect(try ModeloDeSeparacaoCoreML(compilado: urlDS, identificador: "ds").bloco == 4096)
    }
}
