import Foundation
import PropertyBased
import RemixMotor
import Testing
@testable import RemixCore

// Tarefas 14.6 e 14.7: fidelidade de BancoDeSilabas (extrair, fundamental, notaBase, alvo e tocar)
// contra todas as fixtures em Tests/Referencias/chops/sintetica/ (T1 e T2) + Property 23: Chops.

private func criarAudioDeCanais(_ canais: [[Float]], taxa: Double) -> OpaquePointer {
    let n = canais.first?.count ?? 0
    let audio = rm_audio_criar(Int32(canais.count), Int64(n), taxa)!
    for (c, dados) in canais.enumerated() where !dados.isEmpty {
        let dst = rm_audio_canal_mutavel(audio, Int32(c))!
        dados.withUnsafeBufferPointer { src in
            dst.update(from: src.baseAddress!, count: dados.count)
        }
    }
    rm_audio_selar(audio)
    return audio
}

private func diagnosticarComEntrada(_ primitiva: String, _ parametros: String, entrada: OpaquePointer) throws -> ([String: Any], [[Float]]) {
    var saidaJSON: OpaquePointer?
    var saidaAudio: OpaquePointer?
    var erro: OpaquePointer?
    let status = rm_diagnostico(nil, primitiva, parametros, entrada, &saidaJSON, &saidaAudio, &erro)
    let texto = consumir(saidaJSON)
    let msg = consumir(erro)
    guard status == RM_OK else { throw ErroDeDiagnostico(status: status, mensagem: msg) }
    let arvore = try JSONDecoder().decode(JSONExato.self, from: Data(texto.utf8))
    let dict = arvore.comoAny as? [String: Any] ?? [:]
    var audio: [[Float]] = []
    if let handle = saidaAudio {
        defer { rm_audio_destruir(handle) }
        let n = Int(rm_audio_amostras(handle))
        audio = (0..<Int(rm_audio_canais(handle))).map { c in
            Array(UnsafeBufferPointer(start: rm_audio_canal(handle, Int32(c)), count: n))
        }
    }
    return (dict, audio)
}

private func snrDb(_ obtido: [Float], _ ref: [Float]) -> Double {
    precondition(obtido.count == ref.count, "tamanhos diferentes: \(obtido.count) vs \(ref.count)")
    var potSinal = 0.0
    var potErro = 0.0
    for (a, b) in zip(obtido, ref) {
        let da = Double(a), db = Double(b)
        potSinal += db * db
        let d = da - db
        potErro += d * d
    }
    if potErro == 0.0 { return .infinity }
    return 10.0 * log10(max(potSinal, 1e-300) / potErro)
}

/// Gerador determinístico leve (SplitMix64) para PropertyBased a partir de semente UInt64.
private struct GeradorDeterministico {
    var estado: UInt64
    mutating func proximo() -> UInt64 {
        estado &+= 0x9E3779B97F4A7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func fracao() -> Double { Double(proximo() >> 11) / Double(UInt64(1) << 53) }
    mutating func inteiro(em faixa: ClosedRange<Int>) -> Int {
        let tam = UInt64(faixa.upperBound - faixa.lowerBound + 1)
        return faixa.lowerBound + Int(proximo() % tam)
    }
}

@Suite("Chops (BancoDeSilabas e Property 23)")
struct ChopsTests {
    @Test("fundamental: reproduz todas as decisões das fixtures T1 e T2 e corrige erros de oitava sintéticos")
    func fundamentalFidelidadeEOitava() async throws {
        // 1. Todas as decisões de T1 (18) e T2 (14) usando os trechos exatos a 22.050 Hz
        let sinalT1 = try ArrayNPY(url: Referencias.versionada("chops/sintetica/T1/sinal_22050.npy")).comoFloat()
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (_, stems) = try await motor.gerarMusicaDeTeste()
        let analise = try lerJSONExato(Referencias.versionada("analise/sintetica-completa/analise.json")) as! [String: Any]
        let inicios = (analise["inicios_compasso"] as! [Any]).map(numero)
        let vocal44 = stems.vocals.copiarCanal(0)
        let aT2 = Int(inicios[8] * 44100.0)
        let bT2 = Int(inicios[12] * 44100.0)
        let fatiaT2 = Array(vocal44[aT2..<bT2])
        let audioFatiaT2 = try AudioNativo.construir(canais: 1, amostras: fatiaT2.count, taxa: 44100) { _, buf in
            fatiaT2.withUnsafeBufferPointer { src in
                buf.baseAddress?.update(from: src.baseAddress!, count: fatiaT2.count)
            }
        }
        let sinalT2 = try await motor.converter(audioFatiaT2, taxa: 22050, canais: 1).copiarCanal(0)

        for (nome, sinal) in [("T1", sinalT1), ("T2", sinalT2)] {
            let ataques = try ArrayNPY(url: Referencias.versionada("chops/sintetica/\(nome)/ataques.npy")).comoInt64()
            let json = try lerJSONExato(Referencias.versionada("chops/sintetica/\(nome)/chops.json")) as! [String: Any]
            let decisoes = json["decisoes_de_fundamental"] as! [[String: Any]]
            let candidatas = json["candidatas_em_ordem"] as! [[String: Any]]
            #expect(decisoes.count == candidatas.count)

            var validados = 0
            var idxDec = 0
            for i in 0..<ataques.count {
                guard idxDec < decisoes.count else { break }
                let ini = Int(ataques[i])
                let prox = (i + 1 < ataques.count) ? Int(ataques[i + 1]) : sinal.count
                let dur = min(prox - ini, Int(0.3 * 22050.0))
                if dur < Int(0.08 * 22050.0) { continue }
                let esperadoLen = inteiro(decisoes[idxDec]["amostras_do_trecho"])
                if dur != esperadoLen { continue }
                let trecho = Array(sinal[ini..<(ini + dur)])
                let medido = numero(decisoes[idxDec]["medido_hz"])
                let esperadoHz = numero(decisoes[idxDec]["resultado_hz"])
                let audio = criarAudioDeCanais([trecho], taxa: 22050)
                defer { rm_audio_destruir(audio) }
                let r = try diagnosticar("chops_fundamental", #"{"sr": 22050, "f0": \#(medido)}"#, entrada: audio)
                let obtidoHz = numero(r["fundamental_hz"])
                #expect(abs(obtidoHz - esperadoHz) <= 1e-12, "\(nome) decisão \(idxDec): \(obtidoHz) vs \(esperadoHz)")

                let candsRef = decisoes[idxDec]["candidatos"] as! [[String: Any]]
                let candsObt = r["candidatos"] as! [[String: Any]]
                #expect(candsObt.count == candsRef.count)
                for (co, cr) in zip(candsObt, candsRef) {
                    #expect((co["aceito"] as! Bool) == (cr["aceito"] as! Bool))
                    #expect(abs(numero(co["impares"]) - numero(cr["impares"])) <= 1e-3)
                    #expect(abs(numero(co["pares"]) - numero(cr["pares"])) <= 1e-3)
                }
                idxDec += 1
                validados += 1
            }
            #expect(validados == decisoes.count, "\(nome): esperava validar todas as \(decisoes.count) decisões, validou \(validados)")
        }

        // 2. Caso sintético de erro de oitava para cima (pYIN mediu 2*f0 = 440 Hz, mas sinal real tem fundamental 220 Hz com harmônicos ímpares fortes)
        let sr = 22050.0
        let n = 4410
        let fReal = 220.0
        let onda220: [Float] = (0..<n).map { i in
            let t = Double(i) / sr
            return Float(sin(2 * .pi * fReal * t) + 0.7 * sin(2 * .pi * 2 * fReal * t) + 0.5 * sin(2 * .pi * 3 * fReal * t))
        }
        let a220 = criarAudioDeCanais([onda220], taxa: sr)
        defer { rm_audio_destruir(a220) }
        let rSub = try diagnosticar("chops_fundamental", #"{"sr": 22050, "f0": 440.0}"#, entrada: a220)
        #expect(abs(numero(rSub["fundamental_hz"]) - 220.0) <= 1e-9, "deve corrigir erro de oitava 440 -> 220 Hz")

        // 3. Caso sintético de erro de oitava para baixo (pYIN mediu f0/2 = 220 Hz, mas o sinal real é 440 Hz: ímpares de 220 são nulos!)
        let onda440: [Float] = (0..<n).map { i in
            let t = Double(i) / sr
            return Float(sin(2 * .pi * 440.0 * t) + 0.5 * sin(2 * .pi * 880.0 * t) + 0.4 * sin(2 * .pi * 1320.0 * t))
        }
        let a440 = criarAudioDeCanais([onda440], taxa: sr)
        defer { rm_audio_destruir(a440) }
        let rDobro = try diagnosticar("chops_fundamental", #"{"sr": 22050, "f0": 220.0}"#, entrada: a440)
        #expect(abs(numero(rDobro["fundamental_hz"]) - 440.0) <= 1e-9, "deve corrigir erro de oitava 220 -> 440 Hz")
    }

    @Test("BancoDeSilabas (extrair, candidatas, silabas_finais, nota_base, alvo e tocar) bate com todas as fixtures T1 e T2")
    func bancoDeSilabasContraFixtures() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (_, stems) = try await motor.gerarMusicaDeTeste()
        // Stems.carregar devolve estéreo (2, N) duplicando o canal mono do WAV sintético
        let vocalMono = stems.vocals.copiarCanal(0)
        let vocalStereo = criarAudioDeCanais([vocalMono, vocalMono], taxa: 44100)
        defer { rm_audio_destruir(vocalStereo) }

        let analiseTexto = try String(contentsOf: Referencias.versionada("analise/sintetica-completa/analise.json"), encoding: .utf8)

        var piorErroMidi = 0.0
        var piorErroInstab = 0.0
        var piorErroNivel = 0.0
        var menorSnrTocar = Double.infinity

        for nome in ["T1", "T2"] {
            let ref = try lerJSONExato(Referencias.versionada("chops/sintetica/\(nome)/chops.json")) as! [String: Any]
            let secao = ref["secao"] as! [String: Any]
            let paramsExtrair = """
            {"analise": \(analiseTexto), "secao": {"id": "\(secao["id"]!)", "compasso_inicio": \(inteiro(secao["compasso_inicio"])), "compassos": \(inteiro(secao["compassos"]))}, "sr": 44100, "quantas": 5}
            """
            let obt = try diagnosticar("chops_extrair", paramsExtrair, entrada: vocalStereo)

            let candObt = obt["candidatas_em_ordem"] as! [[String: Any]]
            let candRef = ref["candidatas_em_ordem"] as! [[String: Any]]
            #expect(candObt.count == candRef.count, "\(nome): número de candidatas \(candObt.count) vs \(candRef.count)")

            for (idx, (so, sr)) in zip(candObt, candRef).enumerated() {
                #expect(inteiro(so["inicio"]) == inteiro(sr["inicio"]), "\(nome) candidata \(idx) inicio")
                #expect(inteiro(so["fim"]) == inteiro(sr["fim"]), "\(nome) candidata \(idx) fim")
                let eMidi = abs(numero(so["midi"]) - numero(sr["midi"]))
                let eInst = abs(numero(so["instabilidade"]) - numero(sr["instabilidade"]))
                let eNiv = abs(numero(so["nivel_db"]) - numero(sr["nivel_db"]))
                piorErroMidi = max(piorErroMidi, eMidi)
                piorErroInstab = max(piorErroInstab, eInst)
                piorErroNivel = max(piorErroNivel, eNiv)
                #expect(eMidi <= 0.01, "\(nome) candidata \(idx) midi: \(eMidi)")
                #expect(eInst <= 1e-3, "\(nome) candidata \(idx) instabilidade: \(eInst)")
                #expect(eNiv <= 1e-3, "\(nome) candidata \(idx) nivel_db: \(eNiv)")
            }

            let finaisObt = obt["silabas_finais"] as! [[String: Any]]
            let finaisRef = ref["silabas_finais"] as! [[String: Any]]
            #expect(finaisObt.count == finaisRef.count)
            for (so, sr) in zip(finaisObt, finaisRef) {
                #expect(inteiro(so["inicio"]) == inteiro(sr["inicio"]))
                #expect(inteiro(so["fim"]) == inteiro(sr["fim"]))
            }

            #expect(inteiro(obt["nota_base"]) == inteiro(ref["nota_base"]), "\(nome): nota_base")
            let alvosObt = (obt["alvo_por_grau_1_a_14"] as! [Any]).map(inteiro)
            let alvosRef = (ref["alvo_por_grau_1_a_14"] as! [Any]).map(inteiro)
            #expect(alvosObt == alvosRef, "\(nome): alvo_por_grau_1_a_14")

            // Testa todas as 7 saídas de `tocar` da seção contra as fixtures .npy
            let tocarRef = ref["tocar"] as! [[String: Any]]
            for item in tocarRef {
                let sIdx = inteiro(item["silaba"])
                let sil = finaisObt[sIdx]
                let alvoMidi = inteiro(item["alvo_midi"])
                let duracao = inteiro(item["duracao"])
                let ajusteEsperado = numero(item["ajuste_semitons"])
                let arquivo = item["arquivo"] as! String

                let paramsTocar = """
                {"analise": \(analiseTexto), "silaba": {"inicio": \(inteiro(sil["inicio"])), "fim": \(inteiro(sil["fim"])), "midi": \(numero(sil["midi"])), "instabilidade": \(numero(sil["instabilidade"])), "nivel_db": \(numero(sil["nivel_db"]))}, "alvo_midi": \(alvoMidi), "duracao": \(duracao), "transpor": 0, "sr": 44100}
                """
                let (info, audioObt) = try diagnosticarComEntrada("chops_tocar", paramsTocar, entrada: vocalStereo)
                #expect(abs(numero(info["ajuste_semitons"]) - ajusteEsperado) <= 0.01)
                #expect(audioObt.count == 2 && audioObt[0].count == duracao && audioObt[1].count == duracao)

                let npy = try ArrayNPY(url: Referencias.versionada("chops/sintetica/\(nome)/\(arquivo)"))
                #expect(npy.forma == [2, duracao])
                let refFlat = npy.comoFloat()
                let refL = Array(refFlat[0..<duracao])
                let refR = Array(refFlat[duracao..<(2 * duracao)])
                let snrL = snrDb(audioObt[0], refL)
                let snrR = snrDb(audioObt[1], refR)
                let snr = min(snrL, snrR)
                menorSnrTocar = min(menorSnrTocar, snr)
                #expect(snr >= 60.0, "\(nome)/\(arquivo): SNR \(snr) dB abaixo de 60 dB")
            }
        }
        print("chops T1+T2: piorErroMidi=\(piorErroMidi), piorErroInstab=\(piorErroInstab), piorErroNivel=\(piorErroNivel), menorSNR_tocar=\(menorSnrTocar) dB")
    }

    @Test("Casos de borda: seção silenciosa, duração 0 e trecho < 16 amostras")
    func casosDeBorda() throws {
        let analiseTexto = try String(contentsOf: Referencias.versionada("analise/sintetica-completa/analise.json"), encoding: .utf8)
        let silencio = criarAudioDeCanais([[Float](repeating: 0, count: 44100 * 60), [Float](repeating: 0, count: 44100 * 60)], taxa: 44100)
        defer { rm_audio_destruir(silencio) }

        let vazio = try diagnosticar("chops_extrair", #"{"analise": \#(analiseTexto), "secao": {"id": "S1", "compasso_inicio": 0, "compassos": 4}, "sr": 44100}"#, entrada: silencio)
        #expect((vazio["candidatas_em_ordem"] as! [Any]).isEmpty)
        #expect((vazio["silabas_finais"] as! [Any]).isEmpty)

        // tocar com duracao = 0 -> (2, 0)
        let (info0, audio0) = try diagnosticarComEntrada(
            "chops_tocar",
            #"{"analise": \#(analiseTexto), "silaba": {"inicio": 0, "fim": 1000, "midi": 60.0}, "alvo_midi": 64, "duracao": 0, "sr": 44100}"#,
            entrada: silencio)
        #expect(inteiro(info0["amostras"]) == 0 && audio0.count == 2 && audio0[0].isEmpty)

        // tocar com trecho < 16 amostras -> silêncio de tamanho `duracao`
        let (_, audioCurto) = try diagnosticarComEntrada(
            "chops_tocar",
            #"{"analise": \#(analiseTexto), "silaba": {"inicio": 0, "fim": 10, "midi": 60.0}, "alvo_midi": 64, "duracao": 500, "sr": 44100}"#,
            entrada: silencio)
        #expect(audioCurto.count == 2 && audioCurto[0].count == 500 && audioCurto[0].allSatisfy { $0 == 0 })
    }

    @Test("Property 23: Chops — zona de tecla minimiza |alvo + transpor - midi|, ajuste em [-12, 12] e duração <= colcheia")
    func property23Chops() async throws {
        await propertyCheck(count: 250, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var rng = GeradorDeterministico(estado: semente)
            let nSilabas = rng.inteiro(em: 1...12)
            var midis: [Double] = []
            var silabasJSON: [String] = []
            for k in 0..<nSilabas {
                let m = 36.0 + rng.fracao() * 54.0  // [36, 90]
                midis.append(m)
                silabasJSON.append(#"{"inicio": \#(k * 1000), "fim": \#(k * 1000 + 8000), "midi": \#(m), "instabilidade": 0.05, "nivel_db": -5.0}"#)
            }
            let tonica = rng.inteiro(em: 0...11)
            let modo = rng.inteiro(em: 0...1) == 0 ? "maior" : "menor"
            let grau = rng.inteiro(em: 1...14)
            let transpor = rng.inteiro(em: -18...18)  // inclui extremos além de ±12 para exercitar o clip
            let bpm = 60.0 + rng.fracao() * 140.0
            let swing = rng.fracao() * 0.4
            let compasso = rng.inteiro(em: 0...31)
            let passo = rng.inteiro(em: 0...15)

            // Distância arbitrária até a próxima batida (de 1 semicolcheia até 2 compassos)
            let amostrasPorCompasso = (4.0 * 60.0 / bpm) * 44100.0
            let passoIni = Int64(((Double(compasso) + (Double(passo) + (passo % 2 == 1 ? swing : 0.0)) / 16.0) * amostrasPorCompasso).rounded(.toNearestOrEven))
            let deltaProx = Int64(Double(rng.inteiro(em: 1...32)) * (amostrasPorCompasso / 16.0))
            let proxima = passoIni + max(1, deltaProx)

            let params = """
            {"silabas": [\(silabasJSON.joined(separator: ","))], "tonica": \(tonica), "modo": "\(modo)", "grau": \(grau), "transpor": \(transpor), "bpm": \(bpm), "sr": 44100, "swing": \(swing), "compasso": \(compasso), "passo": \(passo), "proxima": \(proxima)}
            """
            let res = try diagnosticar("chops_escolher_zona", params)
            let alvoMidi = inteiro(res["alvo_midi"])
            let escolhida = res["silaba"] as! [String: Any]
            let midiEscolhida = numero(escolhida["midi"])
            let ajuste = numero(res["ajuste_semitons"])
            let colcheia = inteiro(res["colcheia"])
            let duracao = inteiro(res["duracao"])
            let duracaoTocada = inteiro(res["duracao_tocada"])

            // 1. Zona de tecla: minimiza |alvo + transpor - midi| sobre todas as sílabas do banco
            let distEscolhida = abs(Double(alvoMidi + transpor) - midiEscolhida)
            let menorDist = midis.map { abs(Double(alvoMidi + transpor) - $0) }.min()!
            #expect(abs(distEscolhida - menorDist) <= 1e-12, "semente \(semente): zona de tecla violada (\(distEscolhida) > \(menorDist))")

            // 2. Ajuste de afinação sempre em [-12, 12] e igual ao clamp exato
            #expect(ajuste >= -12.0 && ajuste <= 12.0, "semente \(semente): ajuste fora de [-12, 12]: \(ajuste)")
            let ajusteEsperado = min(12.0, max(-12.0, Double(alvoMidi + transpor) - midiEscolhida))
            #expect(abs(ajuste - ajusteEsperado) <= 1e-12)

            // 3. Duração tocada nunca passa de uma colcheia (e nem do intervalo até a próxima batida)
            #expect(duracao <= colcheia, "semente \(semente): duracao \(duracao) > colcheia \(colcheia)")
            #expect(duracaoTocada <= colcheia, "semente \(semente): duracaoTocada \(duracaoTocada) > colcheia \(colcheia)")
            #expect(duracaoTocada <= max(0, Int(proxima - passoIni)))
        }
    }
}
