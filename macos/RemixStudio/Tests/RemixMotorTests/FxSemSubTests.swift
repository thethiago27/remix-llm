import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 34.10 (Componente 12, Requisitos 36.3 e 49.3): a F-FX-SEM-SUB tira dos efeitos o que fica abaixo de `L-FX-SEM-SUB-CROSSOVER-HZ`: da
// sirene e do riser, no bus `fx`, e do molhado (eco e reverb) dos chops e dos sintes. O seco dos chops e dos sintes não muda. O sintoma é o 3 da
// triagem, o grave embolado; a base é a dos botões FX Frequency, que mantêm o grave fora do eco e do reverb. Que a flag sozinha não muda a voz, a
// harmonia, a bateria nem o baixo é a Propriedade 28; aqui também se confere.

private let flag: Set<FlagDoMotor.ID> = ["F-FX-SEM-SUB"]
private let taxa = 44100.0

/// Roda a primitiva `fx_sem_sub` (o passa-alta da flag) num áudio estéreo e devolve o canal 0 da saída.
private func semSub(_ canal: [Float]) throws -> [Float] {
    let n = canal.count
    let handle = try #require(rm_audio_criar(2, Int64(n), taxa))
    defer { rm_audio_destruir(handle) }
    for c in 0..<2 {
        let destino = try #require(rm_audio_canal_mutavel(handle, Int32(c)))
        canal.withUnsafeBufferPointer { destino.update(from: $0.baseAddress!, count: n) }
    }
    rm_audio_selar(handle)
    var json: OpaquePointer?, audio: OpaquePointer?, erro: OpaquePointer?
    let status = rm_diagnostico(nil, "fx_sem_sub", "{}", handle, &json, &audio, &erro)
    _ = consumir(json)
    let mensagem = consumir(erro)
    guard status == RM_OK, let audio else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    defer { rm_audio_destruir(audio) }
    return Array(UnsafeBufferPointer(start: rm_audio_canal(audio, 0), count: Int(rm_audio_amostras(audio))))
}

/// A amplitude do componente de `hz` Hz no trecho de 1 s que começa em 0,5 s (um número inteiro de ciclos: sem vazamento entre os bins).
private func amplitude(_ x: [Float], _ hz: Double) -> Double {
    let inicio = Int(0.5 * taxa), n = Int(taxa)
    var re = 0.0, im = 0.0
    for k in 0..<n {
        let fase = 2 * Double.pi * hz * Double(k) / taxa
        re += Double(x[inicio + k]) * cos(fase)
        im -= Double(x[inicio + k]) * sin(fase)
    }
    return 2 * sqrt(re * re + im * im) / Double(n)
}

@Suite("F-FX-SEM-SUB (tarefa 34.10)", .serialized)
struct FxSemSubTests {
    @Test("a F-FX-SEM-SUB está no catálogo do motor: sintoma 3, buses fx, sintes, chops e master, fixa e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-FX-SEM-SUB" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-FX-SEM-SUB", sintomas: [3], busesAlterados: ["fx", "sintes", "chops", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("energia abaixo do crossover com tons de teste: o passa-alta da flag tira os tons abaixo dele (6 dB no crossover e 24 dB por oitava abaixo) e deixa os de cima")
    func tonsDeTeste() throws {
        let crossover = try Limiares.doBundle().valor("L-FX-SEM-SUB-CROSSOVER-HZ")
        let tons = [40.0, 80, 240, 1000]
        let entrada = (0..<Int(2 * taxa)).map { n -> Float in
            let t = Double(n) / taxa
            return Float(tons.reduce(0) { $0 + 0.2 * sin(2 * .pi * $1 * t) })
        }
        let saida = try semSub(entrada)
        let quedas = tons.map { 20 * log10(amplitude(entrada, $0) / amplitude(saida, $0)) }
        // a queda esperada: o grave ida e volta tem a amplitude |H|² do Butterworth de 2ª ordem, 1 / (1 + (f / crossover)⁴), e o que sai é o
        // resto, 1 - |H|², em amplitude
        let esperadas = tons.map { -20 * log10(1 - 1 / (1 + pow($0 / crossover, 4))) }
        print("F-FX-SEM-SUB, crossover \(crossover) Hz: queda dos tons \(tons) Hz \(quedas) dB; a conta dá \(esperadas) dB")
        for (i, tom) in tons.enumerated() {
            #expect(abs(quedas[i] - esperadas[i]) <= 0.5, "o tom de \(tom) Hz caiu \(quedas[i]) dB, e a conta dá \(esperadas[i]) dB")
        }
        #expect(quedas[0] >= 30 && quedas[3] <= 0.01, "\(quedas)")
    }
}
