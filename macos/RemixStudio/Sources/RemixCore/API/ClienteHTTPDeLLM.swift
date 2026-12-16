import Foundation

// O HTTP comum aos provedores (Reqs 24, 25.5, 53.1–53.3): `URLSession` efêmera, timeout, chave só no cabeçalho, política de novas
// tentativas, cancelamento cooperativo e log e erros sem a chave. Cada provedor entra só com o dialeto (`DialetoHTTP`): o cabeçalho da
// chave e a leitura do corpo de erro. Os transportes (`TransporteInteractions`, `TransporteMetaResponses`) montam as rotas e os corpos e
// delegam a execução a este cliente.

/// O que muda no HTTP de um provedor para outro.
public protocol DialetoHTTP: ProvedorDeLLM {
    /// Põe a chave no cabeçalho da requisição (nunca na URL).
    static func autenticar(_ requisicao: inout URLRequest, chave: String)
    /// A mensagem do objeto de erro do corpo; `nil` deixa o corpo inteiro como mensagem.
    static func mensagem(doErro erro: ObjetoJSON) -> String?
    /// O atraso, em segundos, que o corpo do erro pede antes da nova tentativa; tem precedência sobre o `Retry-After`.
    static func atrasoPedido(noErro erro: ObjetoJSON) -> Double?
}

public extension DialetoHTTP {
    static func atrasoPedido(noErro erro: ObjetoJSON) -> Double? { nil }
}

/// Quando e quanto esperar para repetir uma requisição. Uma só para todos os provedores.
public struct PoliticaDeNovasTentativas: Sendable, Equatable {
    public static let statusPadrao: Set<Int> = [429, 500, 503, 504]
    public static let atrasosPadraoSegundos: [Double] = [1.0, 2.0, 4.0]

    /// Quantas vezes, no máximo, uma requisição é repetida depois da primeira.
    public let maximo: Int
    /// Os status HTTP que podem ser repetidos.
    public let status: Set<Int>
    /// O atraso de cada nova tentativa quando o servidor não pede outro; a última posição vale para as seguintes.
    public let atrasosSegundos: [Double]

    public init(maximo: Int = 3, status: Set<Int> = Self.statusPadrao, atrasosSegundos: [Double] = Self.atrasosPadraoSegundos) {
        self.maximo = max(0, maximo)
        self.status = status
        self.atrasosSegundos = atrasosSegundos
    }

    func repete(status: Int, tentativa: Int) -> Bool { self.status.contains(status) && tentativa < maximo }

    func repeteFalhaDeRede(tentativa: Int) -> Bool { tentativa < maximo }

    func atraso(tentativa: Int) -> Double {
        guard !atrasosSegundos.isEmpty else { return 1.0 }
        return atrasosSegundos[min(tentativa, atrasosSegundos.count - 1)]
    }
}

/// Executa as requisições de um provedor. Os erros saem como `ErroDoProvedor<Provedor>` já sanitizados, ou `CancellationError`.
public struct ClienteHTTPDeLLM<Provedor: DialetoHTTP>: Sendable {
    public typealias Espera = @Sendable (Duration) async throws -> Void
    public typealias RegistradorDeLog = @Sendable (String) -> Void
    typealias Erro = ErroDoProvedor<Provedor>

    public let sessao: URLSession
    public let timeout: TimeInterval
    public let politica: PoliticaDeNovasTentativas
    private let esperar: Espera
    private let aoRegistrarLog: RegistradorDeLog?

    public init(sessao: URLSession, timeout: TimeInterval, politica: PoliticaDeNovasTentativas = PoliticaDeNovasTentativas(),
                esperar: @escaping Espera = { duracao in try await Task.sleep(for: duracao) }, aoRegistrarLog: RegistradorDeLog? = nil) {
        self.sessao = sessao
        self.timeout = timeout
        self.politica = politica
        self.esperar = esperar
        self.aoRegistrarLog = aoRegistrarLog
    }

    /// A chave aparada; vazia lança `semChave` antes de qualquer requisição.
    func chaveLimpa(_ chave: String) throws -> String {
        let limpa = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpa.isEmpty else { throw Erro.semChave }
        return limpa
    }

    /// Uma requisição com o timeout do cliente e a chave no cabeçalho do provedor; com corpo, JSON compacto.
    func requisicao(_ metodo: String, _ url: URL, corpo: JSONValor? = nil, chave: String) -> URLRequest {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = metodo
        if corpo != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        Provedor.autenticar(&req, chave: chave)
        if let corpo { req.httpBody = Data(EscritorJSON.escrever(corpo, indentacao: nil).utf8) }
        return req
    }

    // MARK: - Execução e novas tentativas

    func executar(_ request: URLRequest, chave: String) async throws -> Data {
        var tentativa = 0
        while true {
            try Task.checkCancellation()
            do {
                let (dados, resposta) = try await dadosComCancelamento(for: request)
                try Task.checkCancellation()

                guard let http = resposta as? HTTPURLResponse else {
                    throw Erro.rede("Resposta HTTP inválida.")
                }
                if (200...299).contains(http.statusCode) {
                    return dados
                }

                let status = http.statusCode
                if status == 401 || status == 403 {
                    let msg = Provedor.mensagemAutenticacaoInvalida
                    registrarLog("\(Provedor.nome) HTTP \(status): \(msg)", chave: chave)
                    throw Erro.http(status: status, mensagem: msg)
                }

                let detalhes = extrairErroHTTP(dados: dados, resposta: http, chave: chave)
                if politica.repete(status: status, tentativa: tentativa) {
                    let atraso = detalhes.atrasoPedido ?? politica.atraso(tentativa: tentativa)
                    registrarLog(
                        "\(Provedor.nome) HTTP \(status) (tentativa \(tentativa + 1)/\(politica.maximo + 1)); aguardando \(String(format: "%.2f", atraso)) s.",
                        chave: chave
                    )
                    tentativa += 1
                    try await esperar(.seconds(atraso))
                    continue
                }

                registrarLog("\(Provedor.nome) HTTP \(status): \(detalhes.mensagem)", chave: chave)
                throw Erro.http(status: status, mensagem: detalhes.mensagem)
            } catch is CancellationError {
                throw CancellationError()
            } catch let erro as Erro {
                throw erro.sanitizado(chave: chave)
            } catch let urlError as URLError {
                if urlError.code == .cancelled || Task.isCancelled {
                    throw CancellationError()
                }
                let mensagem = SanitizadorDeChave.sanitizar(urlError.localizedDescription, chave: chave)
                if Self.ehErroDeRedeTransitorio(urlError), politica.repeteFalhaDeRede(tentativa: tentativa) {
                    let atraso = politica.atraso(tentativa: tentativa)
                    registrarLog(
                        "Falha de rede transitória \(Provedor.nome(.em)) (tentativa \(tentativa + 1)/\(politica.maximo + 1)): \(mensagem); aguardando \(String(format: "%.2f", atraso)) s.",
                        chave: chave
                    )
                    tentativa += 1
                    try await esperar(.seconds(atraso))
                    continue
                }
                registrarLog("Falha de rede \(Provedor.nome(.em)): \(mensagem)", chave: chave)
                throw Erro.rede(mensagem)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                let ns = error as NSError
                if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                    throw CancellationError()
                }
                let mensagem = SanitizadorDeChave.sanitizar(error.localizedDescription, chave: chave)
                registrarLog("Falha inesperada no transporte \(Provedor.nome): \(mensagem)", chave: chave)
                throw Erro.rede(mensagem)
            }
        }
    }

    private func dadosComCancelamento(for request: URLRequest) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        let caixa = CaixaDeTarefaURL()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuacao in
                let task = sessao.dataTask(with: request) { dados, resposta, erro in
                    if let erro {
                        if let urlErr = erro as? URLError, urlErr.code == .cancelled {
                            caixa.concluir(com: .failure(CancellationError()))
                        } else if (erro as NSError).domain == NSURLErrorDomain,
                                  (erro as NSError).code == NSURLErrorCancelled {
                            caixa.concluir(com: .failure(CancellationError()))
                        } else {
                            caixa.concluir(com: .failure(erro))
                        }
                        return
                    }
                    guard let dados, let resposta else {
                        caixa.concluir(com: .failure(Erro.rede("Resposta vazia da sessão HTTP.")))
                        return
                    }
                    caixa.concluir(com: .success((dados, resposta)))
                }
                if caixa.iniciar(continuacao: continuacao, tarefa: task) {
                    task.resume()
                }
            }
        } onCancel: {
            caixa.cancelar()
        }
    }

    private static func ehErroDeRedeTransitorio(_ erro: URLError) -> Bool {
        switch erro.code {
        case .cancelled, .badURL, .unsupportedURL:
            return false
        default:
            return true
        }
    }

    private func registrarLog(_ mensagem: String, chave: String) {
        aoRegistrarLog?(SanitizadorDeChave.sanitizar(mensagem, chave: chave))
    }

    // MARK: - Corpo de erro e atraso pedido

    private struct DetalhesErroHTTP {
        let mensagem: String
        let atrasoPedido: Double?
    }

    /// A mensagem vem do objeto `error` (ou da raiz) pelo dialeto do provedor; o atraso, do corpo (dialeto) ou do `Retry-After` em segundos.
    private func extrairErroHTTP(dados: Data, resposta: HTTPURLResponse, chave: String) -> DetalhesErroHTTP {
        let textoBruto = String(decoding: dados, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        var mensagem = textoBruto
        var atraso: Double?

        if !textoBruto.isEmpty, case .objeto(let raiz)? = try? LeitorJSON.ler(textoBruto) {
            let alvo: ObjetoJSON = if case .objeto(let erro) = raiz["error"] { erro } else { raiz }
            if let msg = Provedor.mensagem(doErro: alvo) {
                mensagem = msg
            }
            atraso = Provedor.atrasoPedido(noErro: alvo)
        }

        if atraso == nil,
           let cabecalho = resposta.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespacesAndNewlines),
           let segs = Double(cabecalho), segs.isFinite, segs >= 0 {
            atraso = segs
        }

        return DetalhesErroHTTP(mensagem: SanitizadorDeChave.sanitizar(mensagem, chave: chave), atrasoPedido: atraso)
    }
}

/// Coordena cancelamento seguro e resumo único de `CheckedContinuation` + `URLSessionDataTask` sob Swift 6 concurrency.
private final class CaixaDeTarefaURL: @unchecked Sendable {
    private let trava = NSLock()
    private var tarefa: URLSessionDataTask?
    private var continuacao: CheckedContinuation<(Data, URLResponse), Error>?
    private var cancelada = false

    /// Registra continuação e tarefa atomicamente. Se o cancelamento já ocorreu antes, resume uma única vez com `CancellationError`.
    func iniciar(
        continuacao novaContinuacao: CheckedContinuation<(Data, URLResponse), Error>,
        tarefa novaTarefa: URLSessionDataTask
    ) -> Bool {
        trava.lock()
        if cancelada {
            trava.unlock()
            novaContinuacao.resume(throwing: CancellationError())
            return false
        }
        continuacao = novaContinuacao
        tarefa = novaTarefa
        trava.unlock()
        return true
    }

    /// Resume a continuação exatamente uma vez se ainda estiver pendente.
    func concluir(com resultado: Result<(Data, URLResponse), Error>) {
        trava.lock()
        let cont = continuacao
        continuacao = nil
        tarefa = nil
        trava.unlock()
        cont?.resume(with: resultado)
    }

    /// Cancela a tarefa em andamento (se já iniciada) e resume a continuação pendente com `CancellationError` exatamente uma vez.
    func cancelar() {
        trava.lock()
        cancelada = true
        let atualTarefa = tarefa
        let cont = continuacao
        tarefa = nil
        continuacao = nil
        trava.unlock()

        atualTarefa?.cancel()
        cont?.resume(throwing: CancellationError())
    }
}
