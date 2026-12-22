import Foundation
import Testing
@testable import RemixCore

// Feature da Letra — onda 2: linhas a partir da Transcrição (5.2, Algoritmo 1) e Escolha do Idioma (6.1).

private func pastaTemp() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "letra-al-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Beats globais a partir da `posicao` pública: compasso·4 + tempo.
private func beats(_ t: Double, _ inicios: [Double]) -> Double {
    let p = AlinhadorDaLetra.posicao(t, inicios)
    return p[0] * 4 + p[1]
}

@Suite("Letra · Linhas da Transcrição (5.2)")
struct LinhasDaTranscricaoTests {
    @Test("posicao: [compasso, tempo] de 0 a 4 por compasso, clampado no fim")
    func posicao() {
        let inicios = [0.0, 2, 4, 6, 8]   // 4 tempos por compasso de 2 s
        #expect(AlinhadorDaLetra.posicao(0, inicios) == [0, 0])
        #expect(AlinhadorDaLetra.posicao(1, inicios) == [0, 2])
        #expect(AlinhadorDaLetra.posicao(2, inicios) == [1, 0])
        #expect(AlinhadorDaLetra.posicao(5, inicios) == [2, 2])
        #expect(AlinhadorDaLetra.posicao(9, inicios) == [3, 6])   // além do fim: k clampado, tempo passa de 4
    }

    @Test("quebra por silêncio ≥ 0,45 s")
    func quebraPorPausa() {
        let inicios = [0.0, 10, 20]
        let palavras = [
            PalavraTranscrita(texto: "vai", inicio: 0.0, fim: 0.3, confianca: 0.9),
            PalavraTranscrita(texto: "embora", inicio: 0.35, fim: 0.6, confianca: 0.9),   // gap 0,05 → mesma linha
            PalavraTranscrita(texto: "agora", inicio: 1.2, fim: 1.5, confianca: 0.9),      // gap 0,6 → nova linha
        ]
        let linhas = AlinhadorDaLetra.linhasTranscritas(de: palavras, inicios: inicios)
        #expect(linhas.count == 2)
        #expect(linhas[0].map(\.texto) == ["vai", "embora"])
        #expect(linhas[1].map(\.texto) == ["agora"])
    }

    @Test("divisão por tamanho: linha > 8 tempos vira partes ≤ 8 tempos (ou de uma palavra)")
    func divisaoPorTamanho() {
        let inicios = [0.0, 1, 2, 3, 4, 5, 6]   // 4 tempos por compasso de 1 s
        // 10 palavras a cada 0,5 s, gaps de 0,2 s (< 0,45 → uma linha só), span ~4,8 s ≈ 19 tempos.
        let palavras = (0..<10).map { i in
            PalavraTranscrita(texto: "p\(i)", inicio: Double(i) * 0.5, fim: Double(i) * 0.5 + 0.3, confianca: 0.8)
        }
        let linhas = AlinhadorDaLetra.linhasTranscritas(de: palavras, inicios: inicios)
        #expect(linhas.count >= 2)
        for linha in linhas where linha.count > 1 {
            let tempos = beats(linha.last!.fim, inicios) - beats(linha.first!.inicio, inicios)
            #expect(tempos <= 8.0 + 1e-9)
        }
        // Nenhuma palavra se perde nem se repete.
        #expect(linhas.flatMap { $0 }.map(\.texto) == palavras.map(\.texto))
    }
}

@Suite("Letra · Escolha do Idioma (6.1)")
struct EscolhaDoIdiomaTests {
    private func analiseComVoz() -> Analise {
        Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: [0, 2, 4, 6, 8],
                secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 2, energia: 0.5, vocal: 0.2),
                         Secao(id: "S2", rotulo: "B", compassoInicio: 2, compassos: 2, energia: 0.8, vocal: 0.9)],
                duracao: 8)
    }
    private func vozECache() throws -> (URL, CacheDaLetra, URL) {
        let raiz = try pastaTemp()
        let voz = raiz.appending(path: "vocals.wav")
        try Data("audio".utf8).write(to: voz)
        return (voz, CacheDaLetra(pasta: raiz), raiz)
    }

    @Test("idioma fixo")
    func fixo() async throws {
        let (voz, cache, raiz) = try vozECache(); defer { try? FileManager.default.removeItem(at: raiz) }
        let t = TranscritorFalso()
        let r = try await EscolhaDoIdioma.decidir(preferencia: .fixo("es-ES"), colada: nil, transcritor: t,
                                                  voz: voz, analise: analiseComVoz(), cache: cache)
        #expect(r.idioma == "es-ES" && r.como == .fixado)
    }

    @Test("um único instalado, sem trecho de teste")
    func unico() async throws {
        let (voz, cache, raiz) = try vozECache(); defer { try? FileManager.default.removeItem(at: raiz) }
        let t = TranscritorFalso(instalados: ["pt-BR"])
        let r = try await EscolhaDoIdioma.decidir(preferencia: .automatico, colada: nil, transcritor: t,
                                                  voz: voz, analise: analiseComVoz(), cache: cache)
        #expect(r.idioma == "pt-BR" && r.como == .unico)
        #expect(t.chamadasTrecho == 0)
    }

    @Test("língua dominante da colada, com e sem Modelo instalado")
    func coladaDominante() async throws {
        let (voz, cache, raiz) = try vozECache(); defer { try? FileManager.default.removeItem(at: raiz) }
        let portugues = "Eu caminho pela rua à noite pensando no nosso amor e no coração partido que ficou para trás"
        let comModelo = TranscritorFalso(instalados: ["pt-BR", "en-US"])
        let r1 = try await EscolhaDoIdioma.decidir(preferencia: .automatico, colada: portugues, transcritor: comModelo,
                                                   voz: voz, analise: analiseComVoz(), cache: cache)
        #expect(r1.idioma == "pt-BR" && r1.como == .coladaDominante)

        let semModelo = TranscritorFalso(instalados: ["en-US"])
        let r2 = try await EscolhaDoIdioma.decidir(preferencia: .automatico, colada: portugues, transcritor: semModelo,
                                                   voz: voz, analise: analiseComVoz(), cache: cache)
        #expect(r2.idioma == nil && r2.como == .coladaDominante && r2.candidatos == ["pt"])
    }

    @Test("vários instalados: trecho de teste escolhe a maior soma de confianças e guarda a decisão")
    func trechoDeTesteEReuso() async throws {
        let (voz, cache, raiz) = try vozECache(); defer { try? FileManager.default.removeItem(at: raiz) }
        let t = TranscritorFalso(instalados: ["pt-BR", "en-US", "es-ES"], porIdioma: [
            "pt-BR": TranscricaoDaVoz(transcritor: "falso", idioma: "pt-BR", palavras: [
                PalavraTranscrita(texto: "a", inicio: 0, fim: 0.2, confianca: 0.9),
                PalavraTranscrita(texto: "b", inicio: 0.2, fim: 0.4, confianca: 0.9)]),   // soma 1,8
            "en-US": TranscricaoDaVoz(transcritor: "falso", idioma: "en-US", palavras: [
                PalavraTranscrita(texto: "a", inicio: 0, fim: 0.2, confianca: 0.3)]),      // soma 0,3
            "es-ES": TranscricaoDaVoz(transcritor: "falso", idioma: "es-ES", palavras: []),
        ])
        let r = try await EscolhaDoIdioma.decidir(preferencia: .automatico, colada: nil, transcritor: t,
                                                  voz: voz, analise: analiseComVoz(), cache: cache)
        #expect(r.idioma == "pt-BR" && r.como == .trechoDeTeste)
        #expect(t.chamadasTrecho == 3)

        // Segunda decisão reusa o cache: não transcreve o trecho de novo.
        let r2 = try await EscolhaDoIdioma.decidir(preferencia: .automatico, colada: nil, transcritor: t,
                                                   voz: voz, analise: analiseComVoz(), cache: cache)
        #expect(r2.idioma == "pt-BR" && r2.como == .trechoDeTeste)
        #expect(t.chamadasTrecho == 3)
    }

    @Test("com um transcritor multilíngue (Whisper), a língua vem da detecção e não dos três primeiros da lista",
          arguments: [("es", "es-ES"), ("ja", "ja-JP"), ("pt", "pt-BR"), ("nl", "nl")])
    func multilingue(detectada: String, esperado: String) async throws {
        let (voz, cache, raiz) = try vozECache(); defer { try? FileManager.default.removeItem(at: raiz) }
        let t = TranscritorFalso(aceitos: TranscritorWhisper.idiomasComuns, instalados: TranscritorWhisper.idiomasComuns)
        t.linguaDetectada = detectada
        let r = try await EscolhaDoIdioma.decidir(preferencia: .automatico, colada: nil, transcritor: t,
                                                  voz: voz, analise: analiseComVoz(), cache: cache)
        #expect(r.idioma == esperado && r.como == .trechoDeTeste)
        #expect(t.chamadasTrecho == 0, "nada é transcrito só para escolher o idioma")
        #expect(try cache.lerDecisaoDeIdioma(voz: voz, transcritor: t.identificador)?.idioma == esperado)
    }

    @Test("a letra colada em chinês casa com zh-CN, e uma língua fora da lista segue quando o transcritor a entende")
    func coladaForaDaLista() async throws {
        let (voz, cache, raiz) = try vozECache(); defer { try? FileManager.default.removeItem(at: raiz) }
        let t = TranscritorFalso(aceitos: TranscritorWhisper.idiomasComuns, instalados: TranscritorWhisper.idiomasComuns)
        t.linguasEntendidas = ["ru"]
        func decidir(_ colada: String) async throws -> String? {
            try await EscolhaDoIdioma.decidir(preferencia: .automatico, colada: colada, transcritor: t,
                                              voz: voz, analise: analiseComVoz(), cache: cache).idioma
        }
        #expect(try await decidir("我走在夜晚的街上想着我们的爱情和那颗破碎的心") == "zh-CN")
        #expect(try await decidir("Я иду по ночной улице и думаю о нашей любви и о разбитом сердце") == "ru")
        #expect(TranscritorWhisper(pastaBase: raiz).entende(lingua: "ru"))
    }
}
