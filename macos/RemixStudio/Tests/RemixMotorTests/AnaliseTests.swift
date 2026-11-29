import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefas 19.4 e 19.6, Property 19 (Análise): na música sintética, compassos, seções, rótulos, acordes, notas do baixo e tom são iguais
// aos do Python (salvo os empates registrados) e os inícios de compasso diferem em no máximo 1 ms. Áudio silencioso ou com menos de 1 s
// dá o erro de análise com a mensagem do Python. O JSON sai com os mesmos bytes que o Python escreve para os mesmos valores.

private func audioSilencioso(_ segundos: Double, amplitude: Float = 0) throws -> AudioNativo {
    let n = Int(segundos * 22050)
    return try AudioNativo.construir(canais: 1, amostras: n, taxa: 22050) { _, buffer in
        for i in 0..<n { buffer[i] = amplitude * sin(Float(i) * 0.05) }
    }
}

@Suite("Análise nativa (Property 19)")
struct AnaliseTests {
    @Test("as saídas discretas da análise são as do Python nas três variantes sintéticas; inícios de compasso a 1 ms", arguments: VarianteDeAnalise.allCases)
    func saidasDiscretas(variante: VarianteDeAnalise) async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let entrada = try await variante.entrada(motor)
        let obtida = try await motor.analisar(entrada)
        let python = try Analise(json: try LeitorJSON.ler(try variante.textoDaAnaliseDePython()))
        let empates = try EmpatesRegistrados.carregar()

        #expect(abs(obtida.bpm - python.bpm) / python.bpm <= 1e-6, "BPM \(obtida.bpm) contra \(python.bpm)")
        #expect(obtida.iniciosCompasso.count == python.iniciosCompasso.count)
        if obtida.iniciosCompasso.count == python.iniciosCompasso.count {
            let pior = zip(obtida.iniciosCompasso, python.iniciosCompasso).map { abs($0 - $1) }.max() ?? 0
            #expect(pior <= 0.001, "inícios de compasso: diferença máxima \(pior) s")
        }
        #expect(obtida.duracao == python.duracao)
        #expect(obtida.secoes == python.secoes, "seções: \(obtida.secoes) contra \(python.secoes)")
        #expect(obtida.tonalidade == python.tonalidade)
        #expect(obtida.notasBaixo == python.notasBaixo)
        #expect(obtida.acordes.count == python.acordes.count)
        let divergentes = zip(obtida.acordes, python.acordes).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
        let naoRegistrados = divergentes.filter { c in !empates.lista.contains { $0.musica == variante.rawValue && $0.etapa == "acordes" && $0.compasso == c } }
        #expect(naoRegistrados.isEmpty, "acordes diferentes fora dos empates registrados, nos compassos \(naoRegistrados)")
        // regras do Modelo 1
        #expect(obtida.secoes.first?.compassoInicio == 0)
        #expect(obtida.secoes.reduce(0) { $0 + $1.compassos } == obtida.nCompassos)
        #expect(obtida.notasBaixo.count == obtida.nCompassos && obtida.acordes.count == obtida.nCompassos)
    }

    @Test("o JSON da análise tem os mesmos bytes que o Python escreve para os mesmos valores", arguments: VarianteDeAnalise.allCases)
    func bytesIguais(variante: VarianteDeAnalise) throws {
        let texto = try variante.textoDaAnaliseDePython()
        let objeto = try JSONSerialization.jsonObject(with: Data(texto.utf8))
        _ = objeto
        // A análise do Python vai ao motor como parâmetro e volta escrita pelo escritor da análise nativa.
        let parametros = #"{"analise": \#(texto)}"#
        let saida = try diagnosticar("analise_para_texto", parametros)
        #expect((saida["texto"] as? String) == texto)
    }

    @Test("o JSON que o rm_analisar devolve é o do escritor do Python e volta ao mesmo modelo")
    func jsonDoMotor() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let entrada = try await VarianteDeAnalise.soMix.entrada(motor)
        let texto = try await motor.analisarJSON(entrada)
        let modelo = try Analise(json: try LeitorJSON.ler(texto))
        #expect(EscritorJSON.escrever(modelo.paraDict(), indentacao: nil) == texto)
    }

    @Test("áudio silencioso ou com menos de 1 s dá o erro de análise do Python")
    func erros() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        for audio in [try audioSilencioso(3), try audioSilencioso(0.5, amplitude: 0.5), try audioSilencioso(3, amplitude: 1e-7)] {
            do {
                _ = try await motor.analisar(EntradaDaAnalise(mix: audio))
                Issue.record("a análise deveria falhar")
            } catch let erro as ErroDoMotor {
                #expect(erro == .analise("Áudio silencioso ou curto demais para analisar."))
            }
        }
    }

    @Test("HPSS do instrumental com margem 4 por canal, na taxa do próprio áudio")
    func harmoniaDoInstrumental() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let sinal = Array(try Fase4.sinal().prefix(3 * 22050))
        let instrumental = try AudioNativo.construir(canais: 2, amostras: sinal.count, taxa: 22050) { canal, buffer in
            for i in 0..<sinal.count { buffer[i] = canal == 0 ? sinal[i] : 0.5 * sinal[i] }
        }
        let harmonia = try await motor.harmoniaDoInstrumental(instrumental)
        #expect(harmonia.canais == 2 && harmonia.amostras == sinal.count && harmonia.taxa == 22050)
        let ref = try Fase4.npy("harmonic_m4").comoDouble()
        let obtido = harmonia.copiarCanal(0).map(Double.init)
        let escala = ref.map(abs).max() ?? 1
        #expect(zip(obtido, ref).map { abs($0 - $1) }.max()! / escala <= 1e-3)
    }

    @Test("analisarComCache analisa uma vez, guarda e depois lê do cache; base e harmonia no mesmo arquivo são decodificadas uma vez")
    func cacheDeAnalise() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let dir = FileManager.default.temporaryDirectory.appending(path: "remix-cache-analise-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let urlMix = dir.appending(path: "musica_teste.wav"), urlVocal = dir.appending(path: "vocals.wav"), urlBase = dir.appending(path: "bass.wav")
        try await motor.gravarWAV(mix, em: urlMix, bits: 16)
        try await motor.gravarWAV(stems.vocals, em: urlVocal, bits: 16)
        try await motor.gravarWAV(stems.bass, em: urlBase, bits: 16)

        let cache = CacheDeAnalise(pasta: dir.appending(path: "analises", directoryHint: .isDirectory))
        let primeira = try await cache.analisarComCache(motor: motor, mix: urlMix, vocal: urlVocal, base: urlBase, harmonia: urlBase)
        #expect(primeira.doCache == false)
        let segunda = try await cache.analisarComCache(motor: motor, mix: urlMix, vocal: urlVocal, base: urlBase, harmonia: urlBase)
        #expect(segunda.doCache == true)
        #expect(segunda.analise == primeira.analise)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.pasta.path).count == 1)
        // outro conjunto de arquivos tem outra assinatura: analisa de novo
        let semVocal = try await cache.analisarComCache(motor: motor, mix: urlMix)
        #expect(semVocal.doCache == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.pasta.path).count == 2)
    }

    @Test("a análise cancelada antes de começar vira CancellationError")
    func cancelamento() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let entrada = try await VarianteDeAnalise.soMix.entrada(motor)
        let tarefa = Task { try await motor.analisar(entrada) }
        tarefa.cancel()
        do {
            _ = try await tarefa.value
            Issue.record("a análise cancelada não deveria terminar")
        } catch is CancellationError {
        }
    }
}
