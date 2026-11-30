import CryptoKit
import Foundation
import Testing
@testable import RemixCore

// Tarefa 16.2: o render nativo contra as fixtures de `render/sintetica/*.json` (o Python, tarefa 2.7) para a música sintética e todos os planos de
// teste. Tolerâncias do design (seção "Tolerâncias"): comprimentos, marcos e MIDI iguais; LUFS por seção e por bus a 0,2 LU; problemas da crítica iguais.
// As músicas reais só rodam com `.stems/referencias/` (o `.enabled(if:)` abaixo).

/// Diferença máxima aceita entre o LUFS do nativo e o do Python por seção e por bus.
private let toleranciaDeLUFS = (try? Referencias.toleranciaDefinitiva("render")) ?? 0.2  // fixada no manifesto (critério 47.2)

/// Os casos de `analise/empates.json` com `"etapa": "render"`: rótulo (`"<seção>: bus <nome>"` ou `"critica"`) aceito para a música.
private func empatesDoRender(_ musica: String) throws -> Set<String> {
    let url = Referencias.versionada("analise/empates.json")
    let itens = (try lerJSONExato(url) as? [String: Any])?["empates"] as? [[String: Any]] ?? []
    return Set(itens.filter { $0["musica"] as? String == musica && $0["etapa"] as? String == "render" }.compactMap { $0["rotulo"] as? String })
}

private func conferirLUFS(_ obtido: Double?, _ esperado: JSONValor?, _ rotulo: String, maior: inout Double, aceitos: Set<String> = [], chave: String = "") {
    switch (obtido, esperado?.comoDoublePython) {
    case (nil, nil): return
    case (let a?, let b?):
        if abs(a - b) > toleranciaDeLUFS, aceitos.contains(chave) {
            print("EMPATE REGISTRADO \(rotulo): nativo \(a) contra Python \(b) (diferença \(abs(a - b)) LU)")
            return
        }
        maior = max(maior, abs(a - b))
        #expect(abs(a - b) <= toleranciaDeLUFS, "\(rotulo): nativo \(a) contra Python \(b)")
    default:
        Issue.record("\(rotulo): nativo \(String(describing: obtido)) contra Python \(String(describing: esperado))")
    }
}

/// Renderiza o plano do resumo e confere tudo o que o design exige contra o que o Python gravou.
private func conferirRender(_ resumo: ResumoDoRenderDePython, nome: String, motor: MotorNativo, analise: Analise, stems: StemsDoRender,
                            analiseNativa: Bool = false, aceitos: Set<String> = []) async throws -> ResultadoDoRender {
        let plano = try MusicaSinteticaDeRender.plano(resumo.plano)
        let todosOsBuses = ["baixo", "bateria", "chops", "fx", "harmonia", "sintes", "vocal"]
        let r = try await motor.renderizar(analise: analise, plano: plano, stems: stems,
                                                  opcoes: OpcoesDeRender(buses: todosOsBuses))

        // comprimentos e marcos: iguais
        #expect(r.master.amostras == Int(resumo.numero("comprimento_amostras")), "\(nome): comprimento do master")
        #expect(r.fimMusical == Int(resumo.numero("fim_musical")))
        #expect(r.lufsAlvo == resumo.numero("lufs_alvo"))
        #expect(r.master.canais == 2 && r.master.taxa == 44100)
        let marcosEsperados = try #require(resumo.json["marcos"]?.lista)
        #expect(r.marcos.count == marcosEsperados.count)
        for (obtido, esperado) in zip(r.marcos, marcosEsperados) {
            let e = try #require(esperado.objeto)
            #expect(obtido.nome == e["nome"]?.texto && obtido.compassos == Int(e["compassos"]?.comoDoublePython ?? -1))
            if analiseNativa {  // os inícios de compasso da análise nativa diferem do Python em até 1 ms (Property 19)
                #expect(abs(obtido.inicioS - (e["inicio_s"]?.comoDoublePython ?? .infinity)) <= 0.001, "\(nome): marco \(obtido.nome)")
            } else {
                #expect(obtido.inicioS == e["inicio_s"]?.comoDoublePython, "\(nome): marco \(obtido.nome)")
            }
            #expect(obtido.fonte == e["fonte"]?.texto && obtido.vocal == e["vocal"]?.texto)
        }
        #expect(r.nomesDosBuses == (resumo.json["buses"]?.lista ?? []).compactMap(\.texto), "\(nome): buses")

        // limites do render (Propriedade 14)
        var pico: Float = 0
        for canal in 0..<2 {
            r.master.comCanal(canal) { amostras in
                for x in amostras {
                    #expect(x.isFinite)
                    pico = max(pico, abs(x))
                }
            }
        }
        #expect(pico <= 0.99)

        // LUFS por bus (integrado) e por seção (mix e cada bus), a 0,2 LU
        var maior = 0.0
        let fim = r.fimMusical
        let porBus = try #require(resumo.json["lufs_integrado_por_bus"]?.objeto)
        for (bus, esperado) in porBus.pares {
            let audio = try #require(r.buses[bus], "\(nome): falta o bus \(bus)")
            conferirLUFS(try await lufsDoTrecho(audio, de: 0, ate: fim, motor: motor), esperado, "\(nome): bus \(bus)", maior: &maior)
        }
        for esperado in try #require(resumo.json["secoes"]?.lista) {
            let s = try #require(esperado.objeto)
            let a = Int(s["inicio_amostra"]?.comoDoublePython ?? 0), b = Int(s["fim_amostra"]?.comoDoublePython ?? 0)
            let titulo = "\(nome)/\(s["nome"]?.texto ?? "?")"
            conferirLUFS(try await lufsDoTrecho(r.master, de: a, ate: b, motor: motor), s["lufs_mix"], "\(titulo): mix", maior: &maior,
                         aceitos: aceitos, chave: "\(s["nome"]?.texto ?? "?"): mix")
            for (bus, valor) in try #require(s["lufs_por_bus"]?.objeto).pares {
                let audio = try #require(r.buses[bus])
                conferirLUFS(try await lufsDoTrecho(audio, de: a, ate: b, motor: motor), valor, "\(titulo): bus \(bus)", maior: &maior,
                             aceitos: aceitos, chave: "\(s["nome"]?.texto ?? "?"): bus \(bus)")
            }
        }

        // a crítica: as métricas brutas do motor passam pelo `julgarCritica` e dão os mesmos problemas e o mesmo texto do Python
        let metricas = try #require(r.metricas)
        let relatorio = julgarCritica(metricas, plano: plano, analise: analise)
        let criticaEsperada = try #require(resumo.json["critica"]?.objeto)
        let problemasDoPython = (criticaEsperada["problemas"]?.lista ?? []).compactMap(\.texto)
        if relatorio.problemas != problemasDoPython, aceitos.contains("critica") {
            print("EMPATE REGISTRADO \(nome): crítica nativa \(relatorio.problemas) contra Python \(problemasDoPython)")
            #expect(relatorio.problemas.count == problemasDoPython.count, "\(nome): a crítica precisa ter os mesmos problemas, só com números diferentes")
        } else {
            #expect(relatorio.problemas == problemasDoPython, "\(nome): problemas da crítica")
        }
        #expect(relatorio.ok == (resumo.json["critica_ok"] == .booleano(true)))

        // o hash do master não é exigido (vale a tolerância acima), mas o teste registra se a porta ficou bit a bit: `base.sha256_array`
        var bytes = Data("<f4(2, \(r.master.amostras))".utf8)
        for canal in 0..<2 { r.master.comCanal(canal) { bytes.append(Data(buffer: $0)) } }
        let sha = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let bitABit = sha == resumo.json["sha256_do_master_float32"]?.texto
        print("PARIDADE \(nome): maior diferença de LUFS \(maior) LU; master bit a bit: \(bitABit)")
        return r
}

@Suite("Paridade do render com o Python (música sintética)", .serialized)
struct ParidadeDoRenderTests {
    @Test("render de cada plano de teste: comprimentos, marcos, LUFS por seção e por bus, crítica e limites", arguments: ResumoDoRenderDePython.nomes)
    func renderDoPlano(nome: String) async throws {
        let musica = try await MusicaSinteticaDeRender.criar()
        _ = try await conferirRender(try ResumoDoRenderDePython(nome), nome: nome, motor: musica.motor, analise: musica.analise, stems: musica.stems)
    }

    @Test("os mesmos planos com a análise NATIVA no lugar da do Python (tarefa 19.9): os critérios da Fase 3 continuam valendo", arguments: ResumoDoRenderDePython.nomes)
    func renderDoPlanoComAnaliseNativa(nome: String) async throws {
        let musica = try await MusicaSinteticaDeRender.criar()
        let nativa = try await musica.motor.analisar(try await VarianteDeAnalise.completa.entrada(musica.motor))
        _ = try await conferirRender(try ResumoDoRenderDePython(nome), nome: "\(nome) (análise nativa)", motor: musica.motor, analise: nativa, stems: musica.stems,
                                     analiseNativa: true)
    }
}

/// As duas músicas reais dos jobs de 27/11 ("Guess" e "Hot & Sexy"): o plano da GUI, a análise do Python e os stems do Demucs, todos locais.
struct MusicaReal {
    let chave: String
    let job: String
    let pastaDosStems: String

    static let todas = [MusicaReal(chave: "guess", job: "5be1a1ff214444f2", pastaDosStems: "Guess_featuring"),
                        MusicaReal(chave: "hot-sexy", job: "e1358f4eed6c4985", pastaDosStems: "Hot___Sexy")]

    var repositorio: URL { Referencias.versionadas.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    /// O plano da GUI de 27/11 desta música, na linha de base (`qualidade/jobs/<job>/plano.json`, igual ao de `.stems/gui/jobs/`).
    var planoDoJob: URL { Referencias.local("qualidade/jobs/\(job)/plano.json") }

    var disponivel: Bool {
        FileManager.default.fileExists(atPath: Referencias.local("\(chave)/render/job_\(job).json").path)
            && FileManager.default.fileExists(atPath: planoDoJob.path)
            && (try? stems()) != nil
    }

    /// Os stems do Demucs do Python desta música, da cópia conferida de `qualidade/entradas-2026-11-30/` (Q3): antes eram os de `.stems/htdemucs/`.
    func stems() throws -> URL {
        let pasta = EntradasDaTriagem.raiz.appendingPathComponent("htdemucs")
        guard let nome = try FileManager.default.contentsOfDirectory(atPath: pasta.path).first(where: { $0.hasPrefix(pastaDosStems) }) else {
            throw EntradasDaTriagem.Ausente(o: "os stems de \(chave) em \(pasta.path)")
        }
        for wav in ["bass", "drums", "other", "vocals"] { _ = try EntradasDaTriagem.conferido("htdemucs/\(nome)/\(wav).wav") }
        return pasta.appendingPathComponent(nome)
    }

    func carregar(motor: MotorNativo) async throws -> (analise: Analise, plano: JSONValor, stems: StemsDoRender) {
        let analise = try Analise(json: LeitorJSON.ler(String(contentsOf: Referencias.local("\(chave)/analise/analise.json"), encoding: .utf8)))
        let plano = try LeitorJSON.ler(String(contentsOf: planoDoJob, encoding: .utf8))
        let pasta = try stems()
        func carregar(_ nome: String) async throws -> AudioNativo {
            try await motor.converter(try await motor.decodificar(pasta.appendingPathComponent("\(nome).wav")), taxa: 44100, canais: 2)
        }
        return (analise, plano, StemsDoRender(vocal: try await carregar("vocals"), bateria: try await carregar("drums"), harmonia: try await carregar("other")))
    }
}

@Suite("Paridade do render com o Python (músicas reais)", .serialized, .enabled(if: Referencias.locaisDisponiveis && MusicaReal.todas.allSatisfy(\.disponivel)))
struct ParidadeDoRenderComMusicasReaisTests {
    @Test("os planos dos jobs de 27/11: LUFS por seção e por bus, crítica e marcos, e o WAV do Python como medida de proximidade", arguments: MusicaReal.todas.map(\.chave))
    func job(chave: String) async throws {
        let musica = try #require(MusicaReal.todas.first { $0.chave == chave })
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 2048)
        let (analise, plano, stems) = try await musica.carregar(motor: motor)
        var resumo = try ResumoDoRenderDePython("job_\(musica.job)", url: Referencias.local("\(chave)/render/job_\(musica.job).json"))
        resumo = ResumoDoRenderDePython(nome: resumo.nome, json: resumo.json, plano: plano)
        let r = try await conferirRender(resumo, nome: "job \(musica.job)", motor: motor, analise: analise, stems: stems)

        // o `remix_captura.wav` (PCM_24) é o master do Python: a diferença em dB mostra quão perto o nativo ficou, sem asserção além do LUFS acima
        let python = try await motor.decodificar(Referencias.local("\(chave)/render/remix_captura.wav"))
        #expect(python.amostras == r.master.amostras)
        var sinal = 0.0, ruido = 0.0, maior: Float = 0
        for canal in 0..<2 {
            let a = r.master.copiarCanal(canal), b = python.copiarCanal(canal)
            for i in 0..<min(a.count, b.count) {
                sinal += Double(b[i]) * Double(b[i])
                ruido += Double(a[i] - b[i]) * Double(a[i] - b[i])
                maior = max(maior, abs(a[i] - b[i]))
            }
        }
        print("PARIDADE job \(musica.job): SNR do master nativo contra o WAV do Python \(ruido == 0 ? Double.infinity : 10 * log10(sinal / ruido)) dB, maior diferença \(maior)")
    }

    @Test("os jobs de 27/11 com a análise NATIVA no lugar da do Python (tarefa 19.9): LUFS por seção e por bus, crítica e marcos", arguments: MusicaReal.todas.map(\.chave))
    func jobComAnaliseNativa(chave: String) async throws {
        let musica = try #require(MusicaReal.todas.first { $0.chave == chave })
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 2048)
        let (_, plano, stems) = try await musica.carregar(motor: motor)
        let nativa = try await motor.analisar(try await musica.entradaDaAnalise(motor))
        var resumo = try ResumoDoRenderDePython("job_\(musica.job)", url: Referencias.local("\(chave)/render/job_\(musica.job).json"))
        resumo = ResumoDoRenderDePython(nome: resumo.nome, json: resumo.json, plano: plano)
        _ = try await conferirRender(resumo, nome: "job \(musica.job) (análise nativa)", motor: motor, analise: nativa, stems: stems, analiseNativa: true,
                                     aceitos: try empatesDoRender("\(chave)-analise-nativa"))
    }
}
