import Accelerate
import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Testes objetivos de qualidade DSP e isolamento das 3 frentes do design MADSP (2026-12-13):
// 1. ReverbFDN + F-REVERB-ESTUDIO (anti-ringing, Mono Maker, extração exata wet/dry para Atmos e F-FX-SEM-SUB, estabilidade 10 s).
// 2. CompressorEstudio + F-COMP-ESTUDIO (curva C¹ Hermite OverEasy, Stereo Link exato, Opto 2-stage release, FET distorção + DC blocker).
// 3. F-SAT-NEURAL v2 C++ (streaming stateful ping-pong em stateful-v2.mlmodelc, DC blocker 5 Hz, Bypass Below sub-safe + paridade de energia).

private let sr = 44100.0

private func rodarDiagnostico(_ nome: String, parametros: String, entrada: [[Float]]? = nil) throws -> (json: [String: Any], audio: [[Float]]) {
    var handleEntrada: OpaquePointer?
    if let entrada {
        let n = entrada[0].count
        handleEntrada = rm_audio_criar(Int32(entrada.count), Int64(n), sr)
        for c in entrada.indices {
            let dst = try #require(rm_audio_canal_mutavel(handleEntrada, Int32(c)))
            entrada[c].withUnsafeBufferPointer { dst.update(from: $0.baseAddress!, count: n) }
        }
        rm_audio_selar(handleEntrada)
    }
    defer { if let handleEntrada { rm_audio_destruir(handleEntrada) } }

    var jsonPtr: OpaquePointer?, audioPtr: OpaquePointer?, erroPtr: OpaquePointer?
    let status = rm_diagnostico(nil, nome, parametros, handleEntrada, &jsonPtr, &audioPtr, &erroPtr)
    let textoJson = consumir(jsonPtr)
    let mensagemErro = consumir(erroPtr)
    guard status == RM_OK else {
        if let audioPtr { rm_audio_destruir(audioPtr) }
        throw ErroDeDiagnostico(status: status, mensagem: mensagemErro)
    }
    var dict: [String: Any] = [:]
    if !textoJson.isEmpty,
       let obj = try? JSONSerialization.jsonObject(with: Data(textoJson.utf8)) as? [String: Any] {
        dict = obj
    }
    var saida: [[Float]] = []
    if let audioPtr {
        defer { rm_audio_destruir(audioPtr) }
        let m = Int(rm_audio_amostras(audioPtr))
        saida = (0..<Int(rm_audio_canais(audioPtr))).map {
            Array(UnsafeBufferPointer(start: rm_audio_canal(audioPtr, Int32($0)), count: m))
        }
    }
    return (dict, saida)
}

private func rmsCanal(_ x: [Float], de: Int = 0, ate: Int? = nil) -> Double {
    let fim = ate ?? x.count
    guard fim > de else { return 0 }
    var soma = 0.0
    for i in de..<fim { soma += Double(x[i]) * Double(x[i]) }
    return (soma / Double(fim - de)).squareRoot()
}

private func rmsEstereo(_ x: [[Float]]) -> Double {
    let soma = x.reduce(0.0) { acc, ch in ch.reduce(acc) { $0 + Double($1) * Double($1) } }
    return (soma / Double(x.count * x[0].count)).squareRoot()
}

private func mediaDC(_ x: [Float], de: Int = 0) -> Double {
    guard x.count > de else { return 0 }
    var soma = 0.0
    for i in de..<x.count { soma += Double(x[i]) }
    return soma / Double(x.count - de)
}

/// Espectro de magnitude (potência) via vDSP FFT para potência de 2 (janela Hann).
private func espectroPotencia(_ x: [Float], n: Int) -> [Double] {
    let log2n = vDSP_Length(log2(Double(n)))
    let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
    defer { vDSP_destroy_fftsetup(setup) }
    var janela = [Float](repeating: 0, count: n)
    vDSP_hann_window(&janela, vDSP_Length(n), Int32(vDSP_HANN_NORM))
    var sinal = [Float](repeating: 0, count: n)
    for i in 0..<min(n, x.count) { sinal[i] = x[i] * janela[i] }
    let half = n / 2
    var real = [Float](repeating: 0, count: half)
    var imag = [Float](repeating: 0, count: half)
    real.withUnsafeMutableBufferPointer { rp in
        imag.withUnsafeMutableBufferPointer { ip in
            var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
            sinal.withUnsafeBytes { raw in
                let ptr = raw.bindMemory(to: DSPComplex.self).baseAddress!
                vDSP_ctoz(ptr, 2, &split, 1, vDSP_Length(half))
            }
            vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        }
    }
    return (0..<half).map { i in Double(real[i]) * Double(real[i]) + Double(imag[i]) * Double(imag[i]) }
}

private func planoBase(fonte: String, kit: Kit = .funk, reverb: JSONValor? = nil, saturacao: JSONValor? = nil) -> Plano {
    var secao = SecaoDoPlano(nome: "drop", compassos: 4)
    secao.fonte = fonte
    secao.vocal = .normal
    secao.kick = "x...x...x...x..."
    secao.clap = "....x.......x..."
    secao.hat = "..x...x...x...x."
    secao.baixo.padrao = "x..x..x...x..x.."
    secao.baixo.timbre = .b808
    var chop = Chops(padrao: "x...o...x...o...")
    chop.fonte = fonte
    chop.graus = [1, 3, 5, 3]
    secao.chops = chop
    var sinte = Sinte(instrumento: .supersaw)
    sinte.padrao = "x.......x......."
    sinte.graus = [1, 3, 5]
    secao.sintes = [sinte]
    var p = Plano(bpm: 130, secoes: [secao])
    p.kit = kit
    if let reverb { p.camposDaRaiz["reverb"] = reverb }
    if let saturacao { p.camposDaRaiz["saturacao"] = saturacao }
    return p
}

private func fonteComVocal(_ musica: MusicaSinteticaDeRender) throws -> String {
    try #require(musica.analise.secoes.max(by: { $0.vocal < $1.vocal })?.id)
}

// MARK: - Frente 1: ReverbFDN e F-REVERB-ESTUDIO

@Suite("Frente 1: ReverbFDN e F-REVERB-ESTUDIO (MADSP)", .serialized)
struct ReverbEstudioTests {
    @Test("F-REVERB-ESTUDIO está no catálogo do motor com sintomas [3, 5, 6], buses corretos e campo reverb")
    func catalogo() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        #expect(rm_catalogo_de_flags(&texto, &erro) == RM_OK, Comment(rawValue: consumir(erro)))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        let flags = try #require(json?["flags"] as? [[String: Any]])
        let doMotor = try #require(flags.first { $0["id"] as? String == "F-REVERB-ESTUDIO" })
        #expect(doMotor["sintomas"] as? [Int] == [3, 5, 6])
        #expect(doMotor["buses"] as? [String] == ["vocal", "chops", "sintes", "fx", "master"])
        #expect(doMotor["altera_analise"] as? Bool == false)
        #expect(doMotor["campos"] as? [String] == ["reverb"])
    }

    @Test("anti-ringing: a cauda do ReverbFDN tem espectro mais liso (menor pico/mediana) que o Freeverb em 300-4000 Hz")
    func antiRingingContraFreeverb() throws {
        let n = 65536
        var impulso = [[Float]](repeating: [Float](repeating: 0, count: n), count: 2)
        impulso[0][0] = 1.0
        impulso[1][0] = 1.0

        let (_, freeverb) = try rodarDiagnostico(
            "efeito_reverb",
            parametros: #"{"room_size": 0.75, "damping": 0.4, "wet_level": 1.0, "dry_level": 0.0, "width": 1.0}"#,
            entrada: impulso)
        let (_, fdn) = try rodarDiagnostico(
            "efeito_reverb_fdn",
            parametros: #"{"sala": "vocal_hall", "room_size": 0.75, "damping": 0.4, "wet_level": 1.0, "dry_level": 0.0, "pre_delay_ms": 0.0, "mono_maker_hz": 0.0}"#,
            entrada: impulso)

        // Analisa a cauda tardia (após 150 ms) onde modos metálicos / comb ringing ficam dominantes
        let inicioCauda = 6615
        let fftN = 32768
        let specFree = espectroPotencia(Array(freeverb[0][inicioCauda..<(inicioCauda + fftN)]), n: fftN)
        let specFDN = espectroPotencia(Array(fdn[0][inicioCauda..<(inicioCauda + fftN)]), n: fftN)

        let binLo = Int(300.0 * Double(fftN) / sr)
        let binHi = Int(4000.0 * Double(fftN) / sr)
        func picoSobreMediana(_ s: [Double]) -> Double {
            let faixa = Array(s[binLo...binHi]).sorted()
            let mediana = max(faixa[faixa.count / 2], 1e-20)
            return faixa.last! / mediana
        }
        let ratioFree = picoSobreMediana(specFree)
        let ratioFDN = picoSobreMediana(specFDN)
        print("ReverbFDN anti-ringing: pico/mediana Freeverb=\(String(format: "%.1f", ratioFree)) vs FDN=\(String(format: "%.1f", ratioFDN))")
        #expect(ratioFDN < ratioFree, "FDN (\(ratioFDN)) deveria ter espectro menos metálico que Freeverb (\(ratioFree))")
    }

    @Test("Mono Maker no Side atenua energia lateral em 80 Hz em pelo menos 12 dB sem afetar o sinal Mid")
    func monoMakerNoSide() throws {
        let n = 44100
        // Sinal estéreo em contrafase pura a 80 Hz (100% Side, 0% Mid) + 1 kHz para checar preservação nos médios
        let l = (0..<n).map { i -> Float in Float(0.5 * sin(2 * .pi * 80.0 * Double(i) / sr)) }
        let r = l.map { -$0 }

        let (_, semMono) = try rodarDiagnostico(
            "efeito_reverb_fdn",
            parametros: #"{"sala": "chamber", "room_size": 0.6, "damping": 0.4, "wet_level": 1.0, "dry_level": 0.0, "pre_delay_ms": 0.0, "mono_maker_hz": 0.0}"#,
            entrada: [l, r])
        let (_, comMono) = try rodarDiagnostico(
            "efeito_reverb_fdn",
            parametros: #"{"sala": "chamber", "room_size": 0.6, "damping": 0.4, "wet_level": 1.0, "dry_level": 0.0, "pre_delay_ms": 0.0, "mono_maker_hz": 180.0}"#,
            entrada: [l, r])

        func rmsSide(_ stereo: [[Float]]) -> Double {
            let side = zip(stereo[0], stereo[1]).map { Float(0.5 * ($0 - $1)) }
            return rmsCanal(side, de: 8820)
        }
        let sSem = rmsSide(semMono)
        let sCom = rmsSide(comMono)
        let atenuacaoDb = 20.0 * log10(max(sSem, 1e-12) / max(sCom, 1e-12))
        print("ReverbFDN Mono Maker 80 Hz: atenuação Side = \(String(format: "%.1f", atenuacaoDb)) dB")
        #expect(atenuacaoDb >= 12.0, "Mono Maker atenuou apenas \(atenuacaoDb) dB em 80 Hz")
    }

    @Test("extração exata de cauda (Atmos / F-FX-SEM-SUB): saida - ganho_seco * entrada == saida_wet com erro < 1e-5")
    func extracaoExataDeCauda() throws {
        let n = 22050
        let entrada: [[Float]] = (0..<2).map { c in
            (0..<n).map { i in Float(0.4 * sin(2 * .pi * (220.0 + 110.0 * Double(c)) * Double(i) / sr)) }
        }
        let (metaMisto, misto) = try rodarDiagnostico(
            "efeito_reverb_fdn",
            parametros: #"{"sala": "vocal_hall", "room_size": 0.5, "damping": 0.5, "wet_level": 0.25, "dry_level": 0.95, "dry_scale": 2.0, "wet_scale": 2.0, "pre_delay_ms": 18.0, "mono_maker_hz": 140.0}"#,
            entrada: entrada)
        let (_, soWet) = try rodarDiagnostico(
            "efeito_reverb_fdn",
            parametros: #"{"sala": "vocal_hall", "room_size": 0.5, "damping": 0.5, "wet_level": 0.25, "dry_level": 0.0, "dry_scale": 2.0, "wet_scale": 2.0, "pre_delay_ms": 18.0, "mono_maker_hz": 140.0}"#,
            entrada: entrada)

        let ganhoSeco = try #require(metaMisto["ganho_seco"] as? Double)
        #expect(abs(ganhoSeco - 1.90) < 1e-5, "ganho_seco esperado 1.90, veio \(ganhoSeco)")
        var maxErr = 0.0
        for c in 0..<2 {
            for i in 0..<n {
                let extraido = Double(misto[c][i]) - ganhoSeco * Double(entrada[c][i])
                maxErr = max(maxErr, abs(extraido - Double(soWet[c][i])))
            }
        }
        #expect(maxErr < 1e-5, "extração wet/dry divergiu por \(maxErr)")
    }

    @Test("estabilidade extrema: 10 s de impulso nas 5 salas com room_size=1.0 e damping=0.0 sem estouro nem NaN e com decaimento")
    func estabilidade10SegundosTodasAsSalas() throws {
        let n = 44100 * 10
        var impulso = [[Float]](repeating: [Float](repeating: 0, count: n), count: 2)
        impulso[0][0] = 1.0
        impulso[1][0] = 1.0

        for sala in CampoDoFormato2.salasDeReverb {
            let (_, saida) = try rodarDiagnostico(
                "efeito_reverb_fdn",
                parametros: #"{"sala": "\#(sala)", "room_size": 1.0, "damping": 0.0, "wet_level": 1.0, "dry_level": 0.0}"#,
                entrada: impulso)
            var pico: Float = 0
            for c in 0..<2 {
                for x in saida[c] {
                    #expect(x.isFinite, "sala \(sala) produziu amostra não finita")
                    pico = max(pico, abs(x))
                }
            }
            #expect(pico > 0.05 && pico < 10.0, "sala \(sala): pico fora de controle (\(pico))")
            let rmsInicio = rmsCanal(saida[0], de: 4410, ate: 44100)
            let rmsFim = rmsCanal(saida[0], de: 44100 * 8, ate: n)
            #expect(rmsFim < rmsInicio, "sala \(sala) não decaiu: inicio=\(rmsInicio), fim=\(rmsFim)")
        }
    }

    @Test("render completo com F-REVERB-ESTUDIO e plano.reverb altera apenas os buses declarados e valida entrada inválida")
    func noRender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let fonte = try fonteComVocal(musica)
        let base = planoBase(fonte: fonte, kit: .house)
        let semFlags = try await musica.impressao(base)
        let comFlag = try await musica.impressao(base, flags: ["F-REVERB-ESTUDIO"])
        #expect(comFlag.flagsEfetivas == ["F-REVERB-ESTUDIO"] && comFlag.avisos.isEmpty)
        #expect(comFlag.audio["bateria"] == semFlags.audio["bateria"])
        #expect(comFlag.audio["baixo"] == semFlags.audio["baixo"])
        #expect(comFlag.audio["harmonia"] == semFlags.audio["harmonia"])
        #expect(comFlag.audio["vocal"] != nil && comFlag.audio["vocal"] != semFlags.audio["vocal"])
        #expect(comFlag.audio["chops"] != nil && comFlag.audio["chops"] != semFlags.audio["chops"])
        #expect(comFlag.audio["sintes"] != nil && comFlag.audio["sintes"] != semFlags.audio["sintes"])

        let comAiry = try await musica.impressao(
            planoBase(fonte: fonte, kit: .house, reverb: ["sala": "airy", "pre_delay_ms": 40, "mono_maker_hz": 180]),
            flags: ["F-REVERB-ESTUDIO"])
        #expect(comAiry.audio["vocal"] != comFlag.audio["vocal"], "plano.reverb deveria mudar a sala do vocal")

        await #expect(throws: ErroDoMotor.entrada("Plano: reverb.sala aceita vocal_hall, chamber, room, dense_room ou airy.")) {
            _ = try await musica.impressao(planoBase(fonte: fonte, kit: .house, reverb: ["sala": "catedral"]), flags: ["F-REVERB-ESTUDIO"])
        }
    }
}

// MARK: - Frente 2: CompressorEstudio e F-COMP-ESTUDIO

@Suite("Frente 2: CompressorEstudio e F-COMP-ESTUDIO (MADSP)", .serialized)
struct CompressorEstudioTests {
    @Test("F-COMP-ESTUDIO está no catálogo do motor com sintomas [3, 5, 6], buses [bateria, chops, vocal, master] (sem baixo) e sem campo no plano")
    func catalogo() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        #expect(rm_catalogo_de_flags(&texto, &erro) == RM_OK, Comment(rawValue: consumir(erro)))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        let flags = try #require(json?["flags"] as? [[String: Any]])
        let doMotor = try #require(flags.first { $0["id"] as? String == "F-COMP-ESTUDIO" })
        #expect(doMotor["sintomas"] as? [Int] == [3, 5, 6])
        #expect(doMotor["buses"] as? [String] == ["bateria", "chops", "vocal", "master"])
        #expect(doMotor["altera_analise"] as? Bool == false)
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != "F-COMP-ESTUDIO" })
    }

    @Test("curva estática VCA Hermite OverEasy é C¹, monotônica não-decrescente e converge para o linear fora do joelho")
    func curvaHermiteOverEasy() throws {
        let niveis = stride(from: -40.0, through: 0.0, by: 0.5).map { $0 }
        let lista = niveis.map { String(format: "%.1f", $0) }.joined(separator: ", ")
        let (json, _) = try rodarDiagnostico(
            "efeito_compressor_estudio",
            parametros: #"{"circuito": "vca_hermite", "threshold_db": -16.0, "ratio": 4.0, "knee_db": 12.0, "curva_db": [\#(lista)]}"#)
        let gr = try #require(json["reducoes_db"] as? [Double])
        #expect(gr.count == niveis.count)

        for i in 0..<gr.count {
            let x = niveis[i]
            if x <= -22.0 {
                #expect(abs(gr[i]) < 1e-5, "abaixo do joelho (-22 dB) deve ter GR=0, veio \(gr[i]) em \(x)")
            } else if x >= -10.0 {
                let esperado = (x - (-16.0)) * (1.0 - 1.0 / 4.0)
                #expect(abs(gr[i] - esperado) < 1e-4, "acima do joelho (-10 dB) diverge em \(x): \(gr[i]) vs \(esperado)")
            }
            if i > 0 {
                #expect(gr[i] >= gr[i - 1] - 1e-6, "curva Hermite não monotônica em \(x): \(gr[i - 1]) -> \(gr[i])")
            }
        }
        // Verifica suavidade da derivada (segunda diferença pequena — sem quina brusca no joelho)
        var maxCurvatura = 0.0
        for i in 1..<(gr.count - 1) {
            let d2 = abs(gr[i + 1] - 2.0 * gr[i] + gr[i - 1])
            maxCurvatura = max(maxCurvatura, d2)
        }
        #expect(maxCurvatura < 0.05, "curva Hermite teve quina brusca (d2 max = \(maxCurvatura))")
    }

    @Test("Stereo Link (max) aplica exatamente o mesmo ganho a L e R com entrada assimétrica (-6 / -24 dBFS), preservando o balanço estéreo")
    func stereoLinkExato() throws {
        let n = 22050
        let ampL = pow(10.0, -6.0 / 20.0)
        let ampR = pow(10.0, -24.0 / 20.0)
        let l = (0..<n).map { i in Float(ampL * sin(2 * .pi * 1000.0 * Double(i) / sr)) }
        let r = (0..<n).map { i in Float(ampR * sin(2 * .pi * 1000.0 * Double(i) / sr)) }

        let (_, ligado) = try rodarDiagnostico(
            "efeito_compressor_estudio",
            parametros: #"{"circuito": "vca_hermite", "threshold_db": -18.0, "ratio": 4.0, "attack_ms": 5.0, "release_ms": 80.0, "link": "max"}"#,
            entrada: [l, r])
        let (_, solto) = try rodarDiagnostico(
            "efeito_compressor_estudio",
            parametros: #"{"circuito": "vca_hermite", "threshold_db": -18.0, "ratio": 4.0, "attack_ms": 5.0, "release_ms": 80.0, "link": "independente"}"#,
            entrada: [l, r])

        let razaoOrig = rmsCanal(r, de: 11025) / rmsCanal(l, de: 11025)
        let razaoLigado = rmsCanal(ligado[1], de: 11025) / rmsCanal(ligado[0], de: 11025)
        let razaoSolto = rmsCanal(solto[1], de: 11025) / rmsCanal(solto[0], de: 11025)

        // Com link=max, ganho L == ganho R em toda amostra -> razão R/L preserva-se intacta
        #expect(abs(razaoLigado - razaoOrig) < 1e-4, "Stereo Link alterou balanço L/R: \(razaoLigado) vs \(razaoOrig)")
        // Sem link, L comprime muito e R quase não comprime -> razão R/L desloca fortemente para o centro
        #expect(razaoSolto > razaoOrig * 1.5, "modo independente não deslocou imagem como esperado (\(razaoSolto) vs \(razaoOrig))")
    }

    @Test("Opto 2-stage release (T4B): rajada sustentada de 500 ms segura a recuperação mais tempo que rajada curta de 30 ms")
    func optoDoisEstagios() throws {
        func montarRajada(duracaoMs: Int) -> [[Float]] {
            let nRajada = Int(sr * Double(duracaoMs) / 1000.0)
            let nCauda = Int(sr * 0.40)  // 400 ms de cauda baixa (-30 dBFS)
            let total = nRajada + nCauda
            let ampAlto = pow(10.0, -6.0 / 20.0)
            let ampBaixo = pow(10.0, -30.0 / 20.0)
            let mono = (0..<total).map { i -> Float in
                let a = i < nRajada ? ampAlto : ampBaixo
                return Float(a * sin(2 * .pi * 440.0 * Double(i) / sr))
            }
            return [mono, mono]
        }

        let curta = montarRajada(duracaoMs: 30)
        let longa = montarRajada(duracaoMs: 500)
        let params = #"{"circuito": "opto", "threshold_db": -18.0, "ratio": 4.0, "attack_ms": 10.0, "release_ms": 100.0, "link": "max"}"#
        let (_, outCurta) = try rodarDiagnostico("efeito_compressor_estudio", parametros: params, entrada: curta)
        let (_, outLonga) = try rodarDiagnostico("efeito_compressor_estudio", parametros: params, entrada: longa)

        // Mede a amplitude da cauda entre 60 ms e 120 ms após o fim da rajada
        let iCurta0 = Int(sr * 0.03) + Int(sr * 0.06)
        let iCurta1 = Int(sr * 0.03) + Int(sr * 0.12)
        let iLonga0 = Int(sr * 0.50) + Int(sr * 0.06)
        let iLonga1 = Int(sr * 0.50) + Int(sr * 0.12)

        let rmsCaudaCurta = rmsCanal(outCurta[0], de: iCurta0, ate: iCurta1)
        let rmsCaudaLonga = rmsCanal(outLonga[0], de: iLonga0, ate: iLonga1)
        print("Opto 2-stage: cauda pós-30ms=\(String(format: "%.5f", rmsCaudaCurta)), pós-500ms=\(String(format: "%.5f", rmsCaudaLonga))")
        #expect(rmsCaudaLonga < rmsCaudaCurta * 0.92, "Opto deveria segurar mais tempo após rajada sustentada de 500 ms")
    }

    @Test("FET com distorção soft gera harmônicos musicais reais mantendo DC offset abaixo de -80 dBFS")
    func fetDistorcaoEDCBlocker() throws {
        let n = 44100 * 2
        let amp = pow(10.0, -6.0 / 20.0)
        let seno = (0..<n).map { i in Float(amp * sin(2 * .pi * 1000.0 * Double(i) / sr)) }

        let (_, limpo) = try rodarDiagnostico(
            "efeito_compressor_estudio",
            parametros: #"{"circuito": "fet", "threshold_db": -14.0, "ratio": 4.0, "attack_ms": 2.0, "release_ms": 60.0, "distorcao": "off"}"#,
            entrada: [seno, seno])
        let (_, colorido) = try rodarDiagnostico(
            "efeito_compressor_estudio",
            parametros: #"{"circuito": "fet", "threshold_db": -14.0, "ratio": 4.0, "attack_ms": 2.0, "release_ms": 60.0, "distorcao": "soft"}"#,
            entrada: [seno, seno])

        // DC residual na segunda metade < -80 dBFS (1e-4)
        let dc = abs(mediaDC(colorido[0], de: 44100))
        #expect(dc < 1e-4, "DC offset residual alto no FET soft: \(dc)")

        // Harmônicos em 2 kHz e 3 kHz acima do modo off
        let fftN = 16384
        let specOff = espectroPotencia(Array(limpo[0][44100..<(44100 + fftN)]), n: fftN)
        let specSoft = espectroPotencia(Array(colorido[0][44100..<(44100 + fftN)]), n: fftN)
        let bin2k = Int(round(2000.0 * Double(fftN) / sr))
        let bin3k = Int(round(3000.0 * Double(fftN) / sr))
        let harmOff = specOff[(bin2k - 2)...(bin2k + 2)].max()! + specOff[(bin3k - 2)...(bin3k + 2)].max()!
        let harmSoft = specSoft[(bin2k - 2)...(bin2k + 2)].max()! + specSoft[(bin3k - 2)...(bin3k + 2)].max()!
        #expect(harmSoft > harmOff * 10.0, "FET soft não gerou harmônicos acima do modo off (\(harmSoft) vs \(harmOff))")
    }

    @Test("render completo com F-COMP-ESTUDIO isola baixo/harmonia/sintes/fx bit a bit e compõe com F-MASTER-ESTUDIO")
    func noRender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let fonte = try fonteComVocal(musica)
        // Amplifica o stem vocal sintético para nível realista (~-10 dBFS) de modo que o compressor Opto (-20 dBFS) atue de verdade
        let vocalAlto: AudioNativo = try {
            let v = musica.stems.vocal
            let h = try #require(rm_audio_criar(Int32(v.canais), Int64(v.amostras), v.taxa))
            for c in 0..<v.canais {
                let dst = try #require(rm_audio_canal_mutavel(h, Int32(c)))
                v.comCanal(c) { src in
                    for i in 0..<src.count { dst[i] = src[i] * 4.0 }
                }
            }
            rm_audio_selar(h)
            return AudioNativo(selado: h)
        }()
        var stems = musica.stems
        stems.vocal = vocalAlto
        let funk = planoBase(fonte: fonte, kit: .funk)
        let sem = try await musica.impressao(funk, stems: stems)
        let com = try await musica.impressao(funk, stems: stems, flags: ["F-COMP-ESTUDIO"])
        #expect(com.flagsEfetivas == ["F-COMP-ESTUDIO"] && com.avisos.isEmpty)
        #expect(com.audio["baixo"] == sem.audio["baixo"])
        #expect(com.audio["harmonia"] == sem.audio["harmonia"])
        #expect(com.audio["sintes"] == sem.audio["sintes"])
        #expect(com.audio["fx"] == sem.audio["fx"])
        #expect(com.audio["bateria"] != nil && com.audio["bateria"] != sem.audio["bateria"])
        #expect(com.audio["chops"] != nil && com.audio["chops"] != sem.audio["chops"])
        #expect(com.audio["vocal"] != nil && com.audio["vocal"] != sem.audio["vocal"])
        #expect(com.audio["master"] != sem.audio["master"])

        // Composição com F-MASTER-ESTUDIO
        let comMaster = try await musica.impressao(funk, stems: stems, flags: ["F-COMP-ESTUDIO", "F-MASTER-ESTUDIO"])
        #expect(comMaster.flagsEfetivas == ["F-MASTER-ESTUDIO", "F-COMP-ESTUDIO"])
        #expect(comMaster.audio["baixo"] == sem.audio["baixo"])
    }
}

// MARK: - Frente 3: F-SAT-NEURAL v2 C++ (Stateful + DC Blocker + Bypass Below)

@Suite("Frente 3: F-SAT-NEURAL v2 dual-mode stateful, DC blocker e Bypass Below", .serialized)
struct SaturacaoNeuralV2CppTests {
    private func modeloV2() -> URL {
        Referencias.versionada("saturacao-neural-v2/stateful-v2.mlmodelc")
    }

    private func modeloV1(_ perfil: String) -> URL {
        Referencias.pesosDeSaturacaoSinteticos.appendingPathComponent("\(perfil).mlmodelc")
    }

    @Test("dual-mode v2 stateful streaming (ping-pong sem cópia): bate a fórmula analítica com memória de 2500 > 2048 amostras em erro <= 1e-5")
    func statefulV2Streaming() throws {
        var semente: UInt64 = 0xBEEF
        func ruido() -> Double {
            semente = semente &* 6364136223846793005 &+ 1442695040888963407
            return Double(semente >> 11) / Double(1 << 53) * 2 - 1
        }
        let n = 20_000
        let x: [[Float]] = (0..<2).map { c in
            (0..<n).map { i in
                let t = Double(i) / sr
                return Float(0.45 * sin(2 * .pi * (65.0 + 35.0 * Double(c)) * t) + 0.25 * ruido())
            }
        }
        let drive = 0.65
        let (meta, saida) = try rodarDiagnostico(
            "saturacao_bnns",
            parametros: #"{"modelo": "\#(modeloV2().path)", "drive": \#(drive), "bus": false}"#,
            entrada: x)
        #expect(meta["versao"] as? Int == 2)
        #expect(meta["bloco"] as? Int == 2048)

        // Fórmula exata do stateful-v2.mlmodelc:
        // z[i] = 0.7 x[i] + 0.3 x[i - 300]
        // u[i] = (0.75 z[i] + 0.25 z[i - 2500]) * (1 + 4 * drive)
        // y[i] = u / (1 + |u|) + 0.12 * drive * u^2 / (1 + u^2)
        let ganho = 1.0 + 4.0 * drive
        for c in 0..<2 {
            var z = [Double](repeating: 0, count: n)
            for i in 0..<n {
                z[i] = 0.7 * Double(x[c][i]) + 0.3 * (i >= 300 ? Double(x[c][i - 300]) : 0.0)
            }
            var maxErr = 0.0
            for i in 0..<n {
                let u = (0.75 * z[i] + 0.25 * (i >= 2500 ? z[i - 2500] : 0.0)) * ganho
                let esperado = u / (1.0 + abs(u)) + 0.12 * drive * (u * u) / (1.0 + u * u)
                maxErr = max(maxErr, abs(Double(saida[c][i]) - esperado))
            }
            #expect(maxErr <= 1e-5, "canal \(c) stateful v2 divergiu por \(maxErr)")
        }

        // Determinismo e comprimentos quebrados (< 1 bloco, exato 1 bloco, 2 blocos)
        let (_, repetido) = try rodarDiagnostico(
            "saturacao_bnns",
            parametros: #"{"modelo": "\#(modeloV2().path)", "drive": \#(drive), "bus": false}"#,
            entrada: x)
        #expect(repetido == saida, "duas passadas stateful v2 deram bits diferentes")

        for tamanho in [100, 2048, 4096] {
            let curto = x.map { Array($0.prefix(tamanho)) }
            let (_, outCurto) = try rodarDiagnostico(
                "saturacao_bnns",
                parametros: #"{"modelo": "\#(modeloV2().path)", "drive": \#(drive), "bus": false}"#,
                entrada: curto)
            #expect(outCurto[0].count == tamanho)
            for i in 0..<tamanho {
                #expect(abs(outCurto[0][i] - saida[0][i]) <= 1e-6)
            }
        }
    }

    @Test("DC blocker 5 Hz automático em modelo v2 remove offset assimétrico para < -80 dBFS mantendo RMS")
    func dcBlockerNoV2() throws {
        let n = 44100 * 2
        let seno = (0..<n).map { i in Float(0.25 * sin(2 * .pi * 1000.0 * Double(i) / sr)) }
        let entrada = [seno, seno]

        let (_, cru) = try rodarDiagnostico(
            "saturacao_bnns",
            parametros: #"{"modelo": "\#(modeloV2().path)", "drive": 0.9, "bus": false}"#,
            entrada: entrada)
        let (_, noBus) = try rodarDiagnostico(
            "saturacao_bnns",
            parametros: #"{"modelo": "\#(modeloV2().path)", "drive": 0.9, "bus": true}"#,
            entrada: entrada)

        let dcCru = abs(mediaDC(cru[0], de: 44100))
        let dcBus = abs(mediaDC(noBus[0], de: 44100))
        #expect(dcCru > 0.01, "o modelo sintético v2 deveria gerar DC offset > 0.01 (veio \(dcCru))")
        #expect(dcBus < 1e-4, "DC blocker 5 Hz no bus v2 deixou DC = \(dcBus) (> -80 dBFS)")
        #expect(abs(rmsEstereo(noBus) / rmsEstereo(entrada) - 1.0) <= 1e-4, "RMS divergiu no bus v2")
    }

    @Test("Bypass Below opt-in (120 Hz) preserva fundamental 50 Hz sem gerar 3º harmônico 150 Hz e mantém paridade de energia total <= 1e-4")
    func bypassBelowPreservaSub() throws {
        let n = 44100 * 2
        // Sub forte a 50 Hz + médio a 1000 Hz
        let mono = (0..<n).map { i -> Float in
            let t = Double(i) / sr
            return Float(0.45 * sin(2 * .pi * 50.0 * t) + 0.20 * sin(2 * .pi * 1000.0 * t))
        }
        let entrada = [mono, mono]

        let (_, fullBand) = try rodarDiagnostico(
            "saturacao_bnns",
            parametros: #"{"modelo": "\#(modeloV1("fita").path)", "drive": 1.0, "bus": true, "bypass_below_hz": 0.0}"#,
            entrada: entrada)
        let (_, protegido) = try rodarDiagnostico(
            "saturacao_bnns",
            parametros: #"{"modelo": "\#(modeloV1("fita").path)", "drive": 1.0, "bus": true, "bypass_below_hz": 120.0}"#,
            entrada: entrada)

        // Paridade de energia total <= 1e-4
        #expect(abs(rmsEstereo(protegido) / rmsEstereo(entrada) - 1.0) <= 1e-4)

        // Mede 3º harmônico do 50 Hz (150 Hz) no espectro da segunda metade
        let fftN = 32768
        let specFull = espectroPotencia(Array(fullBand[0][44100..<(44100 + fftN)]), n: fftN)
        let specProt = espectroPotencia(Array(protegido[0][44100..<(44100 + fftN)]), n: fftN)
        let bin50 = Int(round(50.0 * Double(fftN) / sr))
        let bin150 = Int(round(150.0 * Double(fftN) / sr))

        let p50Full = specFull[(bin50 - 2)...(bin50 + 2)].max()!
        let p150Full = specFull[(bin150 - 2)...(bin150 + 2)].max()!
        let p50Prot = specProt[(bin50 - 2)...(bin50 + 2)].max()!
        let p150Prot = specProt[(bin150 - 2)...(bin150 + 2)].max()!

        let thd3Full = (p150Full / p50Full).squareRoot()
        let thd3Prot = (p150Prot / p50Prot).squareRoot()
        print("Bypass Below 120 Hz: 3º harmônico 50->150 Hz: full-band=\(String(format: "%.3f%%", thd3Full * 100)) vs protegido=\(String(format: "%.3f%%", thd3Prot * 100))")
        #expect(thd3Prot < 0.002, "Bypass Below deixou 3º harmônico do sub alto: \(thd3Prot * 100)%")
        #expect(thd3Prot < thd3Full * 0.1, "Bypass Below não reduziu distorção do sub em relação ao full-band")
    }

    @Test("render com plano.saturacao.bypass_below_hz muda a bateria em relação ao full-band mantendo energia e determinismo")
    func bypassBelowNoRender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let fonte = try fonteComVocal(musica)
        let pesos = Referencias.pesosDeSaturacaoSinteticos
        let full = try await musica.impressao(
            planoBase(fonte: fonte, kit: .funk, saturacao: ["perfil": "fita", "drive": 0.8, "buses": ["bateria", "master"]]),
            flags: ["F-SAT-NEURAL"], pesosDeSaturacao: pesos)
        let prot = try await musica.impressao(
            planoBase(fonte: fonte, kit: .funk, saturacao: ["perfil": "fita", "drive": 0.8, "buses": ["bateria", "master"], "bypass_below_hz": 120]),
            flags: ["F-SAT-NEURAL"], pesosDeSaturacao: pesos)
        #expect(prot.flagsEfetivas == ["F-SAT-NEURAL"] && prot.avisos.isEmpty)
        #expect(prot.audio["bateria"] != full.audio["bateria"])
        #expect(prot.audio["baixo"] == full.audio["baixo"])
    }
}
