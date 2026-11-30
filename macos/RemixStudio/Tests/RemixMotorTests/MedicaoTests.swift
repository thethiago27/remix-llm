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
// com o cache de compassos quente, ao lado da linha de base do Python (`linha-de-base-python.json`). Só imprime: não há asserção sobre os números.
// O pico de memória é o do processo inteiro desde o início: rode esta suíte sozinha (`--filter MedicaoDoRender`) para ele ser só do render.

/// O `phys_footprint` atual do processo (`task_vm_info`), lido a cada 20 ms numa thread própria enquanto a medição roda: o pico de cada
/// configuração, que o pico de vida inteira do processo (`ri_lifetime_max_phys_footprint`) não separa.
final class AmostradorDeMemoria: @unchecked Sendable {
    private let trava = NSLock()
    private var maior = 0.0
    private var ligado = false
    private var thread: Thread?

    func atualMB() -> Double {
        var info = task_vm_info_data_t()
        var quantidade = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(quantidade)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &quantidade) }
        }
        return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : .nan
    }

    func comecar() {
        trava.lock(); maior = atualMB(); ligado = true; trava.unlock()
        let t = Thread { [self] in
            while true {
                let agora = atualMB()
                trava.lock()
                guard ligado else { trava.unlock(); return }
                maior = max(maior, agora)
                trava.unlock()
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        thread = t
        t.start()
    }

    func parar() -> Double {
        let ultimo = atualMB()
        trava.lock(); ligado = false; maior = max(maior, ultimo); let valor = maior; trava.unlock()
        return valor
    }
}

/// Pico de `phys_footprint` do processo, em MB (o mesmo número do `/usr/bin/time -l` que mediu o Python).
private func picoDeMemoriaMB() -> Double {
    var info = rusage_info_current()
    let status = withUnsafeMutablePointer(to: &info) { ponteiro in
        ponteiro.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, $0) }
    }
    return status == 0 ? Double(info.ri_lifetime_max_phys_footprint) / 1_048_576 : .nan
}

@Suite("Medição do render (REMIX_MEDIR=1)", .serialized, .enabled(if: ProcessInfo.processInfo.environment["REMIX_MEDIR"] == "1"))
struct MedicaoDoRenderTests {
    @Test("tempo e pico de memória do render completo, do preview e do re-render com cache quente, ao lado do Python")
    func medir() async throws {
        try Referencias.exigirLocais()
        let base = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Referencias.versionada("linha-de-base-python.json"))) as? [String: Any])
        let python = try #require((base["medicoes"] as? [String: [String: Any]])?["render_real_guess_84_compassos"])
        print("MEDIÇÃO Python (Guess, 84 compassos): renderizar \(numero(python["renderizar_s"])) s, total \(numero(python["total_s"])) s, pico \(numero(python["phys_footprint_pico_bytes"]) / 1_048_576) MB")

        let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 2048)
        let musica = try #require(MusicaReal.todas.first { $0.chave == "guess" })
        let (analise, planoJSON, stems) = try await musica.carregar(motor: motor)
        let plano = try Plano(json: planoJSON)
        let relogio = ContinuousClock()

        var completo: ResultadoDoRender?
        let tCompleto = try await relogio.measure { completo = try await motor.renderizar(analise: analise, plano: plano, stems: stems) }
        print("MEDIÇÃO nativo, render completo (cache frio, \(plano.totalCompassos) compassos): \(tCompleto), pico de memória do processo \(picoDeMemoriaMB()) MB")
        completo = nil

        let preview = try plano.filtrarSecoes("build_1,drop_1")
        let tPreview = try await relogio.measure { _ = try await motor.renderizar(analise: analise, plano: preview, stems: stems) }
        print("MEDIÇÃO nativo, preview de build_1+drop_1 (\(preview.totalCompassos) compassos, cache já quente do completo): \(tPreview)")

        let tQuente = try await relogio.measure { _ = try await motor.renderizar(analise: analise, plano: plano, stems: stems) }
        print("MEDIÇÃO nativo, re-render completo com cache quente: \(tQuente), pico de memória do processo \(picoDeMemoriaMB()) MB")

        let frio = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 2048)
        let tPreviewFrio = try await relogio.measure { _ = try await frio.renderizar(analise: analise, plano: preview, stems: stems) }
        print("MEDIÇÃO nativo, preview de build_1+drop_1 com cache frio: \(tPreviewFrio)")
    }

    @Test("tempo e pico de memória da separação (Fase 6, R5): 60 s de Guess com 1, 2, 4 e 8 segmentos e o BLAS com uma ou várias threads")
    func medirSeparacao() async throws {
        try PesosLocais.exigir()
        try Referencias.exigirLocais()
        let base = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Referencias.versionada("linha-de-base-python.json"))) as? [String: Any])
        let python = try #require((base["medicoes"] as? [String: [String: Any]])?["separacao_real_guess"])
        print("MEDIÇÃO Python (separação de Guess inteira, 143 s, na GPU pelo MPS): \(numero(python["total_s"])) s, rss máximo \(numero(python["rss_max_bytes"]) / 1_048_576) MB")
        let musica = try #require(MusicaReal.todas.first { $0.chave == "guess" })
        let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 64)
        let inteira = try await motor.converter(try await motor.decodificar(try #require(try musica.mp3DoMix())), taxa: 44100, canais: 2)
        let mix = try inteira.recorte(inicio: 60, fim: 120)
        let relogio = ContinuousClock()
        for segmentos in OpcoesDaSeparacao.segmentosOferecidos {
            for multi in [true, false] {
                let amostrador = AmostradorDeMemoria()
                let inicio = amostrador.atualMB()
                amostrador.comecar()
                let t = try await relogio.measure {
                    _ = try await motor.separar(mix, pesos: PesosLocais.url, opcoes: OpcoesDaSeparacao(segmentos: segmentos, blasMultithread: multi))
                }
                let pico = amostrador.parar()
                let segundos = Double(t.components.seconds) + Double(t.components.attoseconds) / 1e18
                print(String(format: "MEDIÇÃO separação de 60 s, %d segmento(s), BLAS %@: %.1f s (%.2f s por segundo de música), phys_footprint %.0f MB no início, pico %.0f MB (+%.0f MB)",
                             segmentos, multi ? "multithread" : "uma thread", segundos, segundos / 60, inicio, pico, pico - inicio))
            }
        }
    }

    @Test("tempo e pico de memória da análise nativa das duas músicas reais, ao lado do Python (Fase 4)")
    func medirAnalise() async throws {
        try Referencias.exigirLocais()
        let base = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Referencias.versionada("linha-de-base-python.json"))) as? [String: Any])
        let python = try #require((base["medicoes"] as? [String: [String: Any]])?["analise_real_guess"])
        print("MEDIÇÃO Python (análise de Guess): \(numero(python["total_s"])) s, pico \(numero(python["phys_footprint_pico_bytes"]) / 1_048_576) MB")
        let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 64)
        let relogio = ContinuousClock()
        for musica in MusicaReal.todas {
            let entrada = try await musica.entradaDaAnalise(motor)
            let t = try await relogio.measure { _ = try await motor.analisar(entrada) }
            print("MEDIÇÃO nativo, análise de \(musica.chave) (decodificação fora): \(t), pico de memória do processo \(picoDeMemoriaMB()) MB")
        }
    }
}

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
