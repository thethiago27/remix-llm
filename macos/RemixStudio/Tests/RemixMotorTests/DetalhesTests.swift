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
        #expect(primeiro["tonica"]?.comoDoublePython == Double(analise.tonalidade.tonica) && primeiro["modo"]?.texto == analise.tonalidade.modo.rawValue,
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
        func posicao(_ v: JSONValor?) -> [Double] { (v?.lista ?? []).compactMap(\.comoDoublePython) }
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

private let nomesDasClasses = ["Dó", "Dó#", "Ré", "Ré#", "Mi", "Fá", "Fá#", "Sol", "Sol#", "Lá", "Lá#", "Si"]

/// As três classes mais fortes de um croma normalizado da triagem ({"Dó": 1.0, ...}).
private func tresMaisFortes(_ croma: ObjetoJSON) -> [Int] {
    croma.pares.compactMap { par in nomesDasClasses.firstIndex(of: par.chave).map { ($0, par.valor.comoDoublePython ?? 0) } }
        .sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
}

enum DetalhesDaTriagem {
    static let grupos = ["detalhes_triagem_tom", "detalhes_triagem_afinacao", "detalhes_triagem_contraste", "detalhes_triagem_atraso", "detalhes_triagem_forca"]

    /// Os detalhes nativos com as entradas da triagem: os stems do Demucs do Python e a análise que ela usou.
    static func detalhar(_ job: MetricasDaTriagem.Job, motor: MotorNativo) async throws -> (DetalhesDaAnalise, Analise) {
        let pasta = try job.pastaDosStems
        func abrir(_ nome: String) async throws -> AudioNativo { try await motor.decodificar(pasta.appendingPathComponent("\(nome).wav")) }
        let musica = try #require(MusicaReal.todas.first { $0.chave == job.chave })
        let mix = try await motor.decodificar(try #require(try musica.mp3DoMix()))
        let analise = try job.analise()
        let entrada = EntradaDaAnalise(mix: mix, vocal: try await abrir("vocals"), base: try await abrir("bass"), harmonia: try await abrir("other"),
                                       bateria: try await abrir("drums"))
        return (try await motor.detalharAnalise(entrada, analise: analise), analise)
    }
}

@Suite("Detalhes da análise contra a triagem de 28/11 (tarefa 30.5)", .serialized,
       .enabled(if: MetricasDaTriagem.disponivel && MusicaReal.todas.allSatisfy(\.disponivel)))
struct DetalhesDaTriagemTests {
    @Test("tom, classes fortes, afinação, blocos da grade, força do grave e baixo do pYIN reproduzem a triagem (Guess calibrou, Hot & Sexy confirma)",
          arguments: MetricasDaTriagem.jobs.map(\.chave))
    func reproduzATriagem(chave: String) async throws {
        let job = try #require(MetricasDaTriagem.jobs.first { $0.chave == chave })
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let (d, _) = try await DetalhesDaTriagem.detalhar(job, motor: motor)
        let m2 = try #require(try job.saida("m2").objeto), m2b = try #require(try job.saida("m2b").objeto), m4 = try #require(try job.saida("m4").objeto)
        let m5 = try #require(LeitorJSON.ler(String(contentsOf: MetricasDaTriagem.triagem.appendingPathComponent("m5_afinacao.json"), encoding: .utf8)).objeto?[job.rotulo]?.objeto)
        var c: [Comparacao] = []

        // tom: os 3 candidatos e a margem; as classes fortes, iguais
        let tom = try #require(d.objeto["tom"]?.objeto)
        let candidatos = try #require(tom["candidatos"]?.lista).compactMap(\.objeto)
        let top = try #require(m2["tom_harmonia_mais_baixo_top4"]?.lista).compactMap(\.lista)
        for (k, (nativo, triagem)) in zip(candidatos, top).enumerated() {
            let nome = "\(nomesDasClasses[Int(nativo["tonica"]?.comoDoublePython ?? -1)]) \(nativo["modo"]?.texto ?? "")"
            #expect(nome == triagem[1].texto, "\(chave): candidato \(k) \(nome), na triagem \(String(describing: triagem[1].texto))")
            c.append(.init(grupo: "detalhes_triagem_tom", nome: "r do candidato \(k)", nativo: nativo["r"]?.comoDoublePython, triagem: triagem[0].comoDoublePython))
        }
        c.append(.init(grupo: "detalhes_triagem_tom", nome: "margem", nativo: d.margemDoTom,
                       triagem: (top[0][0].comoDoublePython ?? .nan) - (top[1][0].comoDoublePython ?? .nan)))
        #expect(tom["classes_fortes_harmonia"]?.lista?.compactMap(\.comoDoublePython).map(Int.init) == tresMaisFortes(try #require(m2["croma_harmonia_normalizado"]?.objeto)))
        #expect(tom["classes_fortes_voz"]?.lista?.compactMap(\.comoDoublePython).map(Int.init) == tresMaisFortes(try #require(m2["croma_vocal_normalizado"]?.objeto)))
        if chave == "guess" { #expect(abs(d.margemDoTom - 0.006) <= 0.0015, "margem do tom de Guess: \(d.margemDoTom)") }

        // afinação: estimate_tuning com 60 bins por oitava; a triagem gravou bins × 100
        let porStem = try #require(d.objeto["afinacao_cents_por_stem"]?.objeto)
        for (stem, nome) in [("voz", "vocals"), ("harmonia", "other"), ("baixo", "bass")] {
            c.append(.init(grupo: "detalhes_triagem_afinacao", nome: "afinação \(stem)", nativo: porStem[stem]?.comoDoublePython,
                           triagem: m5[nome]?.objeto?["estimate_tuning_cents"]?.comoDoublePython.map { $0 / 5 }))
        }

        // grade: blocos de 8 compassos; o atraso só onde a grade trava (contraste de pelo menos 2 na triagem)
        let blocos = try #require(m2b["blocos_de_8"]?.lista).compactMap(\.objeto)
        let nativos = try #require(d.objeto["grade"]?.objeto?["blocos"]?.lista).compactMap(\.objeto)
        #expect(nativos.count == blocos.count)
        for (nativo, triagem) in zip(nativos, blocos) {
            let faixa = try #require(triagem["compassos"]?.texto)
            #expect(nativo["compassos"]?.lista?.compactMap(\.comoDoublePython).map { String(Int($0)) }.joined(separator: "-") == faixa)
            for (campo, chaveNativa) in [("agudo", nil as String?), ("grave", "grave")] {
                let n = chaveNativa.flatMap { nativo[$0]?.objeto } ?? nativo
                let contraste = triagem["contraste_\(campo)"]?.comoDoublePython
                c.append(.init(grupo: "detalhes_triagem_contraste", nome: "\(faixa) contraste \(campo)", nativo: n["contraste"]?.comoDoublePython, triagem: contraste))
                if let contraste, contraste >= 2 {
                    c.append(.init(grupo: "detalhes_triagem_atraso", nome: "\(faixa) atraso \(campo)", nativo: n["atraso_ms"]?.comoDoublePython,
                                   triagem: triagem["\(campo)_ms"]?.comoDoublePython))
                }
            }
            if chave == "hot-sexy" {
                // a trava cai nos compassos 80–97 (contraste de 1,3 a 1,5 na triagem); nos outros blocos fica de 2,24 (a introdução) a 8,07
                let perdeATrava = ["80-87", "88-95", "96-97"].contains(faixa)
                let contraste = try #require(nativo["contraste"]?.comoDoublePython)
                #expect(perdeATrava ? contraste < 2 : contraste >= 2, "Hot & Sexy, compassos \(faixa): contraste \(contraste)")
            }
        }
        let forca = try #require(m2b["forca_grave_por_tempo_do_compasso"]?.lista).compactMap(\.comoDoublePython)
        for (q, (a, b)) in zip(d.forcaDoGravePorTempo, forca).enumerated() {
            c.append(.init(grupo: "detalhes_triagem_forca", nome: "força do grave no tempo \(q + 1)", nativo: a, triagem: b))
        }

        // baixo: o pYIN do stem de baixo, compasso a compasso, igual ao da triagem
        let linhas = try #require(m4["compassos"]?.lista).compactMap(\.objeto)
        var iguais = 0, total = 0
        for linha in linhas {
            let origem = Int(try #require(linha["origem"]?.comoDoublePython))
            let pyin = Int(try #require(linha["baixo_pyin"]?.comoDoublePython))
            total += 1
            if d.baixo[origem].alternativo == pyin { iguais += 1 } else { print("DETALHES \(chave) baixo do compasso \(origem): nativo \(d.baixo[origem].alternativo), triagem \(pyin)") }
        }
        print("DETALHES \(chave): baixo do pYIN igual ao da triagem em \(iguais) de \(total) compassos")
        // M3 da R5b: o observado, e não 95% sem registro. O pYIN é determinístico: 40 de 40 compassos em "Guess" (a calibração) e 48 de 48 em "Hot & Sexy" (a confirmação)
        #expect(iguais == total, "\(chave): baixo igual em \(iguais) de \(total) (observado: todos, em Guess e em Hot & Sexy)")

        for grupo in DetalhesDaTriagem.grupos {
            let doGrupo = c.filter { $0.grupo == grupo }
            let pior = doGrupo.compactMap { x in x.erro.map { (x.nome, $0) } }.max { $0.1 < $1.1 }
            print("DETALHES \(chave) \(grupo): \(doGrupo.count) comparações, maior erro \(pior.map { "\($0.1) (\($0.0))" } ?? "-")")
        }
        for x in c {
            #expect((x.nativo == nil) == (x.triagem == nil), "\(chave) \(x.nome): nativo \(String(describing: x.nativo)), triagem \(String(describing: x.triagem))")
        }
        for grupo in DetalhesDaTriagem.grupos {
            let tolerancia = try Referencias.toleranciaDefinitiva(grupo)
            for x in c where x.grupo == grupo {
                if let erro = x.erro { #expect(erro <= tolerancia, "\(chave) \(x.nome): erro \(erro) acima da tolerância \(tolerancia) de \(grupo)") }
            }
        }
    }
}
