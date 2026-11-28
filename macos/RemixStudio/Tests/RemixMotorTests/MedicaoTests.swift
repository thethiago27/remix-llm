import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 9.4: rm_medir_audio só com `lufs_integrado`, igual ao LUFS do pyloudnorm que a tarefa 6.5 já confere.

@Suite("rm_medir_audio")
struct MedicaoTests {
    private func seno(segundos: Double, amplitude: Float, taxa: Double = 44100, canais: Int = 1) throws -> AudioNativo {
        try AudioNativo.construir(canais: canais, amostras: Int(segundos * taxa), taxa: taxa) { _, buffer in
            for i in buffer.indices { buffer[i] = amplitude * Float(sin(2 * Double.pi * 997 * Double(i) / taxa)) }
        }
    }

    @Test("o LUFS de um seno sai como o do pyloudnorm, igual ao da primitiva de diagnóstico, e o ganho soma em dB")
    func lufsDeUmSeno() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let audio = try seno(segundos: 3, amplitude: 0.5)
        let medido = try #require(try await motor.medir(audio).lufsIntegrado)
        // valor do pyloudnorm 0.2.0 para o mesmo sinal float32 (seno de 997 Hz, amplitude 0,5, 3 s, 44.100 Hz): -9.073003738035299
        #expect(abs(medido - (-9.073003738035299)) < 1e-6, "medido \(medido)")
        let diagnostico = try diagnosticar("lufs", entrada: audio.handle)
        #expect(medido == numero(diagnostico["lufs"]), "rm_medir_audio e a primitiva lufs usam o mesmo código")
        let metade = try seno(segundos: 3, amplitude: 0.25)
        let medidoMetade = try #require(try await motor.medir(metade).lufsIntegrado)
        #expect(abs((medido - medidoMetade) - 20 * log10(2.0)) < 0.001)
    }

    @Test("silêncio vira nil, áudio com menos de 0,4 s e métrica desconhecida viram erro com mensagem")
    func casosDeBorda() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let silencio = try seno(segundos: 2, amplitude: 0)
        #expect(try await motor.medir(silencio).lufsIntegrado == nil)
        let curto = try seno(segundos: 0.39, amplitude: 0.5)
        let erro = await #expect(throws: ErroDoMotor.self) { try await motor.medir(curto) }
        #expect(erro == .entrada("Áudio curto demais para medir loudness (mínimo de 0,4 s)."))
        let limite = try seno(segundos: 0.4, amplitude: 0.5)
        #expect(try await motor.medir(limite).lufsIntegrado != nil)

        // métricas v2 ainda não existem: a ABI diz isso, sem inventar número
        let motorC = rm_motor_criar(nil)
        defer { rm_motor_destruir(motorC) }
        var json: OpaquePointer?, mensagem: OpaquePointer?
        let status = rm_medir_audio(motorC, nil, limite.handle, #"{"metricas": ["lufs_integrado", "momentary"]}"#, &json, &mensagem)
        #expect(status == RM_ERRO_ENTRADA && json == nil)
        #expect(consumir(mensagem) == "Métrica ainda não implementada: momentary.")
        // opções ausentes: o padrão é lufs_integrado
        var padrao: OpaquePointer?, semErro: OpaquePointer?
        #expect(rm_medir_audio(motorC, nil, limite.handle, nil, &padrao, &semErro) == RM_OK)
        let texto = consumir(padrao)
        #expect(texto.hasPrefix(#"{"lufs_integrado":"#))
        // áudio não selado e ponteiros nulos
        let aberto = rm_audio_criar(1, 44100, 44100)
        defer { rm_audio_destruir(aberto) }
        var j2: OpaquePointer?, e2: OpaquePointer?
        #expect(rm_medir_audio(motorC, nil, aberto, nil, &j2, &e2) == RM_ERRO_ENTRADA)
        _ = consumir(e2)
        var e3: OpaquePointer?
        #expect(rm_medir_audio(motorC, nil, nil, nil, nil, &e3) == RM_ERRO_ENTRADA)
        _ = consumir(e3)
    }

    @Test("a música de teste do motor mede o mesmo pelo Swift e pela primitiva, em todos os stems")
    func musicaDeTeste() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        for audio in [mix, stems.drums, stems.bass, stems.other, stems.vocals] {
            let medido = try #require(try await motor.medir(audio).lufsIntegrado)
            #expect(medido == numero(try diagnosticar("lufs", entrada: audio.handle)["lufs"]))
            #expect(medido > -60 && medido < 0)
        }
    }
}
