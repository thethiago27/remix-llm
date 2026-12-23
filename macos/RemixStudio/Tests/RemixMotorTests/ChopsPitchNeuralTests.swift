import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Frente 2 (Part 2B): `F-CHOPS-PITCH-NEURAL` — seleção e afinação de sílabas no `BancoDeSilabas` usando `detalhes.f0_vocal`.

private func silabasTeste(duracaoS: Double = 2.0, freqHz: Double = 220.0, amplitudeHarm2: Double = 1.6, taxa: Double = 44100.0) throws -> AudioNativo {
    let total = Int(duracaoS * taxa)
    let corpoN = Int(0.24 * taxa)
    let atkN = Int(0.005 * taxa)
    let relN = Int(0.025 * taxa)
    var mono = [Float](repeating: 0, count: total)
    for inicioTempo in [0.15, 0.70, 1.30] {
        let ini = Int(inicioTempo * taxa)
        for i in 0..<corpoN {
            let p = ini + i
            guard p < total else { continue }
            var env = 1.0
            if i < atkN { env = Double(i) / Double(max(1, atkN)) }
            else if i >= corpoN - relN { env = Double(corpoN - i) / Double(max(1, relN)) }
            let t = Double(i) / taxa
            // Fundamental fraca e 2º harmônico dominante para testar confiança neural (>= 0.85) sem erro de oitava
            let wave = 0.25 * sin(2 * Double.pi * freqHz * t) + amplitudeHarm2 * sin(2 * Double.pi * (2.0 * freqHz) * t)
            mono[p] += Float(0.25 * env * wave)
        }
    }
    return try AudioNativo.construir(canais: 2, amostras: total, taxa: taxa) { _, buf in
        for i in 0..<total { buf[i] = mono[i] }
    }
}

private func analiseCurta(duracaoS: Double = 2.0) -> Analise {
    Analise(
        bpm: 120.0,
        tonalidade: Tonalidade(tonica: 9, modo: .menor),
        iniciosCompasso: [0.0, 2.0],
        secoes: [Secao(id: "S1", rotulo: "verso", compassoInicio: 0, compassos: 1, energia: 0.8, vocal: 1.0)],
        duracao: duracaoS,
        notasBaixo: [9],
        acordes: [Acorde(tonica: 9, qualidade: .menor)]
    )
}

@Suite("F-CHOPS-PITCH-NEURAL (chops com SwiftF0)", .serialized)
struct ChopsPitchNeuralTests {
    @Test("a flag F-CHOPS-PITCH-NEURAL está no catálogo: sintomas [2, 4], buses chops e master, fixa, sem campo")
    func catalogo() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-CHOPS-PITCH-NEURAL" })
        #expect(flag == FlagDoMotor(id: "F-CHOPS-PITCH-NEURAL", sintomas: [2, 4], busesAlterados: ["chops", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != flag.id })
    }

    @Test("chops_extrair com f0_vocal neural extrai nota com erro < 10 cents e rejeita confiança baixa")
    func extracaoEAfinacaoNeural() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let audio = try silabasTeste(duracaoS: 2.0, freqHz: 220.0)
        let analise = analiseCurta(duracaoS: 2.0)
        let secao = JSONValor.objeto(ObjetoJSON([
            ("id", "S1"), ("rotulo", "verso"), ("compasso_inicio", 0), ("compassos", 1), ("energia", 0.8), ("vocal", 1.0),
        ]))
        let nQuadros = 125 // 2.0 s * 16000 / 256
        let f0Alta = JSONValor.objeto(ObjetoJSON([
            ("modelo", "swift-f0-teste"),
            ("taxa_hz", 16000),
            ("hop_amostras", 256),
            ("f0_hz", .lista(Array(repeating: .real(220.0), count: nQuadros))),
            ("confianca", .lista(Array(repeating: .real(0.95), count: nQuadros))),
        ]))
        let paramsAlta = EscritorJSON.escrever(.objeto(ObjetoJSON([
            ("analise", analise.paraDict()), ("secao", secao), ("f0_vocal", f0Alta),
        ])), indentacao: nil)
        let rAlta = try await motor.diagnosticar("chops_extrair", parametros: paramsAlta, entrada: audio)
        let jAlta = try #require(try LeitorJSON.ler(rAlta.json).objeto)
        let silabas = try #require(jAlta["silabas_finais"]?.lista)
        #expect(!silabas.isEmpty, "esperava sílabas extraídas com confiança 0.95")
        let midiMedido = try #require(silabas.first?.objeto?["midi"]?.comoNumero)
        // A3 = 220 Hz = MIDI 57.0
        let erroCents = abs(midiMedido - 57.0) * 100.0
        #expect(erroCents < 10.0, "MIDI medido \(midiMedido) desviou \(erroCents) cents de A3 (57.0)")

        // Com confiança baixa (0.2 < 0.65), nenhuma sílaba deve passar pelo filtro neural
        let f0Baixa = JSONValor.objeto(ObjetoJSON([
            ("modelo", "swift-f0-teste"),
            ("taxa_hz", 16000),
            ("hop_amostras", 256),
            ("f0_hz", .lista(Array(repeating: .real(220.0), count: nQuadros))),
            ("confianca", .lista(Array(repeating: .real(0.20), count: nQuadros))),
        ]))
        let paramsBaixa = EscritorJSON.escrever(.objeto(ObjetoJSON([
            ("analise", analise.paraDict()), ("secao", secao), ("f0_vocal", f0Baixa),
        ])), indentacao: nil)
        let rBaixa = try await motor.diagnosticar("chops_extrair", parametros: paramsBaixa, entrada: audio)
        let jBaixa = try #require(try LeitorJSON.ler(rBaixa.json).objeto)
        #expect(jBaixa["silabas_finais"]?.lista?.isEmpty == true)
    }
}
