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
private func saturar(_ modelo: URL, drive: Double, bus: Bool = false, _ entrada: [[Float]]) throws -> [[Float]] {
    let n = entrada[0].count
    let handle = try #require(rm_audio_criar(Int32(entrada.count), Int64(n), taxa))
    defer { rm_audio_destruir(handle) }
    for c in entrada.indices {
        let destino = try #require(rm_audio_canal_mutavel(handle, Int32(c)))
        entrada[c].withUnsafeBufferPointer { destino.update(from: $0.baseAddress!, count: n) }
    }
    rm_audio_selar(handle)
    let parametros = #"{"modelo": "\#(modelo.path)", "drive": \#(drive), "bus": \#(bus)}"#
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
