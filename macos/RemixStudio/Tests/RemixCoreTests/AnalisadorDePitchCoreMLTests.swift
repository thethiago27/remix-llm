import CoreML
import Foundation
import Testing
@testable import RemixCore

private final class ModeloDePitchSimulado: ModeloDePitchVocal, @unchecked Sendable {
    let identificador: String
    private let cancelarNaSegunda: Bool
    private var chamadas = 0

    init(identificador: String = "simulado-v1", cancelarNaSegunda: Bool = false) {
        self.identificador = identificador
        self.cancelarNaSegunda = cancelarNaSegunda
    }

    func prever(janela: [Float]) throws -> (pitchHz: [Float], confianca: [Float]) {
        chamadas += 1
        if cancelarNaSegunda && chamadas == 2 {
            throw CancellationError()
        }
        var p = [Float](repeating: 0, count: AnalisadorDePitchVocal.quadrosPorJanela)
        var c = [Float](repeating: 0, count: AnalisadorDePitchVocal.quadrosPorJanela)
        for q in 0..<AnalisadorDePitchVocal.quadrosPorJanela {
            // Cada quadro retorna a amplitude da primeira amostra do seu hop escalada para Hz para validar alinhamento exato das janelas
            let amostra = janela[q * AnalisadorDePitchVocal.hopAmostras]
            p[q] = 100.0 + amostra
            c[q] = amostra > 0 ? 0.95 : 0.0
        }
        return (p, c)
    }
}

private func modeloSintetico() throws -> ModeloDePitchVocalCoreML {
    try ModeloDePitchVocalCoreML(compilado: Referencias.versionada("pitch-vocal/pitch-sintetico.mlmodelc"), identificador: "pitch-sintetico-v1")
}

/// Um tom estéreo de 220 Hz a 44,1 kHz.
private func tomEstereo(segundos: Double) throws -> AudioNativo {
    let sr = 44100.0
    let n = Int(sr * segundos)
    return try AudioNativo.construir(canais: 2, amostras: n, taxa: sr) { _, buffer in
        for i in 0..<n { buffer[i] = Float(0.35 * sin(2.0 * .pi * 220.0 * Double(i) / sr)) }
    }
}

/// O pipeline de verdade com a música de teste, rede desligada e o fornecedor de pitch vocal injetado.
private struct BancadaDoPitch {
    let raiz: URL
    let repositorio: RepositorioDeProjetosEmDisco
    let pipeline: Pipeline

    init(modelo: Pipeline.FornecedorDoModeloDePitchVocal?) {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-pipeline-\(UUID().uuidString)", isDirectory: true)
        repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        pipeline = Pipeline(motor: MotorNativo(threads: 4, cacheDeCompassosMB: 512), repositorio: repositorio,
                            caches: GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true)), cofre: CofreDeChavesEmMemoria(),
                            pesos: GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao()),
                            armazemAB: ArmazemAB(raiz: raiz.appendingPathComponent("AB", isDirectory: true)),
                            modeloDePitchVocal: modelo)
    }

    func rodar(_ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob = OpcoesDoJob()) async throws -> (ResultadoDoJob, [String]) {
        let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
        let leitor = Task { () -> [String] in
            var logs: [String] = []
            for await evento in fluxo { if case .log(let linha) = evento { logs.append(linha) } }
            return logs
        }
        let r: ResultadoDoJob
        do {
            r = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
        } catch {
            continuacao.finish()
            _ = await leitor.value
            throw error
        }
        continuacao.finish()
        return (r, await leitor.value)
    }

    /// A música de teste renderizada pelas regras house com a F-CHOPS-PITCH-NEURAL pedida.
    func renderComFlag() async throws -> (ResultadoDoJob, [String]) {
        let projeto = try await repositorio.criar(nome: "Música de teste")
        _ = try await rodar(.musicaDeTeste, projeto.id)
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .regras
        opcoes.estilo = "house"
        opcoes.flags = ["F-CHOPS-PITCH-NEURAL"]
        return try await rodar(.completo, projeto.id, opcoes)
    }

    func limpar() { try? FileManager.default.removeItem(at: raiz) }
}

@Suite("Analisador de pitch vocal CoreML e cache (F-CHOPS-PITCH-NEURAL)")
struct AnalisadorDePitchCoreMLTests {
    @Test("o modelo sintético em CoreML distingue silêncio de áudio e rejeita janela do tamanho errado")
    func modeloSinteticoCoreML() throws {
        let modelo = try modeloSintetico()
        let n = AnalisadorDePitchVocal.amostrasPorJanela
        let silencio = [Float](repeating: 0, count: n)
        let resSil = try modelo.prever(janela: silencio)
        #expect(resSil.pitchHz.count == AnalisadorDePitchVocal.quadrosPorJanela)
        #expect(resSil.confianca.allSatisfy { $0 == 0 })

        let ativo = [Float](repeating: 0.4, count: n)
        let resAtivo = try modelo.prever(janela: ativo)
        #expect(resAtivo.confianca.allSatisfy { $0 > 0.9 })
        #expect(resAtivo.pitchHz.allSatisfy { abs($0 - 260.0) < 0.01 })

        #expect(throws: ErroDoPitchVocal.modelo("a janela tem 100 amostras, não 16000")) {
            _ = try modelo.prever(janela: [Float](repeating: 0, count: 100))
        }
    }

    @Test("o janelamento sobreposto remenda sinais longos quadro a quadro sem perder bordas, trata vazio e propaga cancelamento")
    func janelamentoSobreposicao() throws {
        #expect(try AnalisadorDePitchVocal.pitch(sinal: [], modelo: ModeloDePitchSimulado()) == nil)

        // > 2,5 s (170 quadros @ 16 kHz / hop 256 -> várias janelas de passo 41 quadros)
        let totalQuadros = 170
        var sinal = [Float](repeating: 0, count: totalQuadros * AnalisadorDePitchVocal.hopAmostras + 100)
        for q in 0..<totalQuadros {
            sinal[q * AnalisadorDePitchVocal.hopAmostras] = Float(q + 1)
        }
        let res = try #require(try AnalisadorDePitchVocal.pitch(sinal: sinal, modelo: ModeloDePitchSimulado()))
        #expect(res.f0Hz.count == totalQuadros)
        #expect(res.confianca.count == totalQuadros)
        for q in 0..<totalQuadros {
            #expect(abs(res.f0Hz[q] - Double(100 + q + 1)) < 1e-4, "quadro \(q): \(res.f0Hz[q])")
            #expect(abs(res.confianca[q] - 0.95) < 1e-6)
        }

        #expect(throws: CancellationError.self) {
            _ = try AnalisadorDePitchVocal.pitch(sinal: sinal, modelo: ModeloDePitchSimulado()) { true }
        }
        #expect(throws: CancellationError.self) {
            _ = try AnalisadorDePitchVocal.pitch(sinal: sinal, modelo: ModeloDePitchSimulado(cancelarNaSegunda: true))
        }
    }

    @Test("o CacheDePitchVocal guarda, reaproveita, invalida por identificador e se refaz de um arquivo corrompido; f0_vocal vai e volta dos detalhes")
    func cacheERoundTrip() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let vocalURL = dir.appendingPathComponent("vocals.wav")
        try await motor.gravarWAV(try tomEstereo(segundos: 1.5), em: vocalURL, bits: 16)

        let cache = CacheDePitchVocal(pasta: dir.appendingPathComponent("cache", isDirectory: true))
        let modelo1 = try modeloSintetico()
        let (primeiro, doCache1) = try await cache.pitchComCache(motor: motor, vocal: vocalURL, modelo: modelo1)
        let pitch1 = try #require(primeiro)
        #expect(!doCache1)
        #expect(pitch1.modelo == "pitch-sintetico-v1")
        #expect(pitch1.taxaHz == 16_000)
        #expect(pitch1.hopAmostras == 256)

        let (segundo, doCache2) = try await cache.pitchComCache(motor: motor, vocal: vocalURL, modelo: modelo1)
        #expect(doCache2)
        #expect(segundo == pitch1)

        // Identificador diferente gera outra chave e recalcula
        let modelo2 = ModeloDePitchSimulado(identificador: "outro-modelo-v2")
        let (terceiro, doCache3) = try await cache.pitchComCache(motor: motor, vocal: vocalURL, modelo: modelo2)
        #expect(!doCache3)
        #expect(terceiro?.modelo == "outro-modelo-v2")

        // Cache corrompido devolve nil e se refaz sem falhar
        let destino = cache.arquivo(vocal: vocalURL, assinatura: try CacheDePitchVocal.assinatura(vocal: vocalURL, modelo: modelo1.identificador))
        try Data("{corrompido".utf8).write(to: destino)
        #expect(try cache.ler(vocal: vocalURL, modelo: modelo1.identificador) == nil)
        let (recalculado, doCache4) = try await cache.pitchComCache(motor: motor, vocal: vocalURL, modelo: modelo1)
        #expect(!doCache4 && recalculado == pitch1)

        // f0_vocal vai e volta pelo JSON (o mesmo objeto que vai aos detalhes; a injeção nos detalhes reais está em pipelineComModelo)
        #expect(PitchVocalNeural(json: pitch1.json) == pitch1)
        #expect(PitchVocalNeural(json: .objeto(ObjetoJSON([("modelo", .texto("x"))]))) == nil)
    }

    @Test("o pipeline de ponta a ponta: com o modelo instalado, o f0_vocal entra nos detalhes e a F-CHOPS-PITCH-NEURAL fica efetiva no render")
    func pipelineComModelo() async throws {
        let bancada = BancadaDoPitch(modelo: { try modeloSintetico() })
        defer { bancada.limpar() }
        let (r, logs) = try await bancada.renderComFlag()
        let render = try #require(r.render)
        #expect(render.flagsEfetivas.contains("F-CHOPS-PITCH-NEURAL"), "efetivas: \(render.flagsEfetivas), logs: \(logs)")
        #expect(logs.contains { $0.hasPrefix("Pitch vocal neural: ") }, "\(logs)")
    }

    @Test("o pipeline sem o modelo: o job segue, avisa no log e o motor desliga a F-CHOPS-PITCH-NEURAL")
    func pipelineSemModelo() async throws {
        let bancada = BancadaDoPitch(modelo: { nil })
        defer { bancada.limpar() }
        let (r, logs) = try await bancada.renderComFlag()
        let render = try #require(r.render)
        #expect(!render.flagsEfetivas.contains("F-CHOPS-PITCH-NEURAL"))
        #expect(logs.contains("Modelo de pitch vocal não instalado: a F-CHOPS-PITCH-NEURAL fica de fora."), "\(logs)")
    }
}
