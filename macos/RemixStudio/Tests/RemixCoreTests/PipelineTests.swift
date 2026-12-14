import Foundation
import Testing
@testable import RemixCore

/// Toda requisição falha como sem rede, e cada uma é contada: o pipeline não pode usar a rede sem a confirmação do usuário.
final class RedeDesligada: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) private static var contagem = 0
    private static let trava = NSLock()
    static var pedidos: Int { trava.lock(); defer { trava.unlock() }; return contagem }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.trava.lock(); Self.contagem += 1; Self.trava.unlock()
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    static func sessao() -> URLSession {
        let configuracao = URLSessionConfiguration.ephemeral
        configuracao.protocolClasses = [RedeDesligada.self]
        return URLSession(configuration: configuracao)
    }
}

private func regras(_ estilo: String) -> OpcoesDoJob {
    var opcoes = OpcoesDoJob()
    opcoes.planejador = .regras
    opcoes.estilo = estilo
    opcoes.bpmAlvo = 124
    return opcoes
}

@Suite("Pipeline (Componente 6, _rodar_pipeline)", .serialized)
struct PipelineTests {
    @Test("48.8: os buses pedidos ao motor: nada sem stems nem Atmos, os 7 padrão com os stems, os 9 slots espaciais com o Atmos, e os dois juntos sem repetir o fx, com os padrão primeiro")
    func busesDoRender() {
        var opcoes = OpcoesDoJob()
        opcoes.exportarStems = false
        opcoes.exportarAtmos = false
        #expect(Pipeline.busesDoRender(opcoes).isEmpty)
        opcoes.exportarStems = true
        #expect(Pipeline.busesDoRender(opcoes) == Pipeline.buses)
        opcoes.exportarAtmos = true
        let ambos = Pipeline.busesDoRender(opcoes)
        #expect(Set(ambos) == Set(Pipeline.buses).union(ContratoEspacial.slots) && ambos.count == Set(ambos).count, "\(ambos)")
        #expect(Array(ambos.prefix(Pipeline.buses.count)) == Pipeline.buses)
        opcoes.exportarStems = false
        #expect(Pipeline.busesDoRender(opcoes) == ContratoEspacial.slots)
    }
}
