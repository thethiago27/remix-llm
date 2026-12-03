import Foundation
import PropertyBased
import RemixMotor
import Testing
@testable import RemixCore

// Tarefas 30.1 a 30.4, Property 35: métricas v2 coerentes. Para todo sinal, o true peak fica maior ou igual ao pico de amostra, a redução
// de ganho do limiter maior ou igual a 0, o Momentary e o Short-term de um sinal estacionário a até 0,1 LU do integrado, o ganho g soma
// 20·log10(g) e o LRA é null com menos de 1 minuto. As entradas vizinhas também: silêncio, mono contra estéreo, clipping, stems mudos.
// A parte da triagem (os dois remixes de 27/11) fica em `MetricasV2DaTriagemTests`, com `.enabled(if:)`.

private let globais: [OpcoesDeMedicao.Metrica] = [.lufsIntegrado, .momentary, .shortTerm, .truePeak, .plr, .lra]

/// Soma de senos (fase diferente em cada canal), um sinal estacionário quando as frequências ficam longe umas das outras.
func tons(segundos: Double, canais: Int = 2, frequencias: [Double], amplitudes: [Double], taxa: Double = 44100,
          envelope: ((Int) -> Double)? = nil) throws -> AudioNativo {
    try AudioNativo.construir(canais: canais, amostras: Int(segundos * taxa), taxa: taxa) { canal, buffer in
        for i in buffer.indices {
            var v = 0.0
            for (f, a) in zip(frequencias, amplitudes) { v += a * sin(2 * .pi * f * Double(i) / taxa + 0.7 * Double(canal)) }
            buffer[i] = Float(v * (envelope?(i) ?? 1))
        }
    }
}

func multiplicado(_ audio: AudioNativo, por g: Float) throws -> AudioNativo {
    try AudioNativo.construir(canais: audio.canais, amostras: audio.amostras, taxa: audio.taxa) { canal, buffer in
        let x = audio.copiarCanal(canal)
        for i in buffer.indices { buffer[i] = x[i] * g }
    }
}

@Suite("Métricas v2 (Property 35)")
struct MetricasV2Tests {
    let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)

    @Test("o Momentary e o Short-term de um sinal estacionário ficam a até 0,1 LU do integrado, e multiplicar por g soma 20·log10(g)")
    func estacionario() async throws {
        let motor = self.motor
        await propertyCheck(count: 12, input: Gen.int(in: 1...3), Gen.int(in: 0...5), Gen.int(in: 1...2), Gen.int(in: 0...3)) { nTons, base, canais, iGanho in
            let frequencias = (0..<nTons).map { 110.0 * pow(2.0, Double(base) / 2) + 731.0 * Double($0) }
            let amplitudes = (0..<nTons).map { 0.4 / Double(nTons) * (1 - 0.2 * Double($0)) }
            let audio = try tons(segundos: 6, canais: canais, frequencias: frequencias, amplitudes: amplitudes)
            let m = try await motor.medir(audio, opcoes: OpcoesDeMedicao(metricas: globais))
            let integrado = try #require(m.numero("lufs_integrado"))
            for (nome, valor) in [("momentary max", m.numero("lufs_momentary_max")), ("short-term p10", m.numero("lufs_short_term", "p10")),
                                  ("short-term p50", m.numero("lufs_short_term", "p50")), ("short-term p95", m.numero("lufs_short_term", "p95")),
                                  ("short-term max", m.numero("lufs_short_term", "max"))] {
                let v = try #require(valor, "\(nome) ausente")
                #expect(abs(v - integrado) <= 0.1, "\(nome) \(v) contra o integrado \(integrado) (\(frequencias), \(canais) canal(is))")
            }
            let g = [Float(0.5), 0.1, 1.7, 0.03][iGanho]
            let n = try await motor.medir(try multiplicado(audio, por: g), opcoes: OpcoesDeMedicao(metricas: globais))
            let esperado = 20 * log10(Double(g))
            for caminho in [["lufs_integrado"], ["lufs_momentary_max"], ["lufs_short_term", "p50"], ["lufs_short_term", "max"]] {
                let antes = try #require(Self.numero(m, caminho)), depois = try #require(Self.numero(n, caminho))
                #expect(abs((depois - antes) - esperado) < 1e-3, "\(caminho): \(depois - antes) contra \(esperado)")
            }
        }
    }

    static func numero(_ m: MetricasV2, _ caminho: [String]) -> Double? { MetricasV2.numero(em: m.global, caminho) }

    @Test("o true peak nunca fica abaixo do pico de amostra, e um seno em fs/4 defasado de 45° fica cerca de 3 dB acima dele, como no SciPy")
    func truePeak() async throws {
        let motor = self.motor
        await propertyCheck(count: 16, input: Gen.int(in: 0...1_000_000), Gen.int(in: 1...2)) { semente, canais in
            var s = Sorteio(estado: UInt64(semente))
            let pedaco = s.inteiro(0...2)
            let audio = try AudioNativo.construir(canais: canais, amostras: 44100, taxa: 44100) { _, buffer in
                for i in buffer.indices {
                    let ruido = Double(s.proximo() % 2_000_001) / 1_000_000 - 1
                    buffer[i] = Float(pedaco == 0 ? 0.8 * ruido : (pedaco == 1 ? 0.6 * sin(Double(i) * 0.9) + 0.2 * ruido : (i % 97 == 0 ? 0.9 : 0.01 * ruido)))
                }
            }
            let m = try await motor.medir(audio, opcoes: OpcoesDeMedicao(metricas: [.truePeak]))
            let pico = try #require(m.numero("pico_amostra_dbfs")), tp = try #require(m.numero("true_peak_dbtp"))
            #expect(tp >= pico, "true peak \(tp) abaixo do pico \(pico)")
        }
        // amostras em ±0,354 de um seno de amplitude 0,5: o pico verdadeiro cai no meio das amostras, 3 dB acima. O filtro do resample_poly
        // não é o interpolador ideal: em fs/4 a fase do meio tem ganho 1,013, e o SciPy 1.17.1 dá -5.9053497 dBTP para este sinal float32
        // (`20*log10(max|resample_poly(x, 4, 1)|)`, rodado na .venv); a porta tem de dar o mesmo número
        let quarto = try AudioNativo.construir(canais: 1, amostras: 44100, taxa: 44100) { _, buffer in
            for i in buffer.indices { buffer[i] = Float(0.5 * sin(Double.pi / 2 * Double(i) + Double.pi / 4)) }
        }
        let m = try await motor.medir(quarto, opcoes: OpcoesDeMedicao(metricas: [.truePeak]))
        let pico = try #require(m.numero("pico_amostra_dbfs")), tp = try #require(m.numero("true_peak_dbtp"))
        #expect(abs(pico - 20 * log10(0.5 * sqrt(0.5))) < 1e-4)
        #expect(abs(tp - -5.9053497) < 1e-4, "true peak \(tp), pico \(pico)")
        #expect(tp - pico > 2.9)
    }

    @Test("o LRA é null com menos de 1 minuto, ~0 num sinal constante e ~10 LU entre dois trechos estáveis a 10 dB")
    func lra() async throws {
        let curto = try tons(segundos: 59.9, frequencias: [440], amplitudes: [0.3])
        #expect(try await motor.medir(curto, opcoes: OpcoesDeMedicao(metricas: [.lra])).global["lra_lu"] == .nulo)
        let constante = try tons(segundos: 70, frequencias: [440, 1250], amplitudes: [0.2, 0.1])
        let c = try #require(try await motor.medir(constante, opcoes: OpcoesDeMedicao(metricas: [.lra])).numero("lra_lu"))
        #expect(c >= 0 && c < 0.1, "LRA de um sinal constante: \(c)")
        let metade = Int(35 * 44100.0)
        let degrau = try tons(segundos: 70, frequencias: [440, 1250], amplitudes: [0.2, 0.1]) { $0 < metade ? 1 : 1 / sqrt(10) }
        let d = try #require(try await motor.medir(degrau, opcoes: OpcoesDeMedicao(metricas: [.lra])).numero("lra_lu"))
        #expect(abs(d - 10) < 0.2, "LRA de dois trechos a 10 dB: \(d)")
    }

    @Test("o PLR é o true peak menos o LUFS integrado, e um seno cortado em 0 dBFS tem o true peak acima do pico de amostra")
    func plrEClipping() async throws {
        let cortado = try AudioNativo.construir(canais: 2, amostras: 44100 * 4, taxa: 44100) { _, buffer in
            for i in buffer.indices { buffer[i] = Float(max(-1, min(1, 1.5 * sin(2 * Double.pi * 997 * Double(i) / 44100)))) }
        }
        let m = try await motor.medir(cortado, opcoes: OpcoesDeMedicao(metricas: globais))
        let pico = try #require(m.numero("pico_amostra_dbfs")), tp = try #require(m.numero("true_peak_dbtp"))
        let integrado = try #require(m.numero("lufs_integrado")), plr = try #require(m.numero("plr_db"))
        #expect(abs(pico) < 1e-9)
        #expect(tp > pico, "o corte em 0 dBFS reconstrói acima dele: true peak \(tp)")
        #expect(abs(plr - (tp - integrado)) < 1e-9)
    }

    @Test("silêncio: integrado, picos, PLR, LRA, Momentary e Short-term ficam null, sem erro")
    func silencio() async throws {
        let mudo = try AudioNativo.construir(canais: 2, amostras: 44100 * 61, taxa: 44100) { _, _ in }
        let m = try await motor.medir(mudo, opcoes: OpcoesDeMedicao(metricas: globais))
        for chave in ["lufs_integrado", "pico_amostra_dbfs", "true_peak_dbtp", "plr_db", "lra_lu", "lufs_momentary_max", "lufs_short_term"] {
            #expect(m.global[chave] == .nulo, "\(chave) devia ser null no silêncio: \(String(describing: m.global[chave]))")
        }
    }

    @Test("mono contra estéreo: o mesmo sinal nos dois canais fica 3,01 LU acima no integrado, no Momentary e no Short-term")
    func monoContraEstereo() async throws {
        let mono = try tons(segundos: 5, canais: 1, frequencias: [300, 2100], amplitudes: [0.3, 0.1])
        let x = mono.copiarCanal(0)
        let estereo = try AudioNativo.construir(canais: 2, amostras: mono.amostras, taxa: 44100) { _, buffer in
            for i in buffer.indices { buffer[i] = x[i] }
        }
        let a = try await motor.medir(mono, opcoes: OpcoesDeMedicao(metricas: globais))
        let b = try await motor.medir(estereo, opcoes: OpcoesDeMedicao(metricas: globais))
        for caminho in [["lufs_integrado"], ["lufs_momentary_max"], ["lufs_short_term", "p50"]] {
            let d = try #require(Self.numero(b, caminho)) - (try #require(Self.numero(a, caminho)))
            #expect(abs(d - 10 * log10(2.0)) < 1e-3, "\(caminho): \(d)")
        }
        #expect(a.numero("true_peak_dbtp") == b.numero("true_peak_dbtp"))
    }

    @Test("as métricas de seção seguem a grade: bandas, impacto do drop e LUFS por seção; seção sem drop ou a primeira não têm impacto")
    func secoes() async throws {
        // 4 compassos de build a -30 dBFS e 4 de drop a -20 dBFS (o mesmo espectro, com grave de 50 Hz), a 120 BPM
        let compasso = 88200
        let audio = try tons(segundos: 16, frequencias: [50, 440, 3000], amplitudes: [0.1, 0.1, 0.05]) { $0 < 4 * compasso ? 0.1 : sqrt(0.1) }
        let opcoes = OpcoesDeMedicao(metricas: [.lufsIntegrado, .bandas, .impacto, .shortTerm, .momentary],
                                     secoes: [.init(nome: "build_1", compassos: 4), .init(nome: "drop_1", compassos: 4)], grade: .init(bpm: 120))
        let m = try await motor.medir(audio, opcoes: opcoes)
        #expect(m.secoes.count == 2)
        #expect(m.secao("build_1")?["impacto"] == .nulo)
        let deltaLU = try #require(m.numero(secao: "drop_1", "impacto", "delta_momentary_lu"))
        let deltaGrave = try #require(m.numero(secao: "drop_1", "impacto", "delta_grave_db"))
        let deltaFluxo = try #require(m.numero(secao: "drop_1", "impacto", "delta_fluxo"))
        #expect(abs(deltaLU - 10) < 0.05, "Δ loudness \(deltaLU)")
        #expect(abs(deltaGrave - 10) < 0.2, "Δ grave \(deltaGrave)")
        #expect(abs(deltaFluxo) < 0.01, "o fluxo relativo não depende do ganho: \(deltaFluxo)")
        let build = try #require(m.numero(secao: "build_1", "lufs_integrado")), drop = try #require(m.numero(secao: "drop_1", "lufs_integrado"))
        #expect(abs((drop - build) - 10) < 0.05)
        let subBuild = try #require(m.numero(secao: "build_1", "bandas_db", "sub_20_60")), subDrop = try #require(m.numero(secao: "drop_1", "bandas_db", "sub_20_60"))
        #expect(abs((subDrop - subBuild) - 10) < 0.3)
        #expect(m.numero(secao: "drop_1", "inicio_s") == 8.0 && m.numero(secao: "drop_1", "fim_s") == 16.0)
        let st = try #require(m.numero(secao: "drop_1", "lufs_short_term", "p50"))
        #expect(abs(st - drop) < 0.1)
    }

    @Test("Δ fluxo: um drop que troca de espectro a cada semicolcheia dá Δ fluxo acima do mínimo registrado, e o build que troca dá abaixo do negativo; um Δ fluxo sempre 0 reprova")
    func deltaFluxoComEspectroNovo() async throws {
        // 4 compassos de build e 4 de drop a 120 BPM, no mesmo nível: de um lado dois tons fixos, do outro dois tons que mudam a cada semicolcheia
        // (4 pares de frequências em rodízio). O fluxo relativo não depende do ganho; só a troca de espectro o levanta.
        let compasso = 88200, passo = compasso / 16
        let pares: [(Double, Double)] = [(220, 330), (262, 392), (196, 294), (247, 370)]
        func misto(trocaNoDrop: Bool) throws -> AudioNativo {
            try AudioNativo.construir(canais: 2, amostras: 8 * compasso, taxa: 44100) { canal, buffer in
                for i in buffer.indices {
                    let troca = (i >= 4 * compasso) == trocaNoDrop
                    let (f1, f2) = troca ? pares[(i / passo) % pares.count] : pares[0]
                    let fase = 0.7 * Double(canal)
                    buffer[i] = Float(0.15 * sin(2 * .pi * f1 * Double(i) / 44100 + fase) + 0.15 * sin(2 * .pi * f2 * Double(i) / 44100 + fase))
                }
            }
        }
        let opcoes = OpcoesDeMedicao(metricas: [.impacto], secoes: [.init(nome: "build_1", compassos: 4), .init(nome: "drop_1", compassos: 4)], grade: .init(bpm: 120))
        let novoNoDrop = try #require(try await motor.medir(misto(trocaNoDrop: true), opcoes: opcoes).numero(secao: "drop_1", "impacto", "delta_fluxo"))
        let novoNoBuild = try #require(try await motor.medir(misto(trocaNoDrop: false), opcoes: opcoes).numero(secao: "drop_1", "impacto", "delta_fluxo"))
        #expect(novoNoDrop > Self.minimoDoDeltaFluxo, "Δ fluxo do drop com espectro novo: \(novoNoDrop)")
        #expect(novoNoBuild < -Self.minimoDoDeltaFluxo, "Δ fluxo do build com espectro novo: \(novoNoBuild)")
    }

    /// Mínimo do Δ fluxo com espectro novo neste sinal, registrado na Q1 da R5b: observado +0,123 (drop novo) e -0,136 (build novo), e 0,00 sem troca.
    static let minimoDoDeltaFluxo = 0.05

    @Test("emendas: um afundamento de 4 ms em cada emenda de compasso aparece como queda de ~20 dB; sem ele, ~0 dB; com a voz quieta, não conta")
    func emendas() async throws {
        let compasso = 88200
        let furo = Int(0.004 * 44100)
        func afundado(_ i: Int) -> Double {
            let dentro = i % compasso
            return i >= compasso && (dentro < furo / 2 || dentro >= compasso - furo / 2) ? 0.1 : 1
        }
        let opcoes = OpcoesDeMedicao(metricas: [.emendas], secoes: [.init(nome: "S4", compassos: 4)], grade: .init(bpm: 120))
        let com = try await motor.medir(try tons(segundos: 8, frequencias: [1000], amplitudes: [0.3], envelope: afundado), opcoes: opcoes)
        let queda = try #require(com.numero(secao: "S4", "emendas_queda_db_mediana"))
        #expect(com.numero(secao: "S4", "emendas_n") == 3)
        #expect(abs(queda - (-20)) < 1.5, "queda com o afundamento: \(queda)")
        let sem = try await motor.medir(try tons(segundos: 8, frequencias: [1000], amplitudes: [0.3]), opcoes: opcoes)
        #expect(abs(try #require(sem.numero(secao: "S4", "emendas_queda_db_mediana"))) < 0.2)
        // voz quieta (-60 dB) em volta das emendas 2 e 3: só a 1 conta
        let quieta = try tons(segundos: 8, frequencias: [1000], amplitudes: [0.3]) { $0 > compasso + 10000 ? 0.001 : 1 }
        let q = try await motor.medir(quieta, opcoes: opcoes)
        #expect(q.numero(secao: "S4", "emendas_n") == 1)
    }

    @Test("ataques: rajadas na grade ficam a poucos ms dela, e atrasadas 15 ms dão uma mediana com sinal perto de +15 ms")
    func ataques() async throws {
        func rajadas(atraso: Double) throws -> AudioNativo {
            let passo = 44100 * 0.125  // semicolcheia a 120 BPM
            let duracao = Int(0.03 * 44100)
            return try AudioNativo.construir(canais: 2, amostras: 44100 * 8, taxa: 44100) { _, buffer in
                for k in stride(from: 0, to: 64, by: 2) {
                    let inicio = Int((Double(k) * passo + atraso * 44100).rounded())
                    for j in 0..<duracao where inicio + j < buffer.count {
                        buffer[inicio + j] = Float(0.5 * sin(2 * Double.pi * 1200 * Double(j) / 44100) * exp(-Double(j) / 400))
                    }
                }
            }
        }
        let opcoes = OpcoesDeMedicao(metricas: [.ataques], secoes: [.init(nome: "S1", compassos: 4)], grade: .init(bpm: 120))
        let na = try await motor.medir(try rajadas(atraso: 0), opcoes: opcoes)
        let p90 = try #require(na.numero(secao: "S1", "voz_ataques_atraso_ms", "p90"))
        let n = try #require(na.numero(secao: "S1", "voz_ataques_atraso_ms", "n"))
        #expect(n >= 28, "ataques achados: \(n) de 32")
        #expect(p90 < 6, "rajadas na grade: p90 de \(p90) ms")
        let atrasadas = try await motor.medir(try rajadas(atraso: 0.015), opcoes: opcoes)
        let comSinal = try #require(atrasadas.numero(secao: "S1", "voz_ataques_atraso_ms", "mediana_com_sinal"))
        #expect(abs(comSinal - 15) < 5, "rajadas 15 ms atrasadas: mediana com sinal de \(comSinal) ms")
    }

    @Test("rm_medir_audio: sem lista só o LUFS integrado no Modelo 8; métrica desconhecida, seções sem grade e grade inválida dão erro")
    func pedido() async throws {
        let motorC = rm_motor_criar(nil)
        defer { rm_motor_destruir(motorC) }
        let audio = try tons(segundos: 1, frequencias: [997], amplitudes: [0.5])
        func medir(_ opcoes: String?) -> (RMStatus, String) {
            var saida: OpaquePointer?, erro: OpaquePointer?
            let status = rm_medir_audio(motorC, nil, audio.handle, opcoes, &saida, &erro)
            return (status, status == RM_OK ? consumir(saida) : consumir(erro))
        }
        let (ok, texto) = medir(nil)
        #expect(ok == RM_OK)
        let padrao = try MetricasV2(texto: texto)
        #expect(padrao.global.chaves == ["lufs_integrado"] && padrao.secoes.isEmpty)
        #expect(medir(#"{"metricas": ["inexistente"]}"#) == (RM_ERRO_ENTRADA, "Métrica desconhecida: inexistente."))
        #expect(medir(#"{"secoes": [{"nome": "a", "compassos": 1}]}"#) == (RM_ERRO_ENTRADA, "rm_medir_audio: 'secoes' precisa de 'grade'."))
        #expect(medir(#"{"grade": {"bpm": 0}}"#).0 == RM_ERRO_ENTRADA)
        #expect(medir(#"{"grade": {"bpm": 120}, "secoes": [{"nome": "a", "compassos": 0}]}"#).0 == RM_ERRO_ENTRADA)
        #expect(VersaoDoMotor.abi == 6)  // 3 desde a 30.3 (o Modelo 8 aqui); 4 desde a 33.1 (catálogo de flags e perfil no render.json); 5 desde a R9 (o perfil saiu); 6 desde a 36.11 (o MIDI com flags e os detalhes nas opções)
    }
}

// Tarefa 30.3: `"metricas"` do opcoes_render.json aceita true, false e "v2"; com "v2", o render.json e o master saem iguais aos de true, e o
// metricas-v2.json vem à parte. Qualquer outro valor é RM_ERRO_ENTRADA.
@Suite("Métricas v2 no render (tarefa 30.3)", .serialized)
struct MetricasV2DoRenderTests {
    private func bitsDoMaster(_ r: ResultadoDoRender) -> [[UInt32]] { (0..<r.master.canais).map { r.master.copiarCanal($0).map(\.bitPattern) } }

    @Test("true e \"v2\" dão o mesmo render.json byte a byte e o mesmo master; false tira as métricas; só \"v2\" traz o metricas-v2.json")
    func valoresDeMetricas() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let plano = try Plano(json: try ResumoDoRenderDePython("completo_funk").plano)
        let comV1 = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems, opcoes: OpcoesDeRender(metricas: true))
        let comV2 = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems, opcoes: OpcoesDeRender(metricasV2: true))
        let sem = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems, opcoes: OpcoesDeRender(metricas: false))
        #expect(comV2.json == comV1.json, "o render.json mudou com \"v2\"")
        #expect(bitsDoMaster(comV2) == bitsDoMaster(comV1), "a instrumentação do limiter mudou o master")
        #expect(comV1.metricasV2 == nil && sem.metricasV2 == nil)
        #expect(sem.metricas == nil && comV1.metricas != nil)
        #expect(bitsDoMaster(sem) == bitsDoMaster(comV1))
        let v2 = try #require(comV2.metricasV2)
        #expect(v2.secoes.map { $0["nome"]?.texto } == plano.secoes.map { Optional($0.nome) })
        // o integrado do master é o mesmo número da métrica v1 (mesmo código, mesmo trecho)
        #expect(v2.numero("lufs_integrado") == comV1.metricas?.lufsIntegrado)
    }

    @Test("\"v3\", 1, null e \"v1\" em \"metricas\" dão RM_ERRO_ENTRADA com a mensagem, antes de renderizar")
    func valoresRecusados() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = try Plano(json: try ResumoDoRenderDePython("completo_house").plano)
        let analiseJSON = EscritorJSON.escrever(musica.analise.paraDict(), indentacao: nil)
        let planoJSON = EscritorJSON.escrever(plano.paraDict(), indentacao: nil)
        let motorC = rm_motor_criar(#"{"threads": 2, "cache_compassos_mb": 16}"#)
        defer { rm_motor_destruir(motorC) }
        for valor in [#""v3""#, "1", "null", #""v1""#, "{}"] {
            var render: OpaquePointer?, erro: OpaquePointer?
            let status = withExtendedLifetime(musica.stems) {
                var stems = RMStemsDoRender(vocal: musica.stems.vocal.handle, bateria: musica.stems.bateria?.handle, harmonia: musica.stems.harmonia?.handle,
                                            samples: (nil, nil, nil, nil))
                return rm_renderizar(motorC, nil, analiseJSON, planoJSON, &stems, #"{"taxa": 44100, "metricas": \#(valor)}"#, &render, &erro)
            }
            #expect(status == RM_ERRO_ENTRADA && render == nil, "metricas = \(valor) passou")
            let mensagem = consumir(erro)
            #expect(mensagem.hasPrefix("opcoes_render.json: 'metricas' aceita true, false ou \"v2\""), "\(valor): \(mensagem)")
        }
    }

    @Test("o choque por compasso é alto com a voz a meio tom do baixo e perto de 0 com a voz nas notas do acorde; um choque sempre 0 ou ausente reprova")
    func choqueSintetico() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        // 4 compassos em Dó maior (a análise da música sintética): baixo sintetizado na tônica (Dó2, classe 0), sem bateria nem harmonia originais
        var secao = SecaoDoPlano(nome: "choque", compassos: 4)
        secao.fonte = try #require(musica.analise.secoes.last).id
        secao.vocal = .normal
        secao.baixo.padrao = "x...x...x...x..."
        let plano = Plano(bpm: 118, secoes: [secao])
        func choque(voz hz: Double) async throws -> [Double] {
            var stems = musica.stems
            stems.vocal = try tons(segundos: Double(stems.vocal.amostras) / 44100, frequencias: [hz], amplitudes: [0.3])
            let r = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: stems, opcoes: OpcoesDeRender(metricasV2: true))
            let v2 = try #require(r.metricasV2)
            let lista = try #require(v2.lista(secao: "choque", "choque_por_compasso"), "choque_por_compasso ausente numa seção com voz")
            #expect(lista.count == 4)
            return try lista.enumerated().map { try #require($1, "compasso \($0) sem choque (voz a \(hz) Hz)") }
        }
        // classes 1 (Ré♭4) e 11 (Si3) são vizinhas da tônica do baixo; 4 (Mi4) e 7 (Sol4) são notas do acorde de Dó
        var aMeioTom: [Double] = [], noAcorde: [Double] = []
        for (nome, hz) in [("Ré♭4", 277.18), ("Si3", 246.94)] {
            let c = try await choque(voz: hz)
            #expect(c.allSatisfy { $0 > Self.choqueMinimoAMeioTom }, "voz em \(nome): choque \(c) (esperado acima de \(Self.choqueMinimoAMeioTom))")
            aMeioTom += c
        }
        for (nome, hz) in [("Mi4", 329.63), ("Sol4", 392.0)] {
            let c = try await choque(voz: hz)
            #expect(c.allSatisfy { $0 < Self.choqueMaximoNoAcorde }, "voz em \(nome): choque \(c) (esperado abaixo de \(Self.choqueMaximoNoAcorde))")
            noAcorde += c
        }
        // a voz na própria tônica (Dó4) dá mais que as outras notas do acorde: o CQT espalha a energia de Dó para as classes vizinhas e o baixo tem harmônicos
        let naTonica = try await choque(voz: 261.63)
        #expect(naTonica.allSatisfy { $0 < Self.choqueMaximoNaTonica }, "voz em Dó4: choque \(naTonica) (esperado abaixo de \(Self.choqueMaximoNaTonica))")
        #expect((aMeioTom.min() ?? 0) - (naTonica.max() ?? 1) > Self.folgaDoMeioTom, "o meio tom não se separa da tônica: \(aMeioTom) contra \(naTonica)")
        #expect((aMeioTom.min() ?? 0) - (noAcorde.max() ?? 1) > Self.folgaDoMeioTom)
    }

    /// Registrados na Q1 da R5b com o observado (4 compassos cada): a meio tom 0,48 a 0,53; Mi4 0,07; Sol4 0,04; Dó4 (a própria tônica) 0,20.
    /// Os limites são o observado com folga: não são tolerância contra o Python, porque a triagem não mediu o choque contínuo.
    static let choqueMinimoAMeioTom = 0.4
    static let choqueMaximoNoAcorde = 0.12
    static let choqueMaximoNaTonica = 0.3
    static let folgaDoMeioTom = 0.2

    @Test("em planos sorteados e com stems mudos, as métricas v2 do render respeitam a Propriedade 35 e os formatos do Modelo 8")
    func planosSorteados() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        var sorteio = Sorteio(estado: 0x30_02)
        for rodada in 0..<6 {
            let plano = musica.planoSorteado(&sorteio)
            let stems = rodada == 5 ? try musica.stemsSilenciosos() : musica.stems
            let r = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: stems, opcoes: OpcoesDeRender(metricasV2: true))
            let v2 = try #require(r.metricasV2)
            let soa = rodada != 5  // a rodada 5 usa stems mudos: lá só o formato é conferido
            if let tp = v2.numero("true_peak_dbtp"), let pico = v2.numero("pico_amostra_dbfs") { #expect(tp >= pico) }
            #expect(v2.global["lra_lu"] == .nulo, "um plano de poucos compassos tem menos de 1 minuto")
            #expect(v2.secoes.count == plano.secoes.count)
            for (secao, s) in zip(plano.secoes, v2.secoes) {
                let nome = secao.nome
                let onde = "rodada \(rodada), seção \(nome)"
                for q in ["p50", "p95", "max"] {
                    // com stems que soam, a redução de ganho do limiter existe em toda seção (M2 da revisão: antes passava com tudo nulo)
                    let gr = v2.numero(secao: nome, "limiter_reducao_db", q)
                    if soa { _ = try #require(gr, "limiter_reducao_db.\(q) ausente (\(onde))") }
                    if let gr { #expect(gr >= 0, "\(onde) \(q): \(gr)") }
                }
                if let frac = v2.numero(secao: nome, "grave_kick_808_juntos_frac") { #expect(frac >= 0 && frac <= 1) }
                let parcela = v2.numero(secao: nome, "grave_parcela_do_pico")
                if soa { _ = try #require(parcela, "grave_parcela_do_pico ausente (\(onde))") }
                if let parcela { #expect(parcela >= 0, "\(onde): parcela \(parcela)") }
                if soa { _ = try #require(v2.lista(secao: nome, "smr_presenca_db_por_compasso"), "smr_presenca_db_por_compasso ausente (\(onde))") }
                if let smr = v2.lista(secao: nome, "smr_presenca_db_por_compasso") {
                    #expect(smr.count == secao.compassos)
                } else {
                    #expect(s["smr_presenca_db_por_compasso"] == .nulo)
                }
                // Q1: numa seção com voz a chave do choque existe (com null nos compassos sem camada nova), e nunca sai do intervalo [0, 1]
                if soa && secao.vocal != .nenhum { _ = try #require(v2.lista(secao: nome, "choque_por_compasso"), "choque_por_compasso ausente numa seção com voz (\(onde))") }
                if let choque = v2.lista(secao: nome, "choque_por_compasso") {
                    #expect(choque.count == secao.compassos)
                    for c in choque.compactMap({ $0 }) { #expect(c >= 0 && c <= 1, "choque \(c)") }
                }
                if secao.vocal == .nenhum { #expect(s["voz_ataques_atraso_ms"] == .nulo && s["emendas_queda_db_mediana"] == .nulo) }
                if case .objeto(let porBus)? = s["lufs_por_bus"] { #expect(porBus.chaves.sorted() == r.nomesDosBuses) }
            }
        }
    }
}
