import Foundation

public enum DeckSegmentKind: String, Sendable {
    case raw
    case warp
    case loop
    case cut
}

public struct DeckSegment: Equatable, Sendable {
    public let kind: DeckSegmentKind
    public let srcStartS: Double
    public let srcEndS: Double
    public let outStartS: Double
    public let outEndS: Double
    public let window: Int?
    public let loop: LoopSpec?

    public var outputDurationS: Double { max(0.0, outEndS - outStartS) }
}

public struct DeckProgram: Equatable, Sendable {
    public let trackIndex: Int
    public let entryS: Double
    public let exitS: Double
    public let segments: [DeckSegment]
    public let pitchSemitones: Int
}

public struct TransitionWindow: Equatable, Sendable {
    public let index: Int
    public let startS: Double
    public let endS: Double
    public let ramp: TempoRamp
    public let aStartBeat: Double
    public let bStartBeat: Double
    public let tempoScale: Double
    public let swapS: Double?

    public var durationS: Double { max(0.0, endS - startS) }
}

public struct SetTimeline: Equatable, Sendable {
    public let sampleRate: Int
    public let durationS: Double
    public let decks: [DeckProgram]
    public let windows: [TransitionWindow]
    public let trackOffsetsS: [Double]
}

public enum TimelineError: Error, LocalizedError, Sendable {
    case invalidGridCount(expected: Int, got: Int)
    case invalidSampleRate(Int)
    case negativeSolo(trackID: String, missingBeats: Int)

    public var errorDescription: String? {
        switch self {
        case let .invalidGridCount(exp, got):
            return "esperadas \(exp) grades de batida, recebidas \(got)"
        case let .invalidSampleRate(sr):
            return "sample_rate inválido: \(sr)"
        case let .negativeSolo(id, miss):
            return "A música \(id) não tem tempo sozinha entre as transições (faltam \(miss) batidas)."
        }
    }
}

public enum TimelineCompiler {
    public static func regularGrids(for plan: MixPlan) throws -> [BeatGrid] {
        try plan.tracks.map { entry in
            try BeatGrid.regular(bpm: entry.bpm, count: max(entry.cueOut + 16, 64))
        }
    }

    /// Valida o plano e pede a timeline ao motor (a compilação vive em `RemixMotor/automix/timeline.cpp`).
    public static func compile(plan: MixPlan, grids: [BeatGrid], sampleRate: Int) throws -> SetTimeline {
        try plan.validate()
        guard grids.count == plan.tracks.count else {
            throw TimelineError.invalidGridCount(expected: plan.tracks.count, got: grids.count)
        }
        guard sampleRate > 0 else { throw TimelineError.invalidSampleRate(sampleRate) }
        return try MotorNativo.compilarTimeline(plan: plan, grids: grids, sampleRate: sampleRate)
    }
}

extension SetTimeline {
    /// A timeline como o motor a devolve (`rm_automix_compilar_timeline` e o relatório do render do set).
    init(json: Data) throws {
        struct Segmento: Decodable {
            let kind: String
            let srcStartS: Double, srcEndS: Double, outStartS: Double, outEndS: Double
            let window: Int?
            let loop: LoopSpec?
            enum CodingKeys: String, CodingKey {
                case kind, window, loop
                case srcStartS = "src_start_s", srcEndS = "src_end_s", outStartS = "out_start_s", outEndS = "out_end_s"
            }
        }
        struct Deck: Decodable {
            let trackIndex: Int
            let entryS: Double, exitS: Double
            let segments: [Segmento]
            let pitchSemitones: Int
            enum CodingKeys: String, CodingKey {
                case segments
                case trackIndex = "track_index", entryS = "entry_s", exitS = "exit_s", pitchSemitones = "pitch_semitones"
            }
        }
        struct Janela: Decodable {
            let index: Int
            let startS: Double, endS: Double
            let ramp: TempoRamp
            let aStartBeat: Double, bStartBeat: Double, tempoScale: Double
            let swapS: Double?
            enum CodingKeys: String, CodingKey {
                case index, ramp
                case startS = "start_s", endS = "end_s", aStartBeat = "a_start_beat", bStartBeat = "b_start_beat"
                case tempoScale = "tempo_scale", swapS = "swap_s"
            }
        }
        struct Raiz: Decodable {
            let sampleRate: Int
            let durationS: Double
            let decks: [Deck]
            let windows: [Janela]
            let trackOffsetsS: [Double]
            enum CodingKeys: String, CodingKey {
                case decks, windows
                case sampleRate = "sample_rate", durationS = "duration_s", trackOffsetsS = "track_offsets_s"
            }
        }
        let raiz = try JSONDecoder().decode(Raiz.self, from: json)
        self.init(
            sampleRate: raiz.sampleRate,
            durationS: raiz.durationS,
            decks: try raiz.decks.map { d in
                DeckProgram(
                    trackIndex: d.trackIndex, entryS: d.entryS, exitS: d.exitS,
                    segments: try d.segments.map { s in
                        guard let kind = DeckSegmentKind(rawValue: s.kind) else {
                            throw ErroDoMotor.interno("segmento de timeline desconhecido: \(s.kind)")
                        }
                        return DeckSegment(kind: kind, srcStartS: s.srcStartS, srcEndS: s.srcEndS, outStartS: s.outStartS,
                                           outEndS: s.outEndS, window: s.window, loop: s.loop)
                    },
                    pitchSemitones: d.pitchSemitones)
            },
            windows: raiz.windows.map {
                TransitionWindow(index: $0.index, startS: $0.startS, endS: $0.endS, ramp: $0.ramp, aStartBeat: $0.aStartBeat,
                                 bStartBeat: $0.bStartBeat, tempoScale: $0.tempoScale, swapS: $0.swapS)
            },
            trackOffsetsS: raiz.trackOffsetsS)
    }
}
