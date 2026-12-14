import Foundation
import PropertyBased
import RemixMotor
import Testing

// Tarefas 14.2 e 14.3 (Property 17: Time-stretch): os helpers do esticamento, o cache LRU e o silêncio exato.

private let kCrossfade = 264  // int(0.006 * 44100)

private func criarAudioEstereo(_ canais: [[Float]], taxa: Double = 44100) throws -> OpaquePointer {
    let n = canais.first?.count ?? 0
    guard let handle = rm_audio_criar(Int32(canais.count), Int64(n), taxa) else {
        throw ErroDeDiagnostico(status: RM_ERRO_MEMORIA, mensagem: "falha ao alocar RMAudio")
    }
    for (c, dados) in canais.enumerated() {
        precondition(dados.count == n)
        if n > 0, let dst = rm_audio_canal_mutavel(handle, Int32(c)) {
            dados.withUnsafeBufferPointer { src in
                dst.update(from: src.baseAddress!, count: n)
            }
        }
    }
    rm_audio_selar(handle)
    return handle
}

private func diagnosticarComAudio(
    motor: OpaquePointer? = nil,
    _ primitiva: String,
    _ parametros: String,
    entrada: OpaquePointer? = nil
) throws -> (json: [String: Any], audio: [[Float]]) {
    var saidaJSON: OpaquePointer?
    var saidaAudio: OpaquePointer?
    var erro: OpaquePointer?
    let status = rm_diagnostico(motor, primitiva, parametros, entrada, &saidaJSON, &saidaAudio, &erro)
    let texto = consumir(saidaJSON)
    let mensagem = consumir(erro)
    guard status == RM_OK else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    let arvore = try JSONDecoder().decode(JSONExato.self, from: Data(texto.utf8))
    let dict = arvore.comoAny as? [String: Any] ?? [:]
    var canais: [[Float]] = []
    if let saidaAudio {
        defer { rm_audio_destruir(saidaAudio) }
        let n = Int(rm_audio_amostras(saidaAudio))
        canais = (0..<Int(rm_audio_canais(saidaAudio))).map { c in
            if n == 0 { return [] }
            return Array(UnsafeBufferPointer(start: rm_audio_canal(saidaAudio, Int32(c)), count: n))
        }
    }
    return (dict, canais)
}

@Suite("Esticamento de compassos e cache LRU")
struct EsticamentoCompassosTests {
    @Test("helpers fatiarComoNumPy, ajustarTamanho e aplicarFades seguem o NumPy")
    func helpersBasicos() throws {
        let entrada = try criarAudioEstereo(
            [[0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [10, 11, 12, 13, 14, 15, 16, 17, 18, 19]],
            taxa: 44100
        )
        defer { rm_audio_destruir(entrada) }

        // Fatia além do fim (como o último compasso + crossfade)
        let (_, fatiaFim) = try diagnosticarComAudio("esticar_compasso", #"{"operacao": "fatiar", "inicio": 7, "fim": 20}"#, entrada: entrada)
        #expect(fatiaFim == [[7, 8, 9], [17, 18, 19]])

        // Fatia com índice negativo estilo NumPy
        let (_, fatiaNeg) = try diagnosticarComAudio("esticar_compasso", #"{"operacao": "fatiar", "inicio": -3, "fim": 10}"#, entrada: entrada)
        #expect(fatiaNeg == [[7, 8, 9], [17, 18, 19]])

        // Fatia vazia (inicio >= fim ou inicio >= N)
        let (_, fatiaVazia) = try diagnosticarComAudio("esticar_compasso", #"{"operacao": "fatiar", "inicio": 15, "fim": 20}"#, entrada: entrada)
        #expect(fatiaVazia == [[], []])

        // ajustarTamanho: corta quando maior e preenche com zero quando menor
        let (_, cortado) = try diagnosticarComAudio("esticar_compasso", #"{"operacao": "ajustar_tamanho", "n": 4}"#, entrada: entrada)
        #expect(cortado == [[0, 1, 2, 3], [10, 11, 12, 13]])
        let (_, preenchido) = try diagnosticarComAudio("esticar_compasso", #"{"operacao": "ajustar_tamanho", "n": 12}"#, entrada: entrada)
        #expect(preenchido[0] == [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 0, 0])

        // aplicarFades: rampas lineares simétricas nas pontas (limitadas a amostras/2)
        let uns = try criarAudioEstereo([Array(repeating: 1.0, count: 10), Array(repeating: 1.0, count: 10)], taxa: 44100)
        defer { rm_audio_destruir(uns) }
        let (_, comFade) = try diagnosticarComAudio("esticar_compasso", #"{"operacao": "aplicar_fades", "n": 4}"#, entrada: uns)
        #expect(comFade[0][0] == 0.0)
        #expect(abs(comFade[0][1] - Float(1.0 / 3.0)) < 1e-6)
        #expect(abs(comFade[0][2] - Float(2.0 / 3.0)) < 1e-6)
        #expect(comFade[0][3] == 1.0 && comFade[0][4] == 1.0 && comFade[0][5] == 1.0 && comFade[0][6] == 1.0)
        #expect(abs(comFade[0][7] - Float(2.0 / 3.0)) < 1e-6)
        #expect(abs(comFade[0][8] - Float(1.0 / 3.0)) < 1e-6)
        #expect(comFade[0][9] == 0.0)
    }

    @Test("compasso curto (< 2.048) e compasso silencioso devolvem exatamente alvo + CROSSFADE zeros")
    func curtoESilencioso() throws {
        // Curto (< 2.048 amostras)
        let curto = try criarAudioEstereo([Array(repeating: 0.5, count: 1500), Array(repeating: -0.5, count: 1500)], taxa: 44100)
        defer { rm_audio_destruir(curto) }
        let (_, saidaCurta) = try diagnosticarComAudio(
            "esticar_compasso",
            #"{"stem": "vocal", "inicios_compasso": [0.0, 0.03], "indice": 0, "alvo": 4000, "transpor": 2}"#,
            entrada: curto
        )
        #expect(saidaCurta.count == 2 && saidaCurta[0].count == 4000 + kCrossfade)
        #expect(saidaCurta[0].allSatisfy { $0 == 0.0 } && saidaCurta[1].allSatisfy { $0 == 0.0 })

        // Silencioso (>= 2.048 amostras)
        let silencio = try criarAudioEstereo([Array(repeating: 0.0, count: 10000), Array(repeating: 0.0, count: 10000)], taxa: 44100)
        defer { rm_audio_destruir(silencio) }
        for stem in ["vocal", "bateria", "harmonia"] {
            let (_, saida) = try diagnosticarComAudio(
                "esticar_compasso",
                #"{"stem": "\#(stem)", "inicios_compasso": [0.0, 0.15], "indice": 0, "alvo": 6000, "transpor": -3}"#,
                entrada: silencio
            )
            #expect(saida.count == 2 && saida[0].count == 6000 + kCrossfade)
            #expect(saida[0].allSatisfy { $0 == 0.0 } && saida[1].allSatisfy { $0 == 0.0 })
        }
    }
}

@Suite("Esticamento: propriedades (Property 17)")
struct EsticamentoPropriedadesTests {
    @Test("propriedade: entrada silenciosa produz silêncio exato para qualquer fator, transposição e stem")
    func propriedadeSilencio() async throws {
        let silencio = try criarAudioEstereo(
            [Array(repeating: 0.0, count: 17640), Array(repeating: 0.0, count: 17640)],
            taxa: 44100
        )
        defer { rm_audio_destruir(silencio) }
        let nomes = ["vocal", "bateria", "harmonia"]

        await propertyCheck(
            count: 40,
            input: Gen.int(in: 800...1250),
            Gen.int(in: -3...3),
            Gen.int(in: 0...2),
            Gen.int(in: 0...2)
        ) { fatorMil, transpor, stemIdx, indice in
            let fator = Double(fatorMil) / 1000.0
            let alvo = Int((4410.0 / fator).rounded())
            let stemNome = nomes[stemIdx]
            let params = #"{"stem": "\#(stemNome)", "inicios_compasso": [0.0, 0.1, 0.2, 0.3, 0.4], "indice": \#(indice), "alvo": \#(alvo), "transpor": \#(transpor)}"#
            let (_, saida) = try diagnosticarComAudio("esticar_compasso", params, entrada: silencio)
            #expect(saida.count == 2)
            #expect(saida[0].count == alvo + kCrossfade && saida[1].count == alvo + kCrossfade)
            #expect(saida[0].allSatisfy { $0 == 0.0 } && saida[1].allSatisfy { $0 == 0.0 })
        }
    }
}
