import Foundation
internal import RemixMotor

/// Resultado do render de uma transição isolada.
public struct WindowRenderResult: Sendable {
    public let audio: AudioNativo
    public let durationS: Double
    public let lufs: Double
    public let truePeakDB: Double
    public let kickOffsetMs: Double
    public let kickConfidence: Double
    public let waveformRGB: WaveformRGB
}

/// Resultado do render do set completo.
public struct SetRenderResult: Sendable {
    public let audio: AudioNativo
    public let timeline: SetTimeline
    public let durationS: Double
    public let lufs: Double
    public let truePeakDB: Double
    public let trackOffsetsS: [Double]
    public let waveformRGB: WaveformRGB
}

/// Vocal e instrumental de uma faixa para as transições com stems.
public struct AutoMixDeckStems: Sendable {
    public let vocals: AudioNativo
    public let instrumental: AudioNativo

    public init(vocals: AudioNativo, instrumental: AudioNativo) {
        self.vocals = vocals
        self.instrumental = instrumental
    }

    /// O vocal e o instrumental (o stem `instrumental`, ou a soma dos outros stems) de uma faixa separada pelo remix-llm, na taxa pedida.
    /// `nil` sem o vocal ou sem nenhum outro stem.
    public static func carregar(_ stems: StemsEncontrados, taxa: Double, motor: MotorNativo) async throws -> AutoMixDeckStems? {
        guard let vocal = try await AutoMixTrackAnalyzer.stem("vocals", de: stems, taxa: taxa, motor: motor) else { return nil }
        let nomes = stems.disponiveis.contains("instrumental") ? ["instrumental"] : ["drums", "bass", "other"].filter(stems.disponiveis.contains)
        var partes: [AudioNativo] = []
        for nome in nomes {
            if let parte = try await AutoMixTrackAnalyzer.stem(nome, de: stems, taxa: taxa, motor: motor) { partes.append(parte) }
        }
        guard let n = partes.map(\.amostras).max() else { return nil }
        let instrumental = try AudioNativo.construir(canais: 2, amostras: n, taxa: taxa) { c, buf in
            for parte in partes {
                parte.comCanal(min(c, parte.canais - 1)) { origem in
                    for i in 0..<origem.count { buf[i] += origem[i] }
                }
            }
        }
        return AutoMixDeckStems(vocals: vocal, instrumental: instrumental)
    }
}

private struct RelatorioDoRender: Decodable {
    let lufs: Double
    let truePeakDB: Double
    let durationS: Double
    let kickOffsetMs: Double?
    let kickConfidence: Double?
    let waveform: WaveformRGB

    enum CodingKeys: String, CodingKey {
        case lufs, waveform
        case truePeakDB = "true_peak_db", durationS = "duration_s"
        case kickOffsetMs = "kick_offset_ms", kickConfidence = "kick_confidence"
    }
}

private func jsonDoPlano(_ plano: MixPlan) throws -> String {
    String(decoding: try JSONEncoder().encode(plano), as: UTF8.self)
}

private func jsonDasGrades(_ grades: [BeatGrid]) throws -> String {
    String(decoding: try JSONEncoder().encode(grades), as: UTF8.self)
}

/// Monta o `RMStemsDoDeck` de cada faixa e segura os handles vivos durante `corpo`.
private func comStems<T>(_ stems: [AutoMixDeckStems?], _ corpo: (UnsafePointer<RMStemsDoDeck>?, Int32) throws -> T) rethrows -> T {
    let tabela = stems.map { RMStemsDoDeck(vocal: $0?.vocals.handle, instrumental: $0?.instrumental.handle) }
    return try withExtendedLifetime(stems) {
        try tabela.withUnsafeBufferPointer { try corpo($0.baseAddress, Int32($0.count)) }
    }
}

/// Monta a tabela de loops do Catálogo para as camadas e segura os handles e os textos vivos durante `corpo`.
private func comLoops<T>(_ loops: [LoopDoCatalogoDoRender], _ corpo: (UnsafePointer<RMLoopDoCatalogo>?, Int32) throws -> T) rethrows -> T {
    let textos = loops.map { (strdup($0.id), strdup($0.papel.rawValue)) }
    defer { for (id, papel) in textos { free(id); free(papel) } }
    let tabela = zip(loops, textos).map { loop, t in
        RMLoopDoCatalogo(id_utf8: t.0, audio: loop.audio.handle, compassos: Int32(loop.compassos), semitons: loop.semitons, ganho: loop.ganho,
                         papel_utf8: t.1)
    }
    return try withExtendedLifetime(loops) { try tabela.withUnsafeBufferPointer { try corpo($0.baseAddress, Int32($0.count)) } }
}

/// O que `rm_automix_auditar_render` mediu. Sem julgamento: os limites estão em `AuditoriaDoRender`.
public struct MedicaoDoRender: Codable, Equatable, Sendable {
    public struct Grade: Codable, Equatable, Sendable {
        public let track: Int
        public let bpm, measuredBpm, fit: Double
    }
    public struct Buraco: Codable, Equatable, Sendable {
        public let timeS, dropDb, beat: Double
    }
    public struct Solo: Codable, Equatable, Sendable {
        public let track: Int
        public let startS, endS: Double
        public let lagStartMs, lagStartConfidence, lagEndMs, lagEndConfidence: Double?
        public let holes: [Buraco]
    }
    public struct Janela: Codable, Equatable, Sendable {
        public let index: Int
        public let startS, endS, bpmStart, bpmEnd: Double
        public let lagAMs, lagAConfidence, lagBMs, lagBConfidence: Double?
        public let beforeLufs, afterLufs: Double
        /// O volume de cada quarto da janela, e o da faixa mais forte ali se tocasse sozinha.
        public let quartersLufs, offeredLufs: [Double]
        public let bassExcessDb: Double
        public let momentaryMinLufs: Double?
        public let momentaryMinS: Double
    }
    public struct Emenda: Codable, Equatable, Sendable {
        public let timeS, depthDb, sourceDepthDb, silenceMs, sourceSilenceMs: Double
    }
    public let durationS, truePeakDb: Double
    public let clippedSamples: Int
    public let grids: [Grade]
    public let solos: [Solo]
    public let windows: [Janela]
    public let joins: [Emenda]
}

/// Ponte Swift para a timeline e o render do set (ABI 11) e para a medição dele (ABI 13).
public extension MotorNativo {
    static func compilarTimeline(plan: MixPlan, grids: [BeatGrid], sampleRate: Int) throws -> SetTimeline {
        let planoJSON = try jsonDoPlano(plan)
        let gradesJSON = try jsonDasGrades(grids)
        var saida: OpaquePointer?
        var erro: OpaquePointer?
        let status = rm_automix_compilar_timeline(planoJSON, gradesJSON, Int32(sampleRate), &saida, &erro)
        let texto = consumirTexto(saida)
        try verificar(status, erro: erro)
        return try SetTimeline(json: Data(texto.utf8))
    }

    /// Renderiza o set completo (decks solo, janelas de transição e master) dentro do motor.
    func renderizarSet(
        plan: MixPlan,
        audios: [AudioNativo],
        grids: [BeatGrid],
        stems: [Int: AutoMixDeckStems] = [:],
        loops: [LoopDoCatalogoDoRender] = [],
        highQuality: Bool = true,
        progresso: @escaping @Sendable (Double, String) -> Void = { _, _ in }
    ) async throws -> SetRenderResult {
        guard audios.count == plan.tracks.count, grids.count == plan.tracks.count else {
            throw TimelineError.invalidGridCount(expected: plan.tracks.count, got: min(audios.count, grids.count))
        }
        try plan.validate()
        let planoJSON = try jsonDoPlano(plan)
        let gradesJSON = try jsonDasGrades(grids)
        let opcoes = highQuality ? "{\"high_quality\":true}" : "{\"high_quality\":false}"
        let porFaixa: [AutoMixDeckStems?] = (0..<audios.count).map { stems[$0] }
        let handles: [OpaquePointer?] = audios.map { $0.handle }
        return try await noMotor(progresso: { progresso($0.fracao, $0.etapa) }) { job in
            var saida: OpaquePointer?
            var relatorio: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime(audios) {
                comStems(porFaixa) { tabela, n in
                    comLoops(loops) { tabelaDeLoops, numLoops in
                        handles.withUnsafeBufferPointer { h in
                            rm_automix_renderizar_set(job, planoJSON, gradesJSON, h.baseAddress, Int32(h.count), tabela, n,
                                                      tabelaDeLoops, numLoops, opcoes, &saida, &relatorio, &erro)
                        }
                    }
                }
            }
            let texto = consumirTexto(relatorio)
            try verificar(status, erro: erro)
            guard let saida else { throw ErroDoMotor.interno("rm_automix_renderizar_set não retornou áudio.") }
            let audio = AudioNativo(selado: saida)
            let dados = Data(texto.utf8)
            let rel = try JSONDecoder().decode(RelatorioDoRender.self, from: dados)
            guard let bruto = try JSONSerialization.jsonObject(with: dados) as? [String: Any], let timelineBruta = bruto["timeline"] else {
                throw ErroDoMotor.interno("o relatório do render do set veio sem a timeline.")
            }
            let timeline = try SetTimeline(json: JSONSerialization.data(withJSONObject: timelineBruta))
            return SetRenderResult(
                audio: audio, timeline: timeline, durationS: audio.duracao, lufs: rel.lufs, truePeakDB: rel.truePeakDB,
                trackOffsetsS: timeline.trackOffsetsS, waveformRGB: rel.waveform)
        }
    }

    /// Mede um render do set contra as músicas dele (na mesma taxa).
    func medirRenderDoSet(_ render: AudioNativo, plan: MixPlan, audios: [AudioNativo], grids: [BeatGrid],
                          progresso: @escaping @Sendable (Double, String) -> Void = { _, _ in }) async throws -> MedicaoDoRender {
        let planoJSON = try jsonDoPlano(plan)
        let gradesJSON = try jsonDasGrades(grids)
        let handles: [OpaquePointer?] = audios.map { $0.handle }
        return try await noMotor(progresso: { progresso($0.fracao, $0.etapa) }) { job in
            var relatorio: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime((audios, render)) {
                handles.withUnsafeBufferPointer { h in
                    rm_automix_auditar_render(job, planoJSON, gradesJSON, h.baseAddress, Int32(h.count), render.handle, &relatorio, &erro)
                }
            }
            let texto = consumirTexto(relatorio)
            try verificar(status, erro: erro)
            let dec = JSONDecoder()
            dec.keyDecodingStrategy = .convertFromSnakeCase
            return try dec.decode(MedicaoDoRender.self, from: Data(texto.utf8))
        }
    }

    /// Mede a grade contra os ataques da música.
    func conferirGrade(_ audio: AudioNativo, grid: BeatGrid) async throws -> GridCheck {
        let gradeJSON = String(decoding: try JSONEncoder().encode(grid), as: UTF8.self)
        return try await noMotor(progresso: { _ in }) { _ in
            var resultado: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime(audio) { rm_automix_conferir_grade(audio.handle, gradeJSON, &resultado, &erro) }
            let texto = consumirTexto(resultado)
            try verificar(status, erro: erro)
            return try JSONDecoder().decode(GridCheck.self, from: Data(texto.utf8))
        }
    }

    /// Renderiza só a transição `index`, com a master própria de uma prévia (fades curtos).
    func renderizarTransicao(
        plan: MixPlan,
        index: Int,
        audioA: AudioNativo,
        audioB: AudioNativo,
        gridA: BeatGrid,
        gridB: BeatGrid,
        stemsA: AutoMixDeckStems? = nil,
        stemsB: AutoMixDeckStems? = nil,
        loops: [LoopDoCatalogoDoRender] = [],
        highQuality: Bool = true
    ) async throws -> WindowRenderResult {
        guard index >= 0 && index < plan.transitions.count else {
            throw AutoMixPlanError.invalidEdit("índice de transição inválido: \(index)")
        }
        let planoJSON = try jsonDoPlano(plan)
        let gradesJSON = try jsonDasGrades([gridA, gridB])
        let opcoes = highQuality ? "{\"high_quality\":true}" : "{\"high_quality\":false}"
        return try await noMotor(progresso: { _ in }) { job in
            var saida: OpaquePointer?
            var relatorio: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime((audioA, audioB)) {
                comStems([stemsA, stemsB]) { tabela, _ in
                    comLoops(loops) { tabelaDeLoops, numLoops in
                        rm_automix_renderizar_transicao(job, planoJSON, Int32(index), gradesJSON, audioA.handle, audioB.handle,
                                                        tabela, tabela.map { $0 + 1 }, tabelaDeLoops, numLoops, opcoes, &saida, &relatorio, &erro)
                    }
                }
            }
            let texto = consumirTexto(relatorio)
            try verificar(status, erro: erro)
            guard let saida else { throw ErroDoMotor.interno("rm_automix_renderizar_transicao não retornou áudio.") }
            let audio = AudioNativo(selado: saida)
            let rel = try JSONDecoder().decode(RelatorioDoRender.self, from: Data(texto.utf8))
            return WindowRenderResult(
                audio: audio, durationS: audio.duracao, lufs: rel.lufs, truePeakDB: rel.truePeakDB,
                kickOffsetMs: rel.kickOffsetMs ?? 0, kickConfidence: rel.kickConfidence ?? 0, waveformRGB: rel.waveform)
        }
    }
}
