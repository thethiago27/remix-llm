import AVFoundation
import CoreMedia
import Foundation
import Speech

// Feature da Letra (Componente 1, tarefa 2.2): o transcritor da Apple com `SpeechAnalyzer` + `SpeechTranscriber` (macOS 26+; o app tem alvo 27).
// On-device: nenhum áudio vai à rede. A transcrição em si fica na suíte de avaliação (REMIX_TESTE_FALA); aqui o foco é a integração.

public struct TranscritorDaApple: TranscritorDeVoz {
    public let identificador: String

    public init(identificador: String = "apple-speechtranscriber-v1") {
        self.identificador = identificador
    }

    public func disponivel() async -> Bool {
        SpeechTranscriber.isAvailable
    }

    public func idiomas() async -> IdiomasDeFala {
        let aceitos = await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }
        let instalados = await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }
        return IdiomasDeFala(aceitos: aceitos, instalados: instalados)
    }

    public func instalarIdioma(_ idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws {
        let transcritor = SpeechTranscriber(locale: Locale(identifier: idioma), transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        progresso(0)
        guard let pedido = try await AssetInventory.assetInstallationRequest(supporting: [transcritor]) else {
            progresso(1); return   // nada a baixar: o Modelo de Fala já está instalado
        }
        let monitor = Task {
            while !Task.isCancelled {
                progresso(pedido.progress.fractionCompleted)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        defer { monitor.cancel() }
        try await pedido.downloadAndInstall()
        progresso(1)
    }

    public func transcrever(_ voz: URL, idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws -> TranscricaoDaVoz? {
        let instalados = await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }
        guard instalados.contains(idioma) else { return nil }   // idioma sem Modelo de Fala instalado (R1.5)

        let arquivo = try AVAudioFile(forReading: voz)
        let duracao = arquivo.fileFormat.sampleRate > 0 ? Double(arquivo.length) / arquivo.fileFormat.sampleRate : 0

        let transcritor = SpeechTranscriber(locale: Locale(identifier: idioma), transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        let analisador = try await SpeechAnalyzer(inputAudioFile: arquivo, modules: [transcritor], finishAfterFile: true)

        var palavras: [PalavraTranscrita] = []
        do {
            for try await resultado in transcritor.results {
                try Task.checkCancellation()
                let runs = Self.runsDeFala(de: resultado.text)
                let intervalo = (inicio: CMTimeGetSeconds(resultado.range.start), fim: CMTimeGetSeconds(resultado.range.end))
                palavras.append(contentsOf: ExtratorDePalavras.palavras(deRuns: runs, intervalo: intervalo))
                if duracao > 0 { progresso(min(1, max(0, CMTimeGetSeconds(resultado.range.end) / duracao))) }
            }
        } catch is CancellationError {
            await analisador.cancelAndFinishNow()
            throw CancellationError()
        }
        let ordenadas = palavras.enumerated().sorted { ($0.element.inicio, $0.offset) < ($1.element.inicio, $1.offset) }.map(\.element)
        return TranscricaoDaVoz(transcritor: identificador, idioma: idioma, palavras: ordenadas)
    }

    public func transcreverTrecho(_ voz: URL, idioma: String, inicio: Double, duracao: Double) async throws -> TranscricaoDaVoz? {
        let trecho = try Self.extrairTrecho(voz, inicio: inicio, duracao: duracao)
        defer { try? FileManager.default.removeItem(at: trecho) }
        // Os tempos do trecho já são relativos a 0; a Escolha do Idioma só usa a soma das confianças.
        return try await transcrever(trecho, idioma: idioma, progresso: { _ in })
    }

    // MARK: Auxiliares

    /// Lê as runs do `AttributedString` do Result em `RunDeFala` (texto, intervalo de áudio e confiança).
    static func runsDeFala(de atribuido: AttributedString) -> [ExtratorDePalavras.RunDeFala] {
        var runs: [ExtratorDePalavras.RunDeFala] = []
        for run in atribuido.runs {
            let texto = String(atribuido[run.range].characters)
            guard !texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let intervalo = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self]
            let confianca = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self]
            runs.append(.init(texto: texto,
                              inicio: intervalo.map { CMTimeGetSeconds($0.start) },
                              fim: intervalo.map { CMTimeGetSeconds($0.end) },
                              confianca: confianca))
        }
        return runs
    }

    /// Recorta `[inicio, inicio+duracao)` da voz para um WAV temporário, no mesmo formato, para a Escolha do Idioma.
    static func extrairTrecho(_ voz: URL, inicio: Double, duracao: Double) throws -> URL {
        let entrada = try AVAudioFile(forReading: voz)
        let taxa = entrada.fileFormat.sampleRate
        let total = entrada.length
        let inicioQuadro = AVAudioFramePosition(max(0, inicio * taxa))
        let quadros = AVAudioFrameCount(max(0, min(Double(max(0, total - inicioQuadro)), duracao * taxa)))
        let temp = FileManager.default.temporaryDirectory.appending(path: "letra-trecho-\(UUID().uuidString).wav")
        let saida = try AVAudioFile(forWriting: temp, settings: entrada.fileFormat.settings)
        guard quadros > 0, inicioQuadro < total,
              let buffer = AVAudioPCMBuffer(pcmFormat: entrada.processingFormat, frameCapacity: quadros)
        else { return temp }   // trecho vazio: WAV vazio (a transcrição devolve sem palavras)
        entrada.framePosition = inicioQuadro
        try entrada.read(into: buffer, frameCount: quadros)
        try saida.write(from: buffer)
        return temp
    }
}
