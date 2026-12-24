import Foundation

/// Uma faixa da biblioteca de um set para analisar.
public struct FaixaParaAnalisar: Sendable, Equatable {
    public let indice: Int
    public let nome: String
    public let audio: URL
    /// O JSON da análise guardada (`analises/<id>.analysis.json`).
    public let cache: URL

    public init(indice: Int, nome: String, audio: URL, cache: URL) {
        self.indice = indice
        self.nome = nome
        self.audio = audio
        self.cache = cache
    }
}

public enum EventoDaAnaliseDoSet: Sendable {
    case status(String)
    case pronta(indice: Int, analise: AutoMixTrackAnalysis)
    case falhou(indice: Int, nome: String, motivo: String)
}

/// A análise da biblioteca de um set (item 1.4 do mapeamento de 22/12), que antes rodava faixa a faixa no `AutoMixStore`.
///
/// Uma faixa sem análise guardada passa por duas etapas: os insumos (a separação, quando ligada, e a grade neural) e a análise do áudio. A
/// separação usa a GPU e o Neural Engine, e a análise usa a CPU do motor: enquanto a faixa N é analisada, a separação da faixa N+1 já
/// roda. Nunca há duas separações ao mesmo tempo, então a memória fica a de uma separação mais uma análise.
public enum AnaliseDaBibliotecaDoSet {
    /// A análise guardada, se ainda vale: com a separação ligada, uma análise feita sem ela (sem a atividade dos instrumentos) se refaz; uma com
    /// a grade de uma versão anterior também.
    public static func guardada(_ cache: URL, separar: Bool) -> AutoMixTrackAnalysis? {
        guard let dados = try? Data(contentsOf: cache), let analise = try? JSONDecoder().decode(AutoMixTrackAnalysis.self, from: dados),
              analise.gridVersion == AutoMixTrackAnalysis.currentGridVersion, !(separar && !analise.hasInstrumentActivity) else { return nil }
        return analise
    }

    /// Pode faltar a subpasta de análises de um set antigo. Se o set foi para o Lixo, a pasta dele fica livre para o Desfazer.
    static func guardar(_ analise: AutoMixTrackAnalysis, em cache: URL) throws {
        let dados = try JSONEncoder().encode(analise)
        try Task.checkCancellation()
        let pasta = cache.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: pasta.path) {
            try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: false)
        }
        try dados.write(to: cache, options: .atomic)
    }

    /// Analisa as faixas e devolve os eventos na ordem das faixas. Cancelar quem lê (ou encerrar o stream) cancela a análise.
    public static func analisar(_ faixas: [FaixaParaAnalisar], pastaDoSet: URL, pipeline: Pipeline, separador: TipoDeSeparador, separar: Bool,
                                taxa: Double, motor: MotorNativo) -> AsyncStream<EventoDaAnaliseDoSet> {
        let (eventos, continuacao) = AsyncStream.makeStream(of: EventoDaAnaliseDoSet.self, bufferingPolicy: .unbounded)
        let trabalho = Task {
            defer { continuacao.finish() }
            var pendentes: [FaixaParaAnalisar] = []
            for faixa in faixas {
                guard !Task.isCancelled else { return }
                if let analise = guardada(faixa.cache, separar: separar) {
                    continuacao.yield(.pronta(indice: faixa.indice, analise: analise))
                } else {
                    pendentes.append(faixa)
                }
            }
            func insumos(_ faixa: FaixaParaAnalisar) -> Task<InsumosDaFaixa, any Error> {
                Task {
                    try await pipeline.insumosDaFaixaDoSet(faixa.audio, pastaDoSet: pastaDoSet, separador: separador, separar: separar) { texto in
                        continuacao.yield(.status("\(faixa.nome): \(texto)"))
                    }
                }
            }
            var proximos = pendentes.first.map(insumos)
            for (k, faixa) in pendentes.enumerated() {
                guard let atuais = proximos else { break }
                proximos = nil
                do {
                    let insumosDaFaixa = try await withTaskCancellationHandler { try await atuais.value } onCancel: { atuais.cancel() }
                    try Task.checkCancellation()
                    // a separação da próxima começa agora, junto com a análise desta
                    if k + 1 < pendentes.count { proximos = insumos(pendentes[k + 1]) }
                    continuacao.yield(.status("Analisando \(faixa.nome) (\(k + 1)/\(pendentes.count))…"))
                    let audio = try await motor.converter(try await motor.decodificar(faixa.audio), taxa: taxa, canais: 2)
                    let analise = try await AutoMixTrackAnalyzer.analisarAudio(audio, file: faixa.audio.path, motor: motor, insumos: insumosDaFaixa)
                    try Task.checkCancellation()
                    try? guardar(analise, em: faixa.cache)
                    continuacao.yield(.pronta(indice: faixa.indice, analise: analise))
                } catch {
                    if Task.isCancelled || error is CancellationError {
                        proximos?.cancel()
                        return
                    }
                    continuacao.yield(.falhou(indice: faixa.indice, nome: faixa.nome, motivo: error.localizedDescription))
                    // uma faixa que falhou nos insumos não pôs a próxima para separar
                    if proximos == nil, k + 1 < pendentes.count { proximos = insumos(pendentes[k + 1]) }
                }
            }
        }
        continuacao.onTermination = { _ in trabalho.cancel() }
        return eventos
    }
}
