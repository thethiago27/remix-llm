import Foundation
import PropertyBased
import RemixMotor
import Testing

// Tarefa 13.4 — Property 6: Grade.
// Para todo BPM em [40, 240], todo swing em [0, 0.4] e todo compasso c em [0, 160]:
// - amostra é não decrescente;
// - amostra(c + 1) - amostra(c) difere de 240*sr/bpm em no máximo 1 amostra;
// - passo(c, i) não depende de swing para i par, e aplica swing nas semicolcheias ímpares;
// - nos pontos de referência (Tests/Referencias/render/sintetica/*.json), os valores batem com o Python.

private func gradeAmostra(bpm: Double, sr: Int, compasso: Double, swing: Double = 0.0) throws -> Int64 {
    let r = try diagnosticar("grade_amostra", #"{"bpm": \#(bpm), "sr": \#(sr), "swing": \#(swing), "compasso": \#(compasso)}"#)
    return Int64(inteiro(r["amostra"]))
}

private func gradeAmostras(bpm: Double, sr: Int, compassos: [Double], swing: Double = 0.0) throws -> [Int64] {
    let r = try diagnosticar("grade_amostra", #"{"bpm": \#(bpm), "sr": \#(sr), "swing": \#(swing), "compassos": \#(listaJSON(compassos))}"#)
    return try #require(r["amostras"] as? [Any]).map { Int64(inteiro($0)) }
}

private func gradePasso(bpm: Double, sr: Int, swing: Double, compasso: Int, passo: Int) throws -> Int64 {
    let r = try diagnosticar("grade_passo", #"{"bpm": \#(bpm), "sr": \#(sr), "swing": \#(swing), "compasso": \#(compasso), "passo": \#(passo)}"#)
    return Int64(inteiro(r["amostra"]))
}

private func gradePassos(bpm: Double, sr: Int, swing: Double, passos: [(Int, Int)]) throws -> [Int64] {
    let pares = "[" + passos.map { "[\($0.0),\($0.1)]" }.joined(separator: ",") + "]"
    let r = try diagnosticar("grade_passo", #"{"bpm": \#(bpm), "sr": \#(sr), "swing": \#(swing), "passos": \#(pares)}"#)
    return try #require(r["amostras"] as? [Any]).map { Int64(inteiro($0)) }
}

@Suite("Grade de tempo (Property 6)")
struct GradeTests {
    @Test("paridade exata contra os marcos, secoes e fim_musical de Tests/Referencias/render/sintetica/*.json")
    func paridadeComReferenciasSinteticas() throws {
        let pasta = Referencias.versionada("render/sintetica")
        let arquivos = try FileManager.default.contentsOfDirectory(at: pasta, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        #expect(arquivos.count == 8)

        for url in arquivos {
            let raiz = try #require(lerJSONExato(url) as? [String: Any])
            let plano = try #require(raiz["plano"] as? [String: Any])
            let bpm = numero(plano["bpm"])
            let sr = inteiro(raiz["taxa"])
            let swing = plano["swing"] != nil && !(plano["swing"] is NSNull) ? numero(plano["swing"]) : 0.0
            let fimMusical = Int64(inteiro(raiz["fim_musical"]))
            let marcos = try #require(raiz["marcos"] as? [[String: Any]])
            let secoes = try #require(raiz["secoes"] as? [[String: Any]])
            #expect(marcos.count == secoes.count)

            var compassoAtual = 0
            for (marco, secao) in zip(marcos, secoes) {
                let comp = inteiro(marco["compassos"])
                let inicioEsperado = Int64(inteiro(secao["inicio_amostra"]))
                let fimEsperado = Int64(inteiro(secao["fim_amostra"]))
                let inicioSEsperado = numero(marco["inicio_s"])

                let inicioObtido = try gradeAmostra(bpm: bpm, sr: sr, compasso: Double(compassoAtual), swing: swing)
                let fimObtido = try gradeAmostra(bpm: bpm, sr: sr, compasso: Double(compassoAtual + comp), swing: swing)

                #expect(inicioObtido == inicioEsperado, "\(url.lastPathComponent)/\(marco["nome"] ?? ""): inicio_amostra")
                #expect(fimObtido == fimEsperado, "\(url.lastPathComponent)/\(marco["nome"] ?? ""): fim_amostra")
                #expect(Double(inicioObtido) / Double(sr) == inicioSEsperado, "\(url.lastPathComponent)/\(marco["nome"] ?? ""): inicio_s")
                compassoAtual += comp
            }
            let fimObtido = try gradeAmostra(bpm: bpm, sr: sr, compasso: Double(compassoAtual), swing: swing)
            #expect(fimObtido == fimMusical, "\(url.lastPathComponent): fim_musical")
        }
    }

    @Test("paridade contra os renders locais (quando disponíveis)", .enabled(if: Referencias.locaisDisponiveis))
    func paridadeComReferenciasLocais() throws {
        let nomes = try FileManager.default.contentsOfDirectory(atPath: Referencias.locais.path).sorted()
        for musica in nomes {
            let pasta = Referencias.locais.appendingPathComponent("\(musica)/render")
            guard FileManager.default.fileExists(atPath: pasta.path) else { continue }
            let arquivos = try FileManager.default.contentsOfDirectory(at: pasta, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
            for url in arquivos {
                let raiz = try #require(lerJSONExato(url) as? [String: Any])
                guard let plano = raiz["plano"] as? [String: Any],
                      let marcos = raiz["marcos"] as? [[String: Any]],
                      let secoes = raiz["secoes"] as? [[String: Any]] else { continue }
                let bpm = numero(plano["bpm"])
                let sr = inteiro(raiz["taxa"])
                var compassoAtual = 0
                for (marco, secao) in zip(marcos, secoes) {
                    let comp = inteiro(marco["compassos"])
                    let inicioObtido = try gradeAmostra(bpm: bpm, sr: sr, compasso: Double(compassoAtual))
                    #expect(inicioObtido == Int64(inteiro(secao["inicio_amostra"])), "\(musica)/\(url.lastPathComponent)")
                    #expect(Double(inicioObtido) / Double(sr) == numero(marco["inicio_s"]))
                    compassoAtual += comp
                }
                #expect(try gradeAmostra(bpm: bpm, sr: sr, compasso: Double(compassoAtual)) == Int64(inteiro(raiz["fim_musical"])))
            }
        }
    }

    @Test("arredondamento meio-para-par (FE_TONEAREST), como round() do Python")
    func arredondamentoMeioParaPar() throws {
        // bpm=160, sr=44100: 1 compasso = 66150 amostras; 1/4 = 16537.5 -> 16538 (par); 3/4 = 49612.5 -> 49612 (par, diferente de std::round!)
        #expect(try gradePasso(bpm: 160.0, sr: 44100, swing: 0.0, compasso: 0, passo: 4) == 16538)
        #expect(try gradePasso(bpm: 160.0, sr: 44100, swing: 0.0, compasso: 0, passo: 12) == 49612)
        // bpm=240, sr=128 (potência de 2): frações exatas .5 em IEEE-754 testam o desempate meio-para-par
        #expect(try gradeAmostra(bpm: 240.0, sr: 128, compasso: 0.5 / 128.0) == 0)
        #expect(try gradeAmostra(bpm: 240.0, sr: 128, compasso: 1.5 / 128.0) == 2)
        #expect(try gradeAmostra(bpm: 240.0, sr: 128, compasso: 2.5 / 128.0) == 2)
        #expect(try gradeAmostra(bpm: 240.0, sr: 128, compasso: 3.5 / 128.0) == 4)
        // Em IEEE-754, 0.015 * 240 / 240 * 100 = 1.4999999999999998 -> 1 (igual ao Python)
        #expect(try gradeAmostra(bpm: 240.0, sr: 100, compasso: 0.015) == 1)
    }

    @Test("propriedade: monotonicidade, erro de no máximo 1 amostra por compasso e swing só nas semicolcheias ímpares")
    func propriedadeGrade() async throws {
        let taxas = [22050, 44100, 48000]
        await propertyCheck(
            count: 200,
            input: Gen.double(in: 40.0...240.0),
            Gen.double(in: 0.0...0.4),
            Gen.int(in: 0..<taxas.count),
            Gen.int(in: 0...159)
        ) { bpm, swing, idxSR, compassoAmostrado in
            let sr = taxas[idxSR]
            // 1. Monotonicidade e passo por compasso em todo [0, 160]
            let compassos = (0...160).map(Double.init)
            let amostras = try gradeAmostras(bpm: bpm, sr: sr, compassos: compassos, swing: swing)
            #expect(amostras.count == 161)
            #expect(amostras[0] == 0)

            let esperadoPorCompasso = 240.0 * Double(sr) / bpm
            for c in 0..<160 {
                let delta = amostras[c + 1] - amostras[c]
                #expect(delta >= 0, "não decrescente em c=\(c)")
                #expect(abs(Double(delta) - esperadoPorCompasso) <= 1.0, "delta=\(delta) vs \(esperadoPorCompasso) em bpm=\(bpm)")
            }

            // 2. Passos 0..15 em dois compassos (0 e compassoAmostrado) com swing vs swing=0
            let pares = (0..<16).map { (compassoAmostrado, $0) }
            let comSwing = try gradePassos(bpm: bpm, sr: sr, swing: swing, passos: pares)
            let semSwing = try gradePassos(bpm: bpm, sr: sr, swing: 0.0, passos: pares)
            let fracoesComSwing = (0..<16).map { i in
                Double(compassoAmostrado) + (Double(i) + (i % 2 == 1 ? swing : 0.0)) / 16.0
            }
            let amostrasEsperadas = try gradeAmostras(bpm: bpm, sr: sr, compassos: fracoesComSwing, swing: swing)

            for i in 0..<16 {
                #expect(comSwing[i] == amostrasEsperadas[i], "fórmula exata passo(\(compassoAmostrado), \(i))")
                if i % 2 == 0 {
                    #expect(comSwing[i] == semSwing[i], "i par (\(i)) não depende de swing")
                } else {
                    #expect(comSwing[i] >= semSwing[i], "i ímpar (\(i)) atrasa com swing >= 0")
                }
                if i > 0 {
                    #expect(comSwing[i] >= comSwing[i - 1], "passos não decrescentes com swing em [0, 0.4]")
                }
            }
            #expect(comSwing[15] <= amostras[compassoAmostrado + 1])
        }
    }

    @Test("parâmetros inválidos na grade devolvem RM_ERRO_ENTRADA")
    func parametrosInvalidos() {
        for payload in [
            #"{"bpm": 0, "sr": 44100, "compasso": 0}"#,
            #"{"bpm": -120, "sr": 44100, "compasso": 0}"#,
            #"{"bpm": 120, "sr": 0, "compasso": 0}"#,
            #"{"bpm": 120, "sr": -44100, "compasso": 0}"#,
        ] {
            var erro: OpaquePointer?
            let status = rm_diagnostico_para_teste("grade_amostra", payload, &erro)
            #expect(status == Int32(RM_ERRO_ENTRADA.rawValue))
            #expect(!consumir(erro).isEmpty)
        }
    }
}
