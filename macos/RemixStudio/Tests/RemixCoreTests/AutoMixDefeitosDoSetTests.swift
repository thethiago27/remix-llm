import Foundation
import Testing
@testable import RemixCore

/// Uma análise com a força, os risers, as seções e os loops à escolha; o resto é neutro.
func analiseDeTeste(_ arquivo: String = "/m/a.wav", bpm: Double = 124, batidas: Int = 256, rms: (Int) -> Double = { _ in 0.5 },
                    voz: (Int) -> Double = { _ in 0.05 }, risers: [[Int]] = [], drop: Int? = nil, secoes: [AutoMixSection] = [],
                    loops: [LoopCandidate] = [], medido: Double? = nil, ajuste: Double = 0.14, stems: Bool = true,
                    gridVersion: Int? = AutoMixTrackAnalysis.currentGridVersion) throws -> AutoMixTrackAnalysis {
    let grid = try BeatGrid.regular(bpm: bpm, count: batidas)
    func fixo(_ x: Float) -> [Float] { [Float](repeating: x, count: batidas) }
    let forca = (0..<batidas).map { Float(rms($0)) }
    let perfil = try BeatSpectralProfile(
        rms: forca, lowDB: fixo(-8), midDB: fixo(-10), highDB: fixo(-14), peak: forca, centroid: fixo(1500), flatness: fixo(0.1),
        percussiveRatio: fixo(0.6), vocalActivity: (0..<batidas).map { Float(voz($0)) },
        chroma: (0..<12).map { fixo($0 == 9 || $0 == 4 ? 1 : 0.1) }, mfcc: Array(repeating: fixo(0), count: 13)
    )
    return AutoMixTrackAnalysis(
        file: arquivo, grid: grid, duration: grid.time(atBeat: Double(batidas)), key: try MusicalKey.parse("8A"), lufs: -11, truePeakDB: -1,
        profile: perfil, risers: risers, drop: drop, sections: secoes, loopCandidates: loops,
        drumActivity: stems ? [Double](repeating: 0.7, count: batidas) : [], bassActivity: stems ? [Double](repeating: 0.6, count: batidas) : [],
        gridCheck: medido.map { GridCheck(bpm: bpm, measuredBPM: $0, fit: ajuste) }, gridVersion: gridVersion
    )
}

/// Os defeitos medidos no set de 24/12/2026, cada um com o teste que falha com ele. Os do motor estão em `AutoMixEmendasTests`.
@Suite("Defeitos do set de 24/12: análise e planejador")
struct AutoMixDefeitosDoSetTests {
    // MARK: Grade (Padam Padam: 173 BPM no lugar de 128)

    @Test("quando a análise toma 3 tempos por um compasso, a grade do set sai das batidas do Beat This!, no andamento e na fase da música")
    func gradeDoAndamentoErrado() throws {
        let (duracao, periodo) = (120.0, 60.0 / 128)
        let inicios = stride(from: 1.0, to: duracao - 2, by: 3 * periodo).map { $0 }  // 170,7 BPM
        let analise = Analise(bpm: 170.7, tonalidade: Tonalidade(tonica: 9, modo: .menor), iniciosCompasso: inicios, secoes: [], duracao: duracao)
        let quadros = Int(duracao * 50) + 1
        // as batidas reais começam em 0,30 s, com o tempo 1 na segunda, e o modelo deixa passar uma em cada dez
        let reais = (0..<250).map { 0.30 + Double($0) * periodo }
        func logits(_ picos: [Double]) -> [Float] {
            var l = [Float](repeating: -8, count: quadros)
            for t in picos { let q = Int((t * 50).rounded()); if q < quadros { l[q] = 6 } }
            return l
        }
        let grade = try #require(AlinhamentoDaGradeNeural.alinhar(
            iniciosDaAnalise: inicios, duracao: duracao, beat: logits(reais.enumerated().filter { $0.offset % 10 != 7 }.map(\.element)),
            downbeat: logits(reais.enumerated().filter { $0.offset % 4 == 1 }.map(\.element)), modelo: "teste"))
        let grid = try AutoMixTrackAnalyzer.gradeDeBatidas(analise: analise, grade: grade, duracao: duracao)
        #expect(abs(grid.bpm - 128) < 0.1, "BPM da grade: \(grid.bpm)")
        #expect(abs(grid.times[0] - 0.30) < 0.012 && grid.downbeatPhase == 1, "início \(grid.times[0]), tempo 1 na \(grid.downbeatPhase)")
        let maior = reais.dropLast(20).map { t in grid.times.map { abs($0 - t) }.min() ?? 1 }.max() ?? 1
        #expect(maior < 0.015, "a batida mais longe da grade: \(maior * 1000) ms")
    }

    @Test("a grade de uma música de andamento constante não balança com os quadros do modelo; a de um andamento que muda fica como veio")
    func gradeReta() throws {
        let firme = (0..<60).map { 0.5 + Double($0) * 2 + [0.0, 0.012, -0.01, 0.035, -0.02, 0.006][$0 % 6] }
        func grade(_ inicios: [Double]) throws -> BeatGrid {
            let a = Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: inicios, secoes: [], duracao: 130)
            return try AutoMixTrackAnalyzer.gradeDeBatidas(analise: a, grade: nil, duracao: 130)
        }
        let g = try grade(firme)
        let passos = zip(g.times.dropFirst(), g.times).map { 60 / ($0 - $1) }
        #expect((passos.max() ?? 0) - (passos.min() ?? 0) < 0.01, "o andamento local vai de \(passos.min() ?? 0) a \(passos.max() ?? 0) BPM")
        #expect(g.count == 60 * 4 - 3 && abs(g.times[0] - 0.5) < 0.01, "os índices das batidas não mudam")
        var t = 0.5
        let livre = (0..<60).map { k in defer { t += 2 + 0.25 * sin(Double(k) / 6) }; return t }
        let gLivre = try grade(livre)
        for k in 0..<60 { #expect(abs(gLivre.times[k * 4] - livre[k]) < 1e-9) }
    }

    // MARK: Loop de saída (MOTINHA, 07:53: a introdução no lugar do refrão)

    @Test("o loop de saída vem de perto da janela e toca com a força do trecho que substitui")
    func loopDeSaida() throws {
        let intro = try LoopCandidate(startBeat: 0, lengthBeats: 4, kind: .instrumentalGroove, score: 0.95, vocalMean: 0.02, energy: 0.3)
        let fraco = try LoopCandidate(startBeat: 180, lengthBeats: 4, kind: .instrumentalGroove, score: 0.95, vocalMean: 0.02, energy: 0.3)
        let a = try analiseDeTeste(rms: { $0 < 32 || (176..<188).contains($0) ? 0.24 : 0.36 }, loops: [intro, fraco])
        let loop = try #require(findBestLoopOut(track: a, cueOut: 228, transitionBeats: 16))
        #expect(loop.atBeat >= 228 - 16 - 64, "o loop vem da batida \(loop.atBeat)")
        let forca = a.profile.rms[Int(loop.atBeat)..<Int(loop.atBeat + loop.lengthBeats)].min() ?? 0
        #expect(forca > 0.3, "o loop da batida \(loop.atBeat) toca a \(forca), e o trecho a 0,36")
    }

    // MARK: Efeitos de tensão (02:28: um filter_sweep no meio do drop)

    @Test("um efeito de tensão acaba exatamente num drop; uma subida que não resolve não ganha efeito")
    func efeitosQueResolvem() throws {
        let secoes = [try AutoMixSection(startBeat: 0, endBeat: 64, label: .intro, energy: 0.3),
                      try AutoMixSection(startBeat: 64, endBeat: 128, label: .drop, energy: 0.9),
                      try AutoMixSection(startBeat: 128, endBeat: 160, label: .verse, energy: 0.5),
                      try AutoMixSection(startBeat: 160, endBeat: 256, label: .drop, energy: 0.9)]
        func efeitos(_ risers: [[Int]]) throws -> [EffectSpec] {
            let a = try analiseDeTeste(risers: risers, secoes: secoes)
            return StyleRules.programSolos(tracks: [buildTrackFacts(a)], decisions: [], cues: [(0, 256)], options: PlanOptions())[0].fx
                .filter { [.filterSweep, .beatRepeat, .slipRoll].contains($0.kind) }
        }
        #expect(try efeitos([[90, 97]]).isEmpty, "a subida acaba na batida 97, no meio do drop de 64 a 128")
        let certos = try efeitos([[90, 97], [150, 158]])
        #expect(certos.count == 1)
        for fx in certos { #expect(fx.atBeat + fx.durationBeats == 160, "\(fx.kind.rawValue) acaba na batida \(fx.atBeat + fx.durationBeats)") }
    }

    @Test("um set salvo com os efeitos sintetizados, que saíram, abre sem eles e com o resto; outro efeito desconhecido é erro")
    func efeitosQueSairam() throws {
        let fica = try EffectSpec(kind: .phaser, atBeat: 8, durationBeats: 4), sai = try EffectSpec(kind: .filterSweep, atBeat: 16, durationBeats: 4)
        let a = try TrackEntry(id: "a", file: "/m/a.wav", bpm: 124, key: "8A", cueIn: 0, cueOut: 128, fx: [fica, sai])
        let b = try TrackEntry(id: "b", file: "/m/b.wav", bpm: 124, key: "8A", cueIn: 0, cueOut: 128)
        let tr = try TransitionSpec(fromID: "a", toID: "b", style: .bassSwap, beats: 16, fxOut: sai)
        let salvo = String(decoding: try JSONEncoder().encode(MixPlan(tracks: [a, b], transitions: [tr])), as: UTF8.self)
        try #require(salvo.contains(#""filter_sweep""#))
        for antigo in ["noise_riser", "sub_drop"] {
            let lido = try JSONDecoder().decode(MixPlan.self, from: Data(salvo.replacingOccurrences(of: "filter_sweep", with: antigo).utf8))
            #expect(lido.tracks[0].fx == [fica] && lido.transitions[0].fxOut == nil && lido.tracks[1] == b)
        }
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(MixPlan.self, from: Data(salvo.replacingOccurrences(of: "filter_sweep", with: "nao_existe").utf8))
        }
    }

    // MARK: Mashup com as curvas do estilo antigo (a base entrava muda)

    @Test("ligar só o stem_mode do mashup traz as curvas dele, com a base inteira desde o começo; desligar traz as do estilo")
    func curvasDoMashup() throws {
        let a = try analiseDeTeste("/m/a.wav"), b = try analiseDeTeste("/m/b.wav", bpm: 125)
        let ta = try TrackEntry(id: "a", file: "/m/a.wav", bpm: 124, key: "8A", lufs: -11, cueIn: 0, cueOut: 128)
        let tb = try TrackEntry(id: "b", file: "/m/b.wav", bpm: 125, key: "8A", lufs: -11, cueIn: 0, cueOut: 128)
        let fx = try EffectSpec(kind: .filterSweep, atBeat: 0, durationBeats: 4)
        let tr = try TransitionSpec(fromID: "a", toID: "b", style: .bassSwap, beats: 16, tempoRamp: .sCurve, fxOut: fx, curves: .bassSwapTemplate(points: 33), swapBeat: 8)
        let plano = MixPlan(tracks: [ta, tb], transitions: [tr])
        for analises in [[:], ["a": a, "b": b]] {
            let mashup = try MixPlanEditor.editTransition(plano, index: 0, request: DressRequest(stemMode: .vocalMashupA), analyses: analises)
            let t = mashup.transitions[0]
            #expect(t.useStems && t.stemMode == .vocalMashupA && t.fxOut == nil)
            #expect(t.curves?.gainB.min() == 1, "a base entra a \(t.curves?.gainB.first ?? -1)")
            let volta = try MixPlanEditor.editTransition(mashup, index: 0, request: DressRequest(stemMode: StemMode.none), analyses: analises).transitions[0]
            #expect(volta.stemMode == .none && (volta.curves?.gainB.first ?? 1) < 0.1, "sem o mashup, B volta a entrar do zero")
            // um ajuste que não toca no modo mantém as curvas
            let maior = try MixPlanEditor.editTransition(plano, index: 0, request: DressRequest(beats: 8), analyses: analises).transitions[0]
            #expect(maior.curves == tr.curves)
        }
    }

    // MARK: Degrau de andamento (10:21)

    @Test("o fim que apaga de uma faixa sobre a pausa da outra: a janela perde para outra, e o auditor avisa antes do render")
    func janelaVazia() throws {
        let a = try analiseDeTeste("/m/a.wav", rms: { $0 >= 240 ? 0.05 : 0.36 })
        let b = try analiseDeTeste("/m/b.wav", rms: { (8..<24).contains($0) ? 0.05 : 0.36 })
        #expect(RegrasDeSom.quedaDaJanela(a, cueOut: 256, b, cueIn: 8, batidas: 16) > 10)
        #expect(RegrasDeSom.quedaDaJanela(a, cueOut: 232, b, cueIn: 32, batidas: 16) < 1.5)

        func codigos(saida: Int, entrada: Int) throws -> [String] {
            let plano = MixPlan(tracks: [try TrackEntry(id: "a", file: "/m/a.wav", bpm: a.bpm, key: "8A", lufs: -11, cueIn: 0, cueOut: saida),
                                         try TrackEntry(id: "b", file: "/m/b.wav", bpm: b.bpm, key: "8A", lufs: -11, cueIn: entrada, cueOut: 200)],
                                transitions: [try TransitionSpec(fromID: "a", toID: "b", style: .bassSwap, beats: 16, curves: .bassSwapTemplate(points: 33), swapBeat: 8)])
            return MixAuditor.audit(plan: plano, analyses: ["a": a, "b": b]).issues.map(\.code)
        }
        #expect(try codigos(saida: 256, entrada: 8) == ["WINDOW_LEVEL_DIP"])
        #expect(try codigos(saida: 232, entrada: 32).isEmpty)

        let cache = FactsCache()
        let (fa, fb) = (cache.get(a), cache.get(b))
        let pedido = WindowRequest(aFree: 0, lengths: [16], sustainUntil: nil, pitchA: 0, bIsLast: true, options: PlanOptions())
        func nota(_ saida: Int, _ entrada: Int) -> Double {
            let m = AutoMixWindows.measureWindow(fa, fb, cueOutA: saida, cueInB: entrada, length: 16, pitchA: 0)
            return AutoMixWindows.scoreWindow(fa, m, swap: 8, phraseLevel: 8, req: pedido).decision.score
        }
        #expect(nota(256, 8) < nota(232, 32) - 0.2)
    }

    @Test("um corte entre faixas de andamentos diferentes leva a rampa em S: B não salta para o andamento dele no fim da janela")
    func rampaDosCortes() throws {
        for (bpmB, esperada) in [(130.0, RampCurve.sCurve), (124.5, .constant)] {
            let a = buildTrackFacts(try analiseDeTeste("/m/a.wav")), b = buildTrackFacts(try analiseDeTeste("/m/b.wav", bpm: bpmB))
            let opcoes = PlanOptions()
            let w = WindowDecision(cueOutA: 128, cueInB: 0, beats: 8, archetype: "neutro", vocalOverlap: 0, harmonicClash: 0, tivSimilarity: 1, energyJump: 0, score: 0, swapBeat: 4)
            let fatos = StyleRules.ruleFacts(a, b, w, options: opcoes)
            let d = TransitionDecision(ids: ("a", "b"), window: w, facts: fatos, style: .backspinCut, rule: StyleDecision(style: .backspinCut, ruleID: "t", reason: "t"),
                                       origin: .rule, mashup: false, pitchA: 0, pitchB: 0, camelotScore: 1, loopA: nil, loopB: nil, mashupSwapBeat: nil)
            #expect(TransitionGrammar.compile(d, options: opcoes).spec.tempoRamp == esperada)
        }
    }
}
