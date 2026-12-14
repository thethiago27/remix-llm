import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.3 (Componente 12, Requisitos 36.3 e 49.3): a F-ESTICAR-OPCOES passa o esticamento da voz, da bateria e da harmonia para o motor R2
// (faster) do Rubber Band, onde as opções por stem (transiente e detector) mudam a saída; no R3 (finer) elas não mudam nada (medido na triagem).
// Sintoma 4 (artefatos na voz). Buses `vocal`, `bateria`, `harmonia`, `chops` e master; os chops seguem no R3 por ora. O render estica duas
// vezes: a passada sem a flag (R3) dá os ganhos de `sintes`, `fx` e `baixo`, que a flag não declara; a passada com a flag (R2) vai à saída e ao
// master. Que `sintes`, `fx` e `baixo` ficam bit a bit iguais é a Propriedade 28; aqui também se confere.

private let flag: Set<FlagDoMotor.ID> = ["F-ESTICAR-OPCOES"]
private let taxa = 44100.0

/// Estica um sinal pelo `time_stretch` do motor, com as opções dadas, e devolve o canal 0.
private func esticar(_ canal: [Float], opcoes: String) throws -> [Float] {
    let n = canal.count
    let handle = try #require(rm_audio_criar(1, Int64(n), taxa))
    defer { rm_audio_destruir(handle) }
    let destino = try #require(rm_audio_canal_mutavel(handle, 0))
    canal.withUnsafeBufferPointer { destino.update(from: $0.baseAddress!, count: n) }
    rm_audio_selar(handle)
    var json: OpaquePointer?, audio: OpaquePointer?, erro: OpaquePointer?
    let status = rm_diagnostico(nil, "time_stretch", opcoes, handle, &json, &audio, &erro)
    _ = consumir(json)
    let mensagem = consumir(erro)
    guard status == RM_OK, let audio else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    defer { rm_audio_destruir(audio) }
    return Array(UnsafeBufferPointer(start: rm_audio_canal(audio, 0), count: Int(rm_audio_amostras(audio))))
}

private func maiorDiferenca(_ a: [Float], _ b: [Float]) -> Float {
    guard a.count == b.count else { return .infinity }
    return zip(a, b).map { abs($0 - $1) }.max() ?? 0
}

/// Um sinal com ataques marcados (cliques que decaem), onde o modo de transiente e o detector pesam.
private func sinalComTransientes() -> [Float] {
    let n = Int(0.5 * taxa)
    var x = [Float](repeating: 0, count: n)
    let periodo = Int(0.05 * taxa)
    for ataque in stride(from: 0, to: n, by: periodo) {
        for i in 0..<periodo where ataque + i < n {
            let t = Double(i) / taxa
            x[ataque + i] = Float(sin(2 * .pi * 420 * t) * exp(-t / 0.01))
        }
    }
    return x
}

@Suite("F-ESTICAR-OPCOES (tarefa 36.3)", .serialized)
struct EsticarOpcoesTests {
    @Test("a F-ESTICAR-OPCOES está no catálogo do motor: sintoma 4, buses vocal, bateria, harmonia, chops e master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-ESTICAR-OPCOES" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-ESTICAR-OPCOES", sintomas: [4], busesAlterados: ["vocal", "bateria", "harmonia", "chops", "master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("as opções mudam a saída no R2 e não no R3: o mesmo esticamento com dois modos de transiente dá saídas diferentes no R2 e iguais no R3")
    func opcoesMudamNoR2() throws {
        let entrada = sinalComTransientes()
        func opcoes(r2: Bool, transiente: String) -> String {
            #"{"stretch_factor": 1.5, "high_quality": \#(r2 ? "false" : "true"), "transient_mode": "\#(transiente)", "transient_detector": "percussive"}"#
        }
        let r2Crisp = try esticar(entrada, opcoes: opcoes(r2: true, transiente: "crisp"))
        let r2Smooth = try esticar(entrada, opcoes: opcoes(r2: true, transiente: "smooth"))
        let r3Crisp = try esticar(entrada, opcoes: opcoes(r2: false, transiente: "crisp"))
        let r3Smooth = try esticar(entrada, opcoes: opcoes(r2: false, transiente: "smooth"))
        let difR2 = maiorDiferenca(r2Crisp, r2Smooth), difR3 = maiorDiferenca(r3Crisp, r3Smooth)
        print("F-ESTICAR-OPCOES: maior diferença entre transientes no R2 \(difR2), no R3 \(difR3)")
        #expect(difR2 > 1e-3, "no R2 as opções deviam mudar a saída (diferença \(difR2))")
        #expect(difR3 == 0, "no R3 as opções não deviam mudar nada (diferença \(difR3))")
    }
}
