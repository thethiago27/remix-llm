import Foundation
import Testing
@testable import RemixCore

/// Não testa nada: grava em WAV cada músico de cada estilo numa volta de 8 compassos, para ouvir sem abrir um projeto.
/// `REMIX_ESCUTA_DOS_INSTRUMENTOS=/pasta swift test --filter EscutaDosInstrumentosTests`
@Suite("Escuta dos instrumentos", .enabled(if: ProcessInfo.processInfo.environment["REMIX_ESCUTA_DOS_INSTRUMENTOS"] != nil))
struct EscutaDosInstrumentosTests {
    @Test("grava um WAV por estilo e timbre", arguments: EstilosMusicais.ids)
    func gravar(estilo: String) async throws {
        let pasta = URL(fileURLWithPath: ProcessInfo.processInfo.environment["REMIX_ESCUTA_DOS_INSTRUMENTOS"]!)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let volta: [Acorde] = [.init(tonica: 9, qualidade: .menor), .init(tonica: 5, qualidade: .maior), .init(tonica: 0, qualidade: .maior), .init(tonica: 7, qualidade: .maior)]
        let analise = Analise(bpm: 120, tonalidade: Tonalidade(tonica: 9, modo: .menor), iniciosCompasso: (0...8).map { Double($0) * 2 },
                              secoes: [Secao(id: "S1", rotulo: "a", compassoInicio: 0, compassos: 8, energia: 0.7, vocal: 1)], duracao: 16,
                              notasBaixo: (0..<8).map { volta[$0 % 4].tonica }, acordes: (0..<8).map { volta[$0 % 4] })
        let bpm: Double = ["funk": 130, "trap": 140, "pop": 112][estilo] ?? 124
        var secao = SecaoDoPlano(nome: "drop", compassos: 8)
        secao.fonte = "S1"
        let preparo = PreparoDaGeracao(plano: Plano(bpm: bpm, secoes: [secao]), analise: analise)
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        for tipo in TipoDeInstrumento.allCases {
            for timbre in tipo == .bateria ? [estilo] : tipo.timbres {
                var instrumento = InstrumentoDoPlano(tipo: tipo)
                instrumento.estilo = estilo
                instrumento.timbre = timbre
                guard let parte = preparo.parte(instrumento, naSecao: 0), let audio = try? await MotorNativo.tocar(parte, bpm: bpm) else { continue }
                try await motor.gravarWAV(audio, em: pasta.appendingPathComponent("\(estilo)-\(tipo.rawValue)-\(timbre).wav"), bits: 24)
            }
        }
    }
}
