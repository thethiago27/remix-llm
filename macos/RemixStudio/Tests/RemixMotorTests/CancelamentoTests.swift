import Foundation
import Testing
@testable import RemixCore

// Tarefa 16.1, Property 26: cancelamento. Para toda operação do motor e todo instante de cancelamento, o job termina como cancelado (ou, se já tinha
// acabado, com o resultado completo), sem arquivos parciais, e os caches ficam no estado anterior ou com entradas completas: o render seguinte sai igual
// ao de um motor que nunca foi cancelado. Cobre `rm_renderizar`, `rm_audio_converter` e `rm_audio_gravar_wav`; a tarefa 19.4 acrescentou a análise e a 25.2
// a separação (`rm_separar`, com os pesos locais da tarefa 2.10: sem eles, o teste fica desligado). A 30.3 acrescentou o `rm_medir_audio` e o render com
// `"metricas": "v2"`, e a 30.5 o `rm_detalhar_analise` e o cache de detalhes, todos com uma música real inteira, para o cancelamento pegar o meio.

private func bits(_ audio: AudioNativo) -> [[UInt32]] { (0..<audio.canais).map { audio.copiarCanal($0).map(\.bitPattern) } }

@Suite("Cancelamento (Property 26)", .serialized)
struct CancelamentoTests {
    @Test("render cancelado em vários instantes termina como cancelado e o render seguinte sai igual ao de um motor que nunca foi cancelado")
    func renderizar() async throws {
        let resumo = try ResumoDoRenderDePython("completo_house")
        let plano = try Plano(json: resumo.plano)
        let referencia = try await MusicaSinteticaDeRender.criar(threads: 4)
        let esperado = bits(try await referencia.motor.renderizar(analise: referencia.analise, plano: plano, stems: referencia.stems).master)

        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        var cancelados = 0
        for atrasoMs in [0, 5, 50, 300, 1000, 2500] {
            let tarefa = Task { try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems) }
            try await Task.sleep(for: .milliseconds(atrasoMs))
            tarefa.cancel()
            do {
                let r = try await tarefa.value  // o render pode ter acabado antes do cancelamento: então tem de estar completo
                #expect(r.master.amostras == Int(resumo.numero("comprimento_amostras")))
            } catch is CancellationError {
                cancelados += 1
            }
        }
        #expect(cancelados >= 3, "o cancelamento quase nunca pegou o render no meio (\(cancelados) de 6)")

        let depois = bits(try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems).master)
        #expect(depois == esperado, "o render depois dos cancelamentos difere do de um motor sem cancelamento")
    }

    @Test("a análise cancelada em vários instantes termina como cancelada ou completa, e a seguinte sai igual à de um motor que nunca foi cancelado")
    func analisar() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let entrada = try await VarianteDeAnalise.completa.entrada(motor)
        let esperado = try await motor.analisarJSON(entrada)
        var cancelados = 0
        for atrasoMs in [0, 5, 100, 800, 2500, 6000] {
            let tarefa = Task { try await motor.analisarJSON(entrada) }
            try await Task.sleep(for: .milliseconds(atrasoMs))
            tarefa.cancel()
            do {
                #expect(try await tarefa.value == esperado, "a análise que acabou antes do cancelamento está incompleta")
            } catch is CancellationError {
                cancelados += 1
            }
        }
        #expect(cancelados >= 3, "o cancelamento quase nunca pegou a análise no meio (\(cancelados) de 6)")
        #expect(try await motor.analisarJSON(entrada) == esperado, "a análise depois dos cancelamentos difere da de um motor sem cancelamento")
    }

    @Test("a separação cancelada em vários instantes termina como cancelada ou completa, e a seguinte sai igual à de um motor que nunca foi cancelado",
          .enabled(if: PesosLocais.conferidos))
    func separar() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, _) = try await trechoDaMusicaDeTeste(motor, segundos: 4)
        let opcoes = OpcoesDaSeparacao(segmentos: 2)
        let esperado = try await motor.separar(mix, pesos: PesosLocais.url, opcoes: opcoes)
        var cancelados = 0
        for atrasoMs in [0, 30, 400, 2500, 7000] {
            let tarefa = Task { try await motor.separar(mix, pesos: PesosLocais.url, opcoes: opcoes) }
            try await Task.sleep(for: .milliseconds(atrasoMs))
            tarefa.cancel()
            do {
                let r = try await tarefa.value  // acabou antes do cancelamento: tem de estar completa e igual
                #expect(amostrasDiferentes(r, esperado) == 0, "a separação que acabou antes do cancelamento difere da de referência")
            } catch is CancellationError {
                cancelados += 1
            }
        }
        #expect(cancelados >= 3, "o cancelamento quase nunca pegou a separação no meio (\(cancelados) de 5)")
        let depois = try await motor.separar(mix, pesos: PesosLocais.url, opcoes: opcoes)
        #expect(amostrasDiferentes(depois, esperado) == 0, "a separação depois dos cancelamentos difere da de um motor sem cancelamento")
    }

    @Test("as métricas v2 (rm_medir_audio, tarefa 30.3) de um remix inteiro canceladas em vários instantes terminam como canceladas ou completas, e a seguinte sai igual",
          .enabled(if: MetricasDaTriagem.disponivel))
    func medirMetricasV2() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let job = try #require(MetricasDaTriagem.jobs.first)
        let remix = try await motor.decodificar(job.remix)
        let opcoes = OpcoesDeMedicao(plano: try job.plano())
        let esperado = try await motor.medir(remix, opcoes: opcoes).texto
        var cancelados = 0
        for atrasoMs in [0, 5, 50, 300, 1000, 2500] {
            let tarefa = Task { try await motor.medir(remix, opcoes: opcoes).texto }
            try await Task.sleep(for: .milliseconds(atrasoMs))
            tarefa.cancel()
            do {
                #expect(try await tarefa.value == esperado, "a medição que acabou antes do cancelamento está incompleta")
            } catch is CancellationError {
                cancelados += 1
            }
        }
        #expect(cancelados >= 3, "o cancelamento quase nunca pegou a medição no meio (\(cancelados) de 6)")
        #expect(try await motor.medir(remix, opcoes: opcoes).texto == esperado, "a medição depois dos cancelamentos difere da de um motor sem cancelamento")
    }

    @Test("o render de uma música real com \"metricas\": \"v2\" cancelado em vários instantes termina como cancelado ou completo, e o seguinte sai igual",
          .enabled(if: Referencias.locaisDisponiveis && MusicaReal.todas.allSatisfy(\.disponivel)))
    func renderizarComMetricasV2() async throws {
        let musica = try #require(MusicaReal.todas.first)
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 16)  // cache pequeno: cada render refaz quase todo o esticamento
        let (analise, planoJSON, stems) = try await musica.carregar(motor: motor)
        let plano = try Plano(json: planoJSON)
        let opcoes = OpcoesDeRender(metricasV2: true)
        let referencia = try await motor.renderizar(analise: analise, plano: plano, stems: stems, opcoes: opcoes)
        let esperado = (bits(referencia.master), try #require(referencia.metricasV2).texto)
        var cancelados = 0
        for atrasoMs in [0, 5, 50, 300, 1000, 2500] {
            let tarefa = Task { try await motor.renderizar(analise: analise, plano: plano, stems: stems, opcoes: opcoes) }
            try await Task.sleep(for: .milliseconds(atrasoMs))
            tarefa.cancel()
            do {
                let r = try await tarefa.value
                #expect(bits(r.master) == esperado.0 && r.metricasV2?.texto == esperado.1, "o render que acabou antes do cancelamento está incompleto")
            } catch is CancellationError {
                cancelados += 1
            }
        }
        #expect(cancelados >= 3, "o cancelamento quase nunca pegou o render no meio (\(cancelados) de 6)")
        let depois = try await motor.renderizar(analise: analise, plano: plano, stems: stems, opcoes: opcoes)
        #expect(bits(depois.master) == esperado.0 && depois.metricasV2?.texto == esperado.1, "o render depois dos cancelamentos difere")
    }

    @Test("os detalhes da análise (tarefa 30.5) de uma música real cancelados em vários instantes terminam como cancelados ou completos, e o cache de detalhes/ fica como estava ou com a entrada completa",
          .enabled(if: MetricasDaTriagem.disponivel && MusicaReal.todas.allSatisfy(\.disponivel)))
    func detalharAnalise() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let job = try #require(MetricasDaTriagem.jobs.first)
        let musica = try #require(MusicaReal.todas.first { $0.chave == job.chave })
        let pasta = try job.pastaDosStems
        let mix = try #require(try musica.mp3DoMix())
        let stems = (vocal: pasta.appendingPathComponent("vocals.wav"), base: pasta.appendingPathComponent("bass.wav"),
                     harmonia: pasta.appendingPathComponent("other.wav"), bateria: pasta.appendingPathComponent("drums.wav"))
        let analise = try job.analise()
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("cancelamento-detalhes-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let cache = CacheDeDetalhes(pasta: raiz.appendingPathComponent("detalhes", isDirectory: true))
        let esperado = try await motor.detalharAnalise(
            EntradaDaAnalise(mix: try await motor.decodificar(mix), vocal: try await motor.decodificar(stems.vocal), base: try await motor.decodificar(stems.base),
                             harmonia: try await motor.decodificar(stems.harmonia), bateria: try await motor.decodificar(stems.bateria)),
            analise: analise).texto
        let destino = cache.arquivo(mix: mix, assinatura: try CacheDeDetalhes.assinatura(mix: mix, vocal: stems.vocal, base: stems.base, harmonia: stems.harmonia,
                                                                                          bateria: stems.bateria))
        var cancelados = 0
        for atrasoMs in [0, 5, 100, 800, 2500, 6000] {
            let tarefa = Task {
                try await cache.detalharComCache(motor: motor, mix: mix, vocal: stems.vocal, base: stems.base, harmonia: stems.harmonia, bateria: stems.bateria,
                                                 analise: analise).detalhes.texto
            }
            try await Task.sleep(for: .milliseconds(atrasoMs))
            tarefa.cancel()
            do {
                #expect(try await tarefa.value == esperado, "os detalhes que acabaram antes do cancelamento estão incompletos")
            } catch is CancellationError {
                cancelados += 1
            }
            // o cache: nada (como estava) ou a entrada completa, e nenhum temporário
            let arquivos = (try? FileManager.default.contentsOfDirectory(atPath: cache.pasta.path)) ?? []
            #expect(arquivos.allSatisfy { !$0.hasSuffix(".tmp") }, "sobrou um temporário: \(arquivos)")
            #expect(arquivos.isEmpty || arquivos == [destino.lastPathComponent], "arquivos no cache: \(arquivos)")
            if !arquivos.isEmpty {
                #expect(try String(contentsOf: destino, encoding: .utf8) == esperado, "a entrada do cache está incompleta")
                try FileManager.default.removeItem(at: destino)  // a próxima tentativa calcula de novo, em vez de ler o cache
            }
        }
        #expect(cancelados >= 3, "o cancelamento quase nunca pegou os detalhes no meio (\(cancelados) de 6)")
        #expect(try await cache.detalharComCache(motor: motor, mix: mix, vocal: stems.vocal, base: stems.base, harmonia: stems.harmonia, bateria: stems.bateria,
                                                 analise: analise).detalhes.texto == esperado, "os detalhes depois dos cancelamentos diferem")
    }

    @Test("os detalhes da análise cancelados direto no motor, logo depois de cada progresso, terminam como cancelados: é o motor que para, e não a Task depois dele (Q2)",
          .enabled(if: MetricasDaTriagem.disponivel && MusicaReal.todas.allSatisfy { $0.disponivel }))
    func detalharAnaliseDireto() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let job = try #require(MetricasDaTriagem.jobs.first)
        let musica = try #require(MusicaReal.todas.first { $0.chave == job.chave })
        let pasta = try job.pastaDosStems
        let analise = try job.analise()
        // tudo decodificado antes do laço: o cancelamento só pode pegar o `rm_detalhar_analise`, nunca a decodificação nem o `checkCancellation` do cache
        let entrada = EntradaDaAnalise(mix: try await motor.decodificar(try #require(try musica.mp3DoMix())),
                                       vocal: try await motor.decodificar(pasta.appendingPathComponent("vocals.wav")),
                                       base: try await motor.decodificar(pasta.appendingPathComponent("bass.wav")),
                                       harmonia: try await motor.decodificar(pasta.appendingPathComponent("other.wav")),
                                       bateria: try await motor.decodificar(pasta.appendingPathComponent("drums.wav")))
        let esperado = try await motor.detalharAnalise(entrada, analise: analise).texto
        // as etapas do `detalhar` informam 0,15, 0,3, 0,45, 0,55, 0,75 e 1,0; o último corte cai depois do cálculo inteiro, e o motor ainda confere o job
        let cortes = [0.15, 0.3, 0.45, 0.55, 0.75, 1.0]
        var cancelados = 0
        for corte in cortes {
            let gatilho = GatilhoDeCancelamento(corte: corte)
            let tarefa = Task { try await motor.detalharAnalise(entrada, analise: analise, progresso: { gatilho.ver($0) }) }
            gatilho.guardar(tarefa)
            do {
                let r = try await tarefa.value
                Issue.record("o cancelamento depois do progresso \(corte) foi ignorado: o motor devolveu os detalhes (\(r.texto.count) bytes)")
            } catch is CancellationError {
                // só vale o cancelamento que veio depois do progresso "detalhes da análise"
                if gatilho.disparouEm != nil { cancelados += 1 } else { Issue.record("cancelado sem nenhum progresso dos detalhes (corte \(corte))") }
            }
        }
        #expect(cancelados == cortes.count, "o motor parou em \(cancelados) de \(cortes.count) cancelamentos")
        #expect(try await motor.detalharAnalise(entrada, analise: analise).texto == esperado, "os detalhes depois dos cancelamentos diferem")
    }

    @Test("um job já cancelado nem começa: nada é calculado nem entra no cache")
    func canceladoAntesDeComecar() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = try Plano(json: ResumoDoRenderDePython("completo_house").plano)
        let tarefa = Task { () -> ResultadoDoRender in
            while !Task.isCancelled { await Task.yield() }
            return try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems)
        }
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
    }

    @Test("a conversão de taxa cancelada dá CancellationError ou o áudio completo, nunca um resultado pela metade")
    func converter() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let longo = try AudioNativo.construir(canais: 2, amostras: 44100 * 600, taxa: 44100) { canal, buffer in
            for i in buffer.indices { buffer[i] = Float(sin(Double(i) * 0.01 * Double(canal + 1))) * 0.5 }
        }
        let esperado = try await motor.converter(longo, taxa: 22050, canais: 1)
        var cancelados = 0
        for atrasoMs in [0, 1, 10, 60, 300] {
            let tarefa = Task { try await motor.converter(longo, taxa: 22050, canais: 1) }
            try await Task.sleep(for: .milliseconds(atrasoMs))
            tarefa.cancel()
            do {
                let r = try await tarefa.value
                #expect(r.amostras == esperado.amostras && r.canais == 1)
                #expect(r.copiarCanal(0) == esperado.copiarCanal(0), "a conversão que terminou difere da de referência")
            } catch is CancellationError {
                cancelados += 1
            }
        }
        #expect(cancelados >= 1)
    }

    @Test("a gravação de WAV é atômica: arquivo completo ou nenhum arquivo, e nenhum temporário sobra, inclusive quando falha")
    func gravarWAV() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let audio = try AudioNativo.construir(canais: 2, amostras: 44100 * 20, taxa: 44100) { _, buffer in
            for i in buffer.indices { buffer[i] = Float(sin(Double(i) * 0.02)) * 0.4 }
        }
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("cancelamento-wav-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }

        // uma Task já cancelada: a gravação síncrona do motor não é interrompida, então o arquivo sai inteiro, nunca pela metade
        let destino = pasta.appendingPathComponent("saida.wav")
        let tarefa = Task { try await motor.gravarWAV(audio, em: destino, bits: 24) }
        tarefa.cancel()
        _ = try? await tarefa.value
        let depois = try FileManager.default.contentsOfDirectory(atPath: pasta.path)
        if depois.isEmpty { return }  // se o runtime nem a iniciou, não há arquivo nenhum
        #expect(depois == ["saida.wav"], "sobrou um temporário ou um arquivo parcial: \(depois)")
        #expect(try Data(contentsOf: destino).count == 44 + 44100 * 20 * 2 * 3)

        // a falha no meio (a pasta some): nenhum arquivo e nenhum temporário em lugar nenhum
        let inexistente = pasta.appendingPathComponent("nao-existe/saida.wav")
        await #expect(throws: ErroDoMotor.self) { try await motor.gravarWAV(audio, em: inexistente, bits: 24) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: pasta.path) == ["saida.wav"])
    }
}

/// Cancela a `Task` na primeira vez que o progresso "detalhes da análise" chega ao corte, de dentro do callback do próprio motor.
private final class GatilhoDeCancelamento: @unchecked Sendable {
    private let trava = NSLock()
    private let corte: Double
    private var tarefa: Task<DetalhesDaAnalise, Error>?
    private var pendente = false
    private(set) var disparouEm: Double?

    init(corte: Double) { self.corte = corte }

    func guardar(_ t: Task<DetalhesDaAnalise, Error>) {
        trava.lock()
        tarefa = t
        let atrasado = pendente
        trava.unlock()
        if atrasado { t.cancel() }
    }

    func ver(_ p: Progresso) {
        guard p.etapa == "detalhes da análise", p.fracao >= corte else { return }
        trava.lock()
        guard disparouEm == nil else { trava.unlock(); return }
        disparouEm = p.fracao
        let t = tarefa
        pendente = t == nil
        trava.unlock()
        t?.cancel()
    }
}
