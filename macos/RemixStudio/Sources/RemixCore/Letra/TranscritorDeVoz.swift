import Foundation

// Feature da Letra (Componente 1, tarefa 2.1): o protocolo do transcritor de voz e os idiomas de fala. O `TranscritorDaApple` (2.2) e o
// `TranscritorFalso` dos testes (10.2) implementam isto; o Pipeline só conhece o protocolo.

public protocol TranscritorDeVoz: Sendable {
    /// Identificador estável para a chave de cache (ex.: "apple-speechtranscriber-v1").
    var identificador: String { get }
    /// O transcritor funciona neste Mac (framework presente e `SpeechTranscriber.isAvailable`).
    func disponivel() async -> Bool
    /// Os idiomas (BCP-47) que o transcritor aceita e os que já têm Modelo de Fala instalado.
    func idiomas() async -> IdiomasDeFala
    /// Transcreve o arquivo inteiro no idioma dado; `nil` se o idioma não está instalado. Propaga `CancellationError`.
    func transcrever(_ voz: URL, idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws -> TranscricaoDaVoz?
    /// Transcreve só um trecho `[inicio, inicio+duracao)` para a Escolha do Idioma; os tempos voltam deslocados para 0.
    func transcreverTrecho(_ voz: URL, idioma: String, inicio: Double, duracao: Double) async throws -> TranscricaoDaVoz?
    /// O idioma da voz no trecho, quando um modelo só atende a todos e sabe detectar (o Whisper): código ISO-639-1. `nil`: o transcritor não
    /// detecta, e a Escolha do Idioma transcreve o trecho em cada candidato.
    func detectarIdioma(_ voz: URL, inicio: Double, duracao: Double) async throws -> String?
    /// Se o transcritor entende a língua (ISO-639-1) mesmo fora da lista de idiomas instalados.
    func entende(lingua: String) -> Bool
    /// Baixa e instala o Modelo de Fala do idioma dado (BCP-47), reportando o progresso [0, 1]. Propaga o erro; o chamador confirma antes.
    func instalarIdioma(_ idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws
}

public extension TranscritorDeVoz {
    func detectarIdioma(_ voz: URL, inicio: Double, duracao: Double) async throws -> String? { nil }
    func entende(lingua: String) -> Bool { false }

    /// Por padrão o transcritor não sabe instalar idiomas (ex.: o TranscritorFalso dos testes); só o da Apple sobrescreve.
    func instalarIdioma(_ idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws {
        throw ErroDoTranscritor.instalacaoNaoSuportada
    }
}

public enum ErroDoTranscritor: Error, Sendable { case instalacaoNaoSuportada }

/// Os idiomas de fala aceitos e os instalados, em BCP-47, na ordem de preferência do sistema.
public struct IdiomasDeFala: Sendable, Equatable {
    public let aceitos: [String]
    public let instalados: [String]

    public init(aceitos: [String], instalados: [String]) {
        self.aceitos = aceitos
        self.instalados = instalados
    }
}
