import CoreML
import Darwin
import Foundation
import Testing
@testable import RemixCore

// Tarefas 47.8 e 47.9 (design de 09/12/2026, Frentes C2 e E1): os modelos de verdade convertidos por tools/conversao-coreml (o HTDemucs e o
// Beat This!), contra as referências do PyTorch numa música real. Só roda com REMIX_MODELOS_REAIS=<a pasta com os .mlmodelc> e as referências
// locais (.stems), que não vão ao git:
//   - os stems da música inteira pelo PyTorch, separados como o SeparacaoEmBlocos do Swift (o mesmo checkpoint 955717e8, em FP32), em
//     .stems/referencias/guess/separacao-coreml, que o converter_htdemucs.py --referencia grava: a referência do limite da conversão;
//   - os stems do demucs (PyTorch) em .stems/htdemucs/<música> (shifts=1, com o deslocamento sorteado, e cada stem dividido pelo pico): a
//     âncora independente, comparada pelo SI-SDR e com a folga da grade sorteada;
//   - para o relatório, os stems do htdemucs-cpp, que sorteia outro deslocamento;
//   - os beats e downbeats do beat_this (small0, Audio2Beats sem DBN) em .stems/referencias/guess/grade-neural/beat-this-small0.json, que o
//     converter_beat_this.py grava.
// Os tempos e a memória saem no relatório do teste. Com REMIX_GUARDAR_STEMS=<pasta>, os stems do CoreML ficam lá, para comparar duas conversões.

private let pastaDosModelos: URL? = ProcessInfo.processInfo.environment["REMIX_MODELOS_REAIS"].flatMap {
    $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
}
private let ligado = pastaDosModelos != nil && Referencias.locaisDisponiveis

private let musica = Referencias.repositorio.appendingPathComponent(".stems/gui/sessoes/c62c221ec34e48c2/Guess_featuring_billie_eilish_-_Charli_XCX.mp3")
private let stemsDoDemucs = Referencias.repositorio.appendingPathComponent(".stems/htdemucs/Guess_featuring_billie_eilish_-_Charli_XCX_5cda6c05",
                                                                           isDirectory: true)
/// O SDR mínimo do CoreML contra o PyTorch nos mesmos blocos, em cada stem.
private let limiteContraOPyTorch = 30.0
/// O SI-SDR mínimo do CoreML contra os stems do demucs em .stems/htdemucs, a âncora independente do script (que copia a conta do Swift e repetiria um
/// erro dela, como a normalização que faltava): o demucs do PyTorch com shifts=0 (a grade começando no zero, como a do Swift) deu 25,3, 25,0,
/// 15,2 e 20,6 dB contra esses stems, e o limite é 1,5 dB abaixo.
private let limitesContraODemucs = ["drums": 23.8, "bass": 23.5, "other": 13.7, "vocals": 19.1]
private let separacaoDoPyTorch = Referencias.locais.appendingPathComponent("guess/separacao-coreml", isDirectory: true)
private let gradeDoBeatThis = Referencias.locais.appendingPathComponent("guess/grade-neural/beat-this-small0.json")

/// A memória do processo (phys_footprint): a de agora e o pico desde o começo, em bytes.
private func memoriaDoProcesso() -> (atual: UInt64, pico: UInt64) {
    var info = task_vm_info_data_t()
    var contagem = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let resultado = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(contagem)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &contagem) }
    }
    return resultado == KERN_SUCCESS ? (info.phys_footprint, UInt64(max(info.ledger_phys_footprint_peak, 0))) : (0, 0)
}

private func mb(_ bytes: UInt64) -> String { String(format: "%.0f MB", Double(bytes) / 1e6) }

private func segundos(_ duracao: Duration) -> Double {
    Double(duracao.components.seconds) + Double(duracao.components.attoseconds) / 1e18
}

/// O SDR de `estimado` contra `referencia` (as duas cortadas no menor tamanho). Com `invarianteAEscala`, a referência ganha antes o ganho que
/// melhor a aproxima do estimado (o SI-SDR): o demucs grava cada stem dividido pelo próprio pico (`clip_mode="rescale"`; os quatro
/// do Guess têm pico 0,9901 = 1/1,01), e sem isso o SDR mede o ganho e não a separação.
private func sdr(_ referencia: [Float], _ estimado: [Float], invarianteAEscala: Bool = false) -> Double {
    let n = min(referencia.count, estimado.count)
    var ganho = 1.0
    if invarianteAEscala {
        var cruzado = 0.0, energia = 0.0
        for i in 0..<n {
            cruzado += Double(referencia[i]) * Double(estimado[i])
            energia += Double(referencia[i]) * Double(referencia[i])
        }
        ganho = energia > 0 ? cruzado / energia : 1
    }
    var sinal = 0.0, erro = 0.0
    for i in 0..<n {
        let r = ganho * Double(referencia[i]), d = r - Double(estimado[i])
        sinal += r * r
        erro += d * d
    }
    return 10 * log10(sinal / max(erro, 1e-30))
}

/// O F dos tempos estimados contra os da referência, com cada referência casada uma vez só dentro da tolerância.
private func medidaF(_ referencia: [Double], _ estimado: [Double], tolerancia: Double = 0.07) -> Double {
    guard !referencia.isEmpty, !estimado.isEmpty else { return referencia.isEmpty && estimado.isEmpty ? 1 : 0 }
    var usados = Set<Int>(), acertos = 0
    for t in estimado {
        let candidatos = referencia.indices.filter { !usados.contains($0) && abs(referencia[$0] - t) <= tolerancia }
        if let melhor = candidatos.min(by: { abs(referencia[$0] - t) < abs(referencia[$1] - t) }) {
            usados.insert(melhor)
            acertos += 1
        }
    }
    guard acertos > 0 else { return 0 }
    let precisao = Double(acertos) / Double(estimado.count), revocacao = Double(acertos) / Double(referencia.count)
    return 2 * precisao * revocacao / (precisao + revocacao)
}

private final class Relogio: @unchecked Sendable {
    private let trava = NSLock()
    private var valor: Duration = .zero
    func somar(_ d: Duration) { trava.withLock { valor += d } }
    var total: Duration { trava.withLock { valor } }
}

@Suite("Os modelos reais em CoreML (REMIX_MODELOS_REAIS=<pasta>)", .serialized, .enabled(if: ligado))
struct ModelosReaisTests {
    @Test("o HTDemucs em CoreML separa a música inteira como o PyTorch nos mesmos blocos e perto do demucs em .stems/htdemucs (normalização, blocos, sobreposição e conversão)")
    func separacao() async throws {
        let compilado = pastaDosModelos!.appendingPathComponent(ModelosOpcionais.identificadorDaSeparacao + ".mlmodelc", isDirectory: true)
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("modelos-reais-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))

        let antes = memoriaDoProcesso()
        let abertura = Relogio()
        let comeco = ContinuousClock.now
        let coreml = try await SeparadorCoreML(motor: motor, caches: caches) {
            let inicio = ContinuousClock.now
            defer { abertura.somar(inicio.duration(to: .now)) }
            return try ModeloDeSeparacaoCoreML(compilado: compilado, identificador: ModelosOpcionais.identificadorDaSeparacao)
        }.separar(musica)
        let tempoCoreML = comeco.duration(to: .now)
        let depois = memoriaDoProcesso()
        if let destino = ProcessInfo.processInfo.environment["REMIX_GUARDAR_STEMS"], !destino.isEmpty {  // para comparar duas conversões
            let pasta = URL(fileURLWithPath: destino, isDirectory: true)
            try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
            for nome in Stems.doDemucs {
                let alvo = pasta.appendingPathComponent("\(nome).wav")
                try? FileManager.default.removeItem(at: alvo)
                try FileManager.default.copyItem(at: coreml.caminho(nome), to: alvo)
            }
        }

        let comecoNativo = ContinuousClock.now
        let nativo = try await SeparadorNativo(motor: motor, caches: caches, pesos: GerenciadorDePesos()).separar(musica)
        let tempoNativo = comecoNativo.duration(to: .now)

        var linhas: [String] = []
        var piorContraOPyTorch = Double.infinity
        var abaixoDoDemucs: [String] = []
        for nome in Stems.doDemucs {
            let pytorch = try await motor.decodificar(separacaoDoPyTorch.appendingPathComponent("\(nome).wav"))
            let demucs = try await motor.decodificar(stemsDoDemucs.appendingPathComponent("\(nome).wav"))
            let doCoreML = try await motor.decodificar(coreml.caminho(nome))
            let doNativo = try await motor.decodificar(nativo.caminho(nome))
            #expect(doCoreML.amostras == pytorch.amostras && doCoreML.amostras == doNativo.amostras)
            #expect(doCoreML.canais == 2 && doCoreML.taxa == 44100)
            let coreML = doCoreML.copiarCanal(0) + doCoreML.copiarCanal(1), nativoMono = doNativo.copiarCanal(0) + doNativo.copiarCanal(1)
            let contraOPyTorch = sdr(pytorch.copiarCanal(0) + pytorch.copiarCanal(1), coreML)
            let referencia = demucs.copiarCanal(0) + demucs.copiarCanal(1)
            let contraODemucs = sdr(referencia, coreML, invarianteAEscala: true)
            linhas.append(String(format: "%@: SDR CoreML x PyTorch nos mesmos blocos %.1f dB; SI-SDR x demucs: CoreML %.1f dB, "
                                    + "htdemucs-cpp %.1f dB; SDR CoreML x htdemucs-cpp %.1f dB",
                                 nome, contraOPyTorch, contraODemucs, sdr(referencia, nativoMono, invarianteAEscala: true), sdr(nativoMono, coreML)))
            piorContraOPyTorch = min(piorContraOPyTorch, contraOPyTorch)
            if contraODemucs < limitesContraODemucs[nome, default: .infinity] {
                abaixoDoDemucs.append(String(format: "%@ %.1f dB", nome, contraODemucs))
            }
        }
        let blocos = Int(ceil(Double(try await motor.decodificar(musica).amostras) / (0.75 * 343_980)))
        print("""
              separação de \(musica.lastPathComponent):
                CoreML \(String(format: "%.1f", segundos(tempoCoreML))) s (abrir o modelo \(String(format: "%.1f", segundos(abertura.total))) s, \
              ~\(blocos) blocos); htdemucs-cpp \(String(format: "%.1f", segundos(tempoNativo))) s
                memória: \(mb(antes.atual)) antes, pico \(mb(depois.pico)) (pico antes \(mb(antes.pico)))
                \(linhas.joined(separator: "\n    "))
              """)
        // Dois limites. Contra o PyTorch nos mesmos blocos, que só muda pela conversão (o FP16) e pelo Swift. E contra os stems do demucs
        // em .stems/htdemucs, a âncora independente, com a folga da grade: o demucs sorteia o deslocamento (shifts=1), e quatro sementes do mesmo demucs
        // dão de 25,8 a 26,7 dB no bass. A distância do htdemucs-cpp sai no relatório, sem limite: ele sorteia outro deslocamento.
        #expect(piorContraOPyTorch >= limiteContraOPyTorch, "o CoreML ficou a \(piorContraOPyTorch) dB do PyTorch nos mesmos blocos")
        #expect(abaixoDoDemucs.isEmpty, "abaixo do limite contra o demucs: \(abaixoDoDemucs.joined(separator: ", "))")
    }

    @Test("o Beat This! em CoreML dá os beats e downbeats do beat_this (PyTorch) na música inteira (log-mel do Swift, janelas e picos)")
    func grade() async throws {
        let compilado = pastaDosModelos!.appendingPathComponent(ModelosOpcionais.identificadorDaGrade + ".mlmodelc", isDirectory: true)
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let mono = try await motor.converter(try await motor.decodificar(musica), taxa: Double(LogMelDoBeatThis.taxa), canais: 1)
        let mel = LogMelDoBeatThis.calcular(mono.copiarCanal(0))
        let quadros = mel.count / LogMelDoBeatThis.bandas

        let modelo = try ModeloDeGradeCoreML(compilado: compilado, identificador: ModelosOpcionais.identificadorDaGrade)
        let comeco = ContinuousClock.now
        let (beat, downbeat) = try AnalisadorDeGrade.logits(mel: mel, quadros: quadros, modelo: modelo)
        let tempo = comeco.duration(to: .now)
        var outras: [String] = []
        for (nome, unidades) in [("cpuOnly", MLComputeUnits.cpuOnly), ("cpuAndGPU", .cpuAndGPU), ("all", .all)] {
            let outro = try ModeloDeGradeCoreML(compilado: compilado, identificador: nome, unidades: unidades)
            let inicio = ContinuousClock.now
            _ = try AnalisadorDeGrade.logits(mel: mel, quadros: quadros, modelo: outro)
            outras.append(String(format: "%@ %.2f s", nome, segundos(inicio.duration(to: .now))))
        }

        if let destino = ProcessInfo.processInfo.environment["REMIX_LOGITS_DA_GRADE"], !destino.isEmpty {  // para comparar com o PyTorch
            try JSONSerialization.data(withJSONObject: ["beat": beat.map(Double.init), "downbeat": downbeat.map(Double.init),
                                                         "mel": mel.map(Double.init)]).write(to: URL(fileURLWithPath: destino))
        }
        let referencia = try JSONSerialization.jsonObject(with: Data(contentsOf: gradeDoBeatThis)) as? [String: Any] ?? [:]
        let beatsDeReferencia = referencia["beats"] as? [Double] ?? [], downbeatsDeReferencia = referencia["downbeats"] as? [Double] ?? []
        let beats = AlinhamentoDaGradeNeural.picos(beat), downbeats = AlinhamentoDaGradeNeural.picos(downbeat)
        let fBeats = medidaF(beatsDeReferencia, beats), fDownbeats = medidaF(downbeatsDeReferencia, downbeats)

        let analise = try await motor.analisar(EntradaDaAnalise(
            mix: try await motor.decodificar(musica), vocal: try await motor.decodificar(stemsDoDemucs.appendingPathComponent("vocals.wav")),
            base: try await motor.decodificar(stemsDoDemucs.appendingPathComponent("bass.wav")),
            harmonia: try await motor.decodificar(stemsDoDemucs.appendingPathComponent("other.wav"))))
        let grade = AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise: analise.iniciosCompasso, duracao: analise.duracao, beat: beat,
                                                     downbeat: downbeat, modelo: modelo.identificador)
        print("""
              grade de \(musica.lastPathComponent): \(quadros) quadros, \(String(format: "%.2f", segundos(tempo))) s no modelo (\(outras.joined(separator: ", ")))
                beats: \(beats.count) no Swift, \(beatsDeReferencia.count) no PyTorch, F \(String(format: "%.4f", fBeats))
                downbeats: \(downbeats.count) no Swift, \(downbeatsDeReferencia.count) no PyTorch, F \(String(format: "%.4f", fDownbeats))
                grade alinhada: BPM \(grade.map { String(format: "%.2f", $0.bpm) } ?? "-") (análise \(String(format: "%.2f", analise.bpm))), \
              deslocamento \(grade?.deslocamentoTempos ?? -1), confiança \(grade.map { String(format: "%.2f", $0.confiancaDownbeat) } ?? "-")
              """)
        // Medido em 10/12/2026: F 1,0000 nos dois (308 beats e 96 downbeats). A confiança da grade alinhada (0,61 nesta música) é da música e
        // do alinhamento, não da conversão: sai no relatório, sem limite.
        #expect(fBeats >= 0.99, "F dos beats \(fBeats)")
        #expect(fDownbeats >= 0.99, "F dos downbeats \(fDownbeats)")
        let alinhada = try #require(grade)
        #expect(abs(alinhada.bpm - analise.bpm) / analise.bpm < 0.01)
    }

    @Test("o SwiftF0 em CoreML extrai o contorno F0 vocal com erro mediano <= 15 cents em sinais sintéticos e no vocal real")
    func pitchVocal() async throws {
        let compilado = pastaDosModelos!.appendingPathComponent(ModelosOpcionais.identificadorDoPitchVocal + ".mlmodelc", isDirectory: true)
        let modelo = try ModeloDePitchVocalCoreML(compilado: compilado, identificador: ModelosOpcionais.identificadorDoPitchVocal)

        // 1. Sinais sintéticos a 16 kHz (harmônicos vocais + silêncio)
        let sr = Double(AnalisadorDePitchVocal.taxaHz)
        var sinalSint: [Float] = []
        var referenciaHz: [Double?] = []
        let blocos: [(freq: Double?, dur: Double)] = [(220.0, 0.8), (nil, 0.5), (330.0, 0.8), (440.0, 0.8)]
        for (freq, dur) in blocos {
            let n = Int(sr * dur)
            for i in 0..<n {
                if let f = freq {
                    let t = Double(i) / sr
                    let y = 0.4 * sin(2 * .pi * f * t) + 0.25 * sin(2 * .pi * 2 * f * t) + 0.1 * sin(2 * .pi * 3 * f * t)
                    sinalSint.append(Float(y))
                } else {
                    sinalSint.append(0)
                }
            }
        }
        for (freq, dur) in blocos {
            let quadros = Int(sr * dur) / AnalisadorDePitchVocal.hopAmostras
            for _ in 0..<quadros { referenciaHz.append(freq) }
        }
        let contornoSint = try #require(try AnalisadorDePitchVocal.pitch(sinal: sinalSint, modelo: modelo))
        var errosSint: [Double] = []
        var confsSilencio: [Double] = []
        for q in 2..<min(contornoSint.f0Hz.count, referenciaHz.count) - 2 {
            // Ignora transições de ±2 quadros nas bordas dos blocos
            guard q - 2 >= 0, referenciaHz[q] == referenciaHz[q - 2], referenciaHz[q] == referenciaHz[q + 2] else { continue }
            if let esperado = referenciaHz[q] {
                if contornoSint.confianca[q] >= 0.5 && contornoSint.f0Hz[q] > 0 {
                    errosSint.append(abs(1200.0 * log2(contornoSint.f0Hz[q] / esperado)))
                }
            } else {
                confsSilencio.append(contornoSint.confianca[q])
            }
        }
        let ordenadosSint = errosSint.sorted()
        let medianaSint = ordenadosSint[ordenadosSint.count / 2]
        #expect(ordenadosSint.count > 50, "poucos quadros com voz nos sinais sintéticos")
        #expect(medianaSint <= 15.0, "mediana sintética \(medianaSint) cents")
        #expect(confsSilencio.allSatisfy { $0 < 0.2 }, "silêncio classificado com voz: max=\(confsSilencio.max() ?? 0)")

        // 2. Stem vocal real + benchmark de ComputeUnits
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let vocalURL = stemsDoDemucs.appendingPathComponent("vocals.wav")
        let vocalMono = try await motor.converter(try await motor.decodificar(vocalURL), taxa: sr, canais: 1)
        let amostrasVocal = vocalMono.copiarCanal(0)

        let comecoPadrao = ContinuousClock.now
        let contornoReal = try #require(try AnalisadorDePitchVocal.pitch(sinal: amostrasVocal, modelo: modelo))
        let tempoPadrao = comecoPadrao.duration(to: .now)

        var outros: [String] = []
        for (nome, unidades) in [("cpuOnly", MLComputeUnits.cpuOnly), ("cpuAndNE", .cpuAndNeuralEngine), ("all", .all)] {
            let m = try ModeloDePitchVocalCoreML(compilado: compilado, identificador: nome, unidades: unidades)
            let inicio = ContinuousClock.now
            _ = try AnalisadorDePitchVocal.pitch(sinal: amostrasVocal, modelo: m)
            outros.append(String(format: "%@ %.3f s", nome, segundos(inicio.duration(to: .now))))
        }

        let pitchRefURL = Referencias.locais.appendingPathComponent("guess/pitch-vocal/swift-f0.json")
        if FileManager.default.fileExists(atPath: pitchRefURL.path),
           let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: pitchRefURL)) as? [String: Any],
           let refF0 = obj["f0_hz"] as? [Double],
           let refConf = obj["confianca"] as? [Double] {
            var diffs: [Double] = []
            let total = min(contornoReal.f0Hz.count, min(refF0.count, refConf.count))
            for q in 0..<total {
                if refConf[q] >= 0.5 && contornoReal.confianca[q] >= 0.5 && refF0[q] > 0 && contornoReal.f0Hz[q] > 0 {
                    diffs.append(abs(1200.0 * log2(contornoReal.f0Hz[q] / refF0[q])))
                }
            }
            diffs.sort()
            let medianaReal = diffs.isEmpty ? 999.0 : diffs[diffs.count / 2]
            print("""
                  pitch vocal de \(vocalURL.lastPathComponent): \(contornoReal.f0Hz.count) quadros, \
                  \(String(format: "%.3f", segundos(tempoPadrao))) s (\(outros.joined(separator: ", ")))
                    sintético mediana=\(String(format: "%.3f", medianaSint)) cents (\(ordenadosSint.count) quadros) | \
                  vocal real x swift_f0 mediana=\(String(format: "%.3f", medianaReal)) cents (\(diffs.count) quadros em voz)
                  """)
            #expect(!diffs.isEmpty)
            #expect(medianaReal <= 15.0, "mediana no vocal real \(medianaReal) cents > 15")
        }
    }

    @Test("o DrumSep em CoreML divide drums.wav em kick, snare, toms e cymbals com SDR >= 30 dB contra o PyTorch na música inteira")
    func drumSplitter() async throws {
        let compilado = pastaDosModelos!.appendingPathComponent(ModelosOpcionais.identificadorDoDrumSplitter + ".mlmodelc", isDirectory: true)
        let refPasta = Referencias.locais.appendingPathComponent("guess/drumsep", isDirectory: true)
        try #require(FileManager.default.fileExists(atPath: compilado.path))
        try #require(FileManager.default.fileExists(atPath: refPasta.path))

        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("drumsep-real-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let drumsURL = stemsDoDemucs.appendingPathComponent("drums.wav")

        let antes = memoriaDoProcesso()
        let comeco = ContinuousClock.now
        let (pasta, doCache) = try await DivisorDeBateriaCoreML(motor: motor, caches: caches) {
            try ModeloDeSeparacaoCoreML(compilado: compilado, identificador: ModelosOpcionais.identificadorDoDrumSplitter)
        }.dividir(drumsURL)
        let tempo = comeco.duration(to: .now)
        let depois = memoriaDoProcesso()
        #expect(!doCache)

        var linhas: [String] = []
        var piorSDR = Double.infinity
        for nome in Stems.pecasDeBateria {
            let pytorch = try await motor.decodificar(refPasta.appendingPathComponent("\(nome).wav"))
            let coreml = try await motor.decodificar(pasta.appendingPathComponent("\(nome).wav"))
            #expect(coreml.amostras == pytorch.amostras && coreml.canais == 2 && coreml.taxa == 44100)
            let v = sdr(pytorch.copiarCanal(0) + pytorch.copiarCanal(1), coreml.copiarCanal(0) + coreml.copiarCanal(1))
            linhas.append(String(format: "%@ %.1f dB", nome, v))
            piorSDR = min(piorSDR, v)
        }
        print("""
              drum splitter em \(drumsURL.lastPathComponent): \(String(format: "%.1f", segundos(tempo))) s
                memória: \(mb(antes.atual)) antes, pico \(mb(depois.pico))
                SDR CoreML x PyTorch: \(linhas.joined(separator: ", "))
              """)
        #expect(piorSDR >= limiteContraOPyTorch, "pior SDR DrumSep \(piorSDR) dB < \(limiteContraOPyTorch)")
    }

    @Test("o Mel-Band RoFormer em CoreML (SeparadorCoreMLPro) refina o vocal com SDR >= 30 dB contra o PyTorch e reconstrói other.wav limpo")
    func refinoVocal() async throws {
        let compHT = pastaDosModelos!.appendingPathComponent(ModelosOpcionais.identificadorDaSeparacao + ".mlmodelc", isDirectory: true)
        // o v2 (GPU) quando a pasta o tem, como no app
        let daGPU = pastaDosModelos!.appendingPathComponent(ModelosOpcionais.identificadorDoRefinoVocalGPU + ".mlmodelc", isDirectory: true)
        let naGPU = FileManager.default.fileExists(atPath: daGPU.path)
        let compRF = naGPU ? daGPU
            : pastaDosModelos!.appendingPathComponent(ModelosOpcionais.identificadorDoRefinoVocal + ".mlmodelc", isDirectory: true)
        let refVocalURL = Referencias.locais.appendingPathComponent("guess/roformer/vocals.wav")
        try #require(FileManager.default.fileExists(atPath: compHT.path))
        try #require(FileManager.default.fileExists(atPath: compRF.path))
        try #require(FileManager.default.fileExists(atPath: refVocalURL.path))

        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("roformer-real-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))

        let antes = memoriaDoProcesso()
        let comeco = ContinuousClock.now
        let stemsPro = try await SeparadorCoreMLPro(
            motor: motor, caches: caches, refinadorNaGPU: naGPU,
            carregarSeparador: { try ModeloDeSeparacaoCoreML(compilado: compHT, identificador: ModelosOpcionais.identificadorDaSeparacao) },
            carregarRefinador: {
                try ModeloDeRefinoVocalCoreML(compilado: compRF, identificador: "refino", unidades: naGPU ? .cpuAndGPU : .cpuOnly)
            }
        ).separar(musica)
        let tempo = comeco.duration(to: .now)
        let depois = memoriaDoProcesso()

        let refVocal = try await motor.decodificar(refVocalURL)
        let vocalCoreML = try await motor.decodificar(stemsPro.caminho("vocals"))
        let otherCoreML = try await motor.decodificar(stemsPro.caminho("other"))
        #expect(vocalCoreML.amostras == refVocal.amostras && vocalCoreML.canais == 2 && vocalCoreML.taxa == 44100)
        #expect(otherCoreML.amostras == refVocal.amostras && otherCoreML.canais == 2 && otherCoreML.taxa == 44100)

        let sdrVocal = sdr(refVocal.copiarCanal(0) + refVocal.copiarCanal(1),
                           vocalCoreML.copiarCanal(0) + vocalCoreML.copiarCanal(1))
        let picoOther = max(otherCoreML.copiarCanal(0).map(abs).max() ?? 0, otherCoreML.copiarCanal(1).map(abs).max() ?? 0)
        let rmsOther = sqrt(otherCoreML.copiarCanal(0).reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(otherCoreML.amostras, 1)))
        print("""
              refino vocal (SeparadorCoreMLPro, \(naGPU ? "v2 na GPU" : "v1 na CPU")) em \(musica.lastPathComponent): \(String(format: "%.1f", segundos(tempo))) s
                memória: \(mb(antes.atual)) antes, pico \(mb(depois.pico))
                SDR vocals CoreML x PyTorch: \(String(format: "%.1f", sdrVocal)) dB | other residual: pico=\(String(format: "%.3f", picoOther)), rms=\(String(format: "%.4f", rmsOther))
              """)
        #expect(sdrVocal >= limiteContraOPyTorch, "SDR Mel-Band RoFormer \(sdrVocal) dB < \(limiteContraOPyTorch)")
        #expect(picoOther <= 1.0 && picoOther > 0.05 && rmsOther > 0.005, "residual other.wav inválido")
    }
}
