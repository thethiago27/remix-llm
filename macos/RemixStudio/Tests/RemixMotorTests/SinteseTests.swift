import CryptoKit
import Foundation
import Testing

// Tarefa 6.9: kits house e funk, nota_808, nota_de_baixo, sirene e ruido_branco contra sintese/*.npy (grupo "pcg_sintese" da captura).

private func erroAbsolutoMaximo(_ obtido: [Float], _ esperado: [Float]) -> Double {
    precondition(obtido.count == esperado.count, "tamanhos diferentes: \(obtido.count) e \(esperado.count)")
    return zip(obtido, esperado).map { abs(Double($0) - Double($1)) }.max() ?? 0
}

@Suite("Síntese (sintese.py)")
struct SinteseTests {
    @Test("kits house e funk batem com o Python (erro absoluto máximo)")
    func kits() throws {
        let pacote = try PacoteNPY("sintese/kits.npy")
        let tolerancia = try toleranciaDefinitiva("sintese")
        var maior = 0.0
        for estilo in ["house", "funk"] {
            for som in ["kick", "clap", "hat", "perc"] {
                let obtido = try diagnosticarAudio("sintese_kit", #"{"estilo": "\#(estilo)", "som": "\#(som)"}"#)
                #expect(obtido.count == 1, "\(estilo)_\(som) é mono")
                let esperado = try #require(pacote.fatia("\(estilo)_\(som)"))
                let erro = erroAbsolutoMaximo(obtido[0], esperado)
                maior = max(maior, erro)
                #expect(erro <= tolerancia, "\(estilo)_\(som): \(erro)")
            }
        }
        print("erro absoluto máximo dos kits (tarefa 6.9): \(maior)")
    }

    @Test("nota_808 (longa e seca), notas 28 a 39 em três durações, bate com o Python")
    func nota808() throws {
        let tolerancia = try toleranciaDefinitiva("sintese")
        var maior = 0.0
        for (arquivo, seco) in [("sintese/nota_808_longa.npy", false), ("sintese/nota_808_seca.npy", true)] {
            let pacote = try PacoteNPY(arquivo)
            #expect(pacote.indice.count == 36)
            for item in pacote.indice {
                let partes = item.nome.dropFirst().split(separator: "_n")  // "m28_n1764"
                let obtido = try diagnosticarAudio("sintese_808", #"{"midi": \#(partes[0]), "n": \#(partes[1]), "seco": \#(seco)}"#)
                let erro = erroAbsolutoMaximo(obtido[0], Array(pacote.dados[item.inicio..<(item.inicio + item.amostras)]))
                maior = max(maior, erro)
                #expect(erro <= tolerancia, "\(arquivo) \(item.nome): \(erro)")
            }
        }
        print("erro absoluto máximo do 808 (tarefa 6.9): \(maior)")
    }

    @Test("nota_de_baixo (notas 28 a 39) e sirene (a 118 e a 124 BPM) batem com o Python")
    func baixoESirene() throws {
        let tolerancia = try toleranciaDefinitiva("sintese")
        let baixos = try PacoteNPY("sintese/baixo_e_slap.npy")
        for midi in 28...39 {
            let obtido = try diagnosticarAudio("sintese_baixo", #"{"midi": \#(midi), "n": 6615}"#)
            let erro = erroAbsolutoMaximo(obtido[0], try #require(baixos.fatia("m\(midi)")))
            #expect(erro <= tolerancia, "nota_de_baixo \(midi): \(erro)")
        }
        let efeitos = try PacoteNPY("sintese/caixa_impacto_sirene.npy")
        for (nome, bpm) in [("sirene_118", 118.0), ("sirene_124", 124.0)] {
            let obtido = try diagnosticarAudio("sintese_sirene", #"{"n": 22050, "tempo_s": \#(60 / bpm)}"#)
            let erro = erroAbsolutoMaximo(obtido[0], try #require(efeitos.fatia(nome)))
            #expect(erro <= tolerancia, "\(nome): \(erro)")
        }
    }

    @Test("ruido_branco(4096, 7) em float32 é o do NumPy (hash do array) e entradas vazias dão áudio vazio")
    func ruidoBranco() throws {
        let obtido = try diagnosticarAudio("sintese_ruido_branco", #"{"n": 4096, "semente": 7}"#)[0]
        let pcg = try JSONSerialization.jsonObject(with: Data(contentsOf: Referencias.versionada("pcg64/pcg64.json"))) as! [String: Any]
        var dados = Data("<f4(4096,)".utf8)  // o `sha256_array` da captura prefixa dtype e forma: "<f4" + "(4096,)"
        obtido.withUnsafeBytes { dados.append(contentsOf: $0) }
        let hash = SHA256.hash(data: dados).map { String(format: "%02x", $0) }.joined()
        #expect(hash == pcg["ruido_branco_semente_7_float32_sha256"] as? String)
        #expect(try diagnosticarAudio("sintese_808", #"{"midi": 36, "n": 0}"#)[0].isEmpty)
        #expect(try diagnosticarAudio("sintese_baixo", #"{"midi": 36, "n": 0}"#)[0].isEmpty)
        #expect(try diagnosticarAudio("sintese_sirene", #"{"n": 0, "tempo_s": 0.5}"#)[0].isEmpty)
    }
}
