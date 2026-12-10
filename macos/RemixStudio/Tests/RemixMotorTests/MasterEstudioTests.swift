import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Testes da flag `F-MASTER-ESTUDIO` (cadeia de masterização de estúdio inspirada no `CAutoMaster` do Logic Pro).

private func senoideEstereo(freqHz: Double, amplitude: Float = 0.25, duracaoS: Double = 1.0,
                            taxa: Double = 44100.0, faseDirRad: Double = 0.0) throws -> AudioNativo {
    let n = Int(duracaoS * taxa)
    return try AudioNativo.construir(canais: 2, amostras: n, taxa: taxa) { canal, buf in
        let fase = canal == 1 ? faseDirRad : 0.0
        for i in 0..<n {
            buf[i] = amplitude * Float(sin(2.0 * Double.pi * freqHz * Double(i) / taxa + fase))
        }
    }
}

private func rmsCanal(_ audio: AudioNativo, canal: Int) -> Double {
    var soma = 0.0
    audio.comCanal(canal) { amostras in
        for x in amostras { soma += Double(x) * Double(x) }
    }
    return sqrt(soma / Double(max(1, audio.amostras)))
}

private func picoAbsoluto(_ audio: AudioNativo) -> Float {
    var pico: Float = 0
    for c in 0..<audio.canais {
        audio.comCanal(c) { amostras in
            for x in amostras { pico = max(pico, abs(x)) }
        }
    }
    return pico
}

private func planoCurto(_ kit: Kit) -> Plano {
    var secao = SecaoDoPlano(nome: "estudio", compassos: 4)
    secao.kick = "x...x...x...x..."
    secao.clap = "....x.......x..."
    secao.hat = "..o...o...o...o."
    secao.baixo.padrao = "x.......x......."
    secao.baixo.timbre = .b808
    var plano = Plano(bpm: 124, secoes: [secao])
    plano.kit = kit
    return plano
}

@Suite("F-MASTER-ESTUDIO: masterização de estúdio (CAutoMaster)", .serialized)
struct MasterEstudioTests {
    @Test("a flag F-MASTER-ESTUDIO está no catálogo: sintomas [3, 5, 6], só bus master, experimental, campo raiz master")
    func catalogo() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        #expect(rm_catalogo_de_flags(&texto, &erro) == RM_OK, Comment(rawValue: consumir(erro)))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        let flags = try #require(json?["flags"] as? [[String: Any]])
        let doMotor = try #require(flags.first { $0["id"] as? String == "F-MASTER-ESTUDIO" })
        #expect(doMotor["sintomas"] as? [Int] == [3, 5, 6])
        #expect(doMotor["buses"] as? [String] == ["master"])
        #expect(doMotor["altera_analise"] as? Bool == false)
        #expect(doMotor["estado"] as? String == "experimental")
        #expect(doMotor["campos"] as? [String] == ["master"])

        var doMotorCampos: [String: String] = [:]
        for f in flags { for campo in f["campos"] as? [String] ?? [] { doMotorCampos[campo] = f["id"] as? String } }
        let doSwift = Dictionary(uniqueKeysWithValues: CampoDoFormato2.catalogo.map { ($0.nome, $0.flag) })
        #expect(doSwift == doMotorCampos)

        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-MASTER-ESTUDIO" })
        #expect(flag == FlagDoMotor(id: "F-MASTER-ESTUDIO", sintomas: [3, 5, 6], busesAlterados: ["master"]))
    }

    @Test("spread Mid/Side seguro: remove Side no sub (<120 Hz), abre por busca binária contínua, e guarda P10 de janelas de 2 s")
    func spreadMidSideProtecaoDeFase() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        // Sub-grave de 60 Hz com fase aberta/negativa (2,4 rad ≈ 137°, corr ≈ -0,74): o mono-maker <120 Hz deve puxar a correlação para positiva
        let subForaDeFase = try senoideEstereo(freqHz: 60.0, amplitude: 0.3, duracaoS: 0.6, faseDirRad: 2.4)
        let rSub = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"spread"}"#, entrada: subForaDeFase)
        let jSub = try #require(try LeitorJSON.ler(rSub.json).objeto)
        #expect((jSub["correlacao_antes"]?.comoDoublePython ?? 0) < -0.5)
        #expect((jSub["correlacao_depois"]?.comoDoublePython ?? -1) > 0.7, "mono-maker <120 Hz não corrigiu sub fora de fase: \(rSub.json)")

        // Sinal em 1 kHz com leve diferença estéreo: largura=0 mantém ~1.0; largura crescente abre monotonicamente até ~1.30
        let medioSaudavel = try senoideEstereo(freqHz: 1000.0, amplitude: 0.25, duracaoS: 0.6, faseDirRad: 0.35)
        let rZero = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"spread","largura":0.0}"#, entrada: medioSaudavel)
        let rMeio = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"spread","largura":0.5}"#, entrada: medioSaudavel)
        let rAlto = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"spread","largura":1.0}"#, entrada: medioSaudavel)
        let fZero = try #require(try LeitorJSON.ler(rZero.json).objeto?["fator_spread"]?.comoDoublePython)
        let fMeio = try #require(try LeitorJSON.ler(rMeio.json).objeto?["fator_spread"]?.comoDoublePython)
        let fAlto = try #require(try LeitorJSON.ler(rAlto.json).objeto?["fator_spread"]?.comoDoublePython)
        #expect(abs(fZero - 1.0) < 1e-6)
        #expect(fMeio > fZero && fAlto > fMeio && abs(fAlto - 1.30) < 0.01, "fZero=\(fZero) fMeio=\(fMeio) fAlto=\(fAlto)")

        // Sinal com diferença parcial de fase (1.12 rad -> corr ≈ 0.436 >= 0.35): com largura=1.0, busca binária limita abaixo de 1.30 mantendo corr >= 0.35
        let limiarizado = try senoideEstereo(freqHz: 1000.0, amplitude: 0.25, duracaoS: 0.6, faseDirRad: 1.12)
        let rLim = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"spread","largura":1.0}"#, entrada: limiarizado)
        let jLim = try #require(try LeitorJSON.ler(rLim.json).objeto)
        let fLim = try #require(jLim["fator_spread"]?.comoDoublePython)
        let cLim = try #require(jLim["correlacao_depois"]?.comoDoublePython)
        #expect(fLim > 1.0 && fLim < 1.29, "esperado recuo parcial na busca binária, veio f=\(fLim)")
        #expect(cLim >= 0.35, "correlação caiu abaixo de 0.35: \(cLim)")

        // Guarda de janelas de 2 s (P10): 6 s em fase + 2 s em 1.50 rad (corr global ≈ +0.77, mas bloco final ≈ +0.07 < 0.35)
        let duracaoJanelaS = 8.0
        let total = Int(duracaoJanelaS * 44100.0)
        let corte = Int(6.0 * 44100.0)
        let dropComCancelamento = try AudioNativo.construir(canais: 2, amostras: total, taxa: 44100.0) { canal, buf in
            for i in 0..<total {
                let fase = (canal == 1 && i >= corte) ? 1.50 : 0.0
                buf[i] = 0.25 * Float(sin(2.0 * Double.pi * 1000.0 * Double(i) / 44100.0 + fase))
            }
        }
        let rJanela = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"spread","largura":0.9}"#, entrada: dropComCancelamento)
        let jJanela = try #require(try LeitorJSON.ler(rJanela.json).objeto)
        let fJanela = try #require(jJanela["fator_spread"]?.comoDoublePython)
        let cSeguraJanela = try #require(jJanela["correlacao_segura_depois"]?.comoDoublePython)
        #expect(fJanela > 0.55 && fJanela < 1.0, "guarda de janela 2 s deveria estreitar via busca binária, veio \(fJanela)")
        #expect(cSeguraJanela >= 0.35, "correlação segura pós-spread ficou abaixo de 0.35: \(cSeguraJanela)")
    }

    @Test("Match EQ adaptativo nos 7 perfis e macro cola monotônica em multibanda, caráter e release")
    func matchEqECaraterECola() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        // Sinal multi-tom cobrindo todas as 6 bandas de Match EQ
        let n = 44100
        let multitone = try AudioNativo.construir(canais: 2, amostras: n, taxa: 44100.0) { _, buf in
            let freqs = [60.0, 150.0, 380.0, 1100.0, 3500.0, 9500.0]
            for i in 0..<n {
                let t = Double(i) / 44100.0
                var s = 0.0
                for f in freqs { s += 0.06 * sin(2.0 * Double.pi * f * t) }
                buf[i] = Float(s)
            }
        }

        var ganhosPorPerfil: [String: [Double]] = [:]
        for perfil in CampoDoFormato2.perfisDeMaster {
            let rEq = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"match_eq","perfil":"\#(perfil)"}"#, entrada: multitone)
            let ganhos = try #require(try LeitorJSON.ler(rEq.json).objeto?["ganhos_db"]?.lista).compactMap(\.comoDoublePython)
            #expect(ganhos.count == 6, "\(perfil)")
            let limite = perfil == "transparente" ? 1.2001 : 2.5001
            #expect(ganhos.allSatisfy { abs($0) <= limite }, "\(perfil) fora de ±\(limite) dB: \(ganhos)")
            ganhosPorPerfil[perfil] = ganhos
        }
        // funk e brazilian_bass pedem sub mais alto que piano_house e transparente
        #expect(try #require(ganhosPorPerfil["funk"]?[0]) > #require(ganhosPorPerfil["piano_house"]?[0]))
        #expect(try #require(ganhosPorPerfil["brazilian_bass"]?[0]) > #require(ganhosPorPerfil["transparente"]?[0]))
        #expect(ganhosPorPerfil["rave"] != ganhosPorPerfil["house"])

        // Caráter analógico: transparente ou cola=0 devolve idêntico bit a bit; cola>0 preserva RMS (~5%) e altera harmônicos
        let sinal = try senoideEstereo(freqHz: 440.0, amplitude: 0.2, duracaoS: 0.5)
        let rTransp = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"carater","perfil":"transparente","cola":0.8}"#, entrada: sinal)
        let rColaZero = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"carater","perfil":"house","cola":0.0}"#, entrada: sinal)
        let rCar = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"carater","perfil":"funk","cola":0.85}"#, entrada: sinal)
        #expect(try #require(rTransp.audio).copiarCanal(0) == sinal.copiarCanal(0))
        #expect(try #require(rColaZero.audio).copiarCanal(0) == sinal.copiarCanal(0))
        let saidaCar = try #require(rCar.audio)
        let rmsIn = rmsCanal(sinal, canal: 0)
        let rmsOut = rmsCanal(saidaCar, canal: 0)
        #expect(abs(rmsOut - rmsIn) / rmsIn < 0.05, "compensação RMS do caráter desviou: in=\(rmsIn) out=\(rmsOut)")
        #expect(saidaCar.copiarCanal(0) != sinal.copiarCanal(0))

        // Multibanda + completo: cola crescente (0.0 -> 0.5 -> 1.0) reduz RMS dinamicamente no compressor e aumenta release do estágio 2
        let forte = try senoideEstereo(freqHz: 100.0, amplitude: 0.45, duracaoS: 0.6)
        var rmsMultibanda: [Double] = []
        var releasesCompletos: [Double] = []
        for cola in [0.0, 0.5, 1.0] {
            let rMb = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"multibanda","cola":\#(cola)}"#, entrada: forte)
            rmsMultibanda.append(rmsCanal(try #require(rMb.audio), canal: 0))
            let rComp = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"completo","lufs_alvo":-10.0,"cola":\#(cola)}"#, entrada: forte)
            let jComp = try #require(try LeitorJSON.ler(rComp.json).objeto)
            let relMs = try #require(jComp["release_estagio2_ms"]?.comoDoublePython)
            #expect(relMs >= 55.0 && relMs <= 135.0)
            releasesCompletos.append(relMs)
            #expect(picoAbsoluto(try #require(rComp.audio)) <= 0.905)
        }
        #expect(rmsMultibanda[0] > rmsMultibanda[1] && rmsMultibanda[1] > rmsMultibanda[2], "multibanda não comprimiu monotonicamente: \(rmsMultibanda)")
        #expect(releasesCompletos[0] < releasesCompletos[1] && releasesCompletos[1] < releasesCompletos[2], "release não subiu com cola: \(releasesCompletos)")
    }

    @Test("render com F-MASTER-ESTUDIO e plano.master isola buses, emite render.json['master_estudio'], ignora sem flag e valida erro")
    func renderCompletoEComposicao() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        for kit in [Kit.house, .funk] {
            let plano = planoCurto(kit)
            let semFlag = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                            opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: []))
            let comEstudio1 = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                                opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: ["F-MASTER-ESTUDIO"]))
            let comEstudio2 = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                                opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: ["F-MASTER-ESTUDIO"]))
            let combinado = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                              opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: ["F-MASTER-ESTUDIO", "F-MASTER-DINAMICO"]))

            let a = ImpressaoDoRender(semFlag), b1 = ImpressaoDoRender(comEstudio1), b2 = ImpressaoDoRender(comEstudio2)
            #expect(a.audio.filter { $0.key != "master" } == b1.audio.filter { $0.key != "master" }, "\(kit): F-MASTER-ESTUDIO alterou outro bus")
            #expect(b1.audio["master"] != a.audio["master"], "\(kit): F-MASTER-ESTUDIO não alterou o master")
            #expect(b1.audio["master"] == b2.audio["master"], "\(kit): F-MASTER-ESTUDIO não foi determinístico")
            #expect(picoAbsoluto(comEstudio1.master) <= 0.905, "\(kit): pico acima do teto -1 dBTP: \(picoAbsoluto(comEstudio1.master))")
            #expect(semFlag.masterEstudio == nil)
            #expect(comEstudio1.masterEstudio?.perfil == (kit == .funk ? "funk" : "house"))
            #expect(combinado.flagsEfetivas.contains("F-MASTER-ESTUDIO") && combinado.flagsEfetivas.contains("F-MASTER-DINAMICO"))
            #expect(combinado.master.amostras == semFlag.master.amostras)
            #expect(picoAbsoluto(combinado.master) <= 0.905)
        }

        // plano.master personalizado: sem flag fica bit a bit idêntico com aviso; com flag reflete em render.json['master_estudio'] e não altera metricas-v2.json
        var planoBase = planoCurto(.house)
        let renderSemMaster = try await musica.motor.renderizar(analise: musica.analise, plano: planoBase, stems: musica.stems,
                                                                opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: []))
        planoBase.camposDaRaiz["master"] = .objeto(ObjetoJSON([("perfil", .texto("rave")), ("largura", .real(0.75)), ("cola", .real(0.6))]))
        let semFlagComMaster = try await musica.motor.renderizar(analise: musica.analise, plano: planoBase, stems: musica.stems,
                                                                   opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: []))
        #expect(ImpressaoDoRender(semFlagComMaster).audio == ImpressaoDoRender(renderSemMaster).audio)
        #expect(semFlagComMaster.avisos == ["Campos do formato 2 ignorados sem a flag F-MASTER-ESTUDIO: master."])
        #expect(semFlagComMaster.masterEstudio == nil)
        #expect(try LeitorJSON.ler(semFlagComMaster.json).objeto?["master_estudio"] == nil)

        let comRave = try await musica.motor.renderizar(analise: musica.analise, plano: planoBase, stems: musica.stems,
                                                        opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: ["F-MASTER-ESTUDIO"]))
        let relRave = try #require(comRave.masterEstudio)
        #expect(relRave.perfil == "rave" && abs(relRave.largura - 0.75) < 1e-9 && abs(relRave.cola - 0.6) < 1e-9)
        #expect(relRave.ganhosMatchEqDb.count == 6 && relRave.ganhosMatchEqDb.allSatisfy(\.isFinite))
        #expect(relRave.correlacaoDepois >= 0.35 && relRave.releaseEstagio2Ms >= 55.0 && relRave.releaseEstagio2Ms <= 135.0)
        #expect(picoAbsoluto(comRave.master) <= 0.905)
        let metricasTexto = try #require(comRave.metricasV2?.texto)
        #expect(!metricasTexto.contains("master_estudio"))

        // C cru com plano.master inválido + F-MASTER-ESTUDIO deve falhar com ErroDeEntrada
        var jsonInvalido = planoBase.paraDict()
        if case .objeto(var o) = jsonInvalido {
            o["master"] = .objeto(ObjetoJSON([("perfil", .texto("techno"))]))
            jsonInvalido = .objeto(o)
        }
        let cru = try renderizarCru(musica, planoJSON: EscritorJSON.escrever(jsonInvalido, indentacao: nil), opcoes: #"{"flags":["F-MASTER-ESTUDIO"]}"#)
        #expect(cru.status != RM_OK && cru.erro.contains("Plano: master.perfil"))
    }
}
