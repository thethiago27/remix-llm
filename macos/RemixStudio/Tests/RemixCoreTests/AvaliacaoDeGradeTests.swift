import Foundation
import Testing
@testable import RemixCore

// Tarefa B1 do plano de 26/12/2026 (grade rítmica): o erro da detecção, o do alinhamento e o da grade que o consumidor usa, cada um por si.

private func medir(_ referencia: [Double], _ previsao: [Double]) throws -> MedidasDeGrade {
    try MetricasDeGrade.medir(referencia: referencia, previsao: previsao, tolerancia: MetricasDeGrade.tolerancia)
}

/// Batidas a 120 BPM.
private func batidas(_ quantas: Int, de inicio: Double = 1, cada intervalo: Double = 0.5) -> [Double] {
    (0..<quantas).map { inicio + Double($0) * intervalo }
}

/// O sinal de `zeroDoAudioDecodificado` em MP3: 0,5 s mono a 44,1 kHz com um estalo de 1 kHz na amostra 11.025, gravado pelo libsndfile (VBR).
private let estaloEmMP3 = """
//uQxAAAAAAAAAAAAAAAAAAAAAAAWGluZwAAAA8AAAAVAAAKKQAMDAwMGBgYGBgkJCQkJDAwMDAwPDw8PElJSUlJVVVVVVVhYWFhYW1tbW15eXl5eYaGhoaGkpKSkpKenp6eqqqq
qqq2tra2tsPDw8PDz8/Pz9vb29vb5+fn5+fz8/Pz8/////8AAAAKTEFNRTMuMTAwBCsAAAAAAAAAABUgJAYeQQABmgAACilP6sjKAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAA//sQxAADwAABpAAAACAAADSAAAAETEFNRTMuMTAwVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVUxB
TUUzLjEwMFVVVVX/+xDEKYPAAAGkAAAAIAAANIAAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
TEFNRTMuMTAwVVVVVf/7EMRTA8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVMQU1FMy4xMDBVVVVV//sQxHyDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVAQDAIAAQB8DCwkAoVfA1mXQNMhfwMFAEDHId8LjByP4GjFgBUwbHP8SmFlYoQTh/42C2QQWA
m//zdYSnDIC3SVcFcJQAAAD/+xDEpgPAAAGkAAAAIAAANIAAAAQAAADHPEYMggbdrs9W6YeIqxkVntevq4+xrWBDmd2MmWaeevJDmKeN6H1dtjLpj8VGNSMMi+AcKv/5hASFrB4Z
EQdpo1jTf/+YAAZfZHdTtWDv/v/7EMTPg8AAAaQAAAAgAAA0gAAABD////F1TEFNRTMuMTAwVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVMQU1FMy4xMDBVVVVV//sQxNYDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVUxBTUUzLjEwMFVVVVX/+xDE1gPAAAGkAAAAIAAANIAAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVTEFNRTMuMTAwVVVVVf/7EMTWA8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBVVVVV//sQxPMAAAABpBQAACDmEmcTK0AAVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVUxBTUUzLjEwMFVVVVX/+xDE/4AMkHtt+e4iAAAAP8OAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVTEFNRTMuMTAwVVVVVf/7EMTWA8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBVVVVV//sQxNYDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVUxBTUUzLjEwMFVVVVX/+xDE1gPAAAGkAAAAIAAANIAAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVTEFNRTMuMTAwVVVVVf/7EMTWA8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVMQU1FMy4xMDBVVVVV//sQxNYDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVX/+xDE1gPAAAGkAAAAIAAANIAAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVf/7EMTWA8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV//sQxNYDwAABpAAAACAAADSAAAAEVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVX/+xDE1gPAAAGkAAAAIAAANIAAAARVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVf/7EMTWA8AAAaQAAAAgAAA0gAAABFVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV
"""

@Suite("Avaliação da grade contra marcações humanas")
struct AvaliacaoDeGradeTests {
    @Test("duas previsões em volta da mesma batida contam um acerto só, e o par é o de menor erro")
    func semDuplicarAcertos() throws {
        let m = try medir([1], [0.99, 1.01])
        #expect(m.acertos == 1 && m.falsosPositivos == 1)
        #expect(m.omissoes == 0)
        #expect(abs(try #require(m.f1) - 2.0 / 3) < 1e-12)
        let perto = try medir([1], [0.95, 1.01])
        #expect(perto.acertos == 1 && abs(perto.errosMs[0] - 10) < 1e-6)
    }

    @Test("o pareamento prefere mais acertos a um erro menor")
    func maisAcertosPrimeiro() throws {
        // 1,06 é o mais perto de 1,10, mas pegá-lo deixaria a batida em 1,00 sem par
        let m = try medir([1.00, 1.10], [1.06, 1.16])
        #expect(m.acertos == 2 && m.f1 == 1)
        #expect(m.errosMs.map { $0.rounded() } == [60, 60])
    }

    @Test("70 ms ainda acerta e 71 ms já não, para os dois lados", arguments: [1.0, -1.0])
    func bordaDaJanela(lado: Double) throws {
        let certas = batidas(16)
        #expect(try medir(certas, certas.map { $0 + lado * 0.070 }).f1 == 1)
        let fora = try medir(certas, certas.map { $0 + lado * 0.071 })
        #expect(fora.f1 == 0 && fora.acertos == 0 && fora.falsosPositivos == 16 && fora.omissoes == 16)
        #expect(fora.medianaMs == nil && fora.p90Ms == nil)
    }

    @Test("sem marcação não há F1; sem previsão o F1 é zero")
    func listaVazia() throws {
        #expect(try medir([], []) == MedidasDeGrade(acertos: 0, falsosPositivos: 0, omissoes: 0, f1: nil, errosMs: []))
        let inventada = try medir([], [1, 2])
        #expect(inventada.f1 == nil && inventada.falsosPositivos == 2)
        let muda = try medir([1, 2], [])
        #expect(muda.f1 == 0 && muda.omissoes == 2)
    }

    @Test("NaN, infinito, ordem trocada, instante repetido e tolerância inválida são erro")
    func entradaInvalida() {
        #expect(throws: ErroDaMedicaoDeGrade.instanteInvalido) { try medir([1, .nan], [1]) }
        #expect(throws: ErroDaMedicaoDeGrade.instanteInvalido) { try medir([1], [.infinity]) }
        #expect(throws: ErroDaMedicaoDeGrade.foraDeOrdem) { try medir([2, 1], [1]) }
        #expect(throws: ErroDaMedicaoDeGrade.foraDeOrdem) { try medir([1], [1, 1]) }
        for tolerancia in [0, -0.07, .nan] {
            #expect(throws: ErroDaMedicaoDeGrade.toleranciaInvalida) { try MetricasDeGrade.medir(referencia: [1], previsao: [1], tolerancia: tolerancia) }
        }
    }

    @Test("o primeiro tempo no lugar errado zera os primeiros tempos sem tirar nada das batidas")
    func primeiroTempoErrado() throws {
        let todas = batidas(32), primeiros = stride(from: 0, to: 32, by: 4).map { todas[$0] }, trocados = stride(from: 2, to: 32, by: 4).map { todas[$0] }
        #expect(try medir(todas, todas).f1 == 1)
        #expect(try medir(primeiros, trocados).f1 == 0)
    }

    @Test("a metade e o dobro do andamento perdem F1 e são reconhecidos")
    func metadeEDobro() throws {
        let certas = batidas(32), metade = stride(from: 0, to: 32, by: 2).map { certas[$0] }, dobro = batidas(63, cada: 0.25)
        let m = try medir(certas, metade), d = try medir(certas, dobro)
        #expect(m.acertos == 16 && m.omissoes == 16 && m.falsosPositivos == 0)
        #expect(d.acertos == 32 && d.falsosPositivos == 31)
        #expect(MetricasDeGrade.andamento(referencia: certas, previsao: metade) == .metade)
        #expect(MetricasDeGrade.andamento(referencia: certas, previsao: dobro) == .dobro)
        #expect(MetricasDeGrade.andamento(referencia: certas, previsao: certas) == .igual)
        #expect(MetricasDeGrade.andamento(referencia: certas, previsao: batidas(24, cada: 0.667)) == .outra)
        #expect(MetricasDeGrade.andamento(referencia: certas, previsao: [1]) == nil)
    }

    @Test("a voz sincopada não entra na conta da grade: com a grade certa o F1 é 1 e o desvio da voz fica à parte")
    func vozSincopada() throws {
        let certas = batidas(32), voz = certas.map { $0 + 0.125 }
        let m = try medir(certas, certas)
        #expect(m.f1 == 1)
        #expect(m.medianaMs == 0)
        #expect(try medir(certas, voz).f1 == 0, "medir a voz como se fosse a grade acusaria um erro que não existe")
    }

    @Test("a mediana e o P90 são dos pares, em ms")
    func errosDosPares() throws {
        let certas = batidas(11), previstas = certas.enumerated().map { $1 + Double($0) * 0.005 }  // 0, 5, ..., 50 ms
        let m = try medir(certas, previstas)
        let mediana = try #require(m.medianaMs), p90 = try #require(m.p90Ms)
        #expect(abs(mediana - 25) < 1e-6 && abs(p90 - 45) < 1e-6)
    }

    @Test("o zero é o do áudio decodificado: no MP3 ele vem 529 amostras (12 ms) depois do WAV da mesma origem, e a anotação não compensa isso de novo")
    func zeroDoAudioDecodificado() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16), raiz = FileManager.default.temporaryDirectory.appendingPathComponent("zero-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let wav = raiz.appendingPathComponent("estalo.wav"), mp3 = raiz.appendingPathComponent("estalo.mp3")
        var sinal = [Float](repeating: 0, count: 22_050)
        for i in 0..<220 { sinal[11_025 + i] = Float(0.8 * sin(2 * .pi * 1000 * Double(i) / 44_100) * exp(-Double(i) / 44_100 * 600)) }
        try await motor.gravarWAV(try AudioNativo.construir(canais: 1, amostras: sinal.count, taxa: 44_100) { _, destino in
            _ = destino.update(fromContentsOf: sinal)
        }, em: wav, bits: 32)
        try #require(Data(base64Encoded: estaloEmMP3, options: .ignoreUnknownCharacters)).write(to: mp3)
        func pico(_ arquivo: URL) async throws -> Int {
            let x = try await motor.decodificar(arquivo).copiarCanal(0)
            return try #require(x.indices.max { abs(x[$0]) < abs(x[$1]) })
        }
        let doWAV = try await pico(wav), doMP3 = try await pico(mp3)
        #expect(doWAV == 11_035)
        // o app repõe o atraso que o Core Audio tira (`MotorNativo.atrasoDoDecodificadorMP3`): quem marcou no WAV tem de somar os 12 ms uma vez só
        #expect(abs(doMP3 - doWAV - MotorNativo.atrasoDoDecodificadorMP3) <= 5, "MP3 em \(doMP3), WAV em \(doWAV)")
    }

    @Test("o que cai fora dos trechos anotados sai da conta, com o número de descartes")
    func trechosSemAnotacao() {
        let (dentro, descartados) = MetricasDeGrade.recortar([0.5, 1, 1.5, 2, 9, 10], trechos: [1..<2, 9..<10])
        #expect(dentro == [1, 1.5, 9] && descartados == 3)
    }
}

/// O que o manifesto da frente marca em cada faixa. Os instantes contam da primeira amostra do áudio já decodificado.
struct AnotacoesDeGrade: Codable, Sendable {
    /// `montagem`: a posição vem de como o áudio foi construído. Serve para conferir a medição, não para aprovar um modelo.
    enum Origem: String, Codable, Sendable { case humana, montagem }
    let origem: Origem
    let batidas: [Double]
    let primeirosTempos: [Double]
    /// Só o que está nestes intervalos foi marcado; o resto sai da conta, com o número de descartes.
    let trechosValidos: [[Double]]
    /// `[instante, BPM]`, só onde o andamento muda.
    let mudancasDeAndamento: [[Double]]
    /// `intro`, `break`, `swing`, `sincope`, `tempo_variavel`, `metade_ou_dobro`...
    let casos: [String]

    enum CodingKeys: String, CodingKey {
        case origem, batidas, casos
        case primeirosTempos = "primeiros_tempos"
        case trechosValidos = "trechos_validos"
        case mudancasDeAndamento = "mudancas_de_andamento"
    }
}

/// Uma grade medida: as batidas e os primeiros tempos, em separado.
struct EtapaDaGrade: Codable, Sendable {
    let batidas: MedidasDeGrade
    let primeirosTempos: MedidasDeGrade
    let andamento: RelacaoDeAndamento?
    let descartadas: Int

    init(batidas: [Double], primeirosTempos: [Double], anotacoes: AnotacoesDeGrade) throws {
        let validos = anotacoes.trechosValidos.map { $0[0]..<$0[1] }
        let b = MetricasDeGrade.recortar(batidas, trechos: validos), p = MetricasDeGrade.recortar(primeirosTempos, trechos: validos)
        let certas = MetricasDeGrade.recortar(anotacoes.batidas, trechos: validos).dentro
        self.batidas = try MetricasDeGrade.medir(referencia: certas, previsao: b.dentro, tolerancia: MetricasDeGrade.tolerancia)
        self.primeirosTempos = try MetricasDeGrade.medir(referencia: MetricasDeGrade.recortar(anotacoes.primeirosTempos, trechos: validos).dentro,
                                                         previsao: p.dentro, tolerancia: MetricasDeGrade.tolerancia)
        andamento = MetricasDeGrade.andamento(referencia: certas, previsao: b.dentro)
        descartadas = b.descartados
    }
}

private struct FaixaDaGrade: Codable, Sendable {
    let id: String
    let grupo: String
    let origem: AnotacoesDeGrade.Origem
    let casos: [String]
    /// `picos` (o modelo), `analise` (o motor, sem o modelo), `alinhada` (a grade neural), `render` e `set` (as que tocam), e `consenso` (a neural
    /// com a bateria como segunda evidência).
    let etapas: [String: EtapaDaGrade]
    let confiancaDownbeat: Double?
    /// Os grupos de quatro compassos que juntaram a bateria, e por que os outros não.
    let gruposDoConsenso: Int
    let recusasDoConsenso: [String: Int]
    let segundosDoModelo: Double
}

private struct ResultadoDaGrade: Codable, Sendable {
    let faixas: [FaixaDaGrade]
    let resumos: [String: ResumoDeMedidas]
    let andamentosErrados: [String: Int]

    init(_ faixas: [FaixaDaGrade]) {
        self.faixas = faixas
        var resumos: [String: ResumoDeMedidas] = [:], errados: [String: Int] = [:]
        for etapa in ["picos", "analise", "alinhada", "consenso", "render", "set"] {
            func resumo(piorEhMaior: Bool, _ medida: (EtapaDaGrade) -> Double?) -> ResumoDeMedidas? {
                let porOrigem = Dictionary(grouping: faixas, by: \.grupo).values.map { grupo in
                    ResumoDeMedidas(grupo.map { $0.etapas[etapa].flatMap(medida) }, piorEhMaior: piorEhMaior)?.mediana
                }
                return ResumoDeMedidas(porOrigem, piorEhMaior: piorEhMaior)
            }
            resumos["\(etapa).f1_batidas"] = resumo(piorEhMaior: false) { $0.batidas.f1 }
            resumos["\(etapa).f1_primeiros_tempos"] = resumo(piorEhMaior: false) { $0.primeirosTempos.f1 }
            resumos["\(etapa).erro_ms_batidas"] = resumo(piorEhMaior: true) { $0.batidas.medianaMs }
            resumos["\(etapa).erro_ms_primeiros_tempos"] = resumo(piorEhMaior: true) { $0.primeirosTempos.medianaMs }
            errados[etapa] = faixas.count { $0.etapas[etapa]?.andamento.map { $0 != .igual } ?? true }
        }
        // consenso − grade neural do mix, uma diferença por origem
        func delta(piorEhMaior: Bool, _ medida: (EtapaDaGrade) -> Double?) -> ResumoDeMedidas? {
            let pares = faixas.map { ParDeMedida(origem: $0.grupo, controle: $0.etapas["alinhada"].flatMap(medida), candidata: $0.etapas["consenso"].flatMap(medida)) }
            return ResumoDeMedidas(Array(ParDeMedida.deltasPorOrigem(pares).values), piorEhMaior: piorEhMaior)
        }
        resumos["delta.f1_batidas"] = delta(piorEhMaior: false) { $0.batidas.f1 }
        resumos["delta.f1_primeiros_tempos"] = delta(piorEhMaior: false) { $0.primeirosTempos.f1 }
        resumos["delta.erro_ms_batidas"] = delta(piorEhMaior: true) { $0.batidas.medianaMs }
        resumos["delta.p90_ms_batidas"] = delta(piorEhMaior: true) { $0.batidas.p90Ms }
        self.resumos = resumos
        andamentosErrados = errados
    }
}

@Suite("Linha de base real da grade (REMIX_ML_REAL=1 e o manifesto local)", .serialized,
       .enabled(if: AvaliacaoML.ligada && AvaliacaoML.temManifesto("grade")))
struct AvaliacaoDeGradeTestsReais {
    /// Abaixo disto o motor não usa a grade neural (`CONFIANCA_MINIMA_DA_GRADE_NEURAL`, em grade_neural.hpp).
    private static let confiancaMinima = 0.60

    @Test("mede os picos do modelo, a grade alinhada e as que o render e o set usam, com os stems congelados do manifesto")
    func linhaDeBase() async throws {
        let manifesto = try ManifestoDeAvaliacao<AnotacoesDeGrade>.ler(frente: "grade")
        let faixas = manifesto.faixas(AvaliacaoML.particao)
        try #require(!faixas.isEmpty, "o manifesto não tem faixas na partição \(AvaliacaoML.particao.rawValue)")
        // REMIX_ML_MODELO=small mede o de reserva; sem a variável, o do app
        let small = ProcessInfo.processInfo.environment["REMIX_ML_MODELO"] == "small"
        let instalado = try await ModelosOpcionais.gradeInstalada(descritor: small ? ModelosOpcionais.gradeNeuralSmall : ModelosOpcionais.gradeNeural)
        let modelo = try #require(instalado, "o Beat This! não está instalado")
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        var medidas: [FaixaDaGrade] = [], erros: [String: String] = [:], recuos: [String] = []
        for faixa in faixas {
            do {
                let medida = try await medir(faixa, manifesto: manifesto, motor: motor, modelo: modelo)
                medidas.append(medida)
                if (medida.confiancaDownbeat ?? 0) < Self.confiancaMinima { recuos.append("\(faixa.id): o render usa a grade da análise") }
            } catch {
                erros[faixa.id] = "\(error)"
            }
        }
        let peso = try #require(ModelosOpcionais.gradeNeural)
        let arquivo = try RelatorioDeAvaliacao(
            frente: "grade", execucao: AvaliacaoML.execucao, modoSolicitado: modelo.identificador, modoEfetivo: modelo.identificador,
            manifestoSHA256: manifesto.sha256, pesos: [peso.arquivo: peso.sha256],
            parametros: ["modelo": small ? "small" : "final", "particao": AvaliacaoML.particao.rawValue, "tolerancia_s": "\(MetricasDeGrade.tolerancia)",
                         "confianca_minima": "\(Self.confiancaMinima)"],
            recuos: recuos, erros: erros, faixas: ResultadoDaGrade(medidas)).gravar()
        print("linha de base da grade: \(arquivo.path)")
        #expect(erros.isEmpty)
    }

    private func medir(_ faixa: ManifestoDeAvaliacao<AnotacoesDeGrade>.Faixa, manifesto: ManifestoDeAvaliacao<AnotacoesDeGrade>,
                       motor: MotorNativo, modelo: any ModeloDeGrade) async throws -> FaixaDaGrade {
        func abrir(_ nome: String) async throws -> AudioNativo {
            try await motor.decodificar(try #require(manifesto.url(faixa, nome), "a faixa \(faixa.id) não tem \(nome)"))
        }
        let mix = try await abrir("mix")
        let analise = try await motor.analisar(EntradaDaAnalise(mix: mix, vocal: try await abrir("vocals"), base: try await abrir("bass"),
                                                                harmonia: try await abrir("other")))
        let comeco = ContinuousClock.now
        func logits(_ audio: AudioNativo) async throws -> LogitsDaGrade {
            let mel = LogMelDoBeatThis.calcular(try await motor.converter(audio, taxa: Double(LogMelDoBeatThis.taxa), canais: 1).copiarCanal(0))
            let (beat, downbeat) = try AnalisadorDeGrade.logits(mel: mel, quadros: mel.count / LogMelDoBeatThis.bandas, modelo: modelo)
            return LogitsDaGrade(beat: beat, downbeat: downbeat)
        }
        let doMix = try await logits(mix)
        let segundos = comeco.duration(to: .now) / .seconds(1)
        let grade = AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise: analise.iniciosCompasso, duracao: analise.duracao, beat: doMix.beat,
                                                     downbeat: doMix.downbeat, modelo: modelo.identificador)
        let (comBateria, relatorio) = AnalisadorDeGrade.gradeComConsenso(mix: doMix, bateria: try await logits(try await abrir("drums")), analise: analise,
                                                                         modelo: modelo.identificador)

        func etapa(_ inicios: [Double]) throws -> EtapaDaGrade {
            try EtapaDaGrade(batidas: tempos(inicios), primeirosTempos: inicios, anotacoes: faixa.anotacoes)
        }
        var etapas = ["picos": try EtapaDaGrade(batidas: AlinhamentoDaGradeNeural.picos(doMix.beat), primeirosTempos: AlinhamentoDaGradeNeural.picos(doMix.downbeat),
                                                anotacoes: faixa.anotacoes),
                      "analise": try etapa(analise.iniciosCompasso)]
        if let grade { etapas["alinhada"] = try etapa(grade.iniciosCompasso) }
        if let comBateria { etapas["consenso"] = try etapa(comBateria.iniciosCompasso) }
        etapas["render"] = grade.flatMap { $0.confiancaDownbeat >= Self.confiancaMinima ? etapas["alinhada"] : nil } ?? etapas["analise"]
        let doSet = try AutoMixTrackAnalyzer.gradeDeBatidas(analise: analise, grade: grade, duracao: mix.duracao)
        etapas["set"] = try EtapaDaGrade(batidas: doSet.times, primeirosTempos: doSet.downbeats.map { doSet.times[$0] }, anotacoes: faixa.anotacoes)
        return FaixaDaGrade(id: faixa.id, grupo: faixa.grupo, origem: faixa.anotacoes.origem, casos: faixa.anotacoes.casos, etapas: etapas,
                            confiancaDownbeat: grade?.confiancaDownbeat, gruposDoConsenso: relatorio.usados.count,
                            recusasDoConsenso: Dictionary(grouping: relatorio.recusados.values, by: \.rawValue).mapValues(\.count), segundosDoModelo: segundos)
    }

    /// Os quatro tempos de cada compasso, como o render divide.
    private func tempos(_ inicios: [Double]) -> [Double] {
        zip(inicios, inicios.dropFirst()).flatMap { a, b in (0..<4).map { a + (b - a) * Double($0) / 4 } } + inicios.suffix(1)
    }
}
