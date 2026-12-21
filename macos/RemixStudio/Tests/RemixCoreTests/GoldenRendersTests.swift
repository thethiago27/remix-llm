import Foundation
import Testing
@testable import RemixCore

// Etapa 1 da fusão AutoMix/remix: renders de referência (remix e set) e o contrato da timeline.
// Servem de rede de segurança para a timeline C++ única (etapa 2) e para a dedup do DSP (etapa 3):
// o render novo precisa cair dentro da tolerância destes arquivos. Para regravar de propósito:
// `REMIX_GOLDEN_GRAVAR=1 swift test --disable-sandbox --filter GoldenRendersTests`.

private let pastaDoGolden = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Golden", isDirectory: true)

/// Impressão digital de um render: duração, pico e envelope RMS por janela. Compara-se com tolerância, não por bytes.
struct ImpressaoDoRender: Codable, Equatable {
    var amostras: Int
    var taxa: Double
    var picoDB: Double
    var rmsDB: Double
    var envelopeDB: [Double]

    static let janelaS = 0.5
    static let piso = -90.0

    init(_ audio: AudioNativo) {
        amostras = audio.amostras
        taxa = audio.taxa
        let canais = (0..<audio.canais).map { audio.copiarCanal($0) }
        func db(_ x: Double) -> Double { x <= 1e-9 ? Self.piso : max(Self.piso, 20 * log10(x)) }
        var pico = 0.0
        for c in canais { for v in c { pico = max(pico, Double(abs(v))) } }
        picoDB = db(pico)
        let janela = max(1, Int(Self.janelaS * audio.taxa))
        var env: [Double] = []
        var somaTotal = 0.0
        var i = 0
        while i < audio.amostras {
            let fim = min(audio.amostras, i + janela)
            var soma = 0.0
            for c in canais { for k in i..<fim { soma += Double(c[k]) * Double(c[k]) } }
            somaTotal += soma
            env.append(db((soma / Double((fim - i) * canais.count)).squareRoot()))
            i = fim
        }
        rmsDB = db((somaTotal / Double(max(1, audio.amostras * canais.count))).squareRoot())
        envelopeDB = env
    }

    /// Mesma duração (±1 amostra de arredondamento), pico/RMS dentro de `tolDB` e envelope dentro de `tolEnvDB` em cada janela.
    func confere(_ ref: ImpressaoDoRender, tolDB: Double = 0.25, tolEnvDB: Double = 0.75) -> [String] {
        var erros: [String] = []
        if abs(amostras - ref.amostras) > 1 { erros.append("amostras \(amostras) != \(ref.amostras)") }
        if taxa != ref.taxa { erros.append("taxa \(taxa) != \(ref.taxa)") }
        if abs(picoDB - ref.picoDB) > tolDB { erros.append("pico \(picoDB) dB vs \(ref.picoDB) dB") }
        if abs(rmsDB - ref.rmsDB) > tolDB { erros.append("rms \(rmsDB) dB vs \(ref.rmsDB) dB") }
        if envelopeDB.count != ref.envelopeDB.count {
            erros.append("janelas \(envelopeDB.count) != \(ref.envelopeDB.count)")
        } else {
            for (k, (a, b)) in zip(envelopeDB, ref.envelopeDB).enumerated() where abs(a - b) > tolEnvDB {
                erros.append("janela \(k): \(a) dB vs \(b) dB")
            }
        }
        return erros
    }
}

/// Contrato da timeline: uma linha de texto por fato, com tempos em 6 casas, para o diff mostrar o que mudou.
func contratoDaTimeline(_ t: SetTimeline) -> [String] {
    func f(_ x: Double) -> String { String(format: "%.6f", x) }
    var linhas = ["sr=\(t.sampleRate)", "duracao=\(f(t.durationS))", "offsets=" + t.trackOffsetsS.map(f).joined(separator: ",")]
    for w in t.windows {
        linhas.append("janela \(w.index) ini=\(f(w.startS)) fim=\(f(w.endS)) escala=\(f(w.tempoScale)) aBeat=\(f(w.aStartBeat)) bBeat=\(f(w.bStartBeat)) swap=\(w.swapS.map(f) ?? "-")")
    }
    for d in t.decks {
        linhas.append("deck \(d.trackIndex) entrada=\(f(d.entryS)) saida=\(f(d.exitS)) pitch=\(d.pitchSemitones)")
        for s in d.segments {
            linhas.append("  \(s.kind.rawValue) src=\(f(s.srcStartS))..\(f(s.srcEndS)) out=\(f(s.outStartS))..\(f(s.outEndS)) janela=\(s.window.map(String.init) ?? "-") loop=\(s.loop.map { "\($0.atBeat)x\($0.lengthBeats)x\($0.repeats)" } ?? "-")")
        }
    }
    return linhas
}

struct GoldenDeRenders: Codable {
    var remix: ImpressaoDoRender
    var set: ImpressaoDoRender
    var transicao: ImpressaoDoRender
    var setComCortesELoops: ImpressaoDoRender
    var timelineSimples: [String]
    var timelineComCortesELoops: [String]
}

private func pulsos(bpm: Double, batidas: Int, taxa: Double = 44100.0, freq: Double) throws -> AudioNativo {
    let spb = 60.0 / bpm
    let total = max(1, Int((Double(batidas) * spb * taxa).rounded()))
    return try AudioNativo.construir(canais: 2, amostras: total, taxa: taxa) { ch, buf in
        for i in 0..<total {
            let t = Double(i) / taxa
            let naBatida = t.truncatingRemainder(dividingBy: spb)
            let kick = Float(exp(-naBatida * 22.0) * sin(2.0 * .pi * freq * naBatida))
            let hat = Float(exp(-naBatida * 45.0) * 0.12 * sin(2.0 * .pi * (ch == 0 ? 5200.0 : 5800.0) * t))
            buf[i] = 0.55 * kick + hat + Float(0.08 * sin(2.0 * .pi * freq * 4.0 * t))
        }
    }
}

private func planoDeSet() throws -> MixPlan {
    let t1 = try TrackEntry(id: "t1", file: "/m/1.wav", bpm: 120, key: "8A", lufs: -14, cueIn: 0, cueOut: 32)
    let t2 = try TrackEntry(id: "t2", file: "/m/2.wav", bpm: 124, key: "9A", lufs: -14, cueIn: 0, cueOut: 32)
    let tr = try TransitionSpec(fromID: "t1", toID: "t2", style: .bassSwap, beats: 8, tempoRamp: .sCurve,
                                curves: .bassSwapTemplate(points: 17), swapBeat: 4)
    return MixPlan(tracks: [t1, t2], transitions: [tr], master: try AutoMixMasterConfig(sampleRate: 44100, targetLUFS: -14.0, truePeakDB: -1.0))
}

private func planoComCortesELoops() throws -> MixPlan {
    let loop = try LoopSpec(atBeat: 24, lengthBeats: 4, repeats: 2)
    let corte = try BeatCut(startBeat: 8, endBeat: 12, reason: "golden")
    let t1 = try TrackEntry(id: "a", file: "/m/a.wav", bpm: 120, key: "8A", lufs: -12, cueIn: 0, cueOut: 64, loops: [loop], cuts: [corte])
    let t2 = try TrackEntry(id: "b", file: "/m/b.wav", bpm: 126, key: "9A", lufs: -12, cueIn: 4, cueOut: 64)
    let t3 = try TrackEntry(id: "c", file: "/m/c.wav", bpm: 63, key: "9A", lufs: -12, cueIn: 0, cueOut: 64, pitchShiftSemitones: 1)
    let tr1 = try TransitionSpec(fromID: "a", toID: "b", style: .bassSwap, beats: 16, tempoRamp: .sCurve,
                                 curves: .bassSwapTemplate(points: 17), swapBeat: 8)
    let tr2 = try TransitionSpec(fromID: "b", toID: "c", style: .bassSwap, beats: 16, tempoRamp: .linear,
                                 curves: .bassSwapTemplate(points: 17), swapBeat: 8)
    return MixPlan(tracks: [t1, t2, t3], transitions: [tr1, tr2])
}

private func remixDeReferencia() async throws -> AudioNativo {
    let n = 4
    let analise = try Analise(json: [
        "bpm": 120.0,
        "tonalidade": ["tonica": 0, "modo": "maior"],
        "inicios_compasso": .lista((0...n).map { .real(Double($0) * 2) }),
        "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.5, "vocal": 0.5]],
        "duracao": .real(Double(n) * 2),
        "notas_baixo": .lista((0..<n).map { _ in .inteiro(0) }),
        "acordes": .lista((0..<n).map { _ in .lista([0, "maior"]) }),
    ])
    var secao = SecaoDoPlano(nome: "drop", compassos: n)
    secao.fonte = "S1"
    secao.kick = "x...x...x...x..."
    secao.baixo.padrao = "x.......x......."
    secao.baixo.timbre = .baixoEletrico
    secao.baixo.seguirOriginal = true
    var piano = Sinte(instrumento: .piano)
    piano.papel = .acordes
    piano.padrao = "x.......x......."
    piano.oitava = 0
    piano.voicing = .triade
    piano.seguirOriginal = true
    piano.volume = 0.8
    piano.graus = [1]
    secao.sintes = [piano]
    let plano = Plano(bpm: 120, secoes: [secao])
    let vocal = try AudioNativo.construir(canais: 2, amostras: 8 * 44100, taxa: 44100.0) { _, buf in buf.initialize(repeating: 0) }
    let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
    let r = try await motor.renderizar(analise: analise, plano: plano, stems: StemsDoRender(vocal: vocal),
                                       opcoes: OpcoesDeRender(flags: ["F-PALETA-2"]))
    return r.master
}

private func gerarGolden() async throws -> GoldenDeRenders {
    let a = try pulsos(bpm: 120, batidas: 32, freq: 58)
    let b = try pulsos(bpm: 124, batidas: 32, freq: 64)
    let gA = try BeatGrid.regular(bpm: 120, count: 32)
    let gB = try BeatGrid.regular(bpm: 124, count: 32)
    let plano = try planoDeSet()
    let renderer = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
    let set = try await renderer.renderizarSet(plan: plano, audios: [a, b], grids: [gA, gB], highQuality: false)
    let janela = try await renderer.renderizarTransicao(plan: plano, index: 0, audioA: a, audioB: b, gridA: gA, gridB: gB, highQuality: false)
    let simples = try TimelineCompiler.compile(plan: plano, grids: [gA, gB], sampleRate: 44100)
    let complexo = try planoComCortesELoops()
    let tlComplexa = try TimelineCompiler.compile(plan: complexo, grids: TimelineCompiler.regularGrids(for: complexo), sampleRate: 44100)
    let c1 = try pulsos(bpm: 120, batidas: 64, freq: 55)
    let c2 = try pulsos(bpm: 126, batidas: 64, freq: 62)
    let c3 = try pulsos(bpm: 63, batidas: 64, freq: 70)
    let grades = try TimelineCompiler.regularGrids(for: complexo)
    let setComplexo = try await renderer.renderizarSet(plan: complexo, audios: [c1, c2, c3], grids: grades, highQuality: false)
    return GoldenDeRenders(
        remix: ImpressaoDoRender(try await remixDeReferencia()),
        set: ImpressaoDoRender(set.audio),
        transicao: ImpressaoDoRender(janela.audio),
        setComCortesELoops: ImpressaoDoRender(setComplexo.audio),
        timelineSimples: contratoDaTimeline(simples),
        timelineComCortesELoops: contratoDaTimeline(tlComplexa)
    )
}

@Suite("Golden renders e contrato da timeline", .serialized)
struct GoldenRendersTests {
    private static let arquivo = pastaDoGolden.appendingPathComponent("golden-renders.json")

    @Test("os renders de remix, set e transição ficam dentro da tolerância do golden; a timeline é idêntica")
    func conferirContraGolden() async throws {
        let atual = try await gerarGolden()
        if ProcessInfo.processInfo.environment["REMIX_GOLDEN_GRAVAR"] == "1" {
            try FileManager.default.createDirectory(at: pastaDoGolden, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(atual).write(to: Self.arquivo)
            return
        }
        let dados = try Data(contentsOf: Self.arquivo)
        let ref = try JSONDecoder().decode(GoldenDeRenders.self, from: dados)
        #expect(atual.remix.confere(ref.remix) == [], "remix")
        #expect(atual.set.confere(ref.set) == [], "set")
        #expect(atual.transicao.confere(ref.transicao) == [], "transição")
        #expect(atual.setComCortesELoops.confere(ref.setComCortesELoops) == [], "set com cortes e loops")
        #expect(atual.timelineSimples == ref.timelineSimples, "timeline simples")
        #expect(atual.timelineComCortesELoops == ref.timelineComCortesELoops, "timeline com cortes e loops")
    }

    @Test("o render do set é determinístico entre duas execuções")
    func setDeterministico() async throws {
        let a = try await gerarGolden()
        let b = try await gerarGolden()
        #expect(a.set.confere(b.set, tolDB: 0.001, tolEnvDB: 0.001) == [])
        #expect(a.remix.confere(b.remix, tolDB: 0.001, tolEnvDB: 0.001) == [])
    }

    @Test("a timeline respeita invariantes: janelas contíguas e soma das durações")
    func invariantesDaTimeline() throws {
        let plano = try planoComCortesELoops()
        let t = try TimelineCompiler.compile(plan: plano, grids: TimelineCompiler.regularGrids(for: plano), sampleRate: 44100)
        #expect(t.windows.count == 2)
        for d in t.decks {
            for (x, y) in zip(d.segments, d.segments.dropFirst()) {
                #expect(abs(x.outEndS - y.outStartS) < 1e-9)
            }
        }
        #expect(abs((t.decks.last?.exitS ?? -1) - t.durationS) < 1e-9)
    }
}
