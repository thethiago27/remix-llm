import Foundation
import PropertyBased
import RemixMotor
import Testing

// Tarefas 13.6 a 13.10 — Efeitos do pedalboard 0.9.26 / JUCE ddaa091 e Property 18 (Efeitos).

private let SR: Double = 44100.0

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

private func tudoFinito(_ audio: [[Float]]) -> Bool {
    audio.allSatisfy { canal in canal.allSatisfy(\.isFinite) }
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
