import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Feature da Letra — onda 0: modelos da Transcrição (1.1), Normalização (1.2) e a Chave da Letra nos Ajustes (9.1).
// Onda 1: ExtratorDePalavras (1.3, Property 1).

@Suite("Letra · Transcrição (1.1)")
struct TranscricaoDaVozTests {
    @Test("json ↔ init(json:) ida e volta pelo LeitorJSON/EscritorJSON")
    func idaEVolta() throws {
        let original = TranscricaoDaVoz(transcritor: "apple-speechtranscriber-v1", idioma: "pt-BR", palavras: [
            PalavraTranscrita(texto: "vai", inicio: 1.0, fim: 1.4, confianca: 0.9),
            PalavraTranscrita(texto: "embora", inicio: 1.4, fim: 2.0, confianca: nil),
        ])
        let texto = EscritorJSON.escrever(original.json, indentacao: nil)
        let relido = TranscricaoDaVoz(json: try LeitorJSON.ler(texto))
        #expect(relido == original)
    }

    @Test("palavra sem confiança vira confianca nil e tolera o array de 3 campos")
    func confiancaAusente() throws {
        let json = try LeitorJSON.ler(#"["vai", 0.0, 0.5]"#)
        let palavra = PalavraTranscrita(json: json)
        #expect(palavra == PalavraTranscrita(texto: "vai", inicio: 0.0, fim: 0.5, confianca: nil))
    }

    @Test("Codable sintetizado também faz ida e volta")
    func codable() throws {
        let original = TranscricaoDaVoz(transcritor: "t", idioma: "en-US", palavras: [
            PalavraTranscrita(texto: "go", inicio: 0, fim: 0.2, confianca: 0.5),
        ])
        let dados = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(TranscricaoDaVoz.self, from: dados) == original)
    }

    @Test("JSON malformado ou incompleto vira nil")
    func invalido() throws {
        #expect(PalavraTranscrita(json: try LeitorJSON.ler(#"["so", "dois"]"#)) == nil)
        #expect(TranscricaoDaVoz(json: try LeitorJSON.ler(#"{"idioma": "pt-BR"}"#)) == nil)
    }
}

@Suite("Letra · ExtratorDePalavras (1.3)")
struct ExtratorDePalavrasTests {
    @Test("exemplo: run de uma palavra, run multi-palavra repartida e run sem tempo interpolada")
    func exemplo() {
        let runs = [
            ExtratorDePalavras.RunDeFala(texto: "vai", inicio: 0.0, fim: 1.0, confianca: 0.9),
            ExtratorDePalavras.RunDeFala(texto: "embora agora", inicio: 1.0, fim: 3.0, confianca: 0.8),
            ExtratorDePalavras.RunDeFala(texto: "ei", inicio: nil, fim: nil, confianca: nil),
            ExtratorDePalavras.RunDeFala(texto: "fim", inicio: 4.0, fim: 5.0, confianca: 0.7),
        ]
        let palavras = ExtratorDePalavras.palavras(deRuns: runs, intervalo: (0, 5))
        #expect(palavras.map(\.texto) == ["vai", "embora", "agora", "ei", "fim"])
        // "embora" (6) e "agora" (5) repartem [1,3] por caracteres.
        #expect(abs(palavras[1].inicio - 1.0) < 1e-9)
        #expect(abs(palavras[2].fim - 3.0) < 1e-9)
        // "ei" sem tempo cai entre o fim de "agora" (3.0) e o início de "fim" (4.0).
        #expect(palavras[3].inicio >= 3.0 - 1e-9 && palavras[3].fim <= 4.0 + 1e-9)
    }

    @Test("Property 1: sem texto vazio, ordenadas por início, fim ≥ início, e a soma das durações cabe no intervalo da run")
    func property1() async {
        let vocab = ["vai", "embora", "ei", "agora", "ola", "amor"]
        await propertyCheck(count: 80, input: Gen.int(in: 1...5), Gen.uint64(in: 0...5_000_000)) { numRuns, semente in
            var estado = semente &* 2_862_933_555_777_941_757 &+ 3_037_000_493
            func proximo() -> UInt64 { estado = estado &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return estado >> 11 }

            var runs: [ExtratorDePalavras.RunDeFala] = []
            var contagens: [Int] = []
            var duracoes: [Double] = []
            var t = 0.0
            for _ in 0..<numRuns {
                let nw = 1 + Int(proximo() % 4)
                let texto = (0..<nw).map { _ in vocab[Int(proximo() % UInt64(vocab.count))] }.joined(separator: " ")
                let dur = 0.3 + Double(proximo() % 25) / 10.0
                runs.append(.init(texto: texto, inicio: t, fim: t + dur, confianca: Double(proximo() % 100) / 100.0))
                contagens.append(nw); duracoes.append(dur)
                t += dur + 0.3
            }

            let palavras = ExtratorDePalavras.palavras(deRuns: runs, intervalo: (0, t))
            #expect(palavras.count == contagens.reduce(0, +))
            #expect(palavras.allSatisfy { !$0.texto.isEmpty })
            #expect(palavras.allSatisfy { $0.fim >= $0.inicio - 1e-9 })
            for k in 1..<max(palavras.count, 1) where k < palavras.count {
                #expect(palavras[k].inicio >= palavras[k - 1].inicio - 1e-9)
            }
            var idx = 0
            for (r, k) in contagens.enumerated() {
                let soma = (idx..<idx + k).reduce(0.0) { $0 + (palavras[$1].fim - palavras[$1].inicio) }
                #expect(abs(soma - duracoes[r]) < 1e-6, "run \(r): soma \(soma) vs intervalo \(duracoes[r])")
                idx += k
            }
        }
    }
}

@Suite("Letra · Normalização (1.2)")
struct NormalizacaoDaLetraTests {
    @Test("minúsculas, sem acento e sem pontuação, um espaço só")
    func normaliza() {
        #expect(NormalizacaoDaLetra.normalizar("Olá, Mundo!!!") == "ola mundo")
        #expect(NormalizacaoDaLetra.normalizar("  Coração   partido  ") == "coracao partido")
        #expect(NormalizacaoDaLetra.tokens("Vai, vai, VAI") == ["vai", "vai", "vai"])
    }

    @Test("Similaridade de Palavras: 1,0, 0,0 e intermediária")
    func similaridade() {
        #expect(NormalizacaoDaLetra.similaridade("vai embora", "Vai, embora!") == 1.0)
        #expect(NormalizacaoDaLetra.similaridade("abc def", "xyz uvw") == 0.0)
        let meio = NormalizacaoDaLetra.similaridade(["a", "b", "c", "d"], ["a", "b", "x", "y"])
        #expect(abs(meio - 0.5) < 1e-9)
        #expect(NormalizacaoDaLetra.similaridade([], []) == 1.0)
    }
}

@Suite("Letra · Chave da Letra nos Ajustes (9.1)")
struct ChaveDaLetraNosAjustesTests {
    @Test("nasce ligada e um JSON sem a chave abre ligado")
    func padraoLigado() throws {
        #expect(AjustesDaQualidade().letraParaOPlanejador == true)
        let semChave = try JSONDecoder().decode(AjustesDaQualidade.self, from: Data("{}".utf8))
        #expect(semChave.letraParaOPlanejador == true)
        let desligada = try JSONDecoder().decode(AjustesDaQualidade.self, from: Data(#"{"letra_para_o_planejador": false}"#.utf8))
        #expect(desligada.letraParaOPlanejador == false)
    }

    @Test("aplicar copia a Chave da Letra nas opções do job")
    func copiaNasOpcoes() {
        var ajustes = AjustesDaQualidade()
        ajustes.letraParaOPlanejador = false
        var opcoes = OpcoesDoJob()
        ajustes.aplicar(em: &opcoes)
        #expect(opcoes.letraParaOPlanejador == false)
    }

    @Test("textos de privacidade mencionam a letra e mantêm as palavras fixadas")
    func textosDePrivacidade() {
        #expect(AjustesDaQualidade.avisoDaLetra.contains("letra") && AjustesDaQualidade.avisoDaLetra.contains("Mac"))
        #expect(AjustesDaQualidade.avisoDoClaude.contains("Anthropic") && AjustesDaQualidade.avisoDoClaude.contains("cota"))
        #expect(AjustesDaQualidade.avisoDoClaude.contains("letra"))
    }
}
