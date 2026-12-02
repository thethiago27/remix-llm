import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 34.10 (Componente 12, Requisitos 36.3 e 49.3): a F-FX-SEM-SUB tira dos efeitos o que fica abaixo de `L-FX-SEM-SUB-CROSSOVER-HZ`: da
// sirene e do riser, no bus `fx`, e do molhado (eco e reverb) dos chops e dos sintes. O seco dos chops e dos sintes não muda. O sintoma é o 3 da
// triagem, o grave embolado; a base é a dos botões FX Frequency, que mantêm o grave fora do eco e do reverb. Que a flag sozinha não muda a voz, a
// harmonia, a bateria nem o baixo é a Propriedade 28 (`IsolamentoDasFlagsTests`); aqui também se confere.

private let flag: Set<FlagDoMotor.ID> = ["F-FX-SEM-SUB"]
private let taxa = 44100.0
private let bpm = 124.0

/// Uma seção de build, a última do plano, com a sirene e o riser, supersaw uma oitava abaixo, pluck (com eco) e chops, e a voz por cima. Depois
/// dela, a cauda do render (2,5 s) só tem o molhado dos chops e dos sintes.
private func planoDosEfeitos() -> Plano {
    var build = SecaoDoPlano(nome: "build", compassos: 4)
    build.fonte = "S2"
    build.vocal = .normal
    build.kick = "x...x...x...x..."
    build.fx = [.riser, .sirene]
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    saw.oitava = -1
    var pluck = Sinte(instrumento: .pluck)
    pluck.papel = .arpejo
    pluck.padrao = "x.x.x.x.x.x.x.x."
    pluck.oitava = -1
    build.sintes = [saw, pluck]
    var chops = Chops(padrao: "x.x.x.x.x.x.x.x.")
    chops.graus = [1, 5]
    build.chops = chops
    var plano = Plano(bpm: bpm, secoes: [build])
    plano.kit = .house
    return plano
}

/// O fim musical do plano: `round(4 · 240 / bpm · taxa)`, meio-para-par, como a grade do motor.
private let fimMusical = Int((4 * 240 / bpm * taxa).rounded(.toNearestOrEven))

private func renderizar(_ musica: MusicaSinteticaDeRender, flags: Set<FlagDoMotor.ID> = []) async throws -> ResultadoDoRender {
    try await musica.motor.renderizar(analise: musica.analise, plano: planoDosEfeitos(), stems: musica.stems,
                                      opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: flags))
}

private func mono(_ audio: AudioNativo?) -> [Double] {
    guard let audio else { return [] }
    var soma = [Double](repeating: 0, count: audio.amostras)
    for c in 0..<audio.canais { audio.comCanal(c) { b in for i in soma.indices { soma[i] += Double(b[i]) } } }
    return soma.map { $0 / Double(audio.canais) }
}

/// Butterworth de 4ª ordem (dois biquads pela bilinear), passa-baixa ou passa-alta em `hz`.
private func butterworth4(_ x: [Double], hz: Double, passaAlta: Bool) -> [Double] {
    let k = tan(Double.pi * hz / taxa)
    var y = x
    for q in [1 / (2 * cos(Double.pi / 8)), 1 / (2 * cos(3 * Double.pi / 8))] {
        let norma = 1 / (1 + k / q + k * k)
        let b0 = passaAlta ? norma : k * k * norma
        let b1 = passaAlta ? -2 * b0 : 2 * b0
        let a1 = 2 * (k * k - 1) * norma, a2 = (1 - k / q + k * k) * norma
        var z1 = 0.0, z2 = 0.0
        for i in y.indices {
            let entrada = y[i]
            let saida = b0 * entrada + z1
            z1 = b1 * entrada - a1 * saida + z2
            z2 = b0 * entrada - a2 * saida
            y[i] = saida
        }
    }
    return y
}

private func energiaDb(_ x: [Double], _ faixa: Range<Int>) -> Double {
    var soma = 0.0
    for i in faixa where i < x.count { soma += x[i] * x[i] }
    return 10 * log10(soma + 1e-30)
}

/// Roda a primitiva `fx_sem_sub` (o passa-alta da flag) num áudio estéreo e devolve o canal 0 da saída.
private func semSub(_ canal: [Float]) throws -> [Float] {
    let n = canal.count
    let handle = try #require(rm_audio_criar(2, Int64(n), taxa))
    defer { rm_audio_destruir(handle) }
    for c in 0..<2 {
        let destino = try #require(rm_audio_canal_mutavel(handle, Int32(c)))
        canal.withUnsafeBufferPointer { destino.update(from: $0.baseAddress!, count: n) }
    }
    rm_audio_selar(handle)
    var json: OpaquePointer?, audio: OpaquePointer?, erro: OpaquePointer?
    let status = rm_diagnostico(nil, "fx_sem_sub", "{}", handle, &json, &audio, &erro)
    _ = consumir(json)
    let mensagem = consumir(erro)
    guard status == RM_OK, let audio else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    defer { rm_audio_destruir(audio) }
    return Array(UnsafeBufferPointer(start: rm_audio_canal(audio, 0), count: Int(rm_audio_amostras(audio))))
}

/// A amplitude do componente de `hz` Hz no trecho de 1 s que começa em 0,5 s (um número inteiro de ciclos: sem vazamento entre os bins).
private func amplitude(_ x: [Float], _ hz: Double) -> Double {
    let inicio = Int(0.5 * taxa), n = Int(taxa)
    var re = 0.0, im = 0.0
    for k in 0..<n {
        let fase = 2 * Double.pi * hz * Double(k) / taxa
        re += Double(x[inicio + k]) * cos(fase)
        im -= Double(x[inicio + k]) * sin(fase)
    }
    return 2 * sqrt(re * re + im * im) / Double(n)
}

@Suite("F-FX-SEM-SUB (tarefa 34.10)", .serialized)
struct FxSemSubTests {
    @Test("a F-FX-SEM-SUB está no catálogo do motor: sintoma 3, buses fx, sintes, chops e master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-FX-SEM-SUB" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-FX-SEM-SUB", sintomas: [3], busesAlterados: ["fx", "sintes", "chops", "master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("energia abaixo do crossover com tons de teste: o passa-alta da flag tira os tons abaixo dele (6 dB no crossover e 24 dB por oitava abaixo) e deixa os de cima")
    func tonsDeTeste() throws {
        let crossover = try Limiares.doBundle().valor("L-FX-SEM-SUB-CROSSOVER-HZ")
        let tons = [40.0, 80, 240, 1000]
        let entrada = (0..<Int(2 * taxa)).map { n -> Float in
            let t = Double(n) / taxa
            return Float(tons.reduce(0) { $0 + 0.2 * sin(2 * .pi * $1 * t) })
        }
        let saida = try semSub(entrada)
        let quedas = tons.map { 20 * log10(amplitude(entrada, $0) / amplitude(saida, $0)) }
        // a queda esperada: o grave ida e volta tem a amplitude |H|² do Butterworth de 2ª ordem, 1 / (1 + (f / crossover)⁴), e o que sai é o
        // resto, 1 - |H|², em amplitude
        let esperadas = tons.map { -20 * log10(1 - 1 / (1 + pow($0 / crossover, 4))) }
        print("F-FX-SEM-SUB, crossover \(crossover) Hz: queda dos tons \(tons) Hz \(quedas) dB; a conta dá \(esperadas) dB")
        for (i, tom) in tons.enumerated() {
            #expect(abs(quedas[i] - esperadas[i]) <= 0.5, "o tom de \(tom) Hz caiu \(quedas[i]) dB, e a conta dá \(esperadas[i]) dB")
        }
        #expect(quedas[0] >= 30 && quedas[3] <= 0.01, "\(quedas)")
    }

    @Test("no render: com a flag, o sub do molhado dos sintes e dos chops cai (a cauda do fim só tem o molhado), o da sirene e do riser não cresce, acima de 500 Hz nada muda, e a voz, a harmonia, a bateria e o baixo ficam iguais")
    func noRender() async throws {
        let crossover = try Limiares.doBundle().valor("L-FX-SEM-SUB-CROSSOVER-HZ")
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let semFlag = try await renderizar(musica)
        let comFlag = try await renderizar(musica, flags: flag)
        #expect(comFlag.flagsEfetivas == ["F-FX-SEM-SUB"] && comFlag.avisos.isEmpty, "\(comFlag.flagsEfetivas) \(comFlag.avisos)")
        let n = semFlag.master.amostras
        let musical = 0..<fimMusical, cauda = fimMusical..<n
        // o sub é medido abaixo da metade do crossover: com o passa-baixa de medida no próprio crossover, a saia dele deixa entrar o que fica
        // logo acima, onde a flag quase não mexe. A curva do filtro está nos tons de teste; aqui, o que se confere é onde ele entra.
        let corteDaMedida = crossover / 2
        for bus in ["fx", "sintes", "chops"] {
            let faixa = bus == "fx" ? musical : cauda
            let antes = mono(semFlag.buses[bus]), depois = mono(comFlag.buses[bus])
            #expect(!antes.isEmpty && antes.count == depois.count, "o plano devia ter o bus \(bus)")
            let subAntes = energiaDb(butterworth4(antes, hz: corteDaMedida, passaAlta: false), faixa)
            let subDepois = energiaDb(butterworth4(depois, hz: corteDaMedida, passaAlta: false), faixa)
            let agudoAntes = energiaDb(butterworth4(antes, hz: 500, passaAlta: true), 0..<n)
            let agudoDepois = energiaDb(butterworth4(depois, hz: 500, passaAlta: true), 0..<n)
            print("F-FX-SEM-SUB \(bus): abaixo de \(corteDaMedida) Hz, \(subAntes) dB sem a flag e \(subDepois) dB com ela; acima de 500 Hz, \(agudoAntes) e \(agudoDepois) dB")
            if bus == "fx" {
                // a sirene e o riser do motor já quase não têm sub (o riser começa num passa-alta de 300 Hz): a flag não o faz crescer
                #expect(subDepois - subAntes <= 1 && subAntes <= agudoAntes - 60, "fx: o sub foi de \(subAntes) para \(subDepois) dB")
            } else {
                // na cauda do fim só soa o molhado, e o sub dele cai
                #expect(subAntes - subDepois >= 3, "\(bus): o sub da cauda caiu só \(subAntes - subDepois) dB")
            }
            #expect(abs(agudoDepois - agudoAntes) <= 0.2, "\(bus): acima de 500 Hz mudou \(agudoDepois - agudoAntes) dB")
        }
        let a = ImpressaoDoRender(semFlag), b = ImpressaoDoRender(comFlag)
        for bus in ["vocal", "harmonia", "bateria", "baixo"] where a.audio[bus] != nil {
            #expect(a.audio[bus] == b.audio[bus], "a flag mudou o bus \(bus)")
        }
        #expect(a.audio["master"] != b.audio["master"], "a flag não mudou o master")
    }
}
