import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 30.5: `rm_detalhar_analise` (Modelo 8, Função 11). Na música sintética: formato, um bloco a cada 8 compassos, uma entrada de baixo por compasso,
// o mesmo JSON nas duas execuções e a análise v1 intacta; frases e pausas num vocal sintético; o cache em `detalhes/`. Nas duas músicas reais, contra os
// números da triagem, com as entradas dela: margem do tom de 0,006 em "Guess", trava perdida nos compassos 80–97 de "Hot & Sexy", classes fortes,
// afinação de referência, força do grave por tempo e o baixo do pYIN. As tolerâncias foram calibradas em "Guess" e confirmadas em "Hot & Sexy".

@Suite("Detalhes da análise (tarefa 30.5)", .serialized)
struct DetalhesTests {
    @Test("na música sintética: um bloco a cada 8 compassos, uma entrada de baixo por compasso, o mesmo JSON duas vezes e a análise v1 intacta")
    func sintetica() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let entrada = EntradaDaAnalise(mix: mix, vocal: stems.vocals, base: stems.bass, harmonia: stems.other, bateria: stems.drums)
        let antes = try await motor.analisarJSON(entrada)
        let analise = try Analise(json: try LeitorJSON.ler(antes))
        let d = try await motor.detalharAnalise(entrada, analise: analise)
        let compassos = analise.iniciosCompasso.count - 1
        #expect(d.blocos.count == (compassos + 7) / 8)
        for (k, bloco) in d.blocos.enumerated() {
            #expect(bloco.compassos == (8 * k)...min(8 * k + 7, compassos - 1))
            #expect(abs(bloco.atrasoMs) <= 80 && bloco.contraste > 0)
        }
        #expect(d.forcaDoGravePorTempo.count == 4 && d.forcaDoGravePorTempo.max() == 1)
        #expect(d.baixo.count == compassos && d.baixo.map(\.analise) == analise.notasBaixo)
        for b in d.baixo { if let c = b.confianca { #expect(c >= 0 && c <= 1) } }
        #expect(d.margemDoTom >= 0)
        let candidatos = try #require(d.objeto["tom"]?.objeto?["candidatos"]?.lista)
        #expect(candidatos.count == 3)
        let primeiro = try #require(candidatos.first?.objeto)
        #expect(primeiro["tonica"]?.comoNumero == Double(analise.tonalidade.tonica) && primeiro["modo"]?.texto == analise.tonalidade.modo.rawValue,
                "o melhor candidato é o tom da análise v1")
        #expect(try await motor.detalharAnalise(entrada, analise: analise).texto == d.texto, "a mesma entrada deu outro JSON")
        #expect(try await motor.analisarJSON(entrada) == antes, "a análise v1 mudou")
    }

    @Test("frases e pausas: um silêncio de 300 ms vira pausa e um de 60 ms não corta a frase; as posições saem em [compasso, tempo]")
    func frasesEPausas() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        // 4 compassos de 2 s; voz de 0,5 s a 3,0 s com um buraco de 60 ms em 1,5 s, e de 3,3 s a 7,0 s
        let taxa = 44100.0
        let voz = try tons(segundos: 8, frequencias: [220, 660], amplitudes: [0.3, 0.1]) { i in
            let t = Double(i) / taxa
            let soa = (t >= 0.5 && t < 3.0 && !(t >= 1.5 && t < 1.56)) || (t >= 3.3 && t < 7.0)
            return soa ? 1 : 0
        }
        let analise = try Analise(json: [
            "bpm": 120.0, "tonalidade": ["tonica": 9, "modo": "menor"], "inicios_compasso": [0.0, 2.0, 4.0, 6.0, 8.0],
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.5, "vocal": 0.5]],
            "duracao": 8.0, "notas_baixo": [-1, -1, -1, -1], "acordes": [[9, "menor"], [9, "menor"], [9, "menor"], [9, "menor"]],
        ])
        let d = try await motor.detalharAnalise(EntradaDaAnalise(mix: voz, vocal: voz), analise: analise)
        let secao = try #require(d.objeto["frases_vocais"]?.lista?.first?.objeto)
        let frases = try #require(secao["frases"]?.lista), pausas = try #require(secao["pausas"]?.lista)
        func posicao(_ v: JSONValor?) -> [Double] { (v?.lista ?? []).compactMap(\.comoNumero) }
        #expect(frases.count == 2, "frases: \(frases)")
        #expect(pausas.count == 3, "pausas: \(pausas)")
        #expect(posicao(frases.first?.objeto?["inicio"]) == [0, 1.0])
        #expect(posicao(frases.first?.objeto?["fim"]) == [1, 2.0])
        #expect(posicao(frases.last?.objeto?["inicio"]) == [1, 2.6])
        #expect(posicao(frases.last?.objeto?["fim"]) == [3, 2.0])
    }

    @Test("o cache em detalhes/ grava num temporário e renomeia, lê de volta os mesmos detalhes, e outra bateria muda a assinatura")
    func cache() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("detalhes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        var urls: [String: URL] = [:]
        for (nome, audio) in [("mix", mix), ("vocals", stems.vocals), ("bass", stems.bass), ("other", stems.other), ("drums", stems.drums)] {
            let url = pasta.appendingPathComponent("\(nome).wav")
            try await motor.gravarWAV(audio, em: url, bits: 16)
            urls[nome] = url
        }
        let mixURL = try #require(urls["mix"])
        let analise = try await motor.analisar(EntradaDaAnalise(mix: try await motor.decodificar(mixURL)))
        let cache = CacheDeDetalhes(pasta: pasta.appendingPathComponent("detalhes"))
        let (primeiro, doCache1) = try await cache.detalharComCache(motor: motor, mix: mixURL, vocal: urls["vocals"], base: urls["bass"], harmonia: urls["other"],
                                                                    bateria: urls["drums"], analise: analise)
        let (segundo, doCache2) = try await cache.detalharComCache(motor: motor, mix: mixURL, vocal: urls["vocals"], base: urls["bass"], harmonia: urls["other"],
                                                                   bateria: urls["drums"], analise: analise)
        #expect(!doCache1 && doCache2 && segundo == primeiro)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.pasta.path).filter { $0.hasSuffix(".tmp") }.isEmpty)
        let comBateria = try CacheDeDetalhes.assinatura(mix: mixURL, vocal: urls["vocals"], base: urls["bass"], harmonia: urls["other"], bateria: urls["drums"])
        let semBateria = try CacheDeDetalhes.assinatura(mix: mixURL, vocal: urls["vocals"], base: urls["bass"], harmonia: urls["other"])
        let daAnalise = try CacheDeAnalise.assinaturaDaAnalise(mix: mixURL, vocal: urls["vocals"], base: urls["bass"], harmonia: urls["other"])
        #expect(comBateria != semBateria)
        #expect(!comBateria.isEmpty && comBateria != daAnalise, "a assinatura dos detalhes não pode colidir com a da análise")
    }

    @Test("rm_detalhar_analise sem mix, sem análise ou com áudio aberto dá RM_ERRO_ENTRADA e deixa a saída nula")
    func erros() async throws {
        let motorC = rm_motor_criar(nil)
        defer { rm_motor_destruir(motorC) }
        let aberto = rm_audio_criar(1, 44100, 44100)
        defer { rm_audio_destruir(aberto) }
        var saida: OpaquePointer?, erro: OpaquePointer?
        var e = RMEntradaAnalise(mix: aberto, vocal: nil, base: nil, harmonia: nil, bateria: nil)
        #expect(rm_detalhar_analise(motorC, nil, &e, #"{"bpm": 120}"#, &saida, &erro) == RM_ERRO_ENTRADA && saida == nil)
        _ = consumir(erro)
        #expect(rm_detalhar_analise(motorC, nil, &e, nil, &saida, &erro) == RM_ERRO_ENTRADA && saida == nil)
        _ = consumir(erro)
    }
}

