import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 47.3 (design de 09/12/2026, Frente C1): a harmonia de meio compasso por Viterbi nos detalhes da análise (`harmonia_viterbi`). As
// primitivas `harmonia_viterbi_decodificar`, `harmonia_viterbi_transicao` e `harmonia_viterbi_tom` são as funções que os detalhes chamam.

private let C = 0, Dm = 14, Em = 16, F = 5, G = 7, Am = 21, Fsus = 6, Bb = 10, Ab = 8, semHarmonia = 24

/// O croma de uma tríade (a tônica um pouco mais forte), ou o vazio.
private func croma(_ estado: Int, ruido: Double = 0) -> [Double] {
    guard estado < 24 else { return Array(repeating: 0, count: 12) }
    var v = Array(repeating: ruido, count: 12)
    let raiz = estado % 12
    for i in [0, estado >= 12 ? 3 : 4, 7] { v[(raiz + i) % 12] = 1 }
    v[raiz] = 1.2
    return v
}

private func decodificar(_ colunas: [[Double]], baixo: [Int] = [], tonica: Int = 0, modo: String = "maior") throws -> [Int] {
    let r = try diagnosticar("harmonia_viterbi_decodificar", #"{"croma": \#(colunas), "notas_baixo": \#(baixo), "tonica": \#(tonica), "modo": "\#(modo)"}"#)
    return (r["estados"] as? [Any] ?? []).map { $0 as? Int ?? -1 }
}

private func custo(_ de: Int, _ para: Int, noMeio: Bool = false, tonica: Int = 0, modo: String = "maior") throws -> Double {
    let r = try diagnosticar("harmonia_viterbi_transicao", #"{"de": \#(de), "para": \#(para), "no_meio": \#(noMeio), "tonica": \#(tonica), "modo": "\#(modo)"}"#)
    return (r["custo"] as? Double) ?? Double(r["custo"] as? Int ?? .min)
}

private let analiseSintetica: String = {
    (try? String(contentsOf: Referencias.versionada("analise/sintetica-completa/analise.json"), encoding: .utf8)) ?? "{}"
}()

@Suite("F-HARMONIA-VITERBI: os acordes de meio compasso nos detalhes (tarefa 47.3)", .serialized)
struct HarmoniaViterbiTests {
    @Test("as transições: ficar é de graça; para o campo harmônico, -0,35; fora dele a até 2 quintas, -0,65; o resto, -1,4; no meio do compasso, -0,85 a mais; o silêncio é de graça")
    func transicoes() throws {
        #expect(try custo(C, C) == 0 && custo(C, C, noMeio: true) == 0)
        for para in [Dm, Em, F, G, Am] { #expect(try custo(C, para) == -0.35, "\(para)") }
        #expect(try custo(C, Bb) == -0.65, "Si bemol está a 2 quintas de Dó")
        #expect(try custo(C, Fsus) == -1.4, "Fá# está a 6 quintas de Dó")
        #expect(try custo(C, Ab) == -1.4, "Lá bemol está a 4 quintas de Dó")
        #expect(abs(try custo(C, G, noMeio: true) - (-1.2)) < 1e-12)
        #expect(try custo(C, semHarmonia) == 0 && custo(semHarmonia, Fsus, noMeio: true) == 0)
        // Lá menor tem o campo de Dó maior e mais a dominante maior (Mi maior)
        for para in [C, Dm, Em, F, G] { #expect(try custo(Am, para, tonica: 9, modo: "menor") == -0.35, "\(para)") }
        #expect(try custo(Am, 4, tonica: 9, modo: "menor") == -0.35, "Mi maior em Lá menor")
        #expect(try custo(C, 4) == -1.4, "Mi maior em Dó maior: fora do campo e a 4 quintas de Dó")
    }

    @Test("a progressão limpa sai como está, um acorde por compasso nas duas metades; o silêncio vira o estado sem harmonia")
    func progressaoLimpa() throws {
        let progressao = [Am, F, C, G, Am, F, C, G]
        let colunas = progressao.flatMap { [croma($0, ruido: 0.05), croma($0, ruido: 0.05)] }
        #expect(try decodificar(colunas) == progressao.flatMap { [$0, $0] })
        let comPausa = colunas.prefix(4) + [croma(semHarmonia), croma(semHarmonia)] + colunas.suffix(4)
        #expect(try decodificar(Array(comPausa)) == [Am, Am, F, F, semHarmonia, semHarmonia, C, C, G, G])
    }

    @Test("a troca no meio do compasso só com evidência forte: um meio com a tríade inteira de outro acorde troca; um meio só um pouco inclinado não")
    func trocaNoMeio() throws {
        // Dó, depois a segunda metade do compasso 2 com Sol inteiro, e Sol no compasso 3
        let forte = [croma(C), croma(C), croma(C), croma(G), croma(G), croma(G)]
        #expect(try decodificar(forte) == [C, C, C, G, G, G])
        // a segunda metade do compasso 2 é Dó com um pouco de Si e Ré (inclinada para Sol), e o compasso 3 é Dó: fica tudo Dó
        var inclinado = croma(C)
        inclinado[11] = 0.5
        inclinado[2] = 0.5
        #expect(try decodificar([croma(C), croma(C), croma(C), inclinado, croma(C), croma(C)]) == Array(repeating: C, count: 6))
    }

    @Test("o baixo desempata: Dó, Mi, Sol e Lá iguais são Dó maior com o baixo em Dó e Lá menor com ele em Lá")
    func baixoDesempata() throws {
        var ambiguo = Array(repeating: 0.0, count: 12)
        for nota in [0, 4, 7, 9] { ambiguo[nota] = 1 }
        #expect(try decodificar([ambiguo, ambiguo], baixo: [0]) == [C, C])
        #expect(try decodificar([ambiguo, ambiguo], baixo: [9]) == [Am, Am])
    }

    @Test("o tom: o da análise ou o relativo, pelos acordes de tônica, com o primeiro compasso do refrão e o último acorde pesando mais; empate fica com o da análise")
    func tomRelativo() throws {
        func tom(_ estados: [Int]) throws -> (Int, String, Double) {
            let r = try diagnosticar("harmonia_viterbi_tom", #"{"estados": \#(estados), "analise": \#(analiseSintetica)}"#)
            return (r["tonica"] as? Int ?? -1, r["modo"] as? String ?? "", (r["confianca"] as? Double) ?? Double(r["confianca"] as? Int ?? -1))
        }
        // a análise sintética está em Dó maior; as seções de mais energia (1,0) começam nos compassos 25 e 41 (metades 48, 49, 80 e 81)
        var estados = Array(repeating: G, count: 96)
        #expect(try tom(estados) == (0, "maior", 0.5), "sem nenhuma das duas tônicas, o da análise")
        estados[0] = C
        estados[1] = C
        estados[48] = Am
        estados[49] = Am
        let (tonica, modo, confianca) = try tom(estados)
        #expect(tonica == 9 && modo == "menor", "o Lá menor no primeiro compasso do refrão pesa 3 em cada metade")
        #expect(abs(confianca - 6.0 / 8.0) < 1e-12)
        // terminar em Dó (o último acorde pesa 3) com mais um Dó antes: 2 + 1 + 3 contra 6, empate, fica o da análise
        estados[94] = C
        estados[95] = C
        #expect(try tom(estados) == (0, "maior", 0.5))
    }

    @Test("na música sintética (Lá menor, Fá, Dó e Sol, um por compasso): dois acordes por compasso, os da análise v1 em quase todos, o mesmo JSON duas vezes e a análise v1 intacta")
    func musicaSintetica() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let entrada = EntradaDaAnalise(mix: mix, vocal: stems.vocals, base: stems.bass, harmonia: stems.other, bateria: stems.drums)
        let antes = try await motor.analisarJSON(entrada)
        let analise = try Analise(json: try LeitorJSON.ler(antes))
        let d = try await motor.detalharAnalise(entrada, analise: analise)
        let harmonia = try #require(d.objeto["harmonia_viterbi"]?.objeto)
        let acordes = try #require(harmonia["acordes_meio_compasso"]?.lista)
        let compassos = analise.iniciosCompasso.count - 1
        #expect(acordes.count == 2 * compassos)
        var iguais = 0
        func doDetalhe(_ valor: JSONValor) -> (tonica: Int, qualidade: String) {
            let tonica: Int = valor.objeto?["tonica"]?.comoDoublePython.map { Int($0) } ?? -2
            let qualidade: String = valor.objeto?["qualidade"]?.texto ?? "?"
            return (tonica, qualidade)
        }
        for (k, acorde) in analise.acordes.enumerated() {
            let primeira = doDetalhe(acordes[2 * k]), segunda = doDetalhe(acordes[2 * k + 1])
            let iguaisNasDuas = [primeira, segunda].allSatisfy { $0.tonica == acorde.tonica && $0.qualidade == acorde.qualidade.rawValue }
            if iguaisNasDuas { iguais += 1 }
        }
        print("F-HARMONIA-VITERBI: \(iguais) de \(compassos) compassos com o acorde da análise v1 nas duas metades; tom \(harmonia["tom"] ?? .nulo)")
        #expect(Double(iguais) >= 0.8 * Double(compassos), "\(iguais) de \(compassos)")
        let tom = try #require(harmonia["tom"]?.objeto)
        let confianca = try #require(tom["confianca"]?.comoDoublePython)
        #expect(confianca >= 0.5 && confianca <= 1)
        let tonica = tom["tonica"]?.comoDoublePython.map(Int.init), modo = tom["modo"]?.texto
        #expect((tonica == 0 && modo == "maior") || (tonica == 9 && modo == "menor"), "o tom da análise ou o relativo")
        #expect(try await motor.detalharAnalise(entrada, analise: analise).texto == d.texto, "a mesma entrada deu outro JSON")
        #expect(try await motor.analisarJSON(entrada) == antes, "a análise v1 mudou")
    }
}
