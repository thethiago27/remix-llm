import Foundation
import RemixMotor
import Testing

// Tarefa 14.4: tocar (supersaw, pluck, piano e órgão), nota_slap, caixa_de_rolo e impacto de remixer/instrumentos.py contra
// sintese/instrumentos.npy, baixo_e_slap.npy e caixa_impacto_sirene.npy (grupo "pcg_sintese" da captura). Critérios 11.1 a 11.3.

/// Maior |obtido − esperado| entre o áudio do motor (canal a canal) e o array da captura achatado em ordem C (canais × amostras).
/// Tamanhos diferentes ou um NaN dão infinito, para o teste reprovar sem derrubar o processo (o `max()` pularia um NaN no meio).
private func maiorErroAbsoluto(_ canais: [[Float]], _ esperado: [Float]) -> Double {
    let obtido = canais.flatMap { $0 }
    guard obtido.count == esperado.count else { return .infinity }
    return zip(obtido, esperado).reduce(0.0) { maior, par in
        let erro = abs(Double(par.0) - Double(par.1))
        return erro.isNaN ? .infinity : max(maior, erro)
    }
}

/// Parâmetros da captura (durações, notas, afinações) em sintese/sintese.json.
private func metadadosDaSintese() throws -> [String: Any] {
    try #require(try lerJSONExato(Referencias.versionada("sintese/sintese.json")) as? [String: Any])
}

/// As notas de cada caso de `tocar`, guardadas pela captura em `casos` da entrada do manifesto.
private func casosDeTocar() throws -> [String: [Double]] {
    let arquivos = try #require(Referencias.manifesto()["arquivos"] as? [String: [String: Any]])
    let casos = try #require(arquivos["sintese/instrumentos.npy"]?["casos"] as? [String: [Any]])
    return casos.mapValues { $0.map(numero) }
}

@Suite("Instrumentos (instrumentos.py)")
struct InstrumentosTests {
    @Test("tocar: supersaw, pluck, piano e órgão em nota solta, tríade, tétrade, grave e agudo batem com o Python")
    func tocar() throws {
        let pacote = try PacoteNPY("sintese/instrumentos.npy")
        let n = inteiro(try metadadosDaSintese()["duracao_tocar"])
        let casos = try casosDeTocar()
        #expect(Set(casos.keys) == ["solta", "triade", "tetrade", "grave", "agudo"])
        var erros: [String: Double] = [:]
        for instrumento in ["supersaw", "pluck", "piano", "orgao"] {
            for (caso, notas) in casos {
                let nome = "\(instrumento)_\(caso)"
                let obtido = try diagnosticarAudio("sintese_tocar", #"{"instrumento": "\#(instrumento)", "notas": \#(listaJSON(notas)), "n": \#(n)}"#)
                #expect(obtido.count == 2 && obtido.allSatisfy { $0.count == n }, "\(nome) é estéreo de \(n) amostras")
                #expect(pacote.forma(nome) == [2, n], "\(nome)")
                erros[nome] = maiorErroAbsoluto(obtido, try #require(pacote.fatia(nome)))
            }
        }
        for instrumento in ["supersaw", "pluck", "piano", "orgao"] {
            let maior = erros.filter { $0.key.hasPrefix(instrumento + "_") }.values.max() ?? 0
            print("erro absoluto máximo de tocar(\"\(instrumento)\") (tarefa 14.4): \(maior)")
        }
        let tolerancia = try toleranciaDefinitiva("instrumentos")
        for (nome, erro) in erros.sorted(by: { $0.key < $1.key }) { #expect(erro <= tolerancia, "\(nome): \(erro)") }
    }

    @Test("nota_slap, notas 28 a 39, bate com o Python")
    func notaSlap() throws {
        let pacote = try PacoteNPY("sintese/baixo_e_slap.npy")
        let metadados = try metadadosDaSintese()
        let n = inteiro(metadados["duracao_baixo"])
        let notas = try #require(metadados["notas_808"] as? [Any]).map(inteiro)
        #expect(notas == Array(28...39))
        var erros: [String: Double] = [:]
        for midi in notas {
            let nome = "slap_m\(midi)"
            let obtido = try diagnosticarAudio("sintese_slap", #"{"midi": \#(midi), "n": \#(n)}"#)
            #expect(obtido.count == 1, "\(nome) é mono")
            erros[nome] = maiorErroAbsoluto(obtido, try #require(pacote.fatia(nome)))
        }
        print("erro absoluto máximo de nota_slap (tarefa 14.4): \(erros.values.max() ?? 0)")
        let tolerancia = try toleranciaDefinitiva("instrumentos")
        for (nome, erro) in erros.sorted(by: { $0.key < $1.key }) { #expect(erro <= tolerancia, "\(nome): \(erro)") }
    }

    @Test("caixa_de_rolo nas 5 afinações do render e impacto estéreo batem com o Python")
    func caixaDeRoloEImpacto() throws {
        let pacote = try PacoteNPY("sintese/caixa_impacto_sirene.npy")
        let metadados = try metadadosDaSintese()
        let afinacoes = try #require(metadados["afinacoes_do_rolo"] as? [Any]).map(numero)
        #expect(afinacoes == [0.0, 0.75, 1.5, 2.25, 3.0])  // as de Renderizador.__init__
        var erros: [String: Double] = [:]
        for afinacao in afinacoes {
            let nome = "caixa_de_rolo_\(afinacao)"  // f"caixa_de_rolo_{p}" do Python: 0.0, 0.75, 1.5, 2.25, 3.0
            let obtido = try diagnosticarAudio("sintese_caixa_de_rolo", #"{"pitch_semitons": \#(afinacao)}"#)
            #expect(obtido.count == 1 && pacote.forma(nome) == [obtido[0].count], "\(nome): mono de int(0,12 * sr) amostras")
            erros[nome] = maiorErroAbsoluto(obtido, try #require(pacote.fatia(nome)))
        }
        let n = inteiro(metadados["impacto_n"])
        let impacto = try diagnosticarAudio("sintese_impacto", #"{"n": \#(n)}"#)
        #expect(impacto.count == 2 && pacote.forma("impacto") == [2, n])
        erros["impacto"] = maiorErroAbsoluto(impacto, try #require(pacote.fatia("impacto")))
        print("erro absoluto máximo de caixa_de_rolo (tarefa 14.4): \(erros.filter { $0.key != "impacto" }.values.max() ?? 0)")
        print("erro absoluto máximo de impacto (tarefa 14.4): \(erros["impacto"] ?? 0)")
        let tolerancia = try toleranciaDefinitiva("instrumentos")
        for (nome, erro) in erros.sorted(by: { $0.key < $1.key }) { #expect(erro <= tolerancia, "\(nome): \(erro)") }
    }

    @Test("sem notas ou com n <= 0 o resultado é silêncio do tamanho do Python, e instrumento desconhecido é erro de entrada")
    func entradasDegeneradas() throws {
        let semNotas = try diagnosticarAudio("sintese_tocar", #"{"instrumento": "piano", "notas": [], "n": 100}"#)
        #expect(semNotas.count == 2 && semNotas.allSatisfy { $0.count == 100 && $0.allSatisfy { $0 == 0 } })
        for n in [0, -5] {
            let vazio = try diagnosticarAudio("sintese_tocar", #"{"instrumento": "pluck", "notas": [60], "n": \#(n)}"#)
            #expect(vazio.count == 2 && vazio.allSatisfy(\.isEmpty), "n = \(n)")
        }
        // Como no Python, o instrumento só é procurado quando há o que tocar.
        #expect(try diagnosticarAudio("sintese_tocar", #"{"instrumento": "flauta", "notas": [], "n": 10}"#).count == 2)
        let erro = #expect(throws: ErroDeDiagnostico.self) {
            try diagnosticarAudio("sintese_tocar", #"{"instrumento": "flauta", "notas": [60], "n": 10}"#)
        }
        #expect(erro?.status == RM_ERRO_ENTRADA)
        #expect(erro?.mensagem.contains("'flauta'") == true)
        #expect(try diagnosticarAudio("sintese_slap", #"{"midi": 36, "n": 0}"#) == [[]])
        let impactoVazio = try diagnosticarAudio("sintese_impacto", #"{"n": -1}"#)
        #expect(impactoVazio.count == 2 && impactoVazio.allSatisfy(\.isEmpty))
    }
}
