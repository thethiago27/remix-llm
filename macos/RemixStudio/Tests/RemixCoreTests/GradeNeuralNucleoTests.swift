import Foundation
import Testing
@testable import RemixCore

// Tarefa 47.8 (design de 09/12/2026, Frente C2): o lado do núcleo da grade neural. O log-mel do Beat This! (conferido contra o torchaudio), a
// votação do tempo 1 e o encaixe nos downbeats (com logits sintéticos), as janelas de 30 s com 5 s de sobreposição e o modelo rodando pelo
// CoreML (um modelo sintético de 16 KB com o contrato do Beat This! convertido, em Tests/Referencias/grade-neural).

/// Uma análise de `n` compassos de 2 s (120 bpm) que começa em 0,5 s.
private func analise(compassos n: Int) throws -> Analise {
    try Analise(json: [
        "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"], "inicios_compasso": .lista((0...n).map { .real(0.5 + Double($0) * 2) }),
        "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.5, "vocal": 0.5]],
        "duracao": .real(0.5 + Double(n) * 2), "notas_baixo": .lista((0..<n).map { _ in 0 }), "acordes": .lista((0..<n).map { _ in .lista([0, "maior"]) }),
    ])
}

/// Logits de -6 com um pico de 4 (e 1 nos dois vizinhos) em cada tempo pedido.
private func logits(quadros: Int, picosEm tempos: [Double]) -> [Float] {
    var l = [Float](repeating: -6, count: quadros)
    for t in tempos {
        let q = Int((t * 50).rounded())
        guard q >= 0 && q < quadros else { continue }
        l[q] = 4
        if q > 0 { l[q - 1] = max(l[q - 1], 1) }
        if q + 1 < quadros { l[q + 1] = max(l[q + 1], 1) }
    }
    return l
}

/// Um modelo de mentira: o logit de beat é a banda 0 do quadro e o de downbeat, a banda 1; `porJanela` soma o número da janela aos dois.
private final class ModeloDeMentira: ModeloDeGrade, @unchecked Sendable {
    let identificador = "mentira"
    var janelas = 0
    let porJanela: Bool
    init(porJanela: Bool = false) { self.porJanela = porJanela }
    func logits(janela: [Float]) throws -> (beat: [Float], downbeat: [Float]) {
        defer { janelas += 1 }
        let extra = porJanela ? Float(janelas) : 0
        let q = AnalisadorDeGrade.quadrosPorJanela
        return ((0..<q).map { janela[$0 * 128] + extra }, (0..<q).map { janela[$0 * 128 + 1] + extra })
    }
}

/// O sinal do teste do log-mel, o mesmo do script `tools/conversao-coreml/referencia_logmel.py`.
private func sinalDaReferencia() -> [Float] {
    (0..<22_050).map { n in
        let t = Double(n) / 22_050
        var x = 0.5 * sin(2 * .pi * 220 * t) + 0.25 * sin(2 * .pi * 1760 * t + 0.3)
        let fase = n % 5512
        if fase < 110 { x += 0.8 * exp(-Double(fase) / 20) * sin(2 * .pi * 3000 * Double(fase) / 22_050) }
        return Float(x)
    }
}

@Suite("A grade neural no núcleo (tarefa 47.8)")
struct GradeNeuralNucleoTests {
    @Test("o log-mel é o do LogMelSpect do Beat This! no torchaudio: 51 quadros de 128 bandas para 1 s, a até 0,002 de cada valor")
    func logMel() throws {
        let referencia = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Referencias.versionada("grade-neural/logmel.json"))) as? [String: Any])
        let quadros = try #require(referencia["quadros"] as? [[Double]])
        let calculado = LogMelDoBeatThis.calcular(sinalDaReferencia())
        #expect(LogMelDoBeatThis.quadros(amostras: 22_050) == 51 && quadros.count == 51 && calculado.count == 51 * 128)
        var maiorErro = 0.0
        for (q, linha) in quadros.enumerated() {
            for (b, valor) in linha.enumerated() { maiorErro = max(maiorErro, abs(Double(calculado[q * 128 + b]) - valor)) }
        }
        #expect(maiorErro < 0.002, "maior diferença: \(maiorErro)")
        #expect(quadros.flatMap { $0 }.max() ?? 0 > 1, "a referência tem energia")
    }

    @Test("a votação: o tempo 1 um tempo depois do da análise dá deslocamento 1 com confiança alta; os quatro tempos iguais empatam em 0 com 0,25; sem logit, (0, 0)")
    func votacao() throws {
        let a = try analise(compassos: 16)
        let quadros = Int(a.duracao * 50) + 1
        let downbeats = (0..<16).map { 0.5 + Double($0) * 2 + 0.5 + 0.04 }
        let (d, c) = AlinhamentoDaGradeNeural.votacao(iniciosDaAnalise: a.iniciosCompasso, downbeat: logits(quadros: quadros, picosEm: downbeats))
        #expect(d == 1 && c > 0.9, "\(d) \(c)")
        let todos = (0..<64).map { 0.5 + Double($0) * 0.5 }
        let (dIgual, cIgual) = AlinhamentoDaGradeNeural.votacao(iniciosDaAnalise: a.iniciosCompasso, downbeat: logits(quadros: quadros, picosEm: todos))
        #expect(dIgual == 0 && abs(cIgual - 0.25) < 1e-9, "\(dIgual) \(cIgual)")
        #expect(AlinhamentoDaGradeNeural.votacao(iniciosDaAnalise: a.iniciosCompasso, downbeat: []) == (0, 0))
    }

    @Test("o alinhamento: cada início anda um tempo e encaixa no downbeat a 40 ms; o último fica no fim da música; o bpm sai dos beats; a contagem não muda")
    func alinhamento() throws {
        let a = try analise(compassos: 16)
        let quadros = Int(a.duracao * 50) + 1
        let downbeats = (0..<16).map { 0.5 + Double($0) * 2 + 0.5 + 0.04 }
        let beats = (0..<64).map { 0.5 + Double($0) * 0.5 }
        let g = try #require(AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise: a.iniciosCompasso, duracao: a.duracao,
                                                               beat: logits(quadros: quadros, picosEm: beats),
                                                               downbeat: logits(quadros: quadros, picosEm: downbeats), modelo: "teste"))
        #expect(g.iniciosCompasso.count == a.iniciosCompasso.count && g.deslocamentoTempos == 1 && g.modelo == "teste")
        for k in 0..<16 { #expect(abs(g.iniciosCompasso[k] - downbeats[k]) < 1e-9, "compasso \(k): \(g.iniciosCompasso[k])") }
        #expect(g.iniciosCompasso[16] == a.duracao)
        #expect(abs(g.bpm - 120) < 1e-9, "\(g.bpm)")
        // downbeat só nos compassos pares: a votação continua no 1, e o início dos ímpares, sem pico perto, só anda o tempo
        let pares = downbeats.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        let semEncaixe = try #require(AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise: a.iniciosCompasso, duracao: a.duracao,
                                                                        beat: logits(quadros: quadros, picosEm: beats),
                                                                        downbeat: logits(quadros: quadros, picosEm: pares), modelo: "teste"))
        #expect(semEncaixe.deslocamentoTempos == 1)
        for k in 0..<16 {
            let esperado = k % 2 == 0 ? downbeats[k] : a.iniciosCompasso[k] + 0.5
            #expect(abs(semEncaixe.iniciosCompasso[k] - esperado) < 1e-9, "compasso \(k): \(semEncaixe.iniciosCompasso[k])")
        }
        #expect(GradeNeural(json: g.json) == g, "o JSON volta igual")
        #expect(AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise: [0.5], duracao: 1, beat: [0], downbeat: [0], modelo: "x") == nil)
    }

    @Test("a confiança conta os downbeats fora da grade: com poucos no tempo 1 e o resto entre os tempos, ela cai, e a grade fica com a da análise")
    func downbeatsForaDaGrade() throws {
        let a = try analise(compassos: 16)
        // 3 no tempo 1; os outros 13 a 120 ou 250 ms dele, fora de qualquer tempo e sem um desvio comum
        let desvios: [Double] = [0, 0.25, 0.12, 0.25, 0.12, 0.25, 0, 0.25, 0.12, 0.25, 0.12, 0.25, 0, 0.25, 0.12, 0.25]
        let downbeats = desvios.enumerated().map { a.iniciosCompasso[$0.offset] + $0.element }
        let quadros = Int(a.duracao * 50) + 1, d = logits(quadros: quadros, picosEm: downbeats)
        let (deslocamento, confianca) = AlinhamentoDaGradeNeural.votacao(iniciosDaAnalise: a.iniciosCompasso, downbeat: d)
        #expect(deslocamento == 0 && confianca < 0.3, "\(deslocamento) \(confianca)")
        let g = try #require(AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise: a.iniciosCompasso, duracao: a.duracao, beat: d, downbeat: d, modelo: "teste"))
        #expect(g.confiancaDownbeat < AlinhamentoDaGradeNeural.confiancaMinima && g.iniciosCompasso == a.iniciosCompasso)
        // antes do primeiro compasso da análise não há grade para discordar
        let introducao = logits(quadros: quadros, picosEm: [0.1, 0.3] + (0..<16).map { 0.5 + Double($0) * 2 })
        #expect(AlinhamentoDaGradeNeural.votacao(iniciosDaAnalise: a.iniciosCompasso, downbeat: introducao).confianca > 0.95)
    }

    @Test("sem apoio não há voto: com menos de dois downbeats no tempo mais votado, a votação dá (0, 0), por mais que o ruído prefira um tempo")
    func votoSemApoio() throws {
        let a = try analise(compassos: 16), quadros = Int(a.duracao * 50) + 1
        var ruido = [Float](repeating: -12, count: quadros)
        for k in 0..<16 { ruido[Int((1.5 + Double(k) * 2) * 50)] = -5 }  // o tempo 3, sempre longe do limiar
        #expect(AlinhamentoDaGradeNeural.votacao(iniciosDaAnalise: a.iniciosCompasso, downbeat: ruido) == (0, 0))
        ruido[75] = 4  // um downbeat só ainda não basta
        #expect(AlinhamentoDaGradeNeural.votacao(iniciosDaAnalise: a.iniciosCompasso, downbeat: ruido) == (0, 0))
        ruido[175] = 4
        let doisNoTempo3 = AlinhamentoDaGradeNeural.votacao(iniciosDaAnalise: a.iniciosCompasso, downbeat: ruido)
        #expect(doisNoTempo3.deslocamento == 2 && doisNoTempo3.confianca > 0.95, "\(doisNoTempo3)")
    }

    @Test("a grade inteira fora do lugar: com os downbeats a um desvio constante, para a frente ou para trás e em qualquer tempo, todos os inícios andam")
    func desvioConstante() throws {
        let a = try analise(compassos: 20), quadros = Int(a.duracao * 50) + 1
        for (desvio, tempos) in [(0.11, 0), (-0.15, 2), (0.2, 3)] {
            // o desvio cresce 20 ms até o fim, o modelo não marca três compassos e erra dois
            let total = Double(tempos) * 0.5 + desvio
            let certos = (0..<20).map { a.iniciosCompasso[$0] + total + 0.001 * Double($0) }
            let ouvidos = certos.enumerated().filter { ![4, 9, 14].contains($0.offset) }.map { [6, 12].contains($0.offset) ? $0.element + 0.74 : $0.element }
            let d = logits(quadros: quadros, picosEm: ouvidos)
            let g = try #require(AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise: a.iniciosCompasso, duracao: a.duracao, beat: d, downbeat: d, modelo: "teste"))
            #expect(g.deslocamentoTempos == tempos && g.confiancaDownbeat > 0.8, "\(desvio): \(g.deslocamentoTempos) \(g.confiancaDownbeat)")
            #expect(g.iniciosCompasso.count == a.iniciosCompasso.count)
            for k in 0..<20 { #expect(abs(g.iniciosCompasso[k] - certos[k]) < 0.022, "\(desvio), compasso \(k): \(g.iniciosCompasso[k]) e \(certos[k])") }
        }
    }

    @Test("as janelas do split_predict_aggregate do beat_this: começos em −6 avançando 1488, a última terminando 6 quadros depois do fim, bordas de 6 descartadas, a janela anterior valendo na sobreposição; o cancelamento para antes da janela")
    func janelas() throws {
        #expect(AnalisadorDeGrade.iniciosDasJanelas(quadros: 3000) == [-6, 1482, 1506])
        #expect(AnalisadorDeGrade.iniciosDasJanelas(quadros: 7172) == [-6, 1482, 2970, 4458, 5678])
        #expect(AnalisadorDeGrade.iniciosDasJanelas(quadros: 1488) == [-6])  // até 1488 quadros, uma janela, completada com zeros
        #expect(AnalisadorDeGrade.iniciosDasJanelas(quadros: 1000) == [-6])
        #expect(AnalisadorDeGrade.iniciosDasJanelas(quadros: 1495) == [-6, 1])
        #expect(AnalisadorDeGrade.iniciosDasJanelas(quadros: 0) == [])

        let quadros = 3000
        var mel = [Float](repeating: 0, count: quadros * 128)
        for q in 0..<quadros { mel[q * 128] = Float(q % 7) + 1; mel[q * 128 + 1] = Float(q % 5) + 1 }
        // o modelo devolve a banda do próprio quadro: a saída reproduz o mel quadro a quadro se cada janela entrou no lugar certo
        let identidade = ModeloDeMentira()
        let (beat, downbeat) = try AnalisadorDeGrade.logits(mel: mel, quadros: quadros, modelo: identidade)
        #expect(identidade.janelas == 3)
        #expect(beat.indices.allSatisfy { beat[$0] == Float($0 % 7) + 1 } && downbeat.indices.allSatisfy { downbeat[$0] == Float($0 % 5) + 1 })
        // de que janela vem cada quadro: a 0 até 1487, a 1 de 1488 a 2975 (inclusive onde a 2 também cobre), a 2 nos últimos 24
        let porJanela = ModeloDeMentira(porJanela: true)
        let (origem, _) = try AnalisadorDeGrade.logits(mel: [Float](repeating: 0, count: quadros * 128), quadros: quadros, modelo: porJanela)
        #expect(origem[0] == 0 && origem[1487] == 0 && origem[1488] == 1 && origem[2000] == 1 && origem[2975] == 1)
        #expect(origem[2976] == 2 && origem[2999] == 2)
        // a primeira janela começa com 6 quadros de zeros: o quadro 0 entra na posição 6 dela
        var primeira: [Float] = []
        final class Espiao: ModeloDeGrade, @unchecked Sendable {
            let identificador = "espiao"
            var vistas: [[Float]] = []
            func logits(janela: [Float]) throws -> (beat: [Float], downbeat: [Float]) {
                vistas.append(janela)
                return ([Float](repeating: 0, count: 1500), [Float](repeating: 0, count: 1500))
            }
        }
        let espiao = Espiao()
        _ = try AnalisadorDeGrade.logits(mel: mel, quadros: quadros, modelo: espiao)
        primeira = espiao.vistas[0]
        #expect(primeira[0..<(6 * 128)].allSatisfy { $0 == 0 } && primeira[6 * 128] == 1)
        let ultima = espiao.vistas[2]  // começa em 1506 e termina em 3006: os 6 últimos quadros são zero
        #expect(ultima[0] == Float(1506 % 7) + 1 && ultima[(1494 * 128)...].allSatisfy { $0 == 0 } && ultima[1493 * 128] == Float(2999 % 7) + 1)
        // com 1489 quadros, duas janelas (−6 e −5) e nenhum quadro de fora
        #expect(AnalisadorDeGrade.iniciosDasJanelas(quadros: 1489) == [-6, -5])
        let (curta, _) = try AnalisadorDeGrade.logits(mel: [Float](repeating: 1, count: 1489 * 128), quadros: 1489, modelo: ModeloDeMentira())
        #expect(curta.allSatisfy { $0 == 1 })
        #expect(throws: CancellationError.self) { _ = try AnalisadorDeGrade.logits(mel: mel, quadros: quadros, modelo: identidade) { true } }
    }

    @Test("o modelo sintético pelo CoreML: o logit de beat é 8x - 4 na banda 0 e o de downbeat, na banda 1, quadro a quadro; uma janela de outro tamanho é recusada")
    func coreML() throws {
        let modelo = try ModeloDeGradeCoreML(compilado: Referencias.versionada("grade-neural/grade-sintetica.mlmodelc"), identificador: "sintetico")
        var janela = [Float](repeating: 0, count: 1500 * 128)
        for q in [10, 20, 1499] { janela[q * 128] = 1 }
        janela[30 * 128 + 1] = 1
        janela[40 * 128 + 2] = 1  // banda 2: o modelo não lê
        let (beat, downbeat) = try modelo.logits(janela: janela)
        #expect(beat.count == 1500 && downbeat.count == 1500)
        #expect(beat.indices.allSatisfy { beat[$0] == ([10, 20, 1499].contains($0) ? 4 : -4) })
        #expect(downbeat.indices.allSatisfy { downbeat[$0] == ($0 == 30 ? 4 : -4) })
        #expect(throws: ErroDaGradeNeural.self) { _ = try modelo.logits(janela: [0, 1]) }
        #expect(throws: ErroDaGradeNeural.self) { _ = try ModeloDeGradeCoreML(compilado: Referencias.versionada("grade-neural/nao-existe.mlmodelc"), identificador: "x") }
    }

    @Test("do áudio à grade: estalos de 2,5 kHz um tempo depois de cada início da análise viram o deslocamento 1, e cada início encaixa a até 25 ms do estalo")
    func doAudioAGrade() throws {
        let a = try analise(compassos: 20)  // 40,5 s: duas janelas
        let taxa = 22_050.0
        let estalos = (0..<20).map { 0.5 + Double($0) * 2 + 0.5 + 0.03 }
        var sinal = [Float](repeating: 0, count: Int(a.duracao * taxa))
        for t in estalos {
            let inicio = Int(t * taxa)
            for i in 0..<Int(0.03 * taxa) where inicio + i < sinal.count {
                sinal[inicio + i] = Float(0.8 * sin(2 * .pi * 2500 * Double(i) / taxa))
            }
        }
        // o modelo de mentira: downbeat onde a banda 80 (cerca de 2,5 kHz) tem energia; beat em todo quadro com energia também
        final class PelaBanda: ModeloDeGrade, @unchecked Sendable {
            let identificador = "pela-banda"
            func logits(janela: [Float]) throws -> (beat: [Float], downbeat: [Float]) {
                let d = (0..<1500).map { q -> Float in janela[q * 128 + 80] > 1 ? 4 * min(janela[q * 128 + 80] / 3, 1) : -6 }
                return (d, d)
            }
        }
        let g = try #require(try AnalisadorDeGrade.grade(sinal: sinal, analise: a, modelo: PelaBanda()))
        #expect(g.deslocamentoTempos == 1 && g.confiancaDownbeat > 0.9 && g.modelo == "pela-banda", "\(g.deslocamentoTempos) \(g.confiancaDownbeat)")
        for k in 0..<20 { #expect(abs(g.iniciosCompasso[k] - estalos[k]) < 0.025, "compasso \(k): \(g.iniciosCompasso[k]) e o estalo \(estalos[k])") }
    }
}

// Tarefa B3 do plano de 26/12/2026: a bateria como segunda evidência, só onde ela e o mix já concordam.
@Suite("O consenso da grade entre o mix e a bateria (B3)")
struct GradeNeuralNucleoTestsDoConsenso {
    /// 12 compassos de 2 s a partir de 0,5 s: três grupos de quatro.
    private let inicios = (0...12).map { 0.5 + Double($0) * 2 }
    private let quadros = 26 * 50

    private func entrada(batidas: [Double], primeiros: [Double], altura: Float = 4) -> LogitsDaGrade {
        func mudar(_ l: [Float]) -> [Float] { l.map { $0 == 4 ? altura : $0 } }
        return LogitsDaGrade(beat: mudar(logits(quadros: quadros, picosEm: batidas)), downbeat: mudar(logits(quadros: quadros, picosEm: primeiros)))
    }
    private var batidas: [Double] { (0..<48).map { 0.5 + Double($0) * 0.5 } }
    private var primeiros: [Double] { (0..<12).map { 0.5 + Double($0) * 2 } }
    private var mix: LogitsDaGrade { entrada(batidas: batidas, primeiros: primeiros, altura: 1.5) }

    @Test("bateria muda, ausente, não finita ou de outro tamanho mantém os logits do mix")
    func silencioMantemMix() {
        let muda = LogitsDaGrade(beat: [Float](repeating: -8, count: quadros), downbeat: [Float](repeating: -8, count: quadros))
        var comNaN = entrada(batidas: batidas, primeiros: primeiros), infinita = comNaN
        comNaN.beat[100] = .nan
        infinita.downbeat[100] = .infinity
        let curta = LogitsDaGrade(beat: Array(muda.beat.dropLast()), downbeat: Array(muda.downbeat.dropLast()))
        for bateria in [nil, muda, comNaN, infinita, curta] {
            let resultado = ConsensoDaGrade.combinar(mix: mix, bateria: bateria, inicios: inicios)
            #expect(resultado == mix)
        }
    }

    @Test("a bateria deslocada além da tolerância não entra; dentro dela entra")
    func deslocada() {
        func deslocar(_ s: Double) -> LogitsDaGrade { entrada(batidas: batidas.map { $0 + s }, primeiros: primeiros.map { $0 + s }) }
        #expect(ConsensoDaGrade.combinar(mix: mix, bateria: deslocar(0.12), inicios: inicios) == mix)
        #expect(ConsensoDaGrade.combinar(mix: mix, bateria: deslocar(0.04), inicios: inicios) != mix)
    }

    @Test("a metade e o dobro do andamento não se fundem com o mix")
    func metadeEDobroNaoFundem() {
        let metade = entrada(batidas: stride(from: 0, to: 48, by: 2).map { batidas[$0] }, primeiros: primeiros)
        let dobro = entrada(batidas: (0..<96).map { 0.5 + Double($0) * 0.25 }, primeiros: primeiros)
        for bateria in [metade, dobro] {
            let (resultado, relatorio) = ConsensoDaGrade.combinarComRelatorio(mix: mix, bateria: bateria, inicios: inicios)
            #expect(resultado == mix && relatorio.usados.isEmpty && relatorio.recusados == [0: .contagem, 4: .contagem, 8: .contagem])
        }
    }

    @Test("o primeiro tempo em outra posição, ou empatado, não funde")
    func fase() {
        let noTerceiro = entrada(batidas: batidas, primeiros: primeiros.map { $0 + 1 })
        let empatada = entrada(batidas: batidas, primeiros: (primeiros + primeiros.map { $0 + 1 }).sorted())
        for (bateria, motivo) in [(noTerceiro, ConsensoDaGrade.Recusa.fase), (empatada, .empate)] {
            let (resultado, relatorio) = ConsensoDaGrade.combinarComRelatorio(mix: mix, bateria: bateria, inicios: inicios)
            #expect(resultado == mix && relatorio.recusados == [0: motivo, 4: motivo, 8: motivo])
        }
    }

    @Test("concordar sem apoio não vale: com os downbeats fora da janela dos quatro tempos, a fase mais votada é só ruído e o grupo fica com o mix")
    func semApoioNoPrimeiroTempo() {
        // a análise 100 ms adiantada, como numa das montagens do ensaio: as duas entradas dão a mesma fase, com votos perto de zero
        let atrasados = primeiros.map { $0 + 0.1 }
        let doMix = entrada(batidas: batidas, primeiros: atrasados, altura: 1.5), bateria = entrada(batidas: batidas, primeiros: atrasados)
        let (resultado, relatorio) = ConsensoDaGrade.combinarComRelatorio(mix: doMix, bateria: bateria, inicios: inicios)
        #expect(resultado == doMix && relatorio.recusados == [0: .semApoio, 4: .semApoio, 8: .semApoio])
    }

    @Test("a virada tira só o grupo dela do consenso, e a borda dos grupos não corta pico nenhum")
    func viradaSemConsenso() {
        // semicolcheias no compasso 7 (o último do segundo grupo)
        let virada = (0..<16).map { 14.5 + Double($0) * 0.125 }
        let bateria = entrada(batidas: Set(batidas + virada).sorted(), primeiros: primeiros)
        let (resultado, relatorio) = ConsensoDaGrade.combinarComRelatorio(mix: mix, bateria: bateria, inicios: inicios)
        #expect(relatorio.usados == [0, 8] && relatorio.recusados == [4: .contagem] && relatorio.fases == [0, 0])
        // o segundo grupo vai de 90 ms antes do compasso 4 (8,5 s) a 90 ms antes do 8 (16,5 s)
        let doGrupo = 421..<821
        #expect(resultado.beat[doGrupo] == mix.beat[doGrupo] && resultado.downbeat[doGrupo] == mix.downbeat[doGrupo])
        #expect(AlinhamentoDaGradeNeural.picos(resultado.beat).count == 48)
    }

    @Test("onde as duas concordam o pico fica na média dos logits, mais alto que o do mix")
    func concordanciaReforcaPico() {
        let bateria = entrada(batidas: batidas, primeiros: primeiros)  // 4 contra 1,5 do mix
        let resultado = ConsensoDaGrade.combinar(mix: mix, bateria: bateria, inicios: inicios)
        for t in batidas.prefix(47) { #expect(resultado.beat[Int((t * 50).rounded())] == 2.75) }
        #expect(resultado.downbeat[Int(2.5 * 50)] == 2.75)
        #expect(AlinhamentoDaGradeNeural.picos(resultado.beat).count == AlinhamentoDaGradeNeural.picos(mix.beat).count)
    }

    @Test("os compassos que não fecham um grupo de quatro ficam com o mix")
    func finalParcial() {
        let curtos = Array(inicios.prefix(7))  // 6 compassos: um grupo e dois que sobram
        let bateria = entrada(batidas: batidas, primeiros: primeiros)
        let (resultado, relatorio) = ConsensoDaGrade.combinarComRelatorio(mix: mix, bateria: bateria, inicios: curtos)
        #expect(relatorio.usados == [0] && relatorio.recusados.isEmpty)
        let resto = 421..<quadros
        #expect(resultado.beat[resto] == mix.beat[resto])
        for poucos in [[], [0.5], Array(inicios.prefix(4))] {
            #expect(ConsensoDaGrade.combinar(mix: mix, bateria: bateria, inicios: poucos) == mix)
        }
    }

    @Test("a grade do consenso tem os mesmos compassos, crescentes e dentro da música, e leva a versão da regra no nome; sem consenso é a do mix")
    func gradeValida() throws {
        let a = try analise(compassos: 12)
        let (base, _) = AnalisadorDeGrade.gradeComConsenso(mix: mix, bateria: nil, analise: a, modelo: "m")
        #expect(base == AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise: a.iniciosCompasso, duracao: a.duracao, beat: mix.beat, downbeat: mix.downbeat, modelo: "m"))
        let bateria = entrada(batidas: batidas.map { $0 + 0.04 }, primeiros: primeiros.map { $0 + 0.04 })
        let grade = try #require(AnalisadorDeGrade.gradeComConsenso(mix: mix, bateria: bateria, analise: a, modelo: "m").grade)
        #expect(grade.modelo == "m+consenso-v1")
        #expect(grade.iniciosCompasso.count == a.iniciosCompasso.count)
        #expect(zip(grade.iniciosCompasso, grade.iniciosCompasso.dropFirst()).allSatisfy { $0 < $1 })
        let primeiro = try #require(grade.iniciosCompasso.first), ultimo = try #require(grade.iniciosCompasso.last)
        #expect(primeiro >= 0 && ultimo <= a.duracao)
    }
}
