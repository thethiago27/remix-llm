import Foundation
import PropertyBased
import RemixMotor
import Testing

// Tarefas 14.1, 14.2 e 14.3 (Property 17: Time-stretch).
// Referências: pedalboard 0.9.26 (Rubber Band v3.3.0), capturadas na tarefa 2.5
// (dsp/time_stretch.json, dsp/time_stretch_{entradas,vocal,bateria,outros}.npy, dsp/afinacao_formantes.npy).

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

private func snrEErroMaximo(_ obtido: [[Float]], _ referencia: [[Float]]) -> (maxAbs: Double, snrDB: Double, bitABit: Bool) {
    precondition(obtido.count == referencia.count)
    var maxAbs = 0.0
    var energiaSinal = 0.0
    var energiaErro = 0.0
    var bitABit = true
    for (chO, chR) in zip(obtido, referencia) {
        precondition(chO.count == chR.count)
        for (o, r) in zip(chO, chR) {
            if o.bitPattern != r.bitPattern { bitABit = false }
            let d = Double(o) - Double(r)
            let a = abs(d)
            if a > maxAbs { maxAbs = a }
            energiaSinal += Double(r) * Double(r)
            energiaErro += d * d
        }
    }
    let snr: Double
    if energiaErro == 0.0 {
        snr = .infinity
    } else if energiaSinal == 0.0 {
        snr = -.infinity
    } else {
        snr = 10.0 * log10(energiaSinal / energiaErro)
    }
    return (maxAbs, snr, bitABit)
}

private func carregarEntradasDeReferencia() throws -> [String: [[Float]]] {
    let npy = try ArrayNPY(url: Referencias.versionada("dsp/time_stretch_entradas.npy"))
    precondition(npy.forma == [3, 2, 4410])
    let flat = npy.comoFloat()
    let nIn = 4410
    var resultado: [String: [[Float]]] = [:]
    for (idx, nome) in ["vocal", "bateria", "outros"].enumerated() {
        let base = idx * 2 * nIn
        let l = Array(flat[base..<(base + nIn)])
        let r = Array(flat[(base + nIn)..<(base + 2 * nIn)])
        resultado[nome] = [l, r]
    }
    return resultado
}

/// Concatena `repeticoes` vezes o sinal de referência (com leve variação de fase/amplitude por compasso)
/// para formar um stem com vários compassos reais distintos.
private func construirStemMultiCompasso(_ base: [[Float]], compassos: Int) -> [[Float]] {
    var l: [Float] = []
    var r: [Float] = []
    l.reserveCapacity(base[0].count * compassos)
    r.reserveCapacity(base[1].count * compassos)
    for k in 0..<compassos {
        let ganho = Float(0.65 + 0.05 * Double(k % 7))
        let desloc = (k * 173) % base[0].count
        for i in 0..<base[0].count {
            let j = (i + desloc) % base[0].count
            l.append(base[0][j] * ganho)
            r.append(base[1][j] * ganho)
        }
    }
    return [l, r]
}

private func jsonString(_ objeto: Any) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: objeto)
    return String(decoding: data, as: UTF8.self)
}

private struct HandleSendable: @unchecked Sendable {
    let ptr: OpaquePointer?
}

@Suite("Time-stretch (Rubber Band v3.3.0)")
struct EsticamentoTimeStretchTests {
    @Test("fidelidade do time_stretch contra fixtures do pedalboard 0.9.26 (45 chamadas)")
    func fidelidadeTimeStretch() throws {
        let meta = try lerJSONExato(Referencias.versionada("dsp/time_stretch.json")) as! [String: Any]
        let taxa = numero(meta["taxa"])
        let chamadas = meta["chamadas"] as! [[String: Any]]
        #expect(chamadas.count == 45)

        let entradasDados = try carregarEntradasDeReferencia()
        var entradasPorStem: [String: OpaquePointer] = [:]
        defer { for h in entradasPorStem.values { rm_audio_destruir(h) } }
        for (nome, canais) in entradasDados {
            entradasPorStem[nome] = try criarAudioEstereo(canais, taxa: taxa)
        }

        var refsPorStem: [String: (forma: [Int], dados: [Float])] = [:]
        for nome in ["vocal", "bateria", "outros"] {
            let npy = try ArrayNPY(url: Referencias.versionada("dsp/time_stretch_\(nome).npy"))
            refsPorStem[nome] = (npy.forma, npy.comoFloat())
        }

        var piorMaxAbs = 0.0
        var menorSNR = Double.infinity
        var todosBitABit = true

        for chamada in chamadas {
            let stem = chamada["stem"] as! String
            let fator = numero(chamada["fator"])
            let transposicao = numero(chamada["transposicao"])
            let amostrasEsperadas = inteiro(chamada["amostras_de_saida"])
            let inicio = inteiro(chamada["inicio_no_arquivo"])
            let opcoes = chamada["opcoes"] as! [String: Any]

            var params = opcoes
            params["taxa"] = taxa
            params["fator"] = fator
            params["semitons"] = transposicao

            let (_, saida) = try diagnosticarComAudio("time_stretch", try jsonString(params), entrada: entradasPorStem[stem])
            #expect(saida.count == 2)
            #expect(saida[0].count == amostrasEsperadas, "\(stem) f=\(fator) t=\(transposicao)")

            let refInfo = refsPorStem[stem]!
            let totalRef = refInfo.forma[1]
            let refL = Array(refInfo.dados[inicio..<(inicio + amostrasEsperadas)])
            let refR = Array(refInfo.dados[(totalRef + inicio)..<(totalRef + inicio + amostrasEsperadas)])

            let m = snrEErroMaximo(saida, [refL, refR])
            piorMaxAbs = max(piorMaxAbs, m.maxAbs)
            menorSNR = min(menorSNR, m.snrDB)
            todosBitABit = todosBitABit && m.bitABit
            #expect(m.snrDB >= 90.0, "\(stem) f=\(fator) t=\(transposicao): maxAbs=\(m.maxAbs), SNR=\(m.snrDB) dB")
        }
        print("time_stretch (45 casos): bitABit=\(todosBitABit), maxAbs=\(piorMaxAbs), menorSNR=\(menorSNR) dB")
    }

    @Test("fidelidade da afinação com formantes contra afinacao_formantes.npy")
    func fidelidadeAfinacaoFormantes() throws {
        let meta = try lerJSONExato(Referencias.versionada("dsp/time_stretch.json")) as! [String: Any]
        let taxa = numero(meta["taxa"])
        let semitonsLista = (meta["formantes_semitons"] as! [Any]).map(numero)
        #expect(semitonsLista.count == 4)

        let entradasDados = try carregarEntradasDeReferencia()
        let vocal = try criarAudioEstereo(entradasDados["vocal"]!, taxa: taxa)
        defer { rm_audio_destruir(vocal) }

        let refNPY = try ArrayNPY(url: Referencias.versionada("dsp/afinacao_formantes.npy"))
        #expect(refNPY.forma == [4, 2, 4410])
        let refFlat = refNPY.comoFloat()
        let nIn = 4410

        var piorMaxAbs = 0.0
        var menorSNR = Double.infinity
        var todosBitABit = true

        for (i, s) in semitonsLista.enumerated() {
            let params = #"{"taxa": \#(taxa), "semitons": \#(s)}"#
            let (_, saida) = try diagnosticarComAudio("afinar_formantes", params, entrada: vocal)
            #expect(saida.count == 2 && saida[0].count == nIn)
            let base = i * 2 * nIn
            let refL = Array(refFlat[base..<(base + nIn)])
            let refR = Array(refFlat[(base + nIn)..<(base + 2 * nIn)])
            let m = snrEErroMaximo(saida, [refL, refR])
            piorMaxAbs = max(piorMaxAbs, m.maxAbs)
            menorSNR = min(menorSNR, m.snrDB)
            todosBitABit = todosBitABit && m.bitABit
            #expect(m.snrDB >= 90.0, "formantes semitons=\(s): maxAbs=\(m.maxAbs), SNR=\(m.snrDB) dB")
        }
        print("afinacao_formantes (4 casos): bitABit=\(todosBitABit), maxAbs=\(piorMaxAbs), menorSNR=\(menorSNR) dB")
    }

    @Test("opções por stem, motor R2 e validação de borda do time_stretch")
    func opcoesR2EValidacao() throws {
        let entradasDados = try carregarEntradasDeReferencia()
        let vocal = try criarAudioEstereo(entradasDados["vocal"]!, taxa: 44100)
        defer { rm_audio_destruir(vocal) }

        // Mapeamento por nome de stem deve bater com a chamada equivalente de opções explícitas
        let (_, porStem) = try diagnosticarComAudio(
            "time_stretch",
            #"{"stem": "vocal", "fator": 1.05, "semitons": -2.0}"#,
            entrada: vocal
        )
        let (_, explicito) = try diagnosticarComAudio(
            "time_stretch",
            #"{"preserve_formants": true, "transient_mode": "smooth", "transient_detector": "soft", "fator": 1.05, "semitons": -2.0}"#,
            entrada: vocal
        )
        #expect(snrEErroMaximo(porStem, explicito).bitABit)

        // Motor R2 (high_quality = false): todas as opções funcionam e transientes alteram o sinal
        let (_, r2Crisp) = try diagnosticarComAudio(
            "time_stretch",
            #"{"high_quality": false, "transient_mode": "crisp", "transient_detector": "percussive", "retain_phase_continuity": false, "use_long_fft_window": false, "use_time_domain_smoothing": true, "preserve_formants": false, "fator": 1.05, "semitons": 2.0}"#,
            entrada: vocal
        )
        let (_, r2Smooth) = try diagnosticarComAudio(
            "time_stretch",
            #"{"high_quality": false, "transient_mode": "smooth", "transient_detector": "soft", "retain_phase_continuity": true, "use_long_fft_window": true, "use_time_domain_smoothing": false, "preserve_formants": true, "fator": 1.05, "semitons": 2.0}"#,
            entrada: vocal
        )
        #expect(r2Crisp[0].count == 4200 && r2Smooth[0].count == 4200)
        #expect(!snrEErroMaximo(r2Crisp, r2Smooth).bitABit)

        // Áudio vazio devolve vazio sem erro
        let vazio = try criarAudioEstereo([[], []], taxa: 44100)
        defer { rm_audio_destruir(vazio) }
        let (_, saidaVazia) = try diagnosticarComAudio("time_stretch", #"{"fator": 1.0, "semitons": 0.0}"#, entrada: vazio)
        #expect(saidaVazia.count == 2 && saidaVazia[0].isEmpty && saidaVazia[1].isEmpty)

        // Fator <= 0 deve devolver RM_ERRO_ENTRADA
        var erro: OpaquePointer?
        let status = rm_diagnostico(nil, "time_stretch", #"{"fator": 0.0, "semitons": 0.0}"#, vocal, nil, nil, &erro)
        #expect(status == RM_ERRO_ENTRADA)
        _ = consumir(erro)
    }
}

@Suite("Esticamento de compassos e cache LRU")
struct EsticamentoCompassosTests {
    @Test("helpers fatiarComoNumPy, ajustarTamanho e aplicarFades seguem o NumPy e render.py")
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

    @Test("paridade de esticarCompasso com time_stretch + ajustarTamanho + aplicarFades de 6 ms")
    func paridadeEsticarCompasso() throws {
        let entradasDados = try carregarEntradasDeReferencia()
        // Monta 2 compassos de 0,1 s (4.410 amostras cada) para que o compasso 0 tenha amostra suficiente para s1 + round(CROSSFADE * fator)
        let stem = try criarAudioEstereo(construirStemMultiCompasso(entradasDados["vocal"]!, compassos: 2), taxa: 44100)
        defer { rm_audio_destruir(stem) }

        let alvo = 4200  // fator = 4410 / 4200 = 1.05
        let (_, esticado) = try diagnosticarComAudio(
            "esticar_compasso",
            #"{"stem": "vocal", "inicios_compasso": [0.0, 0.1, 0.2], "indice": 0, "alvo": \#(alvo), "transpor": 2}"#,
            entrada: stem
        )
        #expect(esticado.count == 2 && esticado[0].count == alvo + kCrossfade)

        // Referência passo a passo: fatiar [0, 4410 + round(264 * 1.05)) -> time_stretch(vocal, 1.05, +2) -> ajustarTamanho(alvo+264) -> aplicarFades(264)
        let extra = Int((Double(kCrossfade) * (4410.0 / Double(alvo))).rounded(.toNearestOrEven))
        let (_, fatia) = try diagnosticarComAudio("esticar_compasso", #"{"operacao": "fatiar", "inicio": 0, "fim": \#(4410 + extra)}"#, entrada: stem)
        let hFatia = try criarAudioEstereo(fatia, taxa: 44100)
        defer { rm_audio_destruir(hFatia) }
        let (_, ts) = try diagnosticarComAudio("time_stretch", #"{"stem": "vocal", "fator": \#(4410.0 / Double(alvo)), "semitons": 2.0}"#, entrada: hFatia)
        let hTS = try criarAudioEstereo(ts, taxa: 44100)
        defer { rm_audio_destruir(hTS) }
        let (_, ajustado) = try diagnosticarComAudio("esticar_compasso", #"{"operacao": "ajustar_tamanho", "n": \#(alvo + kCrossfade)}"#, entrada: hTS)
        let hAjustado = try criarAudioEstereo(ajustado, taxa: 44100)
        defer { rm_audio_destruir(hAjustado) }
        let (_, esperado) = try diagnosticarComAudio("esticar_compasso", #"{"operacao": "aplicar_fades", "n": \#(kCrossfade)}"#, entrada: hAjustado)

        #expect(snrEErroMaximo(esticado, esperado).bitABit)
        #expect(esticado[0].first == 0.0 && esticado[0].last == 0.0)
        #expect(esticado[1].first == 0.0 && esticado[1].last == 0.0)
    }

    @Test("esticamento paralelo: 1 thread == 4 threads == 8 threads bit a bit e cache compartilhado entre renders")
    func paraleloDeterministicoECacheCompartilhado() throws {
        let entradasDados = try carregarEntradasDeReferencia()
        let nCompassos = 10
        let stemDados = construirStemMultiCompasso(entradasDados["vocal"]!, compassos: nCompassos)
        let stem = try criarAudioEstereo(stemDados, taxa: 44100)
        defer { rm_audio_destruir(stem) }

        let durCompasso = 4410.0 / 44100.0  // 0.1 s por compasso
        let inicios = (0...nCompassos).map { Double($0) * durCompasso }

        // Mistura ordem e repete chaves para exercitar ordenação e deduplicação estável
        let chaves: [[String: Any]] = [
            ["stem": "vocal", "indice": 5, "alvo": 4200, "transpor": 1],
            ["stem": "vocal", "indice": 0, "alvo": 4600, "transpor": -2],
            ["stem": "bateria", "indice": 3, "alvo": 4410, "transpor": 0],
            ["stem": "vocal", "indice": 5, "alvo": 4200, "transpor": 1],  // duplicada
            ["stem": "harmonia", "indice": 7, "alvo": 3900, "transpor": 2],
            ["stem": "vocal", "indice": 2, "alvo": 4500, "transpor": 0],
            ["stem": "bateria", "indice": 8, "alvo": 4100, "transpor": 0],
            ["stem": "harmonia", "indice": 1, "alvo": 4800, "transpor": -1],
            ["stem": "vocal", "indice": 0, "alvo": 4600, "transpor": -2],  // duplicada
            ["stem": "vocal", "indice": 9, "alvo": 4300, "transpor": 3],
        ]
        let params = try jsonString(["inicios_compasso": inicios, "chaves": chaves, "stem_id": 42])

        let motor1 = rm_motor_criar(#"{"threads": 1, "cache_compassos_mb": 64}"#)!
        let motor4 = rm_motor_criar(#"{"threads": 4, "cache_compassos_mb": 64}"#)!
        let motor8 = rm_motor_criar(#"{"threads": 8, "cache_compassos_mb": 64}"#)!
        defer {
            rm_motor_destruir(motor1)
            rm_motor_destruir(motor4)
            rm_motor_destruir(motor8)
        }

        let (j1, a1) = try diagnosticarComAudio(motor: motor1, "esticar_compasso", params, entrada: stem)
        let (j4, a4) = try diagnosticarComAudio(motor: motor4, "esticar_compasso", params, entrada: stem)
        let (j8, a8) = try diagnosticarComAudio(motor: motor8, "esticar_compasso", params, entrada: stem)

        #expect(inteiro(j1["total_pedidos"]) == 10)
        #expect(inteiro(j1["unicos"]) == 8)
        #expect(inteiro(j1["ausentes_antes"]) == 8)
        #expect(inteiro(j1["quantidade"]) == 8)
        #expect(inteiro(j4["quantidade"]) == 8 && inteiro(j4["threads"]) == 4)
        #expect(inteiro(j8["quantidade"]) == 8 && inteiro(j8["threads"]) == 8)
        #expect(snrEErroMaximo(a1, a4).bitABit, "1 thread vs 4 threads divergiu")
        #expect(snrEErroMaximo(a1, a8).bitABit, "1 thread vs 8 threads divergiu")

        // 2º render no mesmo RMMotor: 100% cache hit e saída idêntica bit a bit
        let (j4Repetido, a4Repetido) = try diagnosticarComAudio(motor: motor4, "esticar_compasso", params, entrada: stem)
        #expect(inteiro(j4Repetido["ausentes_antes"]) == 0)
        #expect(inteiro(j4Repetido["acertos"]) == 8)
        #expect(snrEErroMaximo(a4, a4Repetido).bitABit)

        // 3º render com 1 compasso novo (simula editar o plano): só estica o novo
        var chavesEditadas = chaves
        chavesEditadas.append(["stem": "vocal", "indice": 4, "alvo": 4410, "transpor": 2])
        let paramsEditado = try jsonString(["inicios_compasso": inicios, "chaves": chavesEditadas, "stem_id": 42])
        let (j4Editado, _) = try diagnosticarComAudio(motor: motor4, "esticar_compasso", paramsEditado, entrada: stem)
        #expect(inteiro(j4Editado["unicos"]) == 9)
        #expect(inteiro(j4Editado["ausentes_antes"]) == 1)
        #expect(inteiro(j4Editado["quantidade"]) == 9)
    }

    @Test("despejo LRU respeita orçamento em MB no RMMotor e preserva itens recém-usados")
    func despejoLRUEOrcamentoMB() throws {
        let entradasDados = try carregarEntradasDeReferencia()
        // Cada compasso de 2,0 s (88.200 + 264 = 88.464 amostras estéreo) ocupa 2 * 88.464 * 4 = 707.712 bytes (~0,675 MB).
        // Em um motor com cache_compassos_mb = 1 (1.048.576 bytes), cabe exatamente 1 compasso e o 2º força despejo LRU!
        let baseLonga = construirStemMultiCompasso(entradasDados["vocal"]!, compassos: 60)  // 6,0 s (3 compassos de 2,0 s)
        let stem = try criarAudioEstereo(baseLonga, taxa: 44100)
        defer { rm_audio_destruir(stem) }

        let motor1MB = rm_motor_criar(#"{"threads": 2, "cache_compassos_mb": 1}"#)!
        defer { rm_motor_destruir(motor1MB) }

        let (estadoInicial, _) = try diagnosticarComAudio(motor: motor1MB, "esticar_compasso", #"{"operacao": "cache_estado"}"#)
        #expect(inteiro(estadoInicial["orcamento_bytes"]) == 1_048_576)
        #expect(inteiro(estadoInicial["cache_compassos_mb"]) == 1)

        let inicios2s = [0.0, 2.0, 4.0, 6.0]
        let barBytesEsperado = 2 * (88_200 + kCrossfade) * 4  // 707.712 bytes

        let (r0, _) = try diagnosticarComAudio(
            motor: motor1MB,
            "esticar_compasso",
            try jsonString(["stem": "vocal", "inicios_compasso": inicios2s, "indice": 0, "alvo": 88_200, "transpor": 0, "usar_cache": true, "stem_id": 7]),
            entrada: stem
        )
        #expect(r0["cache_hit"] as? Bool == false)
        #expect(inteiro(r0["quantidade"]) == 1)
        #expect(inteiro(r0["bytes_usados"]) == barBytesEsperado)
        #expect(inteiro(r0["despejos"]) == 0)

        let (r1, _) = try diagnosticarComAudio(
            motor: motor1MB,
            "esticar_compasso",
            try jsonString(["stem": "vocal", "inicios_compasso": inicios2s, "indice": 1, "alvo": 88_200, "transpor": 0, "usar_cache": true, "stem_id": 7]),
            entrada: stem
        )
        #expect(r1["cache_hit"] as? Bool == false)
        #expect(inteiro(r1["quantidade"]) == 1)
        #expect(inteiro(r1["bytes_usados"]) <= 1_048_576)
        #expect(inteiro(r1["despejos"]) == 1)

        // Verifica ordem LRU exata com orçamento de 2 compassos curtos (38.000 bytes por compasso de 4.410 + 264 amostras -> 2 * 4.674 * 4 = 37.392 bytes)
        let motorLRU = rm_motor_criar(#"{"threads": 2, "cache_compassos_mb": 1}"#)!
        defer { rm_motor_destruir(motorLRU) }
        let barCurtoBytes = 2 * (4410 + kCrossfade) * 4  // 37.392 bytes
        let orcamento2 = barCurtoBytes * 2 + 128
        let iniciosCurtos = [0.0, 0.1, 0.2, 0.3]

        func buscar(_ indice: Int) throws -> [String: Any] {
            let (j, _) = try diagnosticarComAudio(
                motor: motorLRU,
                "esticar_compasso",
                try jsonString([
                    "stem": "vocal", "inicios_compasso": iniciosCurtos, "indice": indice,
                    "alvo": 4410, "transpor": 0, "usar_cache": true, "stem_id": 99,
                    "orcamento_bytes": orcamento2,
                ]),
                entrada: stem
            )
            return j
        }

        // Insere 0, depois 1 -> ambos cabem
        #expect(try buscar(0)["cache_hit"] as? Bool == false)
        let apos1 = try buscar(1)
        #expect(apos1["cache_hit"] as? Bool == false)
        #expect(inteiro(apos1["quantidade"]) == 2 && inteiro(apos1["despejos"]) == 0)

        // Acessa 0 -> hit e promove 0 para mais recente (1 vira LRU)
        #expect(try buscar(0)["cache_hit"] as? Bool == true)

        // Insere 2 -> deve despejar 1 (LRU), mantendo 0 e 2
        let apos2 = try buscar(2)
        #expect(apos2["cache_hit"] as? Bool == false)
        #expect(inteiro(apos2["quantidade"]) == 2)
        #expect(inteiro(apos2["despejos"]) == 1)
        #expect(inteiro(apos2["bytes_usados"]) <= orcamento2)

        // 0 ainda é hit; 1 agora é miss (foi despejado)
        #expect(try buscar(0)["cache_hit"] as? Bool == true)
        #expect(try buscar(1)["cache_hit"] as? Bool == false)

        // Orçamento 0 MB: não retém entradas, mas continua funcionando
        let motorZero = rm_motor_criar(#"{"threads": 2, "cache_compassos_mb": 0}"#)!
        defer { rm_motor_destruir(motorZero) }
        let (rZero, aZero) = try diagnosticarComAudio(
            motor: motorZero,
            "esticar_compasso",
            try jsonString([
                "inicios_compasso": iniciosCurtos,
                "chaves": [["stem": "vocal", "indice": 0, "alvo": 4410, "transpor": 0]],
                "stem_id": 1,
            ]),
            entrada: stem
        )
        #expect(aZero[0].count == 4410 + kCrossfade)
        #expect(inteiro(rZero["orcamento_bytes"]) == 0)
        #expect(inteiro(rZero["quantidade"]) == 0)
        #expect(inteiro(rZero["bytes_usados"]) == 0)
    }

    @Test("cancelamento por compasso interrompe prepararEsticamentos com RM_CANCELADO")
    func cancelamentoPorCompasso() async throws {
        let entradasDados = try carregarEntradasDeReferencia()
        let stemDados = construirStemMultiCompasso(entradasDados["vocal"]!, compassos: 24)
        let stem = try criarAudioEstereo(stemDados, taxa: 44100)
        defer { rm_audio_destruir(stem) }

        let motor = rm_motor_criar(#"{"threads": 2, "cache_compassos_mb": 16}"#)!
        defer { rm_motor_destruir(motor) }

        let inicios = (0...24).map { Double($0) * 0.1 }
        let chaves: [[String: Any]] = (0..<24).map { ["stem": "vocal", "indice": $0, "alvo": 4410, "transpor": ($0 % 5) - 2] }

        // 1) Cancelado antes de começar
        let jobPre = rm_job_criar(nil, nil)!
        defer { rm_job_destruir(jobPre) }
        rm_job_cancelar(jobPre)
        let paramsPre = try jsonString([
            "inicios_compasso": inicios, "chaves": chaves, "stem_id": 500,
            "job": UInt64(UInt(bitPattern: jobPre)),
        ])
        var erro: OpaquePointer?
        let statusPre = rm_diagnostico(motor, "esticar_compasso", paramsPre, stem, nil, nil, &erro)
        #expect(statusPre == RM_CANCELADO)
        _ = consumir(erro)

        // 2) Cancelado durante o esticamento paralelo de 24 compassos
        let jobMeio = rm_job_criar(nil, nil)!
        defer { rm_job_destruir(jobMeio) }
        let paramsMeio = try jsonString([
            "inicios_compasso": inicios, "chaves": chaves, "stem_id": 501,
            "job": UInt64(UInt(bitPattern: jobMeio)),
        ])
        let hMotor = HandleSendable(ptr: motor)
        let hStem = HandleSendable(ptr: stem)
        let hJob = HandleSendable(ptr: jobMeio)

        let tarefa = Task.detached { () -> RMStatus in
            var err: OpaquePointer?
            let st = rm_diagnostico(hMotor.ptr, "esticar_compasso", paramsMeio, hStem.ptr, nil, nil, &err)
            _ = consumir(err)
            return st
        }
        try await Task.sleep(for: .milliseconds(20))
        rm_job_cancelar(hJob.ptr)
        let statusMeio = await tarefa.value
        #expect(statusMeio == RM_CANCELADO || statusMeio == RM_OK)
    }
}

@Suite("Esticamento: propriedades (Property 17)")
struct EsticamentoPropriedadesTests {
    @Test("propriedade: fator em [0,8, 1,25], transposição em [-3, 3] e qualquer stem devolve alvo + CROSSFADE com rampas")
    func propriedadeTamanhoEFades() async throws {
        let entradasDados = try carregarEntradasDeReferencia()
        let stemsMap: [String: OpaquePointer] = [
            "vocal": try criarAudioEstereo(construirStemMultiCompasso(entradasDados["vocal"]!, compassos: 4), taxa: 44100),
            "bateria": try criarAudioEstereo(construirStemMultiCompasso(entradasDados["bateria"]!, compassos: 4), taxa: 44100),
            "harmonia": try criarAudioEstereo(construirStemMultiCompasso(entradasDados["outros"]!, compassos: 4), taxa: 44100),
        ]
        defer { for h in stemsMap.values { rm_audio_destruir(h) } }

        let nomes = ["vocal", "bateria", "harmonia"]

        await propertyCheck(
            count: 60,
            input: Gen.int(in: 800...1250),
            Gen.int(in: -3...3),
            Gen.int(in: 0...2),
            Gen.int(in: 0...3)
        ) { fatorMil, transpor, stemIdx, indice in
            let fator = Double(fatorMil) / 1000.0
            let alvo = Int((4410.0 / fator).rounded())
            let stemNome = nomes[stemIdx]
            let params = #"{"stem": "\#(stemNome)", "inicios_compasso": [0.0, 0.1, 0.2, 0.3, 0.4], "indice": \#(indice), "alvo": \#(alvo), "transpor": \#(transpor)}"#
            let (_, saida) = try diagnosticarComAudio("esticar_compasso", params, entrada: stemsMap[stemNome])
            #expect(saida.count == 2)
            #expect(saida[0].count == alvo + kCrossfade)
            #expect(saida[1].count == alvo + kCrossfade)
            #expect(saida[0].first == 0.0 && saida[0].last == 0.0)
            #expect(saida[1].first == 0.0 && saida[1].last == 0.0)
            #expect(saida[0].allSatisfy(\.isFinite) && saida[1].allSatisfy(\.isFinite))
        }
    }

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

    @Test("propriedade: paralelismo (1 thread == 4 threads) e invariante de orçamento do cache LRU")
    func propriedadeParalelismoELRU() async throws {
        let entradasDados = try carregarEntradasDeReferencia()
        let stem = try criarAudioEstereo(construirStemMultiCompasso(entradasDados["bateria"]!, compassos: 6), taxa: 44100)
        defer { rm_audio_destruir(stem) }
        let inicios = (0...6).map { Double($0) * 0.1 }
        let nomes = ["vocal", "bateria", "harmonia"]

        await propertyCheck(
            count: 15,
            input: Gen.int(in: 1...6),
            Gen.int(in: 0...1000),
            Gen.int(in: 0...2)
        ) { nChaves, semente, orcamentoMB in
            var chaves: [[String: Any]] = []
            for i in 0..<nChaves {
                let h = (semente &* 31 &+ i &* 17) & 0x7fff
                let indice = h % 6
                let fator = 0.8 + Double(h % 451) / 1000.0
                let alvo = Int((4410.0 / fator).rounded())
                let transpor = (h % 7) - 3
                let stemNome = nomes[h % 3]
                chaves.append(["stem": stemNome, "indice": indice, "alvo": alvo, "transpor": transpor])
            }
            let params = try jsonString(["inicios_compasso": inicios, "chaves": chaves, "stem_id": 10 + semente])
            let m1 = rm_motor_criar(#"{"threads": 1, "cache_compassos_mb": \#(orcamentoMB)}"#)!
            let m4 = rm_motor_criar(#"{"threads": 4, "cache_compassos_mb": \#(orcamentoMB)}"#)!
            defer { rm_motor_destruir(m1); rm_motor_destruir(m4) }

            let (j1, a1) = try diagnosticarComAudio(motor: m1, "esticar_compasso", params, entrada: stem)
            let (j4, a4) = try diagnosticarComAudio(motor: m4, "esticar_compasso", params, entrada: stem)
            #expect(snrEErroMaximo(a1, a4).bitABit)
            #expect(inteiro(j1["bytes_usados"]) <= inteiro(j1["orcamento_bytes"]))
            #expect(inteiro(j4["bytes_usados"]) <= inteiro(j4["orcamento_bytes"]))
        }
    }
}
