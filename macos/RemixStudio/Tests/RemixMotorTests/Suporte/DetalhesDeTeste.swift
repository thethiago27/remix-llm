import Foundation
@testable import RemixCore

// Detalhes da análise (Modelo 8) montados para uma análise, nos testes das flags que os leem (tarefas 36.9, 36.11 e 36.13) e nas
// Propriedades 27 e 28. Cada campo começa no caso em que a flag não tem o que corrigir: o tom com margem larga, a grade travada em todo bloco e
// o baixo do segundo estimador igual à análise, com confiança total.
struct DetalhesDeTeste {
    var margem = 0.5
    var candidatos: [(tonica: Int, modo: String, r: Double)] = [(0, "maior", 0.7), (9, "menor", 0.2), (7, "maior", 0.1)]
    var fortesDaHarmonia = [0, 4, 7]
    var fortesDaVoz: [Int]? = [0, 4, 7]
    /// A afinação de referência, em cents (a F-AFINACAO-REFERENCIA, tarefa 36.15).
    var afinacaoCents = 0.0
    /// O contraste e o atraso de cada bloco de 8 compassos da grade.
    var bloco: (_ primeiro: Int) -> (contraste: Double, atrasoMs: Double) = { _ in (8.0, 0.0) }
    /// O segundo estimador do baixo em cada compasso, a partir do compasso e da nota da análise (-1 sem nota).
    var baixo: (_ compasso: Int, _ daAnalise: Int) -> (alternativo: Int, confianca: Double?) = { _, a in (a, a < 0 ? nil : 1.0) }
    /// A harmonia de Viterbi (tarefa 47.3): o acorde de cada metade de compasso (tônica -1 e qualidade "" sem harmonia) e o tom. Nula, os
    /// detalhes saem sem o campo, como os de antes da 47.3.
    var meioCompasso: ((_ metade: Int) -> (tonica: Int, qualidade: String))?
    var tomViterbi: (tonica: Int, modo: String, confianca: Double) = (9, "menor", 0.6)
    /// Smart Tempo nos detalhes sintéticos (para F-SMART-TEMPO em CombinacaoDeFlagsTests).
    var incluirSmartTempo = false
    /// A grade neural (tarefa 47.8): os inícios dos compassos a partir dos da análise, o deslocamento do tempo 1 e a confiança. Nula, os
    /// detalhes saem sem o campo, como os de quem não instalou o modelo.
    var gradeNeural: ((_ iniciosDaAnalise: [Double]) -> [Double])?
    var deslocamentoNeural = 1
    var confiancaNeural = 0.9
    /// O contorno f0_vocal da F-CHOPS-PITCH-NEURAL (Frente 2). Nulo, os detalhes saem sem o campo.
    var f0Vocal: (f0Hz: Double, confianca: Double)? = nil

    /// Os detalhes que forçam as flags harmônicas a mudar a música sintética (Propriedade 28): o tom sem margem, com o Si bemol forte (o grau 7
    /// de Dó maior vira Si bemol), a afinação de referência 20 cents acima, a grade sem trava e o baixo com confiança zero, ora com um segundo
    /// estimador de que a nota da análise é a quinta (o baixo toca a fundamental), ora sem relação (o baixo recua para a tônica ou a quinta).
    static var quePedemCorrecao: DetalhesDeTeste {
        var d = DetalhesDeTeste()
        d.margem = 0.0
        d.candidatos = [(0, "maior", 0.6), (0, "menor", 0.6), (5, "maior", 0.3)]
        d.fortesDaHarmonia = [0, 10, 3]
        d.fortesDaVoz = [7, 8, 5]
        d.afinacaoCents = 20  // acima de L-AFINACAO-REFERENCIA-CENTS: a síntese sobe 0,2 semitom
        d.bloco = { _ in (1.2, 0.0) }
        d.baixo = { k, a in a < 0 ? (-1, nil) : (k % 2 == 0 ? ((a + 5) % 12, 0.0) : ((a + 1) % 12, 0.0)) }
        // a F-HARMONIA-VITERBI (47.4): acordes que não são os da análise, com troca no meio do compasso e metades sem harmonia
        d.meioCompasso = { w in w % 6 == 5 ? (-1, "") : ((w * 5) % 12, w % 2 == 0 ? "maior" : "menor") }
        d.incluirSmartTempo = true
        d.f0Vocal = (220.0, 0.95)
        return d
    }

    func detalhes(para analise: Analise) throws -> DetalhesDaAnalise {
        let compassos = analise.iniciosCompasso.count - 1
        var blocos: [JSONValor] = []
        for primeiro in stride(from: 0, to: compassos, by: 8) {
            let (contraste, atraso) = bloco(primeiro)
            blocos.append(.objeto(ObjetoJSON([("compassos", .lista([.inteiro(Int64(primeiro)), .inteiro(Int64(min(primeiro + 7, compassos - 1)))])),
                                              ("atraso_ms", .real(atraso)), ("contraste", .real(contraste)),
                                              ("grave", .objeto(ObjetoJSON([("atraso_ms", .real(atraso)), ("contraste", .real(contraste))]))),
                                              ("voz", .nulo)])))
        }
        var listaDoBaixo: [JSONValor] = []
        for k in 0..<compassos {
            let daAnalise = k < analise.notasBaixo.count ? analise.notasBaixo[k] : -1
            let (alternativo, confianca) = baixo(k, daAnalise)
            listaDoBaixo.append(.objeto(ObjetoJSON([("compasso", .inteiro(Int64(k))), ("analise", .inteiro(Int64(daAnalise))),
                                                    ("alternativo", .inteiro(Int64(alternativo))), ("confianca", confianca.map { .real($0) } ?? .nulo)])))
        }
        let tom = ObjetoJSON([
            ("candidatos", .lista(candidatos.map { .objeto(ObjetoJSON([("tonica", .inteiro(Int64($0.tonica))), ("modo", .texto($0.modo)), ("r", .real($0.r))])) })),
            ("margem", .real(margem)), ("classes_fortes_harmonia", .lista(fortesDaHarmonia.map { .inteiro(Int64($0)) })),
            ("classes_fortes_voz", fortesDaVoz.map { .lista($0.map { .inteiro(Int64($0)) }) } ?? .nulo),
        ])
        var raiz = ObjetoJSON([
            ("versao", .inteiro(1)), ("tom", .objeto(tom)), ("afinacao_cents", .real(afinacaoCents)),
            ("grade", .objeto(ObjetoJSON([("blocos", .lista(blocos)), ("forca_grave_por_tempo", .lista([.real(1), .real(0.8), .real(0.9), .real(0.8)])),
                                          ("fonte", .texto("bateria"))]))),
            ("frases_vocais", .lista([])), ("baixo", .lista(listaDoBaixo)),
        ])
        if let meioCompasso {
            let acordes: [JSONValor] = (0..<(2 * compassos)).map { w in
                let (t, q) = meioCompasso(w)
                return .objeto(ObjetoJSON([("tonica", .inteiro(Int64(t))), ("qualidade", .texto(q))]))
            }
            let tomV = ObjetoJSON([("tonica", .inteiro(Int64(tomViterbi.tonica))), ("modo", .texto(tomViterbi.modo)), ("confianca", .real(tomViterbi.confianca))])
            raiz["harmonia_viterbi"] = .objeto(ObjetoJSON([("tom", .objeto(tomV)), ("acordes_meio_compasso", .lista(acordes))]))
        }
        if incluirSmartTempo {
            let inicios: [JSONValor] = analise.iniciosCompasso.map { .real($0) }
            raiz["smart_tempo"] = .objeto(ObjetoJSON([
                ("bpm_original", .real(analise.bpm)),
                ("bpm_ajustado", .real(round(analise.bpm))),
                ("bpm_snapped", .booleano(true)),
                ("deslocamento_tempos", .inteiro(0)),
                ("confianca_downbeat", .real(0.8)),
                ("pontuacao_por_tempo", .lista([.real(1.0), .real(0.4), .real(0.5), .real(0.4)])),
                ("inicios_compasso_s", .lista(inicios)),
            ]))
        }
        if let gradeNeural {
            raiz["grade_neural"] = .objeto(ObjetoJSON([
                ("modelo", .texto("beat-this-teste")), ("inicios_compasso_s", .lista(gradeNeural(analise.iniciosCompasso).map { .real($0) })),
                ("bpm", .real(analise.bpm)), ("deslocamento_tempos", .inteiro(Int64(deslocamentoNeural))), ("confianca_downbeat", .real(confiancaNeural)),
            ]))
        }
        if let f0Vocal {
            let quadros = max(16, Int(ceil(analise.duracao * 16000.0 / 256.0)))
            raiz["f0_vocal"] = .objeto(ObjetoJSON([
                ("modelo", .texto("swift-f0-teste")),
                ("taxa_hz", .inteiro(16000)),
                ("hop_amostras", .inteiro(256)),
                ("f0_hz", .lista(Array(repeating: .real(f0Vocal.f0Hz), count: quadros))),
                ("confianca", .lista(Array(repeating: .real(f0Vocal.confianca), count: quadros))),
            ]))
        }
        return try DetalhesDaAnalise(texto: EscritorJSON.escrever(.objeto(raiz), indentacao: nil))
    }
}

/// As notas (Note On com velocidade) de uma faixa do SMF, pelo nome dela, na ordem do arquivo: o tick e a nota MIDI.
func notasDaFaixa(_ dados: Data, _ nome: String) -> [(tick: Int, nota: Int)] {
    let b = [UInt8](dados)
    func u32(_ i: Int) -> Int { (Int(b[i]) << 24) | (Int(b[i + 1]) << 16) | (Int(b[i + 2]) << 8) | Int(b[i + 3]) }
    func vlq(_ i: inout Int) -> Int {
        var valor = 0
        while i < b.count {
            let byte = b[i]
            i += 1
            valor = (valor << 7) | Int(byte & 0x7F)
            if byte & 0x80 == 0 { break }
        }
        return valor
    }
    var posicao = 14
    while posicao + 8 <= b.count {
        let fim = posicao + 8 + u32(posicao + 4)
        var i = posicao + 8, tick = 0, nomeDaFaixa = ""
        var notas: [(tick: Int, nota: Int)] = []
        while i < fim {
            tick += vlq(&i)
            let status = b[i]
            i += 1
            if status == 0xFF {
                let tipo = b[i]
                i += 1
                let tamanho = vlq(&i)
                if tipo == 0x03 && nomeDaFaixa.isEmpty { nomeDaFaixa = String(decoding: b[i..<(i + tamanho)], as: UTF8.self) }
                i += tamanho
            } else {
                let n = (status & 0xF0) == 0xC0 ? 1 : 2
                if status & 0xF0 == 0x90 && b[i + 1] > 0 { notas.append((tick, Int(b[i]))) }
                i += n
            }
        }
        if nomeDaFaixa == nome { return notas }
        posicao = fim
    }
    return []
}
