import Darwin
import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 9.4: rm_medir_audio só com `lufs_integrado`, igual ao LUFS do pyloudnorm que a tarefa 6.5 já confere.

@Suite("rm_medir_audio")
struct MedicaoTests {
    private func seno(segundos: Double, amplitude: Float, taxa: Double = 44100, canais: Int = 1) throws -> AudioNativo {
        try AudioNativo.construir(canais: canais, amostras: Int(segundos * taxa), taxa: taxa) { _, buffer in
            for i in buffer.indices { buffer[i] = amplitude * Float(sin(2 * Double.pi * 997 * Double(i) / taxa)) }
        }
    }

    @Test("o LUFS de um seno sai como o do pyloudnorm, igual ao da primitiva de diagnóstico, e o ganho soma em dB")
    func lufsDeUmSeno() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let audio = try seno(segundos: 3, amplitude: 0.5)
        let medido = try #require(try await motor.medir(audio).lufsIntegrado)
        // valor do pyloudnorm 0.2.0 para o mesmo sinal float32 (seno de 997 Hz, amplitude 0,5, 3 s, 44.100 Hz): -9.073003738035299
        #expect(abs(medido - (-9.073003738035299)) < 1e-6, "medido \(medido)")
        let diagnostico = try diagnosticar("lufs", entrada: audio.handle)
        #expect(medido == numero(diagnostico["lufs"]), "rm_medir_audio e a primitiva lufs usam o mesmo código")
        let metade = try seno(segundos: 3, amplitude: 0.25)
        let medidoMetade = try #require(try await motor.medir(metade).lufsIntegrado)
        #expect(abs((medido - medidoMetade) - 20 * log10(2.0)) < 0.001)
    }

    @Test("silêncio vira nil, áudio com menos de 0,4 s e métrica desconhecida viram erro com mensagem")
    func casosDeBorda() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let silencio = try seno(segundos: 2, amplitude: 0)
        #expect(try await motor.medir(silencio).lufsIntegrado == nil)
        let curto = try seno(segundos: 0.39, amplitude: 0.5)
        let erro = await #expect(throws: ErroDoMotor.self) { try await motor.medir(curto) }
        #expect(erro == .entrada("Áudio curto demais para medir loudness (mínimo de 0,4 s)."))
        let limite = try seno(segundos: 0.4, amplitude: 0.5)
        #expect(try await motor.medir(limite).lufsIntegrado != nil)

        // métrica que não existe: a ABI diz isso, sem inventar número (as métricas v2 da tarefa 30.3 têm testes em MetricasV2Tests)
        let motorC = rm_motor_criar(nil)
        defer { rm_motor_destruir(motorC) }
        var json: OpaquePointer?, mensagem: OpaquePointer?
        let status = rm_medir_audio(motorC, nil, limite.handle, #"{"metricas": ["lufs_integrado", "inexistente"]}"#, &json, &mensagem)
        #expect(status == RM_ERRO_ENTRADA && json == nil)
        #expect(consumir(mensagem) == "Métrica desconhecida: inexistente.")
        // opções ausentes: o padrão é lufs_integrado, no formato do Modelo 8 (ABI 3)
        var padrao: OpaquePointer?, semErro: OpaquePointer?
        #expect(rm_medir_audio(motorC, nil, limite.handle, nil, &padrao, &semErro) == RM_OK)
        let texto = consumir(padrao)
        #expect(texto.hasPrefix(#"{"global":{"lufs_integrado":"#), "\(texto)")
        // áudio não selado e ponteiros nulos
        let aberto = rm_audio_criar(1, 44100, 44100)
        defer { rm_audio_destruir(aberto) }
        var j2: OpaquePointer?, e2: OpaquePointer?
        #expect(rm_medir_audio(motorC, nil, aberto, nil, &j2, &e2) == RM_ERRO_ENTRADA)
        _ = consumir(e2)
        var e3: OpaquePointer?
        #expect(rm_medir_audio(motorC, nil, nil, nil, nil, &e3) == RM_ERRO_ENTRADA)
        _ = consumir(e3)
    }

    @Test("a música de teste do motor mede o mesmo pelo Swift e pela primitiva, em todos os stems")
    func musicaDeTeste() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        for audio in [mix, stems.drums, stems.bass, stems.other, stems.vocals] {
            let medido = try #require(try await motor.medir(audio).lufsIntegrado)
            #expect(medido == numero(try diagnosticar("lufs", entrada: audio.handle)["lufs"]))
            #expect(medido > -60 && medido < 0)
        }
    }
}

// Tarefa 16.3: `REMIX_MEDIR=1` registra o tempo e o pico de memória (`phys_footprint`) do render completo, do preview de duas seções e do re-render
// com o cache de compassos quente. Só imprime: não há asserção sobre os números.
// O pico de memória é o do processo inteiro desde o início: rode esta suíte sozinha (`--filter MedicaoDoRender`) para ele ser só do render.

// Tarefa 25.7: com os pesos já em `Modelos/`, o pipeline inteiro (separação nativa, análise, regras, render, crítica e MIDI) roda sem rede.
// A sessão dos pesos falha toda requisição como "sem internet" e conta as tentativas: nenhuma pode acontecer.
final class RedeDesligadaNoMotor: URLProtocol, @unchecked Sendable {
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
}

@Suite("Pipeline sem rede depois dos pesos (REMIX_TESTES_LENTOS=1)", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["REMIX_TESTES_LENTOS"] == "1"))
struct PipelineSemRedeTests {
    @Test("separação nativa, análise, regras, render, crítica e MIDI de 40 s da música de teste, sem nenhuma requisição de rede")
    func pipelineCompletoOffline() async throws {
        try PesosLocais.exigir()
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("offline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let configuracao = URLSessionConfiguration.ephemeral
        configuracao.protocolClasses = [RedeDesligadaNoMotor.self]
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos"), sessao: URLSession(configuration: configuracao))
        _ = try await pesos.usarArquivoLocal(PesosLocais.url)
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 256)
        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos"))
        let pipeline = Pipeline(motor: motor, repositorio: repositorio, caches: GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches")),
                                cofre: CofreDeChavesEmMemoria(), pesos: pesos)
        let (mix, _) = try await motor.gerarMusicaDeTeste()
        let musica = raiz.appendingPathComponent("musica.wav")
        try await motor.gravarWAV(try mix.recorte(inicio: 30, fim: 70), em: musica, bits: 16)
        let projeto = try await repositorio.criar(nome: "offline")
        _ = try await repositorio.importarMusica(musica, em: projeto.id)

        var opcoes = OpcoesDoJob()
        opcoes.planejador = .regras  // sem Gemini: o único cliente de rede que sobra é o download dos pesos
        opcoes.estilo = "house"
        let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
        let leitor = Task { var logs: [String] = []; for await e in fluxo { if case .etapa(let t, _) = e { logs.append(t) } }; return logs }
        let r = try await pipeline.executar(.completo, projeto: projeto.id, opcoes: opcoes, eventos: continuacao)
        continuacao.finish()
        let logs = await leitor.value
        #expect(logs.contains("Separando stems com Demucs (pode levar alguns minutos na CPU)..."))
        #expect(r.stems == ["vocals", "drums", "bass", "other"])
        let render = try #require(r.render)
        #expect(render.arquivos.contains("remix.wav") && render.arquivos.contains("arranjo.mid"))
        #expect(RedeDesligadaNoMotor.pedidos == 0, "o pipeline tentou a rede \(RedeDesligadaNoMotor.pedidos) vez(es)")
        print("SEM REDE: pipeline completo de 40 s, \(logs.count) etapas, render \(render.job), 0 requisições")
    }
}
