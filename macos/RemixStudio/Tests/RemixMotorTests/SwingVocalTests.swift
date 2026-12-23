import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.7 (Componente 12, Requisitos 36.3 e 49.3): a F-SWING-VOCAL dá à voz o mesmo atraso das semicolcheias ímpares da grade (uma fração
// calibrável do swing, `L-SWING-VOCAL-FRACAO`). O sintoma é o 1 da triagem, o vocal fora do tempo: o swing atrasa só as partes novas, e a voz
// esticada continua reta, então os ataques da voz caem fora da grade nova. Buses `vocal` e master. Que a flag sozinha não muda a bateria, o
// baixo, a harmonia, os chops, os sintes nem o fx é a Propriedade 28; aqui também se confere.

private let flag: Set<FlagDoMotor.ID> = ["F-SWING-VOCAL"]
private let taxa = 44100.0

/// `round(compasso · 240 / bpm · taxa)`, meio-para-par, como a grade do motor.
private func amostra(_ compasso: Double, bpm: Double) -> Int { Int((compasso * 240 / bpm * taxa).rounded(.toNearestOrEven)) }

/// Roda a primitiva `swing_vocal` (o atraso das semicolcheias da voz) num canal e devolve a saída.
private func swingVocal(_ canal: [Float], bpm: Double, swing: Double, compassos: Int, fracao: Double? = nil) throws -> [Float] {
    let n = canal.count
    let handle = try #require(rm_audio_criar(1, Int64(n), taxa))
    defer { rm_audio_destruir(handle) }
    let destino = try #require(rm_audio_canal_mutavel(handle, 0))
    canal.withUnsafeBufferPointer { destino.update(from: $0.baseAddress!, count: n) }
    rm_audio_selar(handle)
    let fracaoJSON = fracao.map { ", \"fracao\": \($0)" } ?? ""
    let params = "{\"bpm\": \(bpm), \"swing\": \(swing), \"compassos\": \(compassos)\(fracaoJSON)}"
    var json: OpaquePointer?, audio: OpaquePointer?, erro: OpaquePointer?
    let status = rm_diagnostico(nil, "swing_vocal", params, handle, &json, &audio, &erro)
    _ = consumir(json)
    let mensagem = consumir(erro)
    guard status == RM_OK, let audio else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    defer { rm_audio_destruir(audio) }
    return Array(UnsafeBufferPointer(start: rm_audio_canal(audio, 0), count: Int(rm_audio_amostras(audio))))
}

@Suite("F-SWING-VOCAL (tarefa 36.7)", .serialized)
struct SwingVocalTests {
    @Test("a F-SWING-VOCAL está no catálogo do motor: sintoma 1, buses vocal e master, fixa e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-SWING-VOCAL" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-SWING-VOCAL", sintomas: [1], busesAlterados: ["vocal", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("ataques da voz contra a grade nova: um ataque numa semicolcheia ímpar reta vai para a posição com swing (o mesmo atraso das partes novas), e uma par e as bordas do compasso ficam")
    func ataquesNaGradeComSwing() throws {
        let bpm = 120.0, swing = 0.5, compassos = 1
        let fimDoCompasso = amostra(1, bpm: bpm)
        let semicolcheia = Double(fimDoCompasso) / 16
        // um ataque (impulso) em cada semicolcheia reta do compasso
        var entrada = [Float](repeating: 0, count: fimDoCompasso + 4096)
        let reta = (0..<16).map { amostra(Double($0) / 16, bpm: bpm) }
        for p in reta { entrada[p] = 1 }
        let saida = try swingVocal(entrada, bpm: bpm, swing: swing, compassos: compassos)
        #expect(saida.count == entrada.count)
        for k in 0..<16 {
            let atraso = (k % 2 != 0) ? swing : 0.0
            let comSwing = amostra((Double(k) + atraso) / 16, bpm: bpm)
            #expect(saida[comSwing] > 0.9, "o ataque da semicolcheia \(k) sumiu da posição com swing \(comSwing): \(saida[comSwing])")
            if k % 2 != 0 {
                #expect(comSwing > reta[k], "a semicolcheia ímpar \(k) não foi atrasada")
                #expect(abs(Double(comSwing - reta[k]) - swing * semicolcheia) <= 1, "o atraso da semicolcheia \(k) não é o swing")
                #expect(saida[reta[k]] < 0.5, "o ataque da semicolcheia ímpar \(k) ainda está na posição reta \(reta[k])")
            } else {
                #expect(comSwing == reta[k], "a semicolcheia par \(k) mudou de lugar")
            }
        }
    }

    @Test("a fração calibrável escala o atraso, e com swing ou fração em zero a voz não muda")
    func fracaoEZero() throws {
        let bpm = 120.0, compassos = 1
        let fimDoCompasso = amostra(1, bpm: bpm)
        let semicolcheia = Double(fimDoCompasso) / 16
        var entrada = [Float](repeating: 0, count: fimDoCompasso + 4096)
        let reta1 = amostra(1.0 / 16, bpm: bpm)
        entrada[reta1] = 1
        // metade do swing dá metade do atraso
        let meia = try swingVocal(entrada, bpm: bpm, swing: 0.5, compassos: compassos, fracao: 0.5)
        let destino = amostra((1.0 + 0.25) / 16, bpm: bpm)  // 0,5 · 0,5 = 0,25 de semicolcheia
        #expect(meia[destino] > 0.9 && abs(Double(destino - reta1) - 0.25 * semicolcheia) <= 1, "a fração 0,5 não deu metade do atraso")
        // swing 0 e fração 0 deixam a voz igual
        for (swing, fracao) in [(0.0, 1.0), (0.5, 0.0)] {
            let igual = try swingVocal(entrada, bpm: bpm, swing: swing, compassos: compassos, fracao: fracao)
            #expect(igual == entrada, "swing \(swing), fração \(fracao): a voz mudou")
        }
    }
}
