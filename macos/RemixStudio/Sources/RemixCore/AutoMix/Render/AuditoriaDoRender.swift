import Foundation

/// Transforma a medição de um render do set (`MotorNativo.medirRenderDoSet`) em achados, no formato do `MixAuditor`.
///
/// Os limites vêm do set de 24/12/2026: o render com defeito passa deles, e o mesmo plano no motor corrigido fica abaixo.
public enum AuditoriaDoRender {
    /// A batida: a partir de uns 10 ms de diferença dois bumbos já soam dobrados.
    static let atrasoMaximoMs = 12.0
    static let confiancaMinima = 0.2
    /// Um deck que toca só um stem parece menos com a música inteira: só vale com a medida bem clara.
    static let confiancaMinimaComStems = 0.4
    static let buracoMaximoDaEmendaDB = 8.0
    static let silencioMaximoMs = 1.0
    static let quedaMaximaDaJanelaDB = 2.5
    static let quedaMaximaDoMomentaneoDB = 12.0
    static let buracoMaximoDoSoloDB = 8.0
    static let excessoMaximoDeGraveDB = 4.0
    static let folgaDoTruePeakDB = 0.3

    public static func relogio(_ s: Double) -> String {
        let decimos = Int((max(0, s) * 10).rounded())
        return String(format: "%02d:%02d.%d", decimos / 600, decimos / 10 % 60, decimos % 10)
    }

    /// `deslocamento` e `primeira` traduzem um trecho do set (`MixPlan.trecho`) para os tempos e os índices do set inteiro.
    public static func achados(_ m: MedicaoDoRender, plan: MixPlan, deslocamento: Double = 0, primeira: Int = 0) -> [AuditIssue] {
        var achados: [AuditIssue] = []
        func avisar(_ gravidade: AuditSeverity, _ alvo: String, _ codigo: String, em t: Double?, _ mensagem: String, _ sugestao: String) {
            let quando = t.map { relogio($0 + deslocamento) + " · " } ?? ""
            achados.append(AuditIssue(severity: gravidade, target: alvo, code: codigo, message: quando + mensagem, suggestion: sugestao))
        }
        func nome(_ i: Int) -> String { URL(fileURLWithPath: plan.tracks[i].file).deletingPathExtension().lastPathComponent }
        func faixa(_ i: Int) -> String { "track:\(plan.tracks[i].id)" }
        func transicao(_ i: Int) -> String { "transition:\(i + primeira)" }
        let doMotor = "É do render, não do plano: renderize de novo; se continuar, avise com o tempo e a medida."

        for g in m.grids where GridCheck(bpm: g.bpm, measuredBPM: g.measuredBpm, fit: g.fit).disagrees {
            avisar(.critical, faixa(g.track), "RENDER_GRID_WRONG", em: nil,
                   String(format: "%@: a grade tem %.1f BPM, mas os ataques da música batem em %.1f.", nome(g.track), g.bpm, g.measuredBpm),
                   "Analise a faixa de novo e remonte o set: os cues dela contam batidas que não existem.")
        }

        // a batida
        for s in m.solos {
            guard let a = s.lagStartMs, let b = s.lagEndMs, min(s.lagStartConfidence ?? 0, s.lagEndConfidence ?? 0) >= confiancaMinima else { continue }
            if abs(b - a) > atrasoMaximoMs {
                avisar(abs(b - a) > 25 ? .critical : .warning, faixa(s.track), "RENDER_BEAT_DRIFT", em: s.startS,
                       String(format: "%@ sai da grade ao longo do solo: a batida vai de %+.0f a %+.0f ms.", nome(s.track), a, b), doMotor)
            }
        }
        for w in m.windows {
            let comStems = plan.transitions[w.index].useStems
            let minima = comStems ? confiancaMinimaComStems : confiancaMinima
            // o deck A contra o fim do solo dele, e o B contra o começo do dele
            let antes = m.solos.last { $0.track == w.index && $0.endS <= w.startS + 0.01 }
            let depois = m.solos.first { $0.track == w.index + 1 && $0.startS >= w.endS - 0.01 }
            for (atraso, confianca, solo, noSolo, quando, qual) in [
                (w.lagAMs, w.lagAConfidence, antes?.lagEndMs, antes?.lagEndConfidence, w.startS, w.index),
                (w.lagBMs, w.lagBConfidence, depois?.lagStartMs, depois?.lagStartConfidence, w.endS, w.index + 1),
            ] {
                guard let atraso, let confianca, confianca >= minima else { continue }
                let vizinho = (noSolo ?? 0) >= confiancaMinima ? solo ?? 0 : 0
                if abs(atraso - vizinho) > atrasoMaximoMs {
                    avisar(abs(atraso - vizinho) > 25 ? .critical : .warning, transicao(w.index), "RENDER_BEAT_JUMP", em: quando,
                           String(format: "a batida de %@ salta %.0f ms na emenda da transição #%d.", nome(qual), abs(atraso - vizinho), w.index + primeira + 1), doMotor)
                }
            }
            if let a = w.lagAMs, let b = w.lagBMs, min(w.lagAConfidence ?? 0, w.lagBConfidence ?? 0) >= max(minima, 0.3), abs(a - b) > atrasoMaximoMs {
                avisar(.critical, transicao(w.index), "RENDER_DECKS_APART", em: w.startS,
                       String(format: "os dois decks da transição #%d tocam a %.0f ms um do outro.", w.index + primeira + 1, abs(a - b)),
                       "Confira a grade das duas faixas; se ela está certa, é do render.")
            }
        }

        // as emendas
        for j in m.joins {
            let buraco = j.depthDb - j.sourceDepthDb, silencio = j.silenceMs - j.sourceSilenceMs
            guard buraco > buracoMaximoDaEmendaDB || silencio > silencioMaximoMs else { continue }
            let janela = m.windows.first { abs($0.startS - j.timeS) < 0.01 || abs($0.endS - j.timeS) < 0.01 }
            let solo = m.solos.first { abs($0.startS - j.timeS) < 0.01 || abs($0.endS - j.timeS) < 0.01 }
            avisar(silencio > silencioMaximoMs || buraco > 20 ? .critical : .warning, janela.map { transicao($0.index) } ?? solo.map { faixa($0.track) } ?? "set",
                   "RENDER_JOIN_GAP", em: j.timeS,
                   String(format: "a emenda abre um buraco %.0f dB mais fundo que o da música", buraco)
                       + (silencio > silencioMaximoMs ? String(format: ", com %.0f ms de silêncio digital.", silencio) : "."), doMotor)
        }

        // o volume
        for w in m.windows {
            let vizinhos = min(w.beforeLufs, w.afterLufs)
            let quedas = zip(w.quartersLufs, w.offeredLufs).map { min(vizinhos, $1) - $0 }
            let pior = quedas.enumerated().max { $0.element < $1.element }
            let momentaneo = w.momentaryMinLufs.map { vizinhos - $0 } ?? 0
            guard (pior?.element ?? 0) > quedaMaximaDaJanelaDB || momentaneo > quedaMaximaDoMomentaneoDB else { continue }
            let i = pior?.offset ?? 0
            avisar(momentaneo > quedaMaximaDoMomentaneoDB ? .critical : .warning, transicao(w.index), "RENDER_LEVEL_DIP", em: w.momentaryMinS,
                   String(format: "a transição #%d esvazia: o %dº quarto toca a %.1f LUFS, com %.1f em volta, e o ponto mais fraco cai %.0f dB.", w.index + primeira + 1,
                          i + 1, w.quartersLufs[i], vizinhos, momentaneo),
                   plan.transitions[w.index].loopA != nil ? "Tire o loop de saída com set_loop ou escolha um trecho mais forte perto da janela."
                       : "Troque o estilo, encurte a janela ou escolha um cue em que uma das faixas segure o volume.")
        }
        let fim = m.durationS - 2  // o fade final do set
        for s in m.solos {
            for h in s.holes where h.dropDb > buracoMaximoDoSoloDB && h.timeS < fim {
                let fx = plan.tracks[s.track].fx.first { h.beat >= $0.atBeat - 1 && h.beat <= $0.atBeat + $0.durationBeats + 1 }
                avisar(.warning, faixa(s.track), "RENDER_SOLO_HOLE", em: h.timeS,
                       String(format: "%@ perde %.0f dB na batida %.0f, contra a própria música", nome(s.track), h.dropDb, h.beat)
                           + (fx.map { ", dentro do efeito \($0.kind.rawValue)." } ?? "."),
                       fx == nil ? doMotor : "Tire o efeito ou leve-o para acabar num drop.")
            }
        }
        for w in m.windows where w.bassExcessDb > excessoMaximoDeGraveDB {
            avisar(.warning, transicao(w.index), "RENDER_BASS_BUILDUP", em: w.startS,
                   String(format: "o grave da transição #%d passa %.1f dB do das faixas em volta.", w.index + primeira + 1, w.bassExcessDb),
                   "Use um estilo que troca o grave (bass_swap) ou tire a camada de baixo.")
        }
        if m.truePeakDb > plan.master.truePeakDB + folgaDoTruePeakDB || m.clippedSamples > 0 {
            avisar(.critical, "set", "RENDER_CLIPPING", em: nil,
                   String(format: "o pico chega a %.2f dBTP (teto %.1f), com %d amostras no máximo.", m.truePeakDb, plan.master.truePeakDB, m.clippedSamples), doMotor)
        }
        return achados
    }
}

extension MixPlan {
    /// As duas faixas da transição `i`, com `margem` batidas sozinhas de cada lado: basta para ouvir e medir a passagem sem renderizar o set.
    func trecho(daTransicao i: Int, margem: Int = 32) throws -> MixPlan {
        guard transitions.indices.contains(i) else { throw AutoMixPlanError.invalidEdit("índice de transição inválido: \(i)") }
        var (a, b) = (tracks[i], tracks[i + 1])
        let tr = transitions[i]
        func ocupados(_ t: TrackEntry) -> [(Double, Double)] {
            t.fx.map { ($0.atBeat, $0.atBeat + $0.durationBeats) } + t.loops.map { ($0.atBeat, $0.atBeat + $0.lengthBeats) }
                + t.cuts.map { (Double($0.startBeat), Double($0.endBeat)) }
        }
        // o corte do trecho cai num compasso (contado do cue) e nunca dentro de um efeito, loop ou corte
        var inicio = max(a.cueIn, a.cueOut - tr.beats - margem)
        while inicio > a.cueIn, let o = ocupados(a).first(where: { $0.0 < Double(inicio) && $0.1 > Double(inicio) }) {
            inicio = max(a.cueIn, min(inicio - 4, Int(o.0.rounded(.down))))
        }
        // com B na metade ou no dobro do andamento, a janela consome até o dobro de batidas dele
        var fim = min(b.cueOut, b.cueIn + 2 * tr.beats + margem)
        while fim < b.cueOut, let o = ocupados(b).first(where: { $0.0 < Double(fim) && $0.1 > Double(fim) }) {
            fim = min(b.cueOut, max(fim + 4, Int(o.1.rounded(.up))))
        }
        a.cueIn = inicio
        a.fx.removeAll { $0.atBeat < Double(inicio) }
        a.loops.removeAll { $0.atBeat < Double(inicio) }
        a.cuts.removeAll { $0.startBeat < inicio }
        b.cueOut = fim
        b.fx.removeAll { $0.atBeat >= Double(fim) }
        b.loops.removeAll { $0.atBeat >= Double(fim) }
        b.cuts.removeAll { $0.startBeat >= fim }
        let camadas = layers.filter { $0.transition == i }.map { camada in
            var c = camada
            c.transition = 0
            return c
        }
        let plano = MixPlan(tracks: [a, b], transitions: [tr], master: master, layers: camadas)
        try plano.validate()
        return plano
    }
}
