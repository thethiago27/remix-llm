import Foundation

/// Carrega as músicas de um plano, renderiza e mede o resultado. É o mesmo caminho no render do app e na ferramenta `check_render` do modelo DJ.
public struct RenderizadorDoSet: Sendable {
    public struct Resultado: Sendable {
        public let render: SetRenderResult
        /// `nil` quando a conferência falhou: o render vale assim mesmo, e o aviso diz o que houve.
        public let medicao: MedicaoDoRender?
        /// O que a medição do áudio achou.
        public let achados: [AuditIssue]
        /// O que ficou de fora do render: um stem ou um loop que faltou.
        public let avisos: [String]
    }

    let motor: MotorNativo
    let caches: GerenciadorDeCaches
    let pasta: URL
    /// O separador escolhido; na falta dos stems dele, servem os de outro.
    let separador: TipoDeSeparador
    let sons: @Sendable () async throws -> SonsDoSet

    public init(motor: MotorNativo, caches: GerenciadorDeCaches, pasta: URL, separador: TipoDeSeparador, sons: @escaping @Sendable () async throws -> SonsDoSet) {
        self.motor = motor
        self.caches = caches
        self.pasta = pasta
        self.separador = separador
        self.sons = sons
    }

    /// A grade de cada faixa do plano; sem análise, uma grade regular no andamento do plano.
    static func grades(_ plan: MixPlan, _ analyses: [String: AutoMixTrackAnalysis]) throws -> [BeatGrid] {
        try plan.tracks.map { t in
            if let analise = analyses[t.id] ?? analyses[t.file] { return analise.grid }
            return try BeatGrid.regular(bpm: t.bpm, count: max(t.cueOut + 16, 64))
        }
    }

    public func renderizar(_ plan: MixPlan, analyses: [String: AutoMixTrackAnalysis], deslocamento: Double = 0, primeira: Int = 0,
                           progresso: @escaping @Sendable (Double, String) -> Void = { _, _ in }) async throws -> Resultado {
        let taxa = Double(plan.master.sampleRate)
        let comStems = Set(plan.transitions.indices.filter { plan.transitions[$0].useStems }.flatMap { [$0, $0 + 1] })
        let grades = try Self.grades(plan, analyses)
        var audios: [AudioNativo] = [], stems: [Int: AutoMixDeckStems] = [:], avisos: [String] = [], semStems: [String] = []
        for (i, faixa) in plan.tracks.enumerated() {
            let url = faixa.file.hasPrefix("/") ? URL(fileURLWithPath: faixa.file) : pasta.appending(path: faixa.file)
            audios.append(try await motor.converter(try await motor.decodificar(url), taxa: taxa, canais: 2))
            guard comStems.contains(i) else { continue }
            if let chave = try? chaveDaMusica(url), let achados = caches.buscarStemsDeQualquerSeparador(chave: chave, pastaDoProjeto: pasta, preferido: separador) {
                stems[i] = try await AutoMixDeckStems.carregar(achados, taxa: taxa, motor: motor)
            }
            if stems[i] == nil { semStems.append(url.deletingPathExtension().lastPathComponent) }
        }
        if !semStems.isEmpty {
            avisos.append("Sem os stems de \(semStems.joined(separator: ", ")), as transições que os pedem tocaram a mixagem inteira. Ligue “Separar stems na análise” "
                + "e analise de novo.")
        }
        var loops: [LoopDoCatalogoDoRender] = []
        if !plan.layers.isEmpty {
            let sons = try await self.sons()
            let achados = await Task.detached { sons.loopsDoRender(plan) }.value
            loops = achados.loops
            avisos += achados.avisos
        }
        let render = try await motor.renderizarSet(plan: plan, audios: audios, grids: grades, stems: stems, loops: loops, highQuality: true) {
            progresso(0.9 * $0, $1)
        }
        try Task.checkCancellation()
        var medicao: MedicaoDoRender?
        do {
            medicao = try await motor.medirRenderDoSet(render.audio, plan: plan, audios: audios, grids: grades) { pct, _ in
                progresso(0.9 + 0.1 * pct, "Conferindo o render…")
            }
        } catch {
            try Task.checkCancellation()
            avisos.append("O render ficou pronto, mas a conferência do áudio falhou: \(error.localizedDescription)")
        }
        let achados = medicao.map { AuditoriaDoRender.achados($0, plan: plan, deslocamento: deslocamento, primeira: primeira) } ?? []
        return Resultado(render: render, medicao: medicao, achados: achados, avisos: avisos)
    }

    /// Renderiza e mede só a transição `i`, com um pouco das duas faixas em volta. Os tempos dos achados são os do set inteiro.
    public func conferir(transicao i: Int, de plan: MixPlan, analyses: [String: AutoMixTrackAnalysis]) async throws -> Resultado {
        let trecho = try plan.trecho(daTransicao: i)
        let taxa = plan.master.sampleRate
        let inteira = try MotorNativo.compilarTimeline(plan: plan, grids: Self.grades(plan, analyses), sampleRate: taxa)
        let parte = try MotorNativo.compilarTimeline(plan: trecho, grids: Self.grades(trecho, analyses), sampleRate: taxa)
        guard inteira.windows.indices.contains(i), let janela = parte.windows.first else { throw ErroDoMotor.interno("a transição não entrou na timeline.") }
        return try await renderizar(trecho, analyses: analyses, deslocamento: inteira.windows[i].startS - janela.startS, primeira: i)
    }
}
