import AVFoundation
import Foundation
import Testing
@testable import RemixCore

// Feature da Letra (tarefa 12.1): a Suíte de Avaliação da Letra, atrás de variáveis de ambiente (pula sem elas, para não pesar no CI nem depender
// do Speech). `REMIX_TESTE_FALA=1` sintetiza uma frase conhecida (AVSpeechSynthesizer), transcreve e confere WER ≤ 0,5. `REMIX_TESTE_LETRA=1` com
// `REMIX_LETRA_PASTA` (uma pasta com vocals.wav e letra.txt) imprime WER, Fração Ancorada e tempo. O WER é sobre a Normalização da Letra.

@Suite("Letra · Avaliação (12.1)")
struct LetraAvaliacaoTests {
    /// WER = distância de edição por palavra normalizada / nº de palavras da referência.
    static func wer(referencia: String, hipotese: String) -> Double {
        let ref = NormalizacaoDaLetra.tokens(referencia)
        let hip = NormalizacaoDaLetra.tokens(hipotese)
        guard !ref.isEmpty else { return hip.isEmpty ? 0 : 1 }
        return Double(NormalizacaoDaLetra.distanciaDeEdicao(ref, hip)) / Double(ref.count)
    }

    /// Sintetiza `frase` num arquivo WAV mono com o AVSpeechSynthesizer e devolve a URL.
    static func sintetizar(_ frase: String, idioma: String, em destino: URL) async throws {
        let sintetizador = AVSpeechSynthesizer()
        let fala = AVSpeechUtterance(string: frase)
        fala.voice = AVSpeechSynthesisVoice(language: idioma)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            var arquivo: AVAudioFile?
            var erro: (any Error)?
            sintetizador.write(fala) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {                       // buffer vazio = fim
                    cont.resume(with: erro.map { .failure($0) } ?? .success(()))
                    return
                }
                do {
                    if arquivo == nil {
                        arquivo = try AVAudioFile(forWriting: destino, settings: pcm.format.settings)
                    }
                    try arquivo?.write(from: pcm)
                } catch { erro = error }
            }
        }
    }

    @Test("WER da fala sintetizada ≤ 0,5 (REMIX_TESTE_FALA=1)")
    func werDaFalaSintetizada() async throws {
        guard ProcessInfo.processInfo.environment["REMIX_TESTE_FALA"] == "1" else { return }   // pula sem a variável
        let transcritor = TranscritorDaApple()
        guard await transcritor.disponivel() else { Issue.record("transcritor de voz indisponível no host"); return }
        let frase = "o rato roeu a roupa do rei de roma"
        let destino = FileManager.default.temporaryDirectory.appendingPathComponent("fala-\(UUID().uuidString).wav")
        try await Self.sintetizar(frase, idioma: "pt-BR", em: destino)
        defer { try? FileManager.default.removeItem(at: destino) }
        let transcricao = try await transcritor.transcrever(destino, idioma: "pt-BR", progresso: { _ in })
        let hipotese = transcricao?.palavras.map(\.texto).joined(separator: " ") ?? ""
        let w = Self.wer(referencia: frase, hipotese: hipotese)
        print("WER da fala sintetizada: \(String(format: "%.2f", w)) — transcrito: \"\(hipotese)\"")
        #expect(w <= 0.5)
    }

    @Test("WER, Fração Ancorada e tempo de uma letra real (REMIX_TESTE_LETRA=1)")
    func werComLetraReal() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["REMIX_TESTE_LETRA"] == "1", let pasta = env["REMIX_LETRA_PASTA"] else { return }   // pula sem as variáveis
        let dir = URL(fileURLWithPath: pasta, isDirectory: true)
        let voz = dir.appendingPathComponent("vocals.wav")
        let letraReferencia = try String(contentsOf: dir.appendingPathComponent("letra.txt"), encoding: .utf8)
        let idioma = env["REMIX_LETRA_IDIOMA"] ?? "pt-BR"
        let transcritor = TranscritorDaApple()
        guard await transcritor.disponivel() else { Issue.record("transcritor de voz indisponível no host"); return }

        let inicio = ContinuousClock.now
        let transcricao = try await transcritor.transcrever(voz, idioma: idioma, progresso: { _ in })
        let tempo = inicio.duration(to: .now)
        let hipotese = transcricao?.palavras.map(\.texto).joined(separator: " ") ?? ""
        let w = Self.wer(referencia: letraReferencia, hipotese: hipotese)

        // Fração Ancorada: alinha a colada com a Transcrição numa grade trivial que cobre a duração transcrita.
        let fim = transcricao?.palavras.map(\.fim).max() ?? 16
        let inicios = stride(from: 0.0, through: max(fim, 2), by: 2).map { $0 }
        let analise = Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: inicios,
                              secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: max(inicios.count - 1, 1), energia: 0.5, vocal: 1)],
                              duracao: fim)
        let letra = AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: analise, colada: LetraColada.ler(letraReferencia),
                                             idioma: idioma, como: .fixado, transcritor: transcritor.identificador)
        print("Avaliação da letra real — WER: \(String(format: "%.2f", w)), "
              + "Fração Ancorada: \(letra.fracaoAncorada.map { String(format: "%.2f", $0) } ?? "—"), "
              + "tempo: \(String(format: "%.1f", Double(tempo.components.seconds))) s, palavras: \(letra.numeroDePalavras)")
    }

    @Test("o Whisper instalado detecta a língua de cada voz (REMIX_IDIOMAS_REAIS=\"pt=/caminho/vocals.wav;es=...\")")
    func deteccaoDeIdiomaReal() async throws {
        guard let pedido = ProcessInfo.processInfo.environment["REMIX_IDIOMAS_REAIS"] else { return }   // pula sem a variável
        let transcritor = TranscritorWhisper(pastaBase: GerenciadorDeCaches().pastaDoWhisper)
        guard await transcritor.disponivel() else { Issue.record("o modelo Whisper não está instalado"); return }
        for item in pedido.split(separator: ";") {
            let partes = item.split(separator: "=", maxSplits: 1).map(String.init)
            let voz = URL(fileURLWithPath: partes[1])
            let comeco = ContinuousClock.now
            let lingua = try await transcritor.detectarIdioma(voz, inicio: 0, duracao: EscolhaDoIdioma.duracaoDoTrechoS)
            print("idioma de \(voz.deletingLastPathComponent().lastPathComponent): \(lingua ?? "—"), esperado \(partes[0]), em \(comeco.duration(to: .now))")
            #expect(lingua == partes[0])
        }
    }
}
