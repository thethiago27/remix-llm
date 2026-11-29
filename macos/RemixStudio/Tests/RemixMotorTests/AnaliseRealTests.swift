import CryptoKit
import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 19.5 (músicas reais): a análise nativa de "Guess" e "Hot & Sexy" contra a do Python, com as metas de concordância da seção
// "Fidelidade": BPM a 0,1%, início de compasso com mediana de 2 ms, acordes e baixo iguais em 95% dos compassos, limites de seção
// iguais em 90% e tom igual. Só roda com `.stems/referencias/` e os MP3 das sessões da GUI.

extension MusicaReal {
    /// O MP3 do mix: o arquivo das sessões da GUI cujo SHA-256 é o que o Python decodificou (`decodificacao.json`).
    func mp3DoMix() throws -> URL? {
        let info = try lerJSONExato(Referencias.local("\(chave)/decodificacao.json")) as! [String: Any]
        let nome = info["arquivo"] as! String
        let hash = info["sha256_mp3"] as! String
        let sessoes = repositorio.appendingPathComponent(".stems/gui/sessoes")
        for pasta in (try? FileManager.default.contentsOfDirectory(atPath: sessoes.path)) ?? [] {
            let url = sessoes.appendingPathComponent(pasta).appendingPathComponent(nome)
            guard let dados = try? Data(contentsOf: url) else { continue }
            if SHA256.hash(data: dados).map({ String(format: "%02x", $0) }).joined() == hash { return url }
        }
        return nil
    }

    var temMP3: Bool { ((try? mp3DoMix()) ?? nil) != nil }

    /// As entradas da análise: mix, vocal, bass e other do Demucs, como o `web.py` as monta.
    func entradaDaAnalise(_ motor: MotorNativo) async throws -> EntradaDaAnalise {
        let mix = try await motor.decodificar(try #require(try mp3DoMix()))
        let pasta = try stems()
        func stem(_ nome: String) async throws -> AudioNativo { try await motor.decodificar(pasta.appendingPathComponent("\(nome).wav")) }
        return EntradaDaAnalise(mix: mix, vocal: try await stem("vocals"), base: try await stem("bass"), harmonia: try await stem("other"))
    }
}

/// O que as metas de concordância medem entre a análise nativa e a do Python.
struct ConcordanciaDaAnalise: CustomStringConvertible {
    let erroDoBPM: Double
    let medianaDosInicios: Double
    let piorInicio: Double
    let acordes: Double
    let baixo: Double
    let limitesDeSecao: Double
    let tomIgual: Bool
    let compassos: (nativo: Int, python: Int)

    init(nativa: Analise, python: Analise) {
        erroDoBPM = abs(nativa.bpm - python.bpm) / python.bpm
        compassos = (nativa.nCompassos, python.nCompassos)
        let n = min(nativa.iniciosCompasso.count, python.iniciosCompasso.count)
        let d = (0..<n).map { abs(nativa.iniciosCompasso[$0] - python.iniciosCompasso[$0]) }.sorted()
        medianaDosInicios = d.isEmpty ? .infinity : d[d.count / 2]
        piorInicio = d.last ?? .infinity
        func iguais<T: Equatable>(_ a: [T], _ b: [T]) -> Double {
            guard !b.isEmpty else { return 1 }
            return Double(zip(a, b).filter { $0 == $1 }.count) / Double(b.count)
        }
        acordes = iguais(nativa.acordes, python.acordes)
        baixo = iguais(nativa.notasBaixo, python.notasBaixo)
        let a = Set(nativa.secoes.map(\.compassoInicio)), b = Set(python.secoes.map(\.compassoInicio))
        limitesDeSecao = b.isEmpty ? 1 : Double(a.intersection(b).count) / Double(b.count)
        tomIgual = nativa.tonalidade == python.tonalidade
    }

    var description: String {
        "compassos \(compassos.nativo)/\(compassos.python), BPM \(erroDoBPM * 100)%, início de compasso: mediana \(medianaDosInicios * 1000) ms e pior \(piorInicio * 1000) ms, "
            + "acordes \(acordes * 100)%, baixo \(baixo * 100)%, limites de seção \(limitesDeSecao * 100)%, tom \(tomIgual ? "igual" : "diferente")"
    }
}

@Suite("Análise nativa das músicas reais (metas de concordância)", .serialized,
       .enabled(if: Referencias.locaisDisponiveis && MusicaReal.todas.allSatisfy { $0.temMP3 && (try? $0.stems()) != nil }))
struct AnaliseRealTests {
    @Test("a análise nativa concorda com a do Python nas metas da seção Fidelidade", arguments: MusicaReal.todas.map(\.chave))
    func concordancia(chave: String) async throws {
        let musica = try #require(MusicaReal.todas.first { $0.chave == chave })
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let entrada = try await musica.entradaDaAnalise(motor)
        let inicio = ContinuousClock.now
        let (texto, rastroJSON) = try await motor.analisarComRastro(entrada)
        print("ANÁLISE \(chave): \(ContinuousClock.now - inicio)")
        let nativa = try Analise(json: try LeitorJSON.ler(texto))
        let python = try Analise(json: try LeitorJSON.ler(String(contentsOf: Referencias.local("\(chave)/analise/analise.json"), encoding: .utf8)))
        let c = ConcordanciaDaAnalise(nativa: nativa, python: python)
        print("CONCORDÂNCIA \(chave): \(c)")
        for (n, p) in zip(nativa.secoes, python.secoes) where n != p { print("SEÇÃO DIFERENTE \(chave): nativa \(n) contra Python \(p)") }
        for (i, (n, p)) in zip(nativa.acordes, python.acordes).enumerated() where n != p { print("ACORDE DIFERENTE \(chave) no compasso \(i): nativo \(n) contra Python \(p)") }
        for (i, (n, p)) in zip(nativa.notasBaixo, python.notasBaixo).enumerated() where n != p { print("BAIXO DIFERENTE \(chave) no compasso \(i): nativo \(n) contra Python \(p)") }
        print("DURAÇÃO \(chave): nativa \(nativa.duracao) contra Python \(python.duracao); BPM \(nativa.bpm) contra \(python.bpm)")
        let rastro = try RastroDaAnalise(json: rastroJSON)
        let etapasPython = try lerJSONExato(Referencias.local("\(chave)/analise/etapas.json")) as! [String: Any]
        let gradePython = etapasPython["grade"] as! [String: Any]
        let batidasPython = etapasPython["batidas"] as! [String: Any]
        print("GRADE \(chave): período \(rastro.escalares["periodo_s"] ?? "-") contra \(gradePython["periodo_s"] ?? "-"), fase \(rastro.escalares["fase_s"] ?? "-") contra \(gradePython["fase_s"] ?? "-"), ataques \(rastro.escalares["n_ataques"] ?? "-") contra \(gradePython["n_ataques"] ?? "-"), BPM pelo compasso \(rastro.escalares["bpm_pelo_compasso"] ?? "-") contra \(batidasPython["bpm_pelo_compasso"] ?? "-")")
        if let inicio = rastro.series["sinal_22050_inicio_10s"] {
            let ref = try ArrayNPY(url: Referencias.local("\(chave)/analise/etapas/sinal_22050.npy")).comoDouble()
            var maior = 0.0, sinal = 0.0, ruido = 0.0
            for i in 0..<min(inicio.count, ref.count) {
                maior = max(maior, abs(inicio[i] - ref[i]))
                sinal += ref[i] * ref[i]
                ruido += (inicio[i] - ref[i]) * (inicio[i] - ref[i])
            }
            print("SINAL \(chave): 10 s iniciais a 22.050 Hz, maior diferença \(maior), SNR \(10 * log10(sinal / max(ruido, 1e-300))) dB")
        }
        if let t = rastro.series["ataques_t"], let f = rastro.series["ataques_forca"] {
            let tRef = try ArrayNPY(url: Referencias.local("\(chave)/analise/etapas/ataques_t.npy")).comoDouble()
            let fRef = try ArrayNPY(url: Referencias.local("\(chave)/analise/etapas/ataques_forca.npy")).comoDouble()
            let dt = zip(t, tRef).map { abs($0 - $1) }.max() ?? -1
            let df = zip(f, fRef).map { abs($0 - $1) / max(abs($1), 1e-9) }.max() ?? -1
            print("ATAQUES \(chave): \(t.count) contra \(tRef.count), maior diferença de tempo \(dt) s, maior diferença relativa de força \(df)")
            for i in t.indices where i < tRef.count && (abs(t[i] - tRef[i]) > 1e-9 || abs(f[i] - fRef[i]) / max(abs(fRef[i]), 1e-9) > 1e-3) {
                print("ATAQUE DIFERENTE \(chave) [\(i)]: nativo t=\(t[i]) força=\(f[i]); Python t=\(tRef[i]) força=\(fRef[i])")
            }
        }
        print("RASTRO \(chave): tempo do tracker \(rastro.escalares["tempo_do_tracker"] ?? "-"), BPM pelo compasso \(rastro.escalares["bpm_pelo_compasso"] ?? "-"), caminho \(rastro.escalares["caminho"] ?? "-")")

        #expect(c.erroDoBPM <= 1e-3)
        #expect(c.medianaDosInicios <= 0.002)
        #expect(c.acordes >= 0.95)
        #expect(c.baixo >= 0.95)
        #expect(c.limitesDeSecao >= 0.90)
        #expect(c.tomIgual)
    }

    @Test("onset_strength (hop 64) e os ataques do sinal a 22.050 Hz do Python, quadro a quadro", arguments: MusicaReal.todas.map(\.chave))
    func ataquesDoSinalDoPython(chave: String) async throws {
        let sinal = try ArrayNPY(url: Referencias.local("\(chave)/analise/etapas/sinal_22050.npy")).comoFloat()
        let audio = Fase4.audioMono(sinal)
        defer { rm_audio_destruir(audio) }
        let env = valores(try await diagnosticarForaDoPool("onset_strength", #"{"sr": 22050, "hop_length": 64}"#, entrada: audio))
        let ref = try ArrayNPY(url: Referencias.local("\(chave)/analise/etapas/onset_strength_2_hop64.npy")).comoDouble()
        let difs = zip(env, ref).map { abs($0 - $1) }
        let pior = difs.indices.max { difs[$0] < difs[$1] } ?? 0
        print("ONSET \(chave): \(env.count) contra \(ref.count) quadros, maior diferença \(difs[pior]) no quadro \(pior) (nativo \(env[pior]), Python \(ref[pior])), \(difs.filter { $0 > 1e-4 }.count) quadros acima de 1e-4")
        let picos = (try await diagnosticarForaDoPool("onset_detect", #"{"envelope": \#(listaJSON(ref)), "sr": 22050, "hop_length": 64}"#)["picos"] as! [Any]).map(inteiro)
        let tRef = try ArrayNPY(url: Referencias.local("\(chave)/analise/etapas/ataques_t.npy")).comoDouble()
        let bt = (try await diagnosticarForaDoPool("onset_backtrack", #"{"events": \#(picos), "energy": \#(listaJSON(ref))}"#)["eventos"] as! [Any]).map(inteiro)
        let t = bt.map { Double($0 * 64) / 22050 }
        let diferentes = zip(t, tRef).enumerated().filter { abs($0.element.0 - $0.element.1) > 1e-9 }.map(\.offset)
        print("ATAQUES DO ENVELOPE DO PYTHON \(chave): \(t.count) contra \(tRef.count), diferentes nos índices \(diferentes.prefix(10))")
        #expect(env.count == ref.count)
    }
}
