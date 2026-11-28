import Foundation
import PropertyBased
import RemixMotor
import Testing

// Tarefas 13.6 a 13.10 — Efeitos do pedalboard 0.9.26 / JUCE ddaa091 e Property 18 (Efeitos).

private let SR: Double = 44100.0
private let SNR_MINIMO_DB: Double = 60.0

/// Cria um `RMAudio` selado a partir de canais planares `[[Float]]`, chama `rm_diagnostico` e devolve `(canais, json)`.
private func rodarDiagnosticoEfeito(
    _ primitiva: String,
    _ parametros: String = "{}",
    entrada: [[Float]],
    taxa: Double = SR
) throws -> (audio: [[Float]], json: [String: Any]) {
    let nCanais = Int32(entrada.count)
    let nAmostras = Int64(entrada.first?.count ?? 0)
    let handleIn = try #require(rm_audio_criar(nCanais, nAmostras, taxa))
    defer { rm_audio_destruir(handleIn) }
    for c in 0..<entrada.count {
        if nAmostras > 0, let ptr = rm_audio_canal_mutavel(handleIn, Int32(c)) {
            entrada[c].withUnsafeBufferPointer { src in
                if let base = src.baseAddress {
                    ptr.update(from: base, count: Int(nAmostras))
                }
            }
        }
    }
    rm_audio_selar(handleIn)

    var saidaJSON: OpaquePointer?
    var saidaAudio: OpaquePointer?
    var erro: OpaquePointer?
    let status = rm_diagnostico(nil, primitiva, parametros, handleIn, &saidaJSON, &saidaAudio, &erro)
    let texto = consumir(saidaJSON)
    let mensagem = consumir(erro)
    guard status == RM_OK, let audioHandle = saidaAudio else {
        throw ErroDeDiagnostico(status: status, mensagem: mensagem)
    }
    defer { rm_audio_destruir(audioHandle) }

    let outC = Int(rm_audio_canais(audioHandle))
    let outN = Int(rm_audio_amostras(audioHandle))
    let canais = (0..<outC).map { c -> [Float] in
        guard outN > 0, let ptr = rm_audio_canal(audioHandle, Int32(c)) else { return [] }
        return Array(UnsafeBufferPointer(start: ptr, count: outN))
    }
    let jsonObj: [String: Any]
    if !texto.isEmpty, let arvore = try? JSONDecoder().decode(JSONExato.self, from: Data(texto.utf8)) {
        jsonObj = arvore.comoAny as? [String: Any] ?? [:]
    } else {
        jsonObj = [:]
    }
    return (canais, jsonObj)
}

private func snrEmDB(_ referencia: [[Float]], _ obtido: [[Float]]) -> (snr: Double, erroMax: Double) {
    precondition(referencia.count == obtido.count, "canais diferentes: \(referencia.count) vs \(obtido.count)")
    var energiaSinal = 0.0
    var energiaErro = 0.0
    var erroMax = 0.0
    for c in 0..<referencia.count {
        precondition(referencia[c].count == obtido[c].count, "amostras diferentes no canal \(c)")
        for i in 0..<referencia[c].count {
            let r = Double(referencia[c][i])
            let g = Double(obtido[c][i])
            let d = r - g
            energiaSinal += r * r
            energiaErro += d * d
            erroMax = max(erroMax, abs(d))
        }
    }
    if energiaErro == 0.0 {
        return (.infinity, 0.0)
    }
    return (10.0 * log10(energiaSinal / energiaErro), erroMax)
}

private func tudoFinito(_ audio: [[Float]]) -> Bool {
    audio.allSatisfy { canal in canal.allSatisfy(\.isFinite) }
}

private func fatiar2D(_ dados: [Float], canais: Int, amostras: Int, deslocamento: Int = 0) -> [[Float]] {
    (0..<canais).map { c in
        let ini = deslocamento + c * amostras
        return Array(dados[ini..<(ini + amostras)])
    }
}

/// Converte uma descrição de `dsp/efeitos.json` (ex.: `"Compressor(attack_ms=5.0, ..., threshold_db=-20.0)"`) em JSON para `efeito_cadeia`.
private func converterDescricaoParaSpec(_ desc: String) throws -> [String: Any] {
    guard let abre = desc.firstIndex(of: "("), let fecha = desc.lastIndex(of: ")") else {
        throw ErroDeDiagnostico(status: RM_ERRO_ENTRADA, mensagem: "descrição inválida: \(desc)")
    }
    let tipo = String(desc[..<abre])
    let corpo = String(desc[desc.index(after: abre)..<fecha])
    var obj: [String: Any] = ["tipo": tipo]
    for parte in corpo.split(separator: ",") {
        let par = parte.split(separator: "=", maxSplits: 1)
        guard par.count == 2 else { continue }
        let chave = par[0].trimmingCharacters(in: .whitespaces)
        let valorStr = par[1].trimmingCharacters(in: .whitespaces)
        if chave == "is_effect" || chave == "is_instrument" { continue }
        if valorStr == "True" {
            obj[chave] = true
        } else if valorStr == "False" {
            obj[chave] = false
        } else if let num = Double(valorStr) {
            obj[chave] = num
        } else {
            obj[chave] = valorStr.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
        }
    }
    return obj
}

private func serializarJSON(_ obj: Any) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: obj, options: [])
    return String(decoding: data, as: UTF8.self)
}

/// Gerador determinístico simples (SplitMix64) para construir sinais variados em testes de propriedade.
private struct SplitMix64 {
    var estado: UInt64
    mutating func proximo() -> UInt64 {
        estado &+= 0x9E3779B97F4A7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func uniforme(_ minVal: Double, _ maxVal: Double) -> Double {
        let u = Double(proximo() >> 11) * (1.0 / Double(1 << 53))
        return minVal + u * (maxVal - minVal)
    }
}

@Suite("Efeitos (pedalboard 0.9.26 / JUCE ddaa091 — Property 18)")
struct EfeitosTests {
    @Test("13.6 e 13.7: todos os 27 efeitos e cadeias de efeitos.json batem com o pedalboard (SNR >= 60 dB)")
    func fidelidadeEfeitosECadeias() throws {
        let meta = try lerJSONExato(Referencias.versionada("dsp/efeitos.json")) as! [String: Any]
        let nomes = meta["efeitos"] as! [String]
        let descricoes = meta["descricao"] as! [String: [String]]

        let entradaNPY = try ArrayNPY(url: Referencias.versionada("dsp/efeitos_entrada.npy"))
        #expect(entradaNPY.forma.count == 2)
        let canais = entradaNPY.forma[0]
        let amostras = entradaNPY.forma[1]
        let entrada = fatiar2D(entradaNPY.comoFloat(), canais: canais, amostras: amostras)

        let saidasNPY = try ArrayNPY(url: Referencias.versionada("dsp/efeitos_saidas.npy"))
        #expect(saidasNPY.forma == [nomes.count, canais, amostras])
        let dadosSaidas = saidasNPY.comoFloat()

        var menorSNR = Double.infinity
        var relatorio: [String] = []

        for (k, nome) in nomes.enumerated() {
            let listaDesc = try #require(descricoes[nome])
            let specs = try listaDesc.map(converterDescricaoParaSpec)
            let paramsJSON = try serializarJSON(["efeitos": specs])
            let (obtido, _) = try rodarDiagnosticoEfeito("efeito_cadeia", paramsJSON, entrada: entrada)

            #expect(obtido.count == canais, "\(nome): canais")
            #expect(obtido[0].count == amostras, "\(nome): amostras")
            #expect(tudoFinito(obtido), "\(nome): valores não finitos")

            let esperado = fatiar2D(dadosSaidas, canais: canais, amostras: amostras, deslocamento: k * canais * amostras)
            let (snr, erroMax) = snrEmDB(esperado, obtido)
            menorSNR = min(menorSNR, snr)
            relatorio.append("\(nome)=\(String(format: "%.2f", snr)) dB (maxErr=\(String(format: "%.2e", erroMax)))")
            #expect(snr >= SNR_MINIMO_DB, "\(nome): SNR \(snr) dB < \(SNR_MINIMO_DB) dB (erroMax=\(erroMax))")

            // Também confere a primitiva individual correspondente quando a cadeia tem 1 efeito
            if specs.count == 1, let tipo = specs[0]["tipo"] as? String {
                let primitiva: String? = switch tipo {
                case "HighpassFilter": "efeito_highpass"
                case "LowpassFilter": "efeito_lowpass"
                case "Gain": "efeito_gain"
                case "Distortion": "efeito_distortion"
                case "Delay": "efeito_delay"
                case "Compressor": "efeito_compressor"
                case "Reverb": "efeito_reverb"
                default: nil
                }
                if let prim = primitiva {
                    let (obtInd, _) = try rodarDiagnosticoEfeito(prim, try serializarJSON(specs[0]), entrada: entrada)
                    let (snrInd, _) = snrEmDB(obtido, obtInd)
                    #expect(snrInd == .infinity, "\(nome) via \(prim) deve ser idêntico à efeito_cadeia")
                }
            }
        }

        print("SNRs efeitos.json (mínimo \(String(format: "%.2f", menorSNR)) dB): " + relatorio.joined(separator: "; "))
        #expect(menorSNR >= SNR_MINIMO_DB)
    }

    @Test("13.8: LadderFilter e varreduras de _varrer_filtro_com_cauda batem com ladder_saidas.npy (SNR >= 60 dB)")
    func fidelidadeLadderFilter() throws {
        let meta = try lerJSONExato(Referencias.versionada("dsp/ladder.json")) as! [String: Any]
        let bloco = inteiro(meta["bloco"])
        let casos = meta["casos"] as! [[String: Any]]

        let entradaNPY = try ArrayNPY(url: Referencias.versionada("dsp/ladder_entrada.npy"))
        let canais = entradaNPY.forma[0]
        let amostras = entradaNPY.forma[1]
        let entrada = fatiar2D(entradaNPY.comoFloat(), canais: canais, amostras: amostras)

        let saidasNPY = try ArrayNPY(url: Referencias.versionada("dsp/ladder_saidas.npy"))
        #expect(saidasNPY.forma == [casos.count, canais, amostras])
        let dadosSaidas = saidasNPY.comoFloat()

        var menorSNR = Double.infinity
        var relatorio: [String] = []

        for (k, caso) in casos.enumerated() {
            let nome = caso["nome"] as! String
            var req = caso
            req["bloco"] = bloco
            let (obtido, _) = try rodarDiagnosticoEfeito("ladder_varredura", try serializarJSON(req), entrada: entrada)

            #expect(obtido.count == canais, "\(nome): canais")
            #expect(obtido[0].count == amostras, "\(nome): amostras")
            #expect(tudoFinito(obtido), "\(nome): valores não finitos")

            let esperado = fatiar2D(dadosSaidas, canais: canais, amostras: amostras, deslocamento: k * canais * amostras)
            let (snr, erroMax) = snrEmDB(esperado, obtido)
            menorSNR = min(menorSNR, snr)
            relatorio.append("\(nome)=\(String(format: "%.2f", snr)) dB (maxErr=\(String(format: "%.2e", erroMax)))")
            #expect(snr >= SNR_MINIMO_DB, "\(nome): SNR \(snr) dB < \(SNR_MINIMO_DB) dB (erroMax=\(erroMax))")
        }

        // Todos os 6 modos e drive > 1 no LadderFilter isolado
        for modo in ["LPF12", "HPF12", "BPF12", "LPF24", "HPF24", "BPF24"] {
            let p = #"{"modo": "\#(modo)", "corte_hz": 1200.0, "ressonancia": 0.35, "drive": 2.5}"#
            let (out, _) = try rodarDiagnosticoEfeito("efeito_ladder", p, entrada: [Array(entrada[0].prefix(512)), Array(entrada[1].prefix(512))])
            #expect(out.count == 2 && out[0].count == 512 && tudoFinito(out), "modo \(modo)")
        }

        print("SNRs ladder.json (mínimo \(String(format: "%.2f", menorSNR)) dB): " + relatorio.joined(separator: "; "))
        #expect(menorSNR >= SNR_MINIMO_DB)
    }

    @Test("13.9: BrickwallLimiter (true peak 4x) bate com limiter_saida.npy (SNR >= 60 dB), compensa latência e alinha")
    func fidelidadeBrickwallLimiter() throws {
        let entradaNPY = try ArrayNPY(url: Referencias.versionada("dsp/limiter_entrada.npy"))
        let saidaNPY = try ArrayNPY(url: Referencias.versionada("dsp/limiter_saida.npy"))
        let canais = entradaNPY.forma[0]
        let amostras = entradaNPY.forma[1]
        #expect(saidaNPY.forma == [canais, amostras])

        let entrada = fatiar2D(entradaNPY.comoFloat(), canais: canais, amostras: amostras)
        let esperado = fatiar2D(saidaNPY.comoFloat(), canais: canais, amostras: amostras)

        let params = #"{"ceiling_db": -1.0, "release_ms": 80.0, "lookahead_ms": 5.0, "true_peak": true}"#
        let (obtido, meta) = try rodarDiagnosticoEfeito("limiter", params, entrada: entrada)

        #expect(obtido.count == canais)
        #expect(obtido[0].count == amostras)
        #expect(tudoFinito(obtido))
        #expect(inteiro(meta["latencia_amostras"]) == 280, "220 base + 60 oversampling 4x")

        let (snr, erroMax) = snrEmDB(esperado, obtido)
        print("SNR BrickwallLimiter (true_peak=true): \(String(format: "%.2f", snr)) dB (maxErr=\(String(format: "%.2e", erroMax)))")
        #expect(snr >= SNR_MINIMO_DB, "BrickwallLimiter SNR \(snr) dB < \(SNR_MINIMO_DB) dB")

        // Verifica teto de -1 dBFS em toda amostra
        let teto = pow(10.0, -1.0 / 20.0)
        for c in 0..<canais {
            for s in obtido[c] {
                #expect(abs(Double(s)) <= teto, "amostra acima do teto: \(s)")
            }
        }

        // Verifica alinhamento exato (latência compensada = atraso zero) com impulso abaixo do teto
        for tp in [false, true] {
            var imp = [Float](repeating: 0.0, count: 1024)
            imp[200] = 0.5
            let p = #"{"ceiling_db": -1.0, "release_ms": 80.0, "lookahead_ms": 5.0, "true_peak": \#(tp)}"#
            let (out, info) = try rodarDiagnosticoEfeito("limiter", p, entrada: [imp, imp])
            #expect(out[0].count == 1024)
            #expect(inteiro(info["latencia_amostras"]) == (tp ? 280 : 220))
            #expect(abs(out[0][200] - 0.5) < 1e-6, "alinhamento exato em índice 200 (true_peak=\(tp))")
            #expect(out[0][199] == 0.0 && out[0][201] == 0.0)
        }

        // Cadeia com BrickwallLimiter no meio: mantém tamanho exato e alinhamento
        let cadeiaParams = #"{"efeitos": [{"tipo": "Gain", "gain_db": 0.0}, {"tipo": "BrickwallLimiter", "ceiling_db": -1.0, "release_ms": 80.0, "lookahead_ms": 5.0, "true_peak": true}, {"tipo": "Gain", "gain_db": 0.0}]}"#
        var imp = [Float](repeating: 0.0, count: 10000)  // cruza o limite de bloco de 8.192
        imp[8500] = 0.4
        let (outCadeia, _) = try rodarDiagnosticoEfeito("efeito_cadeia", cadeiaParams, entrada: [imp, imp])
        #expect(outCadeia[0].count == 10000)
        #expect(abs(outCadeia[0][8500] - 0.4) < 1e-6, "alinhamento preservado após bloco de 8.192")
    }

    @Test("CadeiaOffline: entrada vazia, múltiplos blocos de 8.192 e reverb mono/freeze")
    func bordasECadeiaOffline() throws {
        // Entrada vazia
        let (vazio, _) = try rodarDiagnosticoEfeito("limiter", #"{"ceiling_db": -1.0, "true_peak": true}"#, entrada: [[], []])
        #expect(vazio.count == 2 && vazio[0].isEmpty && vazio[1].isEmpty)

        // Reverb mono e freeze_mode
        var rng = SplitMix64(estado: 42)
        let mono = (0..<1024).map { _ in Float(rng.uniforme(-0.5, 0.5)) }
        let (revMono, _) = try rodarDiagnosticoEfeito(
            "efeito_reverb",
            #"{"room_size": 0.6, "damping": 0.4, "wet_level": 0.3, "dry_level": 0.8, "width": 0.5, "freeze_mode": 0.0}"#,
            entrada: [mono]
        )
        #expect(revMono.count == 1 && revMono[0].count == 1024 && tudoFinito(revMono))

        let (revFreeze, _) = try rodarDiagnosticoEfeito(
            "efeito_reverb",
            #"{"room_size": 0.8, "damping": 0.2, "wet_level": 0.5, "dry_level": 0.5, "width": 0.7, "freeze_mode": 1.0}"#,
            entrada: [mono, mono]
        )
        #expect(revFreeze.count == 2 && revFreeze[0].count == 1024 && tudoFinito(revFreeze))

        // Delay zero é identidade exata
        let (delZero, _) = try rodarDiagnosticoEfeito("efeito_delay", #"{"delay_seconds": 0.0, "feedback": 0.5, "mix": 0.5}"#, entrada: [mono])
        #expect(delZero[0] == mono)
    }

    @Test("13.10 — Property 18: BrickwallLimiter com teto de -1 dBFS nunca excede ±10^(-1/20), mantém tamanho e finitude")
    func property18BrickwallLimiter() async throws {
        let teto = pow(10.0, -1.0 / 20.0)
        // Comprimentos cobrindo: menores que a latência (1..279), intermediários, e acima de 8.192 (vários blocos)
        let comprimentos = [1, 7, 64, 219, 220, 279, 280, 281, 512, 1024, 4096, 8192, 8500]

        await propertyCheck(
            count: 150,
            input: Gen.uint64(in: 0...UInt64.max),
            Gen.int(in: 0..<comprimentos.count),
            Gen.int(in: 1...2),
            Gen.int(in: 0...5),
            Gen.bool
        ) { semente, idxLen, nCanais, tipoSinal, truePeak in
            var rng = SplitMix64(estado: semente)
            let n = comprimentos[idxLen]
            let releaseMs = rng.uniforme(5.0, 250.0)
            let lookaheadMs = rng.uniforme(0.5, 12.0)

            var entrada = [[Float]]()
            entrada.reserveCapacity(nCanais)
            let ganho = Float(rng.uniforme(0.1, 25.0))
            let freq = rng.uniforme(40.0, 18000.0)
            for c in 0..<nCanais {
                var canal = [Float](repeating: 0.0, count: n)
                switch tipoSinal {
                case 0:  // ruído forte
                    for i in 0..<n { canal[i] = Float(rng.uniforme(-1.0, 1.0)) * ganho }
                case 1:  // senoide (inclusive próxima de Nyquist para gerar picos inter-amostra)
                    let fase = Double(c) * 1.1
                    for i in 0..<n { canal[i] = Float(sin(2.0 * .pi * freq * Double(i) / SR + fase)) * ganho }
                case 2:  // impulsos esparsos gigantes
                    for _ in 0..<max(1, n / 128) {
                        let pos = Int(rng.proximo() % UInt64(n))
                        canal[pos] = Float(rng.uniforme(-50.0, 50.0))
                    }
                case 3:  // onda quadrada alternante (+A, +A, -A, -A -> overshoots inter-amostra severos)
                    for i in 0..<n { canal[i] = ((i / 2) % 2 == 0 ? 1.0 : -1.0) * ganho }
                case 4:  // DC + ruído
                    let dc = Float(rng.uniforme(-10.0, 10.0))
                    for i in 0..<n { canal[i] = dc + Float(rng.uniforme(-2.0, 2.0)) }
                default:  // silêncio
                    break
                }
                entrada.append(canal)
            }

            let params = #"{"ceiling_db": -1.0, "release_ms": \#(releaseMs), "lookahead_ms": \#(lookaheadMs), "true_peak": \#(truePeak)}"#
            do {
                let (saida, _) = try rodarDiagnosticoEfeito("limiter", params, entrada: entrada)
                #expect(saida.count == nCanais)
                for c in 0..<nCanais {
                    #expect(saida[c].count == n, "tamanho preservado: esperado \(n), obtido \(saida[c].count)")
                    for s in saida[c] {
                        #expect(s.isFinite, "amostra não finita")
                        #expect(abs(Double(s)) <= teto, "|\(s)| > \(teto)")
                        if tipoSinal == 5 {
                            #expect(s == 0.0, "silêncio deve sair silêncio")
                        }
                    }
                }
            } catch {
                Issue.record("limiter falhou para semente=\(semente) n=\(n): \(error)")
            }
        }
    }

    @Test("13.10 — Property 18: todos os efeitos preservam tamanho, finitude e determinismo em sinais variados")
    func property18DeterminismoETamanho() async throws {
        let efeitosJSON = [
            #"{"tipo": "HighpassFilter", "cutoff_frequency_hz": 150.0}"#,
            #"{"tipo": "LowpassFilter", "cutoff_frequency_hz": 2500.0}"#,
            #"{"tipo": "Gain", "gain_db": -6.0}"#,
            #"{"tipo": "Distortion", "drive_db": 9.0}"#,
            #"{"tipo": "Delay", "delay_seconds": 0.02, "feedback": 0.3, "mix": 0.25}"#,
            #"{"tipo": "Compressor", "threshold_db": -18.0, "ratio": 3.0, "attack_ms": 5.0, "release_ms": 80.0}"#,
            #"{"tipo": "Reverb", "room_size": 0.5, "damping": 0.5, "wet_level": 0.2, "dry_level": 0.9}"#,
            #"{"tipo": "LadderFilter", "mode": "LPF24", "cutoff_hz": 1200.0, "resonance": 0.2, "drive": 1.5}"#,
        ]

        await propertyCheck(
            count: 80,
            input: Gen.uint64(in: 0...UInt64.max),
            Gen.int(in: 0..<efeitosJSON.count),
            Gen.int(in: 1...2),
            Gen.int(in: 16...512)
        ) { semente, idxEfeito, nCanais, n in
            var rng = SplitMix64(estado: semente)
            let entrada = (0..<nCanais).map { _ in
                (0..<n).map { _ in Float(rng.uniforme(-1.5, 1.5)) }
            }
            let params = #"{"efeitos": [\#(efeitosJSON[idxEfeito])]}"#
            do {
                let (a, _) = try rodarDiagnosticoEfeito("efeito_cadeia", params, entrada: entrada)
                let (b, _) = try rodarDiagnosticoEfeito("efeito_cadeia", params, entrada: entrada)
                #expect(a.count == nCanais && a[0].count == n)
                #expect(tudoFinito(a))
                #expect(a == b, "efeito deve ser determinístico (reset a cada chamada)")
            } catch {
                Issue.record("efeito_cadeia falhou: \(error)")
            }
        }
    }
}
