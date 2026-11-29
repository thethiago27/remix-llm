import Dispatch
import Foundation
import RemixMotor
import Testing

// Tarefa 14.1: wrapper do Rubber Band v3.3.0 (render/time_stretch.*) contra o pedalboard 0.9.26 (pedalboard/TimeStretch.h).
// Fixtures da tarefa 2.5 (scripts/captura/dsp.py): dsp/time_stretch.json, dsp/time_stretch_{entradas,vocal,bateria,outros}.npy e
// dsp/afinacao_formantes.npy, com 0,1 s estéreo de cada stem sintético a partir de 60 s, a 44.100 Hz.

/// Valores de RubberBandStretcher::Option (rubberband/RubberBandStretcher.h, v3.3.0).
private enum OpcaoRB {
    static let offline = 0x0000_0000
    static let transientes = ["crisp": 0x0000_0000, "mixed": 0x0000_0100, "smooth": 0x0000_0200]
    static let detectores = ["compound": 0x0000_0000, "percussive": 0x0000_0400, "soft": 0x0000_0800]
    static let faseIndependente = 0x0000_2000
    static let semThreads = 0x0001_0000
    static let janelaCurta = 0x0010_0000
    static let janelaLonga = 0x0020_0000
    static let suavizacao = 0x0080_0000
    static let formantesPreservados = 0x0100_0000
    static let afinacaoDeAltaQualidade = 0x0200_0000
    static let canaisJuntos = 0x1000_0000
    static let motorR3 = 0x2000_0000  // OptionEngineFiner; o R2 (OptionEngineFaster) é 0
}

/// As flags que pedalboard/TimeStretch.h monta a partir dos argumentos de `time_stretch`, com os padrões do pedalboard.
private func flagsDoPedalboard(_ argumentos: [String: Any]) -> Int {
    var flags = OpcaoRB.offline | OpcaoRB.semThreads | OpcaoRB.canaisJuntos | OpcaoRB.afinacaoDeAltaQualidade
    if argumentos["high_quality"] as? Bool ?? true { flags |= OpcaoRB.motorR3 }
    flags |= OpcaoRB.transientes[argumentos["transient_mode"] as? String ?? "crisp"]!
    flags |= OpcaoRB.detectores[argumentos["transient_detector"] as? String ?? "compound"]!
    if !(argumentos["retain_phase_continuity"] as? Bool ?? true) { flags |= OpcaoRB.faseIndependente }
    if let longa = argumentos["use_long_fft_window"] as? Bool { flags |= longa ? OpcaoRB.janelaLonga : OpcaoRB.janelaCurta }
    if argumentos["use_time_domain_smoothing"] as? Bool ?? false { flags |= OpcaoRB.suavizacao }
    if argumentos["preserve_formants"] as? Bool ?? true { flags |= OpcaoRB.formantesPreservados }
    return flags
}

/// Objeto JSON com os doubles na descrição do Swift (a mais curta que reconstrói o valor), sem passar pela JSONSerialization.
private func objetoJSON(_ campos: [(String, Any)]) -> String {
    func literal(_ valor: Any) -> String {
        switch valor {
        case let v as Bool: v ? "true" : "false"
        case let v as Int: "\(v)"
        case let v as Double: "\(v)"
        case let v as String: "\"\(v)\""
        case is NSNull: "null"
        default: preconditionFailure("sem literal JSON para \(type(of: valor))")
        }
    }
    return "{" + campos.map { "\"\($0.0)\": \(literal($0.1))" }.joined(separator: ", ") + "}"
}

private func camposOrdenados(_ objeto: [String: Any]) -> [(String, Any)] { objeto.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }

/// RMAudio selado com os canais dados; quem chama destrói.
private func criarAudio(_ canais: [[Float]], taxa: Double = 44100) throws -> OpaquePointer {
    let n = canais.first?.count ?? 0
    let audio = try #require(rm_audio_criar(Int32(canais.count), Int64(n), taxa))
    for (c, dados) in canais.enumerated() where n > 0 {
        let destino = try #require(rm_audio_canal_mutavel(audio, Int32(c)))
        dados.withUnsafeBufferPointer { destino.update(from: $0.baseAddress!, count: n) }
    }
    rm_audio_selar(audio)
    return audio
}

/// Roda a primitiva e devolve o JSON de saída e o áudio, canal a canal.
private func esticar(_ parametros: String, _ entrada: OpaquePointer?, primitiva: String = "time_stretch") throws
    -> (json: [String: Any], canais: [[Float]]) {
    var texto: OpaquePointer?, audioDeSaida: OpaquePointer?, erro: OpaquePointer?
    let status = rm_diagnostico(nil, primitiva, parametros, entrada, &texto, &audioDeSaida, &erro)
    let saida = consumir(texto), mensagem = consumir(erro)
    defer { if let audioDeSaida { rm_audio_destruir(audioDeSaida) } }
    guard status == RM_OK, let audio = audioDeSaida else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    let n = Int(rm_audio_amostras(audio))
    let canais = (0..<Int(rm_audio_canais(audio))).map { c in Array(UnsafeBufferPointer(start: rm_audio_canal(audio, Int32(c)), count: n)) }
    let arvore = try JSONDecoder().decode(JSONExato.self, from: Data(saida.utf8))
    return (arvore.comoAny as? [String: Any] ?? [:], canais)
}

/// Só o status de `time_stretch` (para os casos que devem falhar).
private func status(_ parametros: String, _ entrada: OpaquePointer?) -> RMStatus {
    var erro: OpaquePointer?
    defer { _ = consumir(erro) }
    return rm_diagnostico(nil, "time_stretch", parametros, entrada, nil, nil, &erro)
}

/// Os canais do bloco `k` de um array de forma [blocos, canais, amostras] (ou [canais, amostras], com k = 0).
private func canais(_ dados: [Float], forma: [Int], bloco k: Int = 0) -> [[Float]] {
    let (c, n) = (forma[forma.count - 2], forma[forma.count - 1])
    return (0..<c).map { i in Array(dados[((k * c + i) * n)..<((k * c + i + 1) * n)]) }
}

/// Diferença acumulada entre saídas e referências: maior erro absoluto, SNR da diferença e igualdade dos bits.
private struct Diferenca {
    private(set) var maiorErro = 0.0
    private(set) var bitABit = true
    private var energiaDaReferencia = 0.0
    private var energiaDoErro = 0.0

    var snrDB: Double { energiaDoErro == 0 ? .infinity : 10 * log10(energiaDaReferencia / energiaDoErro) }

    mutating func somar(_ obtido: [[Float]], _ referencia: [[Float]]) {
        guard obtido.map(\.count) == referencia.map(\.count) else {
            (maiorErro, bitABit, energiaDoErro) = (.infinity, false, .infinity)
            return
        }
        for (o, r) in zip(obtido, referencia) {
            for (a, b) in zip(o, r) {
                let diferenca = Double(a) - Double(b)
                let erro = diferenca.isNaN ? Double.infinity : abs(diferenca)  // NaN conta como erro infinito: o max() ignoraria
                maiorErro = max(maiorErro, erro)
                energiaDaReferencia += Double(b) * Double(b)
                energiaDoErro += erro * erro
                bitABit = bitABit && a.bitPattern == b.bitPattern
            }
        }
    }
}

/// As fixtures: entradas por stem, saídas do pedalboard por chamada e o índice de dsp/time_stretch.json.
private struct FixturesDoTimeStretch {
    let taxa: Double
    let chamadas: [[String: Any]]
    let semitonsDasAfinacoes: [Double]
    let entradas: [String: [[Float]]]  // stem -> [L, R]
    let afinacoes: [[[Float]]]  // ajuste -> [L, R]
    private let saidas: [String: [[Float]]]  // stem -> [L, R], as chamadas do stem concatenadas na ordem do índice

    init() throws {
        let indice = try #require(lerJSONExato(Referencias.versionada("dsp/time_stretch.json")) as? [String: Any])
        taxa = numero(indice["taxa"])
        chamadas = try #require(indice["chamadas"] as? [[String: Any]])
        semitonsDasAfinacoes = try #require(indice["formantes_semitons"] as? [Any]).map(numero)
        let arquivos = try #require(Referencias.manifesto()["arquivos"] as? [String: [String: Any]])
        let ordem = try #require(arquivos["dsp/time_stretch_entradas.npy"]?["ordem"] as? [String])
        let npy = try ArrayNPY(url: Referencias.versionada("dsp/time_stretch_entradas.npy"))
        let dados = npy.comoFloat()
        entradas = Dictionary(uniqueKeysWithValues: ordem.enumerated().map { ($1, canais(dados, forma: npy.forma, bloco: $0)) })
        saidas = try Dictionary(uniqueKeysWithValues: ordem.map { stem in
            let saida = try ArrayNPY(url: Referencias.versionada("dsp/time_stretch_\(stem).npy"))
            return (stem, canais(saida.comoFloat(), forma: saida.forma))
        })
        let formantes = try ArrayNPY(url: Referencias.versionada("dsp/afinacao_formantes.npy"))
        let dadosDosFormantes = formantes.comoFloat()
        afinacoes = (0..<formantes.forma[0]).map { canais(dadosDosFormantes, forma: formantes.forma, bloco: $0) }
    }

    func referencia(_ chamada: [String: Any]) -> [[Float]] {
        let inicio = inteiro(chamada["inicio_no_arquivo"]), n = inteiro(chamada["amostras_de_saida"])
        return saidas[chamada["stem"] as! String]!.map { Array($0[inicio..<(inicio + n)]) }
    }

    /// Os parâmetros da chamada para o `time_stretch` do diagnóstico: fator, transposição e as opções do pedalboard como vieram.
    func parametros(_ chamada: [String: Any]) -> String {
        objetoJSON([("taxa", taxa), ("fator", numero(chamada["fator"])), ("semitons", numero(chamada["transposicao"]))]
                   + camposOrdenados(chamada["opcoes"] as! [String: Any]))
    }
}

private final class ColetorDeFalhas: @unchecked Sendable {
    private let trava = NSLock()
    private var falhas: [String] = []
    func registrar(_ falha: String) { trava.lock(); falhas.append(falha); trava.unlock() }
    var todas: [String] { trava.lock(); defer { trava.unlock() }; return falhas }
}

@Suite("Time-stretch: wrapper do Rubber Band contra o pedalboard 0.9.26")
struct TimeStretchTests {
    @Test("as 45 chamadas do render (3 stems × 5 fatores × 3 transposições) batem com o pedalboard")
    func chamadasDoRender() throws {
        let f = try FixturesDoTimeStretch()
        #expect(f.chamadas.count == 45)
        let tolerancia = try toleranciaDefinitiva("rubberband")  // erro absoluto máximo; 0 porque a porta é bit a bit
        var entradas: [String: OpaquePointer] = [:]
        defer { entradas.values.forEach { rm_audio_destruir($0) } }
        for (stem, canais) in f.entradas { entradas[stem] = try criarAudio(canais, taxa: f.taxa) }

        var total = Diferenca()
        for chamada in f.chamadas {
            let stem = chamada["stem"] as! String, fator = numero(chamada["fator"]), semitons = numero(chamada["transposicao"])
            let caso = "\(stem), fator \(fator), \(semitons) semitons"
            let esperadas = inteiro(chamada["amostras_de_saida"]), amostrasDeEntrada = f.entradas[stem]![0].count
            let (json, saida) = try esticar(f.parametros(chamada), entradas[stem])
            let referencia = f.referencia(chamada)
            #expect(saida.map(\.count) == [esperadas, esperadas], "\(caso): o pedalboard deu \(esperadas) amostras")
            #expect(esperadas == Int((Double(amostrasDeEntrada) * (1.0 / fator)).rounded()), "\(caso): no R3, round(amostras × razão de tempo)")
            #expect(inteiro(json["opcoes_rubberband"]) == flagsDoPedalboard(chamada["opcoes"] as! [String: Any]), "\(caso)")
            var diferenca = Diferenca()
            diferenca.somar(saida, referencia)
            total.somar(saida, referencia)
            #expect(diferenca.maiorErro <= tolerancia, "\(caso): erro \(diferenca.maiorErro), SNR \(diferenca.snrDB) dB")
        }
        print("time_stretch contra o pedalboard (45 chamadas): bit a bit = \(total.bitABit), maior erro = \(total.maiorErro), SNR = \(total.snrDB) dB")
    }

    @Test("a afinação com formantes dos chops (−12, −5,5, 0 e +7 semitons) bate com o pedalboard")
    func afinacaoComFormantes() throws {
        let f = try FixturesDoTimeStretch()
        #expect(f.semitonsDasAfinacoes == [-12, -5.5, 0, 7])
        let tolerancia = try toleranciaDefinitiva("rubberband")
        let vocal = try criarAudio(f.entradas["vocal"]!, taxa: f.taxa)
        defer { rm_audio_destruir(vocal) }

        var total = Diferenca()
        for (k, semitons) in f.semitonsDasAfinacoes.enumerated() {
            let saida = try esticar(objetoJSON([("semitons", semitons)]), vocal, primitiva: "afinar_formantes").canais
            var diferenca = Diferenca()
            diferenca.somar(saida, f.afinacoes[k])
            total.somar(saida, f.afinacoes[k])
            #expect(saida.map(\.count) == [4410, 4410], "\(semitons) semitons")
            #expect(diferenca.maiorErro <= tolerancia, "\(semitons) semitons: erro \(diferenca.maiorErro), SNR \(diferenca.snrDB) dB")
        }
        print("afinação com formantes contra o pedalboard (4 ajustes): bit a bit = \(total.bitABit), maior erro = \(total.maiorErro), SNR = \(total.snrDB) dB")
    }

    @Test("as flags do Rubber Band seguem pedalboard/TimeStretch.h nas 432 combinações de opções")
    func mapeamentoDasOpcoes() throws {
        let vazio = try criarAudio([[], []])
        defer { rm_audio_destruir(vazio) }
        let eixos: [(String, [Any])] = [
            ("high_quality", [true, false]),
            ("transient_mode", ["crisp", "mixed", "smooth"]),
            ("transient_detector", ["compound", "percussive", "soft"]),
            ("retain_phase_continuity", [true, false]),
            ("use_long_fft_window", [NSNull(), true, false]),
            ("use_time_domain_smoothing", [false, true]),
            ("preserve_formants", [true, false]),
        ]
        let combinacoes = eixos.reduce([[(String, Any)]]([[]])) { parciais, eixo in
            parciais.flatMap { parcial in eixo.1.map { parcial + [(eixo.0, $0)] } }
        }
        #expect(combinacoes.count == 432)
        for campos in combinacoes {
            let saida = try esticar(objetoJSON(campos), vazio)
            #expect(inteiro(saida.json["opcoes_rubberband"]) == flagsDoPedalboard(Dictionary(uniqueKeysWithValues: campos)), "\(objetoJSON(campos))")
        }
        // Sem opção nenhuma valem os padrões do pedalboard: R3, crisp, compound, janela padrão e formantes preservados.
        let padrao = try esticar("{}", vazio)
        #expect(inteiro(padrao.json["opcoes_rubberband"]) == 0x3301_0000)
    }

    @Test("as opções por stem são as de render._opcoes_time_stretch gravadas nas fixtures")
    func opcoesPorStem() throws {
        let f = try FixturesDoTimeStretch()
        let vazio = try criarAudio([[], []])
        defer { rm_audio_destruir(vazio) }
        var opcoesDoPython: [String: [String: Any]] = [:]
        for chamada in f.chamadas { opcoesDoPython[chamada["stem"] as! String] = chamada["opcoes"] as? [String: Any] }
        #expect(Set(opcoesDoPython.keys) == ["vocal", "bateria", "outros"])
        for (stem, opcoes) in opcoesDoPython {
            let porStem = try esticar(objetoJSON([("stem", stem)]), vazio)
            #expect(inteiro(porStem.json["opcoes_rubberband"]) == flagsDoPedalboard(opcoes), "\(stem): \(opcoes)")
        }
    }

    @Test("chamadas em paralelo dão os mesmos resultados que o pedalboard: cada uma tem o seu esticador e não há estado global")
    func emParalelo() throws {
        let f = try FixturesDoTimeStretch()
        let tolerancia = try toleranciaDefinitiva("rubberband")
        var entradas: [String: OpaquePointer] = [:]
        defer { entradas.values.forEach { rm_audio_destruir($0) } }
        for (stem, canais) in f.entradas { entradas[stem] = try criarAudio(canais, taxa: f.taxa) }

        struct Caso: @unchecked Sendable {  // o RMAudio selado é só leitura: pode ser lido por várias threads
            let nome: String, primitiva: String, parametros: String, entrada: OpaquePointer, referencia: [[Float]]
        }
        let doRender = f.chamadas.map { c in
            Caso(nome: "\(c["stem"]!) \(c["fator"]!) \(c["transposicao"]!)", primitiva: "time_stretch", parametros: f.parametros(c),
                 entrada: entradas[c["stem"] as! String]!, referencia: f.referencia(c))
        }
        let dosChops = f.semitonsDasAfinacoes.enumerated().map { k, s in
            Caso(nome: "formantes \(s)", primitiva: "afinar_formantes", parametros: objetoJSON([("semitons", s)]),
                 entrada: entradas["vocal"]!, referencia: f.afinacoes[k])
        }
        let casos = (doRender + dosChops) + (doRender + dosChops)
        let falhas = ColetorDeFalhas()
        DispatchQueue.concurrentPerform(iterations: casos.count) { i in
            let caso = casos[i]
            do {
                let saida = try esticar(caso.parametros, caso.entrada, primitiva: caso.primitiva).canais
                var diferenca = Diferenca()
                diferenca.somar(saida, caso.referencia)
                if !(diferenca.maiorErro <= tolerancia) { falhas.registrar("\(caso.nome): erro \(diferenca.maiorErro)") }
            } catch {
                falhas.registrar("\(caso.nome): \(error)")
            }
        }
        #expect(falhas.todas.isEmpty, "\(falhas.todas)")
    }

    @Test("áudio vazio volta vazio, silêncio volta silêncio, o R2 roda e o que sai do domínio do pedalboard é recusado")
    func bordas() throws {
        let vazio = try criarAudio([[], []])
        defer { rm_audio_destruir(vazio) }
        let saidaVazia = try esticar(objetoJSON([("fator", 1.2), ("semitons", 3.0)]), vazio)
        #expect(saidaVazia.canais.map(\.count) == [0, 0])

        let silencio = try criarAudio([[Float](repeating: 0, count: 4410), [Float](repeating: 0, count: 4410)])
        defer { rm_audio_destruir(silencio) }
        for stem in ["vocal", "bateria", "harmonia"] {
            let saida = try esticar(objetoJSON([("stem", stem), ("fator", 1.05), ("semitons", 3.0)]), silencio).canais
            #expect(saida.map(\.count) == [4200, 4200], "\(stem)")
            #expect(saida.allSatisfy { $0.allSatisfy { $0 == 0 } }, "\(stem): silêncio deve continuar silêncio")
        }

        // O R2 (high_quality=False) não aparece no Python, mas o mapeamento o cobre: roda e devolve o mesmo tamanho.
        let f = try FixturesDoTimeStretch()
        let vocal = try criarAudio(f.entradas["vocal"]!, taxa: f.taxa)
        defer { rm_audio_destruir(vocal) }
        let r2 = try esticar(objetoJSON([("high_quality", false), ("fator", 1.05), ("semitons", -2.0)]), vocal)
        #expect(inteiro(r2.json["opcoes_rubberband"]) & OpcaoRB.motorR3 == 0)
        #expect(r2.canais.map(\.count) == [4200, 4200])
        #expect(r2.canais.allSatisfy { $0.allSatisfy(\.isFinite) })
        // No R2, ao contrário do R3, transientes, detector, fase, janela e suavização mudam a saída: as flags chegam ao esticador.
        let r2ComOutrasOpcoes = try esticar(objetoJSON([
            ("high_quality", false), ("transient_mode", "smooth"), ("transient_detector", "soft"), ("retain_phase_continuity", false),
            ("use_long_fft_window", true), ("use_time_domain_smoothing", true), ("fator", 1.05), ("semitons", -2.0),
        ]), vocal)
        var entreAsOpcoes = Diferenca()
        entreAsOpcoes.somar(r2ComOutrasOpcoes.canais, r2.canais)
        #expect(r2ComOutrasOpcoes.canais.map(\.count) == [4200, 4200])
        #expect(!entreAsOpcoes.bitABit, "as opções do R2 não mudaram a saída")

        // Os limites do pedalboard: fator maior que 0 e transposição em [-72, +72] semitons, com os extremos aceitos.
        for parametros in [#"{"semitons": -72}"#, #"{"semitons": 72}"#] {
            #expect(status(parametros, vocal) == RM_OK, "\(parametros)")
        }
        for parametros in [#"{"fator": 0}"#, #"{"fator": -1.0}"#, #"{"semitons": 72.5}"#, #"{"semitons": -73}"#, #"{"taxa": 0.5}"#] {
            #expect(status(parametros, vocal) == RM_ERRO_ENTRADA, "\(parametros)")
        }
        #expect(status("{}", nil) == RM_ERRO_ENTRADA, "sem áudio de entrada")
    }
}
