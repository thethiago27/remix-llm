import Foundation
import Synchronization
import Testing
@testable import RemixCore

@Suite("O motor de blocos dos separadores em CoreML")
struct MotorDeBlocosTests {
    private static let bloco = 64

    private func mix(_ n: Int) throws -> AudioNativo {
        try AudioNativo.construir(canais: 2, amostras: n, taxa: 44_100) { canal, buffer in
            for i in 0..<n { buffer[i] = Float(sin(Double(i) / (canal == 0 ? 7 : 11))) * 0.4 }
        }
    }

    private func contrato(uteis: Int = 2) -> MotorDeBlocos.Contrato {
        .init(bloco: Self.bloco, faixas: 2, faixasUteis: uteis, media: 0.1, desvio: 0.5, nome: "o modelo")
    }

    @Test("prever vários blocos ao mesmo tempo dá, bit a bit, o mesmo resultado de um por vez", arguments: [2, 3, 8])
    func mesmoResultado(simultaneas: Int) async throws {
        let mix = try mix(1000)
        // uma conta que depende do bloco inteiro, para uma troca de ordem aparecer; e o primeiro bloco do grupo é o mais lento
        let prever: @Sendable ([Float]) async throws -> [Float] = { entrada in
            if entrada[0] < 0 { try await Task.sleep(for: .milliseconds(2)) }
            let soma = entrada.reduce(0, +)
            return entrada.map { $0 * 0.7 + soma * 0.01 }
        }
        func rodar(_ simultaneas: Int) async throws -> (saida: [Float], fracoes: [Double]) {
            var fracoes: [Double] = []
            let saida = try await MotorDeBlocos.processar(mix, contrato: contrato(), simultaneas: simultaneas, progresso: { fracoes.append($0) },
                                                    cancelado: { false }, prever: prever)
            return (saida, fracoes)
        }
        let umPorVez = try await rodar(1), juntos = try await rodar(simultaneas)
        #expect(juntos.saida == umPorVez.saida)
        #expect(juntos.fracoes == umPorVez.fracoes && juntos.fracoes.last == 1)
    }

    @Test("os blocos rodam mesmo ao mesmo tempo, sem passar do limite; um erro em qualquer um deles sai")
    func simultaneidadeEErro() async throws {
        struct Falha: Error {}
        let contagem = Mutex((agora: 0, maximo: 0, total: 0))
        _ = try await MotorDeBlocos.processar(try mix(1000), contrato: contrato(), simultaneas: 3, progresso: { _ in }, cancelado: { false }) { entrada in
            contagem.withLock { $0.agora += 1; $0.maximo = max($0.maximo, $0.agora) }
            try await Task.sleep(for: .milliseconds(50))
            contagem.withLock { $0.agora -= 1 }
            return entrada
        }
        #expect((2...3).contains(contagem.withLock { $0.maximo }))
        await #expect(throws: Falha.self) {
            _ = try await MotorDeBlocos.processar(try mix(1000), contrato: contrato(), simultaneas: 3, progresso: { _ in }, cancelado: { false }) { entrada in
                if contagem.withLock({ $0.total += 1; return $0.total }) == 5 { throw Falha() }
                return entrada
            }
        }
    }

    @Test("um bloco com NaN é refeito com o pico em 1 e volta à escala; se continuar com NaN, é erro")
    func blocoComNaN() async throws {
        // como o HTDemucs em FP16: abaixo de um nível, o bloco inteiro sai NaN; acima, a saída acompanha a entrada
        let baixo = try AudioNativo.construir(canais: 2, amostras: 500, taxa: 44_100) { _, b in for i in 0..<500 { b[i] = sin(Float(i) / 7) * 1e-4 } }
        let semMedia = MotorDeBlocos.Contrato(bloco: Self.bloco, faixas: 2, faixasUteis: 2, nome: "o modelo")
        let saida = try await MotorDeBlocos.processar(baixo, contrato: semMedia, simultaneas: 3, progresso: { _ in }, cancelado: { false }) { entrada in
            (entrada.map(abs).max() ?? 0) < 0.01 ? entrada.map { _ in .nan } : entrada
        }
        let esperado = baixo.copiarCanal(0) + baixo.copiarCanal(1)
        #expect(zip(saida, esperado).allSatisfy { abs($0 - $1) < 1e-9 })
        await #expect(throws: ErroDaSeparacaoCoreML.self) {
            _ = try await MotorDeBlocos.processar(baixo, contrato: semMedia, simultaneas: 3, progresso: { _ in }, cancelado: { false }) { $0.map { _ in .nan } }
        }
    }

    @Test("finitos acha um NaN ou um infinito em qualquer posição")
    func achaInvalidos() {
        #expect(MotorDeBlocos.finitos([]) && MotorDeBlocos.finitos([Float](repeating: .greatestFiniteMagnitude, count: 99)))
        for invalido in [Float.nan, .infinity, -.infinity] {
            for i in [0, 50, 98] {
                var x = [Float](repeating: 1, count: 99)
                x[i] = invalido
                #expect(!MotorDeBlocos.finitos(x))
            }
        }
    }

    @Test("só as faixas úteis são acumuladas, iguais às do resultado inteiro")
    func faixasUteis() async throws {
        let mix = try mix(500)
        func rodar(_ uteis: Int) async throws -> [Float] {
            try await MotorDeBlocos.processar(mix, contrato: contrato(uteis: uteis), simultaneas: 1, progresso: { _ in }, cancelado: { false }) { $0 }
        }
        let uma = try await rodar(1), duas = try await rodar(2)
        #expect(uma == Array(duas[0..<500]))
    }

    @Test("quantos blocos cabem: um sempre, e os outros só com memória de sobra e até o máximo do modelo")
    func quantosCabem() {
        func n(_ limite: UInt64, maximo: Int = 3) -> Int {
            MotorDeBlocos.simultaneas(maximo: maximo, extraPorBloco: 300, necessaria: 1000, limite: limite)
        }
        #expect(n(0) == 1 && n(1000) == 1 && n(1299) == 1 && n(1300) == 2 && n(1600) == 3 && n(1_000_000) == 3)
        #expect(n(1_000_000, maximo: 1) == 1)
    }

    // 0,02 s sozinho; na suíte inteira ele divide as threads com testes de minutos, daí o limite largo
    @Test("muitas separações ao mesmo tempo, mais do que as threads do Swift Concurrency, terminam", .timeLimit(.minutes(10)))
    func semTravar() async throws {
        let modelo = try ModeloDeRefinoVocalCoreML(compilado: Referencias.versionada("roformer/roformer-fp16.mlmodelc"), identificador: "rf")
        let mix = try mix(20_000)
        let quantas = 4 * ProcessInfo.processInfo.activeProcessorCount
        try await withThrowingTaskGroup(of: Int.self) { grupo in
            for _ in 0..<quantas {
                grupo.addTask { try await RefinoVocalEmBlocos.separarVocal(mix, modelo: modelo, simultaneas: 2).count }
            }
            for try await n in grupo { #expect(n == 40_000) }
        }
    }
}
