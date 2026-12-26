import Foundation
import WhisperKit

// Feature da Letra (Componente 1): o transcritor de voz com Whisper on-device (WhisperKit + CoreML). O SpeechTranscriber da Apple é feito para
// ditado e erra muito em voz cantada; o Whisper é bem melhor em letra de música e detecta o idioma sozinho. Conforma ao mesmo `TranscritorDeVoz`,
// então o cache, o alinhamento, o planejador e a UI não mudam. O modelo (medium por padrão) é baixado sob demanda, com confirmação, em Ajustes.

public struct TranscritorWhisper: TranscritorDeVoz {
    public let identificador: String
    /// A variante do repositório `argmaxinc/whisperkit-coreml`, ex.: "openai_whisper-medium".
    public let modelo: String
    /// O `downloadBase` do HubApi (as pastas ficam em `pastaBase/models/argmaxinc/whisperkit-coreml/<variante>`).
    public let pastaBase: URL

    /// O multilíngue; a variante `medium.en` só entende inglês.
    public static let modeloPadrao = "openai_whisper-medium"
    /// O nome e o tamanho do modelo padrão, para a tela.
    public static let nomeDoPadrao = "Whisper medium"
    public static let tamanhoDoPadrao = "~1,5 GB"
    static let repo = "argmaxinc/whisperkit-coreml"
    /// Idiomas oferecidos na UI (um único modelo multilíngue atende a todos). O Whisper detecta sozinho no modo automático.
    static let idiomasComuns = ["pt-BR", "pt-PT", "en-US", "es-ES", "fr-FR", "de-DE", "it-IT", "ja-JP", "ko-KR", "zh-CN"]

    public init(modelo: String = TranscritorWhisper.modeloPadrao, pastaBase: URL, identificador: String? = nil) {
        self.modelo = modelo
        self.pastaBase = pastaBase
        self.identificador = identificador ?? "whisperkit-\(modelo)-v1"
    }

    /// A pasta local do modelo (exista ou não), pela convenção do HubApi.
    public var pastaDoModelo: URL {
        pastaBase.appending(path: "models/\(Self.repo)/\(modelo)", directoryHint: .isDirectory)
    }

    /// Marcador escrito só quando o download termina inteiro: um download parcial (rede caiu) deixa arquivos pela metade que não devem contar.
    var marcadorDeConclusao: URL { pastaDoModelo.appending(path: ".remix-completo", directoryHint: .notDirectory) }

    public func disponivel() async -> Bool {
        FileManager.default.fileExists(atPath: marcadorDeConclusao.path)
    }

    public func idiomas() async -> IdiomasDeFala {
        let instalado = await disponivel()
        return IdiomasDeFala(aceitos: Self.idiomasComuns, instalados: instalado ? Self.idiomasComuns : [])
    }

    public func instalarIdioma(_ idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws {
        // um único modelo serve a todos os idiomas: baixamos a variante e ignoramos o `idioma`
        progresso(0)
        let pasta = try await WhisperKit.download(variant: modelo, downloadBase: pastaBase) { p in progresso(p.fractionCompleted) }
        // só agora, com o download inteiro, marcamos como concluído (o `disponivel()` confere este marcador)
        try? Data().write(to: pasta.appending(path: ".remix-completo", directoryHint: .notDirectory))
        progresso(1)
    }

    public func transcrever(_ voz: URL, idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws -> TranscricaoDaVoz? {
        guard await disponivel() else { return nil }   // R1.5: modelo não baixado
        progresso(0.05)
        let palavras = try await PoolDoWhisperKit.compartilhado.transcrever(
            modelo: modelo, pasta: pastaDoModelo, audioPath: voz.path, idiomaISO: Self.iso639(idioma))
        try Task.checkCancellation()
        progresso(1)
        return TranscricaoDaVoz(transcritor: identificador, idioma: idioma, palavras: palavras)
    }

    public func transcreverTrecho(_ voz: URL, idioma: String, inicio: Double, duracao: Double) async throws -> TranscricaoDaVoz? {
        let trecho = try TranscritorDaApple.extrairTrecho(voz, inicio: inicio, duracao: duracao)
        defer { try? FileManager.default.removeItem(at: trecho) }
        return try await transcrever(trecho, idioma: idioma, progresso: { _ in })
    }

    public func detectarIdioma(_ voz: URL, inicio: Double, duracao: Double) async throws -> String? {
        guard await disponivel() else { return nil }
        let trecho = try TranscritorDaApple.extrairTrecho(voz, inicio: inicio, duracao: duracao)
        defer { try? FileManager.default.removeItem(at: trecho) }
        return try await PoolDoWhisperKit.compartilhado.detectarIdioma(modelo: modelo, pasta: pastaDoModelo, audioPath: trecho.path)
    }

    public func entende(lingua: String) -> Bool { Constants.languages.values.contains(lingua) }

    /// Mapeia as palavras do Whisper (com tempos e probabilidade por palavra) para o nosso modelo.
    static func palavras(de resultados: [TranscriptionResult]) -> [PalavraTranscrita] {
        var saida: [PalavraTranscrita] = []
        for r in resultados {
            for seg in r.segments {
                saida += semMarcacoes((seg.words ?? []).map {
                    PalavraTranscrita(texto: $0.word.trimmingCharacters(in: .whitespaces), inicio: Double($0.start), fim: Double($0.end),
                                      confianca: Double($0.probability))
                })
            }
        }
        return saida
    }

    /// Tira do segmento o que o Whisper escreve sobre o som e não é cantado: o que está entre colchetes (`[Music]`, ou `[BLANK _AUDIO]`, que vem
    /// partido em duas palavras), as notas `♪` e o que não tem letra nem número. O medium escreve isso; o large-v3-turbo quase nunca. Parênteses
    /// ficam: costumam ser a segunda voz.
    static func semMarcacoes(_ palavras: [PalavraTranscrita]) -> [PalavraTranscrita] {
        var saida: [PalavraTranscrita] = [], i = 0
        while i < palavras.count {
            if palavras[i].texto.hasPrefix("["), let fim = palavras[i...].firstIndex(where: { $0.texto.contains("]") }) {
                i = fim + 1
                continue
            }
            let p = palavras[i], texto = p.texto.trimmingCharacters(in: CharacterSet(charactersIn: "♪♫"))
            if texto.contains(where: { $0.isLetter || $0.isNumber }) {
                saida.append(PalavraTranscrita(texto: texto, inicio: p.inicio, fim: p.fim, confianca: p.confianca))
            }
            i += 1
        }
        return saida
    }

    /// BCP-47 → ISO-639-1 que o Whisper usa (nil = deixa o Whisper detectar o idioma).
    static func iso639(_ bcp47: String) -> String? {
        let base = bcp47.split(separator: "-").first.map { $0.lowercased() }
        return (base?.isEmpty == false) ? base : nil
    }
}

/// Mantém o pipeline do WhisperKit (caro de carregar) em cache por modelo e devolve só o resultado `Sendable`. É `@unchecked Sendable` com um
/// lock no dicionário; a transcrição em si é serial no uso do app (um job por vez), então o WhisperKit não é usado em paralelo.
final class PoolDoWhisperKit: @unchecked Sendable {
    static let compartilhado = PoolDoWhisperKit()
    private let trava = NSLock()
    private var instancias: [String: WhisperKit] = [:]

    func transcrever(modelo: String, pasta: URL, audioPath: String, idiomaISO: String?) async throws -> [PalavraTranscrita] {
        let pipe = try await obter(modelo: modelo, pasta: pasta)
        let opcoes = DecodingOptions(task: .transcribe, language: idiomaISO, detectLanguage: idiomaISO == nil,
                                     wordTimestamps: true, chunkingStrategy: .vad)
        let resultados = try await pipe.transcribe(audioPath: audioPath, decodeOptions: opcoes)
        return TranscritorWhisper.palavras(de: resultados)
    }

    func detectarIdioma(modelo: String, pasta: URL, audioPath: String) async throws -> String {
        try await obter(modelo: modelo, pasta: pasta).detectLanguage(audioPath: audioPath).language
    }

    private func obter(modelo: String, pasta: URL) async throws -> WhisperKit {
        if let cached = trava.withLock({ instancias[modelo] }) { return cached }
        let pipe = try await WhisperKit(WhisperKitConfig(modelFolder: pasta.path, verbose: false, prewarm: false, load: true, download: false))
        trava.withLock { instancias[modelo] = pipe }
        return pipe
    }
}
