import Foundation
import Testing
@testable import RemixCore

@Suite("Defeitos do set de 24/12: auditoria do plano e stems")
struct AutoMixAuditorDoSetTests {
    private func plano(bpmB: Double = 125, fx: [EffectSpec] = [], rampa: RampCurve = .sCurve, stems: StemMode = .none, loopA: LoopSpec? = nil,
                       curvas: AutomationCurves = .bassSwapTemplate(points: 33)) throws -> MixPlan {
        let a = try TrackEntry(id: "a", file: "/m/a.wav", bpm: 124, key: "8A", lufs: -11, cueIn: 0, cueOut: 228, fx: fx)
        let b = try TrackEntry(id: "b", file: "/m/b.wav", bpm: bpmB, key: "8A", lufs: -11, cueIn: 0, cueOut: 128)
        let t = try TransitionSpec(fromID: "a", toID: "b", style: .bassSwap, beats: 16, tempoRamp: rampa, useStems: stems != .none, stemMode: stems,
                                   loopA: loopA, curves: curvas, swapBeat: 8)
        return MixPlan(tracks: [a, b], transitions: [t])
    }

    private func codigos(_ plano: MixPlan, a: AutoMixTrackAnalysis? = nil, b: AutoMixTrackAnalysis? = nil) throws -> Set<String> {
        let secoes = [try AutoMixSection(startBeat: 0, endBeat: 64, label: .intro, energy: 0.3), try AutoMixSection(startBeat: 64, endBeat: 256, label: .drop, energy: 0.9)]
        let analises = ["a": try a ?? analiseDeTeste("/m/a.wav", rms: { $0 < 32 ? 0.24 : 0.36 }, secoes: secoes),
                        "b": try b ?? analiseDeTeste("/m/b.wav", bpm: plano.tracks[1].bpm)]
        return Set(MixAuditor.audit(plan: plano, analyses: analises).issues.map(\.code))
    }

    @Test("o plano limpo não ganha nenhum dos avisos novos")
    func limpo() throws {
        let certo = try EffectSpec(kind: .filterSweep, atBeat: 56, durationBeats: 8)
        let loop = try LoopSpec(atBeat: 204, lengthBeats: 8, repeats: 2, mode: .repeat, role: .loopOut)
        #expect(try codigos(plano(fx: [certo], loopA: loop)).isEmpty)
        #expect(try codigos(plano(stems: .vocalMashupA, curvas: .stemMashupTemplate(points: 33))).isEmpty)
    }

    @Test("a grade que o áudio desmente e o plano feito com outra grade são críticos; a análise antiga é só um aviso do set")
    func grade() throws {
        let b = try analiseDeTeste("/m/b.wav", bpm: 125, medido: 92.5)
        #expect(try codigos(plano(), b: b).contains("GRID_UNRELIABLE"))
        #expect(try codigos(plano(), b: analiseDeTeste("/m/b.wav", bpm: 125, medido: 62.6)).isEmpty, "a metade do andamento é a mesma grade")
        #expect(try codigos(plano(), b: analiseDeTeste("/m/b.wav", bpm: 92.5, medido: 92.5, ajuste: 1)).contains("PLAN_GRID_CHANGED"))
        let antiga = MixAuditor.audit(plan: try plano(), analyses: ["a": try analiseDeTeste("/m/a.wav", gridVersion: nil)])
        #expect(antiga.issues.map(\.code) == ["ANALYSIS_OUTDATED"] && antiga.criticalCount == 0)
    }

    @Test("o esticamento excessivo, o degrau de andamento, o loop fraco ou longe, o efeito sem resolução, o mashup sem base e os stems que faltam")
    func transicoes() throws {
        #expect(try codigos(plano(bpmB: 140)).contains("DECK_STRETCH_EXCESSIVE"))
        #expect(try codigos(plano(bpmB: 130, rampa: .constant)).contains("TEMPO_JUMP"))
        #expect(try !codigos(plano(bpmB: 130)).contains("TEMPO_JUMP"))
        let intro = try LoopSpec(atBeat: 0, lengthBeats: 4, repeats: 4, mode: .rampHPF, role: .loopOut)
        #expect(try codigos(plano(loopA: intro)).isSuperset(of: ["LOOP_WEAK", "LOOP_FAR"]))
        #expect(try codigos(plano(fx: [try EffectSpec(kind: .filterSweep, atBeat: 100, durationBeats: 4)])) == ["FX_NOT_RESOLVED"])
        #expect(try codigos(plano(fx: [try EffectSpec(kind: .phaser, atBeat: 100, durationBeats: 4)])).isEmpty)
        #expect(try codigos(plano(stems: .vocalMashupA)).contains("MASHUP_WITHOUT_BASE"))
        #expect(try codigos(plano(stems: .vocalDuckA), b: analiseDeTeste("/m/b.wav", bpm: 125, stems: false)).contains("STEMS_MISSING"))
    }

    @Test("a análise guardada com a grade de uma versão anterior se refaz; a da versão atual, não")
    func analiseAntiga() throws {
        let pasta = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let cache = pasta.appending(path: "a.analysis.json")
        try AnaliseDaBibliotecaDoSet.guardar(analiseDeTeste(), em: cache)
        #expect(AnaliseDaBibliotecaDoSet.guardada(cache, separar: false) != nil)
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: cache)) as? [String: Any])
        // a versão 2 é a de antes da correção da grade deslocada (26/12/2026)
        for antiga in [nil, 2] as [Int?] {
            json["grid_version"] = antiga
            try JSONSerialization.data(withJSONObject: json).write(to: cache)
            #expect(AnaliseDaBibliotecaDoSet.guardada(cache, separar: false) == nil, "versão \(antiga.map(String.init) ?? "nula")")
        }
    }

    @Test("o render acha os stems separados por outro separador (o set de 24/12 tocou a mixagem inteira porque só procurou no do nativo)")
    func stemsDeOutroSeparador() throws {
        let raiz = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let caches = GerenciadorDeCaches(raiz: raiz)
        let chave = "musica_0123456789ab"
        let pasta = caches.pastaStemsRoformer(chave: chave)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        for nome in ["vocals", "drums", "bass", "other"] { try Data([0]).write(to: pasta.appending(path: "\(nome).wav")) }
        #expect(caches.buscarStems(chave: chave, separador: .demucsNativo) == nil)
        #expect(caches.buscarStemsDeQualquerSeparador(chave: chave, preferido: .demucsNativo)?.origem == .htdemucsRoformer)
        #expect(caches.buscarStemsDeQualquerSeparador(chave: "outra_0123456789ab", preferido: .demucsNativo) == nil)
    }
}
