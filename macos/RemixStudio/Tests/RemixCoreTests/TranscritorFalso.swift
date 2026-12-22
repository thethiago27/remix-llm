import Foundation
@testable import RemixCore

// Feature da Letra — transcritor falso roteirizado para os testes (tarefas 6.1 e 10.2): devolve transcrições fixas por idioma, conta chamadas e
// simula indisponível, idioma ausente e erro. A 10.2 acrescenta o cancelamento nos testes do Pipeline.

final class TranscritorFalso: TranscritorDeVoz, @unchecked Sendable {
    let identificador: String
    var disponivelValor: Bool
    var aceitos: [String]
    var instalados: [String]
    /// Por idioma, a transcrição a devolver (em `transcrever` e `transcreverTrecho`). Idioma ausente no mapa devolve uma transcrição sem palavras.
    var porIdioma: [String: TranscricaoDaVoz]
    var erroAoTranscrever: (any Error)?
    /// Com valor, o transcritor é multilíngue, como o Whisper: detecta esta língua no trecho.
    var linguaDetectada: String?
    var linguasEntendidas: Set<String> = []

    func detectarIdioma(_ voz: URL, inicio: Double, duracao: Double) async throws -> String? { linguaDetectada }
    func entende(lingua: String) -> Bool { linguasEntendidas.contains(lingua) }

    private let trava = NSLock()
    private var _chamadasTranscrever = 0
    private var _chamadasTrecho = 0
    var chamadasTranscrever: Int { trava.withLock { _chamadasTranscrever } }
    var chamadasTrecho: Int { trava.withLock { _chamadasTrecho } }

    init(identificador: String = "falso", disponivel: Bool = true,
         aceitos: [String] = ["pt-BR", "en-US"], instalados: [String] = ["pt-BR", "en-US"],
         porIdioma: [String: TranscricaoDaVoz] = [:], erroAoTranscrever: (any Error)? = nil) {
        self.identificador = identificador
        self.disponivelValor = disponivel
        self.aceitos = aceitos
        self.instalados = instalados
        self.porIdioma = porIdioma
        self.erroAoTranscrever = erroAoTranscrever
    }

    func disponivel() async -> Bool { disponivelValor }

    func idiomas() async -> IdiomasDeFala { IdiomasDeFala(aceitos: aceitos, instalados: instalados) }

    func transcrever(_ voz: URL, idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws -> TranscricaoDaVoz? {
        trava.withLock { _chamadasTranscrever += 1 }
        if let erroAoTranscrever { throw erroAoTranscrever }
        guard instalados.contains(idioma) else { return nil }
        progresso(1)
        return porIdioma[idioma] ?? TranscricaoDaVoz(transcritor: identificador, idioma: idioma, palavras: [])
    }

    func transcreverTrecho(_ voz: URL, idioma: String, inicio: Double, duracao: Double) async throws -> TranscricaoDaVoz? {
        trava.withLock { _chamadasTrecho += 1 }
        if let erroAoTranscrever { throw erroAoTranscrever }
        guard instalados.contains(idioma) else { return nil }
        return porIdioma[idioma] ?? TranscricaoDaVoz(transcritor: identificador, idioma: idioma, palavras: [])
    }
}
