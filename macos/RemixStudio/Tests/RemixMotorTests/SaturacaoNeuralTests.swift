import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 47.9 (design de 09/12/2026, Frente E3): a F-SAT-NEURAL satura a bateria, o baixo e/ou o master com um modelo causal no BNNS Graph do
// Accelerate, com o perfil e o drive de `plano.saturacao` (na raiz do plano). Os modelos de verdade saem de tools/treino-bnns; aqui rodam os
// sintéticos de Tests/Referencias/saturacao-neural (calor = tanh(x (1 + 2d)), fita = tanh(x (1 + 3d)) e clube = tanh((0,6 x[i] + 0,4 x[i - 256])
// (1 + 6d)), o único com memória), gerados por tools/conversao-coreml/modelos_sinteticos.py. Que a flag sozinha só muda o que declara é a
// Propriedade 28 (`IsolamentoDasFlagsTests`).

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

private func energia(_ audio: AudioNativo?) -> Double {
    guard let audio else { return 0 }
    return (0..<audio.canais).reduce(0) { soma, c in soma + audio.comCanal(c) { $0.reduce(0) { $0 + Double($1) * Double($1) } } }
}

private func plano(kit: Kit = .house, saturacao: JSONValor? = nil) -> Plano {
    var secao = SecaoDoPlano(nome: "drop", compassos: 4)
    secao.kick = "x...x...x...x..."
    secao.clap = "....x.......x..."
    secao.hat = "..x...x...x...x."
    secao.baixo.padrao = "x..x..x...x..x.."
    secao.baixo.timbre = .b808
    var p = Plano(bpm: 130, secoes: [secao])
    p.kit = kit
    if let saturacao { p.camposDaRaiz["saturacao"] = saturacao }
    return p
}

@Suite("F-SAT-NEURAL: a saturação neural no BNNS Graph (tarefa 47.9)", .serialized)
struct SaturacaoNeuralTests {
    @Test("a F-SAT-NEURAL está no catálogo do motor: sintomas 3 e 6, buses bateria, baixo e master, experimental, sem alteraAnalise e com o campo saturacao")
    func catalogo() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        #expect(rm_catalogo_de_flags(&texto, &erro) == RM_OK, Comment(rawValue: consumir(erro)))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        let flags = try #require(json?["flags"] as? [[String: Any]])
        let doMotor = try #require(flags.first { $0["id"] as? String == "F-SAT-NEURAL" }, "a flag não está no catálogo")
        #expect(doMotor["sintomas"] as? [Int] == [3, 6])
        #expect(doMotor["buses"] as? [String] == ["bateria", "baixo", "master"])
        #expect(doMotor["altera_analise"] as? Bool == false)
        #expect(doMotor["estado"] as? String == "experimental")
        #expect(doMotor["campos"] as? [String] == ["saturacao"])
        #expect(try MotorNativo.catalogoDeFlags().first { $0.id == "F-SAT-NEURAL" }
                == FlagDoMotor(id: "F-SAT-NEURAL", sintomas: [3, 6], busesAlterados: ["bateria", "baixo", "master"]))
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

    @Test("no render: com os pesos, a flag satura a bateria e o master (o padrão) sem mudar a energia da bateria nem os outros buses; o campo escolhe o perfil e os buses (só o baixo, só o master); dois renders dão os mesmos bits")
    func noRender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let pesos = Referencias.pesosDeSaturacaoSinteticos
        let semFlags = try await musica.motor.renderizar(analise: musica.analise, plano: plano(), stems: musica.stems,
                                                         opcoes: OpcoesDeRender(buses: todosOsBusesDoRender))
        let comFlag = try await musica.motor.renderizar(analise: musica.analise, plano: plano(), stems: musica.stems,
                                                        opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: flag, pesosDeSaturacao: pesos))
        #expect(comFlag.flagsEfetivas == ["F-SAT-NEURAL"] && comFlag.avisos.isEmpty, "\(comFlag.flagsEfetivas) \(comFlag.avisos)")
        let antes = ImpressaoDoRender(semFlags), depois = ImpressaoDoRender(comFlag)
        let mudados = Set(depois.audio.keys.filter { depois.audio[$0] != antes.audio[$0] })
        #expect(mudados == ["bateria", "master"], "mudaram \(mudados.sorted())")
        #expect(abs(energia(comFlag.buses["bateria"]) / energia(semFlags.buses["bateria"]) - 1) <= 1e-4)
        #expect(ImpressaoDoRender(try await musica.motor.renderizar(analise: musica.analise, plano: plano(), stems: musica.stems,
                                                                   opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: flag, pesosDeSaturacao: pesos))).audio
                == depois.audio, "dois renders com a flag, bits diferentes")

        let soBaixo = plano(saturacao: ["perfil": "clube", "drive": 0.8, "buses": ["baixo"]])
        let noBaixo = try await musica.impressao(soBaixo, flags: flag, pesosDeSaturacao: pesos)
        #expect(noBaixo.flagsEfetivas == ["F-SAT-NEURAL"])
        #expect(Set(noBaixo.audio.keys.filter { noBaixo.audio[$0] != antes.audio[$0] }) == ["baixo", "master"])
        // só o master: a bateria e o baixo saem como sem a flag, e o master muda (a saturação do mix antes do master)
        let soMaster = try await musica.impressao(plano(saturacao: ["buses": ["master"]]), flags: flag, pesosDeSaturacao: pesos)
        #expect(Set(soMaster.audio.keys.filter { soMaster.audio[$0] != antes.audio[$0] }) == ["master"], "\(soMaster.audio.keys.sorted())")
        let comCalor = try await musica.impressao(plano(saturacao: ["perfil": "calor"]), flags: flag, pesosDeSaturacao: pesos)
        #expect(comCalor.audio["bateria"] != depois.audio["bateria"], "o perfil calor saiu igual ao fita")
        #expect(comCalor.audio["baixo"] == antes.audio["baixo"])
    }

    @Test("sem os pesos, sem o perfil na pasta ou com um modelo que não abre, a flag fica de fora com o aviso e o render é o sem flags; o campo sem a flag ganha o aviso dele; um campo fora do formato é erro de entrada")
    func avisos() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let semFlags = try await musica.impressao(plano())
        let semPesos = try await musica.impressao(plano(), flags: flag)
        #expect(semPesos.flagsEfetivas.isEmpty && semPesos.audio == semFlags.audio)
        #expect(semPesos.avisos == ["Flag F-SAT-NEURAL ignorada: pesos de saturação neural não instalados."], "\(semPesos.avisos)")

        let comCampo = plano(saturacao: ["perfil": "calor"])
        let campoSemPesos = try await musica.impressao(comCampo, flags: flag)
        #expect(campoSemPesos.avisos == ["Flag F-SAT-NEURAL ignorada: pesos de saturação neural não instalados.",
                                         "Campos do formato 2 ignorados sem a flag F-SAT-NEURAL: saturacao."], "\(campoSemPesos.avisos)")
        let campoSemFlag = try await musica.impressao(comCampo)
        #expect(campoSemFlag.audio == semFlags.audio && campoSemFlag.avisos == ["Campos do formato 2 ignorados sem a flag F-SAT-NEURAL: saturacao."])

        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("sat-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: modelo("fita"), to: pasta.appendingPathComponent("fita.mlmodelc"))
        let semPerfil = try await musica.impressao(comCampo, flags: flag, pesosDeSaturacao: pasta)
        #expect(semPerfil.audio == semFlags.audio)
        #expect(semPerfil.avisos.first == "Flag F-SAT-NEURAL ignorada: os pesos de saturação neural não têm o perfil calor.", "\(semPerfil.avisos)")
        try FileManager.default.createDirectory(at: pasta.appendingPathComponent("calor.mlmodelc"), withIntermediateDirectories: true)
        let quebrado = try await musica.impressao(comCampo, flags: flag, pesosDeSaturacao: pasta)
        #expect(quebrado.audio == semFlags.audio)
        #expect(quebrado.avisos.first == "Flag F-SAT-NEURAL ignorada: o modelo do perfil calor não abriu (o BNNS Graph não compilou o modelo).",
                "\(quebrado.avisos)")
        #expect(try await musica.impressao(plano(), flags: flag, pesosDeSaturacao: pasta).flagsEfetivas == ["F-SAT-NEURAL"], "o fita da pasta abre")

        let malFormados: [(JSONValor, String)] = [
            (["drive": 2], "Plano: saturacao.drive precisa ser um número entre 0 e 1."),
            (["perfil": "valvula"], "Plano: saturacao.perfil aceita calor, fita ou clube."),
            (["buses": []], "Plano: saturacao.buses precisa ser uma lista não vazia, sem repetição, de bateria, baixo e master."),
            (["buses": ["bateria", "bateria"]], "Plano: saturacao.buses precisa ser uma lista não vazia, sem repetição, de bateria, baixo e master."),
            (["buses": ["vocal"]], "Plano: saturacao.buses precisa ser uma lista não vazia, sem repetição, de bateria, baixo e master."),
            (["cor": "quente"], "Plano: saturacao só aceita 'perfil', 'drive', 'buses' e 'bypass_below_hz' (recebi 'cor')."),
            ("fita", "Plano: saturacao precisa ser um objeto com 'perfil', 'drive', 'buses' e opcionalmente 'bypass_below_hz'."),
            (["bypass_below_hz": 20], "Plano: saturacao.bypass_below_hz precisa ser 0 ou um número entre 30 e 250."),
            (["bypass_below_hz": 300], "Plano: saturacao.bypass_below_hz precisa ser 0 ou um número entre 30 e 250."),
        ]
        for (valor, mensagem) in malFormados {
            await #expect(throws: ErroDoMotor.entrada(mensagem)) {
                _ = try await musica.impressao(plano(saturacao: valor), flags: flag, pesosDeSaturacao: Referencias.pesosDeSaturacaoSinteticos)
            }
        }
    }

    @Test("no funk com a F-GRAVE-SAT-MULTIBANDA: o modelo fica no lugar dela em cada bus que satura; com a bateria e o baixo, ela sai com o aviso; no house, as duas valem")
    func precedenciaNoFunk() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let pesos = Referencias.pesosDeSaturacaoSinteticos
        let ambas: Set<FlagDoMotor.ID> = ["F-SAT-NEURAL", "F-GRAVE-SAT-MULTIBANDA"]
        let funk = plano(kit: .funk)
        let soNeural = try await musica.impressao(funk, flags: flag, pesosDeSaturacao: pesos)
        let soMultibanda = try await musica.impressao(funk, flags: ["F-GRAVE-SAT-MULTIBANDA"])
        let juntas = try await musica.impressao(funk, flags: ambas, pesosDeSaturacao: pesos)
        #expect(juntas.flagsEfetivas == ["F-GRAVE-SAT-MULTIBANDA", "F-SAT-NEURAL"] && juntas.avisos.isEmpty, "\(juntas.flagsEfetivas) \(juntas.avisos)")
        #expect(juntas.audio["bateria"] == soNeural.audio["bateria"], "a bateria devia ser só a do modelo")
        #expect(juntas.audio["baixo"] == soMultibanda.audio["baixo"], "o baixo devia ser só o da multibanda")

        let tudo = plano(kit: .funk, saturacao: ["buses": ["bateria", "baixo", "master"]])
        let semMultibanda = try await musica.impressao(tudo, flags: ambas, pesosDeSaturacao: pesos)
        #expect(semMultibanda.flagsEfetivas == ["F-SAT-NEURAL"])
        #expect(semMultibanda.avisos == ["Flag F-GRAVE-SAT-MULTIBANDA ignorada: a F-SAT-NEURAL satura a bateria e o baixo no lugar dela."],
                "\(semMultibanda.avisos)")
        #expect(semMultibanda.audio == (try await musica.impressao(tudo, flags: flag, pesosDeSaturacao: pesos)).audio)

        let house = try await musica.impressao(plano(kit: .house, saturacao: ["buses": ["bateria", "baixo", "master"]]), flags: ambas, pesosDeSaturacao: pesos)
        #expect(house.flagsEfetivas == ["F-GRAVE-SAT-MULTIBANDA", "F-SAT-NEURAL"] && house.avisos.isEmpty)
        // sem os pesos, a F-SAT-NEURAL sai e a multibanda segue
        let semPesos = try await musica.impressao(tudo, flags: ambas)
        #expect(semPesos.flagsEfetivas == ["F-GRAVE-SAT-MULTIBANDA"] && semPesos.audio == soMultibanda.audio)
    }
}
