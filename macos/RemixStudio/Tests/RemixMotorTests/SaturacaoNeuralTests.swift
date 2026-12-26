import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 47.9 (design de 09/12/2026, Frente E3): a F-SAT-NEURAL satura a bateria, o baixo e/ou o master com um modelo causal no BNNS Graph do
// Accelerate, com o perfil e o drive de `plano.saturacao` (na raiz do plano). Os modelos de verdade saem de tools/treino-bnns; aqui rodam os
// sintéticos de Tests/Referencias/saturacao-neural (calor = tanh(x (1 + 2d)), fita = tanh(x (1 + 3d)) e clube = tanh((0,6 x[i] + 0,4 x[i - 256])
// (1 + 6d)), o único com memória), gerados por tools/conversao-coreml/modelos_sinteticos.py. Que a flag sozinha só muda o que declara é a
// Propriedade 28.

private let taxa = 44100.0
private let flag: Set<FlagDoMotor.ID> = ["F-SAT-NEURAL"]

/// 20.000 amostras estéreo (13 blocos de 1536): tons, um varrido e um ruído determinístico, com canais diferentes e picos perto de 1.
private func sinalDeTeste() -> [[Float]] {
    var semente: UInt64 = 0x5A7
    func ruido() -> Double {
        semente = semente &* 6364136223846793005 &+ 1442695040888963407
        return Double(semente >> 11) / Double(1 << 53) * 2 - 1
    }
    return (0..<2).map { canal in
        (0..<20_000).map { n -> Float in
            let t = Double(n) / taxa
            return Float(0.45 * sin(2 * .pi * (55 + 40 * Double(canal)) * t) + 0.3 * sin(2 * .pi * (200 + 1800 * t) * t) + 0.2 * ruido())
        }
    }
}

/// A primitiva `saturacao_bnns` com o áudio de entrada; devolve o áudio de saída.
private func saturar(_ modelo: URL, drive: Double, bus: Bool = false, corte: Double = 0, _ entrada: [[Float]]) throws -> [[Float]] {
    let n = entrada[0].count
    let handle = try #require(rm_audio_criar(Int32(entrada.count), Int64(n), taxa))
    defer { rm_audio_destruir(handle) }
    for c in entrada.indices {
        let destino = try #require(rm_audio_canal_mutavel(handle, Int32(c)))
        entrada[c].withUnsafeBufferPointer { destino.update(from: $0.baseAddress!, count: n) }
    }
    rm_audio_selar(handle)
    let parametros = #"{"modelo": "\#(modelo.path)", "drive": \#(drive), "bus": \#(bus), "bypass_below_hz": \#(corte)}"#
    var json: OpaquePointer?, audio: OpaquePointer?, erro: OpaquePointer?
    let status = rm_diagnostico(nil, "saturacao_bnns", parametros, handle, &json, &audio, &erro)
    _ = consumir(json)
    let mensagem = consumir(erro)
    guard status == RM_OK, let audio else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    defer { rm_audio_destruir(audio) }
    let m = Int(rm_audio_amostras(audio))
    return (0..<Int(rm_audio_canais(audio))).map { Array(UnsafeBufferPointer(start: rm_audio_canal(audio, Int32($0)), count: m)) }
}

private func modelo(_ perfil: String) -> URL { Referencias.pesosDeSaturacaoSinteticos.appendingPathComponent("\(perfil).mlmodelc") }

private func maiorDiferenca(_ a: [Float], _ b: [Float]) -> Double { zip(a, b).map { abs(Double($0) - Double($1)) }.max() ?? .infinity }

private func rms(_ canais: [[Float]]) -> Double {
    let soma = canais.reduce(0.0) { parcial, canal in canal.reduce(parcial) { $0 + Double($1) * Double($1) } }
    return (soma / Double(canais.count * canais[0].count)).squareRoot()
}

@Suite("F-SAT-NEURAL: a saturação neural no BNNS Graph (tarefa 47.9)", .serialized)
struct SaturacaoNeuralTests {
    @Test("a F-SAT-NEURAL está no catálogo do motor: sintomas 3 e 6, buses bateria, baixo e master, fixa, sem alteraAnalise e com o campo saturacao")
    func catalogo() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        #expect(rm_catalogo_de_flags(&texto, &erro) == RM_OK, Comment(rawValue: consumir(erro)))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        let flags = try #require(json?["flags"] as? [[String: Any]])
        let doMotor = try #require(flags.first { $0["id"] as? String == "F-SAT-NEURAL" }, "a flag não está no catálogo")
        #expect(doMotor["sintomas"] as? [Int] == [3, 6])
        #expect(doMotor["buses"] as? [String] == ["bateria", "baixo", "master"])
        #expect(doMotor["altera_analise"] as? Bool == false)
        #expect(doMotor["estado"] as? String == "padrao_do_v2")  // fixa desde 22/12/2026
        #expect(doMotor["campos"] as? [String] == ["saturacao"])
        #expect(try MotorNativo.catalogoDeFlags().first { $0.id == "F-SAT-NEURAL" }
                == FlagDoMotor(id: "F-SAT-NEURAL", sintomas: [3, 6], busesAlterados: ["bateria", "baixo", "master"], estado: .padraoDoV2))
        let campo = try #require(CampoDoFormato2.catalogo.first { $0.nome == "saturacao" })
        #expect(campo.flag == "F-SAT-NEURAL" && campo.nivel == .raiz)
    }

    @Test("overlap-save: o modelo com memória de 256 amostras dá, na música inteira, a fórmula dele amostra a amostra, sem emenda nas fronteiras dos blocos de 1536; o sem memória também; e duas passadas dão os mesmos bits")
    func overlapSave() throws {
        let x = sinalDeTeste()
        let drive = 0.5
        let clube = try saturar(modelo("clube"), drive: drive, x)
        let ganho = 1 + 6 * drive
        var semHistorico = 0.0  // o mesmo modelo rodando cada bloco sem as 512 amostras de antes: o que o teste tem de pegar
        for c in 0..<2 {
            let esperado = x[c].indices.map { i in Float(tanh((0.6 * Double(x[c][i]) + 0.4 * (i >= 256 ? Double(x[c][i - 256]) : 0)) * ganho)) }
            #expect(maiorDiferenca(clube[c], esperado) <= 1e-5, "canal \(c): \(maiorDiferenca(clube[c], esperado))")
            let cego = x[c].indices.map { i in Float(tanh((0.6 * Double(x[c][i]) + 0.4 * (i % 1536 >= 256 ? Double(x[c][i - 256]) : 0)) * ganho)) }
            semHistorico = max(semHistorico, maiorDiferenca(cego, esperado))
        }
        print("F-SAT-NEURAL, overlap-save: sem o histórico, a saída erraria até \(semHistorico) nas fronteiras")
        #expect(semHistorico > 0.05, "o sinal de teste não distingue o overlap-save de blocos soltos")
        #expect(try saturar(modelo("clube"), drive: drive, x) == clube, "duas passadas, bits diferentes")

        let fita = try saturar(modelo("fita"), drive: 0.35, x)
        for c in 0..<2 {
            let esperado = x[c].map { Float(tanh(Double($0) * (1 + 3 * 0.35))) }
            #expect(maiorDiferenca(fita[c], esperado) <= 1e-5, "fita, canal \(c): \(maiorDiferenca(fita[c], esperado))")
        }
        // um sinal mais curto que um bloco e um de comprimento múltiplo do avanço também saem inteiros
        for n in [100, 1536, 3072] {
            let curto = x.map { Array($0.prefix(n)) }
            let saida = try saturar(modelo("fita"), drive: 0.35, curto)
            #expect(saida[0].count == n && maiorDiferenca(saida[0], curto[0].map { Float(tanh(Double($0) * 2.05)) }) <= 1e-5, "n = \(n)")
        }
    }

    @Test("no bus, o modelo recebe o sinal em -18 dBFS de RMS e devolve o bus com o RMS de antes: o nível do bus não muda a cor, e a saturação não fica mais alta")
    func noBus() throws {
        let x = sinalDeTeste()
        let saida = try saturar(modelo("fita"), drive: 0.6, bus: true, x)
        #expect(abs(rms(saida) / rms(x) - 1) <= 1e-5, "o RMS mudou \(rms(saida) / rms(x))")
        let entrada = pow(10, -18.0 / 20) / rms(x)
        let crua = x.map { $0.map { Float(tanh(Double($0) * entrada * (1 + 3 * 0.6))) } }
        let volta = rms(x) / rms(crua)
        for c in 0..<2 {
            #expect(maiorDiferenca(saida[c], crua[c].map { Float(Double($0) * volta) }) <= 1e-5, "canal \(c)")
        }
        // o mesmo sinal 20 dB abaixo sai com a mesma forma, 20 dB abaixo
        let baixo = x.map { $0.map { $0 * 0.1 } }
        let saidaBaixa = try saturar(modelo("fita"), drive: 0.6, bus: true, baixo)
        for c in 0..<2 { #expect(maiorDiferenca(saidaBaixa[c], saida[c].map { $0 * 0.1 }) <= 1e-6, "canal \(c)") }
        // um bus mudo fica mudo
        let mudo = try saturar(modelo("fita"), drive: 0.6, bus: true, x.map { $0.map { _ in 0 } })
        #expect(mudo.allSatisfy { $0.allSatisfy { $0 == 0 } })
        // uma cauda denormal de reverb/biquad (zeros e uma amostra subnormal por canal: RMS ~7e-44) fica intocada e finita. Sem o piso
        // de silêncio, o ganho de entrada estourava para +inf em float e 0 * inf virava NaN em cada zero, que o TCN propagava até o
        // portão V-NAO-FINITO
        #expect(Float(1e-41).isSubnormal)
        var cauda = x.map { $0.map { _ in Float(0) } }
        for c in cauda.indices { cauda[c][1000] = Float(1e-41) }
        let caudaSaturada = try saturar(modelo("fita"), drive: 0.6, bus: true, cauda)
        #expect(caudaSaturada.allSatisfy { $0.allSatisfy { $0.isFinite } }, "a cauda denormal virou NaN")
        #expect(caudaSaturada == cauda)
        // um sinal normal abaixo do piso (RMS 1e-20, -400 dBFS) também fica como está
        let sussurro = x.map { $0.map { _ in Float(1e-20) } }
        #expect(try saturar(modelo("fita"), drive: 0.6, bus: true, sussurro) == sussurro)
    }

    @Test("um modelo sem a interface audio e drive -> saida, ou que não compila, não abre, com o motivo")
    func interface() throws {
        let semInterface = Referencias.versionada("grade-neural/grade-sintetica.mlmodelc")
        do {
            _ = try saturar(semInterface, drive: 0.3, sinalDeTeste())
            Issue.record("o modelo da grade abriu como modelo de saturação")
        } catch let erro as ErroDeDiagnostico {
            #expect(erro.mensagem == "saturacao_bnns: o modelo não tem a interface audio [1, 1, 2048] e drive [1, 1, 1] -> saida [1, 1, 2048], em float32.")
        }
        do {
            _ = try saturar(URL(fileURLWithPath: "/nao/existe.mlmodelc"), drive: 0.3, sinalDeTeste())
            Issue.record("um caminho que não existe abriu")
        } catch let erro as ErroDeDiagnostico {
            #expect(erro.mensagem == "saturacao_bnns: o BNNS Graph não compilou o modelo.")
        }
    }

    // Tarefa C3 do plano de 26/12/2026: a v3 usa o contrato de estados da v2, e é a continuidade dele que não deixa clique entre os blocos.

    /// A conta do `stateful-v2` de uma vez só sobre o canal inteiro, com 300 e 2.500 amostras de memória (a segunda passa de um bloco).
    private func continuo(_ x: [Float], drive: Double) -> [Float] {
        let z = x.indices.map { 0.7 * Double(x[$0]) + 0.3 * ($0 >= 300 ? Double(x[$0 - 300]) : 0) }
        return z.indices.map { i in
            let u = (0.75 * z[i] + 0.25 * (i >= 2500 ? z[i - 2500] : 0)) * (1 + 4 * drive)
            return Float(u / (1 + abs(u)) + 0.12 * drive * u * u / (1 + u * u))
        }
    }

    private let comEstado = Referencias.versionada("saturacao-neural-v2/stateful-v2.mlmodelc")

    @Test("com estado, a música em blocos sai igual ao passe contínuo em qualquer comprimento, com um impulso em cima de cada fronteira",
          arguments: [1, 2047, 2048, 2049, 3 * 2048, 9 * 2048 + 77])
    func blocosContinuos(n: Int) throws {
        var x = sinalDeTeste().map { Array($0.prefix(n)) }
        for fronteira in stride(from: 2048, to: n, by: 2048) {
            x[0][fronteira - 1] = 0.95
            x[1][fronteira] = -0.95
        }
        let saida = try saturar(comEstado, drive: 0.65, x)
        #expect(saida.allSatisfy { $0.count == n })
        for c in 0..<2 {
            let erroMaximo = maiorDiferenca(saida[c], continuo(x[c], drive: 0.65))
            #expect(erroMaximo <= 1e-4, "canal \(c), n = \(n): \(erroMaximo)")
        }
    }

    @Test("o estado de um canal não passa para o seguinte: depois de um sinal forte, o canal mudo sai mudo e o outro sai como se fosse o primeiro")
    func estadoPorCanal() throws {
        let x = sinalDeTeste()
        let forte = x[0].map { $0 * 8 }, mudo = [Float](repeating: 0, count: x[0].count)
        let saida = try saturar(comEstado, drive: 0.65, [forte, mudo])
        #expect(saida[1] == mudo, "o canal direito ganhou som do esquerdo")
        let depoisDoForte = try saturar(comEstado, drive: 0.65, [forte, x[1]]), sozinho = try saturar(comEstado, drive: 0.65, [x[1], mudo])
        #expect(depoisDoForte[1] == sozinho[0])
    }

    @Test("trocar o drive entre execuções muda a saída toda, e voltar ao primeiro devolve os mesmos bits")
    func driveEntreExecucoes() throws {
        let x = sinalDeTeste()
        let primeira = try saturar(comEstado, drive: 0.2, x), outra = try saturar(comEstado, drive: 0.9, x)
        for (drive, saida) in [(0.2, primeira), (0.9, outra)] {
            #expect(maiorDiferenca(saida[0], continuo(x[0], drive: drive)) <= 1e-4, "drive \(drive)")
        }
        #expect(maiorDiferenca(primeira[0], outra[0]) > 0.05)
        #expect(try saturar(comEstado, drive: 0.2, x) == primeira)
    }
}

// MARK: - F-SAT-NEURAL-V3 (tarefa C5 do plano da WaveNet v3, 26/12/2026)

/// A F-SAT-NEURAL-V3 pede os pesos `sat-bnns-v3`, que têm a mesma interface da v2: quem são eles só os metadados de cada modelo dizem. A flag
/// depende da F-SAT-NEURAL e troca só os pesos: o ganho de entrada, o corte do sub, o DC e a volta do RMS são os de sempre.
@Suite("F-SAT-NEURAL-V3: os pesos experimentais (C5)", .serialized)
struct SaturacaoNeuralTestsDaV3 {
    private static let v3: FlagDoMotor.ID = "F-SAT-NEURAL-V3"
    private static let asDuas: Set<FlagDoMotor.ID> = ["F-SAT-NEURAL", v3]
    private let comEstado = Referencias.versionada("saturacao-neural-v2/stateful-v2.mlmodelc")

    /// Uma pasta com os perfis dados, todos com o modelo sintético com estado: com os metadados da v3, ou sem, como num pacote v2.
    private func pacote(v3 perfisDaV3: [String], semMetadados outros: [String] = [], variantes: [String: String] = [:]) throws -> URL {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("sat-v3-motor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        for perfil in perfisDaV3 + outros {
            let destino = pasta.appendingPathComponent("\(perfil).mlmodelc", isDirectory: true)
            try FileManager.default.copyItem(at: comEstado, to: destino)
            guard perfisDaV3.contains(perfil) else { continue }
            let url = destino.appendingPathComponent("metadata.json")
            var lista = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
            lista[0]["userDefinedMetadata"] = ["pesos": "sat-bnns-v3", "variante": variantes[perfil] ?? "longa", "perfil": perfil]
            try JSONSerialization.data(withJSONObject: lista).write(to: url)
        }
        return pasta
    }

    /// Um render de 4 compassos com a voz, a bateria e a harmonia originais, a bateria e o master saturados e o sub limpo abaixo de 120 Hz.
    private func render(_ flags: Set<FlagDoMotor.ID>, pesos: URL?) async throws -> ResultadoDoRender {
        func tom(_ freq: Double) throws -> AudioNativo {
            try AudioNativo.construir(canais: 2, amostras: 8 * 44100, taxa: taxa) { canal, buf in
                for i in 0..<buf.count { buf[i] = Float(0.3 * sin(2 * .pi * freq * Double(i) / taxa + 0.4 * Double(canal))) }
            }
        }
        let analise = try Analise(json: [
            "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"], "inicios_compasso": .lista((0...4).map { .real(Double($0) * 2) }),
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.6, "vocal": 1.0]],
            "duracao": 8.0, "notas_baixo": .lista((0..<4).map { _ in 0 }), "acordes": .lista((0..<4).map { _ in [0, "maior"] }),
        ])
        let plano = try Plano(json: [
            "bpm": 120.0, "saturacao": ["perfil": "fita", "drive": 0.6, "buses": ["bateria", "master"], "bypass_below_hz": 120.0],
            "secoes": [["nome": "drop", "compassos": 4, "fonte": "S1", "vocal": "normal", "bateria_original": true, "harmonia_original": true]],
        ])
        return try await MotorNativo(threads: 1, cacheDeCompassosMB: 32).renderizar(
            analise: analise, plano: plano, stems: StemsDoRender(vocal: try tom(440), bateria: try tom(1500), harmonia: try tom(520)),
            opcoes: OpcoesDeRender(flags: flags, pesosDeSaturacao: pesos))
    }

    private func mesmoSom(_ a: ResultadoDoRender, _ b: ResultadoDoRender) -> Bool {
        (0..<2).allSatisfy { a.master.copiarCanal($0) == b.master.copiarCanal($0) }
    }

    @Test("está no catálogo do motor: experimental, com os sintomas e os buses da F-SAT-NEURAL e sem campo próprio")
    func catalogo() throws {
        let catalogo = try MotorNativo.catalogoDeFlags()
        #expect(catalogo.first { $0.id == Self.v3 }
                == FlagDoMotor(id: Self.v3, sintomas: [3, 6], busesAlterados: ["bateria", "baixo", "master"], estado: .experimental))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != Self.v3 })
        #expect(!FlagDoMotor.fixas(catalogo: catalogo).contains(Self.v3), "o app ligaria a v3 em todo job")
    }

    @Test("a v3 sozinha não ativa nada: o motor a desliga, porque ela depende da F-SAT-NEURAL, e o som é o do render sem flags")
    func v3SozinhaNaoAtiva() async throws {
        let pasta = try pacote(v3: ["calor", "fita", "clube"])
        defer { try? FileManager.default.removeItem(at: pasta) }
        let r = try await render([Self.v3], pesos: pasta)
        #expect(r.flagsEfetivas.isEmpty)
        #expect(r.avisos.first == "Flag F-SAT-NEURAL-V3 ignorada: ela depende da F-SAT-NEURAL.", "\(r.avisos)")
        #expect(mesmoSom(r, try await render([], pesos: nil)))
    }

    @Test("com o pacote v3 inteiro, as duas flags valem; o caminho é o da v2, então o mesmo modelo dá os mesmos bits com as duas identidades")
    func comOPacoteV3() async throws {
        let daV3 = try pacote(v3: ["calor", "fita", "clube"]), daV2 = try pacote(v3: [], semMetadados: ["calor", "fita", "clube"])
        defer { for p in [daV3, daV2] { try? FileManager.default.removeItem(at: p) } }
        let v3 = try await render(Self.asDuas, pesos: daV3), v2 = try await render(["F-SAT-NEURAL"], pesos: daV2)
        #expect(v3.flagsEfetivas == ["F-SAT-NEURAL", Self.v3] && v3.avisos.isEmpty, "\(v3.flagsEfetivas) \(v3.avisos)")
        #expect(v2.flagsEfetivas == ["F-SAT-NEURAL"] && mesmoSom(v3, v2))
        #expect(!mesmoSom(v3, try await render([], pesos: nil)), "a saturação não agiu no trecho")
        #expect((0..<2).allSatisfy { v3.master.copiarCanal($0).allSatisfy(\.isFinite) })
    }

    @Test("um pacote que não é o da v3 não conta como v3: a flag sai com o motivo, e o som é o da F-SAT-NEURAL com aqueles pesos")
    func pacoteErradoNaoConta() async throws {
        let daV2 = try pacote(v3: [], semMetadados: ["calor", "fita", "clube"])
        defer { try? FileManager.default.removeItem(at: daV2) }
        let r = try await render(Self.asDuas, pesos: daV2)
        #expect(r.flagsEfetivas == ["F-SAT-NEURAL"])
        #expect(r.avisos == ["Flag F-SAT-NEURAL-V3 ignorada: o modelo calor não é da sat-bnns-v3."], "\(r.avisos)")
        #expect(mesmoSom(r, try await render(["F-SAT-NEURAL"], pesos: daV2)))

        let sem = try await render(Self.asDuas, pesos: nil)
        #expect(sem.flagsEfetivas.isEmpty)
        #expect(sem.avisos.prefix(2) == ["Flag F-SAT-NEURAL-V3 ignorada: pesos sat-bnns-v3 não instalados.",
                                         "Flag F-SAT-NEURAL ignorada: pesos de saturação neural não instalados."], "\(sem.avisos)")
    }

    @Test("os pesos da v3 nunca soam sem a flag dela: nem num pacote inteiro, nem num misturado ou incompleto")
    func pesosDaV3SemAFlag() async throws {
        let inteiro = try pacote(v3: ["calor", "fita", "clube"]), semClube = try pacote(v3: ["calor", "fita"])
        let misturado = try pacote(v3: ["calor", "fita"], semMetadados: ["clube"])
        let variantes = try pacote(v3: ["calor", "fita", "clube"], variantes: ["clube": "base"])
        defer { for p in [inteiro, semClube, misturado, variantes] { try? FileManager.default.removeItem(at: p) } }
        let semFlags = try await render([], pesos: nil)
        let recusa = "Flag F-SAT-NEURAL ignorada: os pesos são da sat-bnns-v3, que só a F-SAT-NEURAL-V3 usa."
        let casos: [(Set<FlagDoMotor.ID>, URL, [String])] = [
            (["F-SAT-NEURAL"], inteiro, [recusa]),
            (Self.asDuas, semClube, ["Flag F-SAT-NEURAL-V3 ignorada: o pacote sat-bnns-v3 não tem o perfil clube.", recusa]),
            (Self.asDuas, misturado, ["Flag F-SAT-NEURAL-V3 ignorada: o modelo clube não é da sat-bnns-v3.", recusa]),
            (Self.asDuas, variantes, ["Flag F-SAT-NEURAL-V3 ignorada: o pacote sat-bnns-v3 mistura as variantes base e longa.", recusa]),
        ]
        for (flags, pesos, avisos) in casos {
            let r = try await render(flags, pesos: pesos)
            #expect(r.flagsEfetivas.isEmpty && Array(r.avisos.prefix(avisos.count)) == avisos, "\(r.flagsEfetivas) \(r.avisos)")
            #expect(mesmoSom(r, semFlags))
        }
    }

    @Test("se o modelo da v3 não abre, as duas flags saem, cada uma com o seu aviso")
    func modeloDaV3Quebrado() async throws {
        let pasta = try pacote(v3: ["calor", "fita", "clube"])
        defer { try? FileManager.default.removeItem(at: pasta) }
        try Data("quebrado".utf8).write(to: pasta.appendingPathComponent("fita.mlmodelc/model.mil"))
        let r = try await render(Self.asDuas, pesos: pasta)
        #expect(r.flagsEfetivas.isEmpty)
        #expect(r.avisos.prefix(2) == ["Flag F-SAT-NEURAL ignorada: o modelo do perfil fita não abriu (o BNNS Graph não compilou o modelo).",
                                       "Flag F-SAT-NEURAL-V3 ignorada: ela depende da F-SAT-NEURAL."], "\(r.avisos)")
    }

    /// A amplitude de um tom no canal, na segunda metade.
    private func amplitude(_ x: [Float], _ freq: Double) -> Double {
        let trecho = x[(x.count / 2)...]
        let (s, c) = trecho.indices.reduce((0.0, 0.0)) { soma, i in
            let fase = 2 * .pi * freq * Double(i) / taxa
            return (soma.0 + Double(x[i]) * sin(fase), soma.1 + Double(x[i]) * cos(fase))
        }
        return 2 * (s * s + c * c).squareRoot() / Double(trecho.count)
    }

    @Test("com o corte em 120 Hz, o sub de 50 Hz sai sem 3º harmônico e no nível de antes; sem o corte, o modelo o distorce")
    func subgraveProtegido() throws {
        let mono = (0..<(2 * 44100)).map { i in
            Float(0.45 * sin(2 * .pi * 50 * Double(i) / taxa) + 0.2 * sin(2 * .pi * 1000 * Double(i) / taxa))
        }
        let protegido = try saturar(comEstado, drive: 0.9, bus: true, corte: 120, [mono, mono])[0]
        let inteiro = try saturar(comEstado, drive: 0.9, bus: true, [mono, mono])[0]
        #expect(amplitude(protegido, 150) / amplitude(protegido, 50) < 0.002)
        #expect(amplitude(inteiro, 150) / amplitude(inteiro, 50) > 0.02, "o sinal não prova nada: o modelo não distorce o sub")
        #expect(abs(20 * log10(amplitude(protegido, 50) / 0.45)) < 0.2, "o sub mudou de nível")
    }

    @Test("um bus mono continua mono, bit a bit, com e sem o corte do sub")
    func monoPermaneceMono() throws {
        let mono = sinalDeTeste()[0]
        for corte in [0.0, 120.0] {
            let saida = try saturar(comEstado, drive: 0.7, bus: true, corte: corte, [mono, mono])
            #expect(saida[0] == saida[1] && saida[0] != mono, "corte \(corte)")
        }
    }

    @Test("um tom suave não ganha degrau na fronteira dos blocos do modelo")
    func semDegrauEntreBlocos() throws {
        let tom = (0..<(20 * 2048)).map { Float(0.4 * sin(2 * .pi * 110 * Double($0) / taxa)) }
        let y = try saturar(comEstado, drive: 0.9, bus: true, [tom, tom])[0]
        func curva(_ i: Int) -> Double { abs(Double(y[i + 1]) - 2 * Double(y[i]) + Double(y[i - 1])) }
        // depois da memória do modelo (2.800 amostras), que faz um degrau de verdade no começo
        let miolo = (2 * 2048 + 8)..<(y.count - 1)
        let naFronteira = miolo.filter { $0 % 2048 <= 1 || $0 % 2048 == 2047 }.map(curva).max() ?? .infinity
        let fora = miolo.filter { (8..<2040).contains($0 % 2048) }.map(curva).max() ?? 0
        #expect(naFronteira <= fora * 1.05, "\(naFronteira) na fronteira contra \(fora) no resto")
    }
}
