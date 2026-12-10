import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Frente 2 (Part 2A): `F-VOZ-MICRO-QUANT` — micro-quantização de ataques vocais via WSOLA em C++20.

private func gerarSilabas(bpm: Double, compassos: Int, deslocamentosMs: [Double], freqHz: Double = 220.0, taxa: Double = 44100.0) throws -> AudioNativo {
    let amostrasPorCompasso = (240.0 / bpm) * taxa
    let total = Int((Double(compassos) * amostrasPorCompasso).rounded(.toNearestOrEven))
    var mono = [Float](repeating: 0, count: total)
    let corpoN = Int(0.22 * taxa)
    let atkN = Int(0.005 * taxa)
    let relN = Int(0.025 * taxa)
    for (idx, dMs) in deslocamentosMs.enumerated() {
        let tempoBase = Double(idx) * 0.5 + 0.5 // tempos pares a partir de 0.5 s (120 BPM = cada 1 beat)
        let inicio = Int(((tempoBase + dMs / 1000.0) * taxa).rounded())
        for i in 0..<corpoN {
            let p = inicio + i
            guard p >= 0 && p < total else { continue }
            var env = 1.0
            if i < atkN { env = Double(i) / Double(max(1, atkN)) }
            else if i >= corpoN - relN { env = Double(corpoN - i) / Double(max(1, relN)) }
            let t = Double(i) / taxa
            let sinal = 0.60 * sin(2 * Double.pi * freqHz * t)
                + 0.25 * sin(2 * Double.pi * freqHz * 2.0 * t)
                + 0.15 * sin(2 * Double.pi * freqHz * 3.0 * t)
            mono[p] += Float(0.35 * env * sinal)
        }
    }
    return try AudioNativo.construir(canais: 2, amostras: total, taxa: taxa) { _, buf in
        for i in 0..<total { buf[i] = mono[i] }
    }
}

private func erroMedianoAtaquesMs(_ audio: AudioNativo, bpm: Double) throws -> Double {
    let taxa = audio.taxa
    let amostrasPorSemiconcheia = (240.0 / bpm / 16.0) * taxa
    let mono = audio.copiarCanal(0)
    // Envelope RMS de 2 ms para localizar o início real de cada sílaba sintética
    let hop = Int(0.002 * taxa)
    let nBlocos = mono.count / hop
    var rms = [Double](repeating: 0, count: nBlocos)
    var picoMax = 0.0
    for b in 0..<nBlocos {
        var e = 0.0
        for i in 0..<hop {
            let v = Double(mono[b * hop + i])
            e += v * v
        }
        let r = sqrt(e / Double(hop))
        rms[b] = r
        picoMax = max(picoMax, r)
    }
    var erros: [Double] = []
    var emSom = false
    var ultimoAtaque = -Int(0.15 * taxa)
    for b in 0..<nBlocos {
        let acima = rms[b] >= 0.20 * picoMax
        if acima && !emSom {
            let pos = b * hop
            if pos - ultimoAtaque >= Int(0.15 * taxa) {
                let passo = (Double(pos) / amostrasPorSemiconcheia).rounded() * amostrasPorSemiconcheia
                erros.append(abs(Double(pos) - passo) / taxa * 1000.0)
                ultimoAtaque = pos
            }
        }
        emSom = acima
    }
    erros.sort()
    guard !erros.isEmpty else { return 999.0 }
    return erros[erros.count / 2]
}

private func pitchMedianoHz(_ motor: MotorNativo, _ audio: AudioNativo) async throws -> Double {
    let mono = try await motor.converter(audio, taxa: 22050.0, canais: 1)
    let res = try await motor.diagnosticar("pyin", parametros: #"{"sr":22050,"fmin":120,"fmax":450,"frame_length":2048,"hop_length":512}"#, entrada: mono)
    let j = try #require(try LeitorJSON.ler(res.json).objeto)
    let f0s = try #require(j["f0"]?.lista).compactMap(\.comoDoublePython)
    let voiced = try #require(j["voiced_flag"]?.lista).map { $0 == .booleano(true) }
    var validos: [Double] = []
    for (f, ok) in zip(f0s, voiced) where ok && f.isFinite && f > 120 { validos.append(f) }
    validos.sort()
    return validos[validos.count / 2]
}

private func planoDaVoz(kit: Kit = .house, swing: Double = 0.0, modo: ModoVocal = .normal) -> Plano {
    var secao = SecaoDoPlano(nome: "build", compassos: 4)
    secao.fonte = "S4"
    secao.vocal = modo
    secao.kick = "x...x...x...x..."
    secao.baixo.padrao = "x.x.x.x.x.x.x.x."
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    secao.sintes = [saw]
    var plano = Plano(bpm: 120, secoes: [secao])
    plano.kit = kit
    plano.swing = swing
    return plano
}

@Suite("F-VOZ-MICRO-QUANT (WSOLA C++20)", .serialized)
struct VozMicroQuantTests {
    @Test("a flag F-VOZ-MICRO-QUANT está no catálogo: sintoma 1, buses vocal e master, experimental, sem campo")
    func catalogo() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-VOZ-MICRO-QUANT" })
        #expect(flag == FlagDoMotor(id: "F-VOZ-MICRO-QUANT", sintomas: [1], busesAlterados: ["vocal", "master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != flag.id })
    }

    @Test("WSOLA reduz erro mediano de ataques >= 50%, preserva pitch < 0.15 semitom e evita cliques")
    func alinhamentoEPreservacaoDePitch() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let desvios = [22.0, -20.0, 24.0, -18.0, 21.0, -19.0, 23.0, -21.0, 20.0, -20.0]
        let entrada = try gerarSilabas(bpm: 120.0, compassos: 4, deslocamentosMs: desvios, freqHz: 220.0)
        let erroAntes = try erroMedianoAtaquesMs(entrada, bpm: 120.0)
        #expect(erroAntes > 15.0, "entrada de teste já começou alinhada: \(erroAntes) ms")

        let res = try await motor.diagnosticar("voz_micro_quant", parametros: #"{"bpm":120.0,"compassos":4}"#, entrada: entrada)
        let json = try #require(try LeitorJSON.ler(res.json).objeto)
        let saida = try #require(res.audio)
        #expect(saida.amostras == entrada.amostras && saida.canais == 2)
        #expect((json["ataques_ajustados"]?.comoDoublePython ?? 0) >= 6)

        let erroDepois = try erroMedianoAtaquesMs(saida, bpm: 120.0)
        #expect(erroDepois <= erroAntes * 0.50, "atraso não caiu >= 50%: antes=\(erroAntes) ms depois=\(erroDepois) ms")

        // Prova de WSOLA vs varispeed: afinação preservada dentro de < 0.15 semitom
        let f0Antes = try await pitchMedianoHz(motor, entrada)
        let f0Depois = try await pitchMedianoHz(motor, saida)
        let desvioSemitons = abs(12.0 * log2(f0Depois / f0Antes))
        #expect(desvioSemitons < 0.15, "WSOLA desviou o pitch em \(desvioSemitons) st (antes=\(f0Antes), depois=\(f0Depois))")

        // Verifica ausência de saltos bruscos (cliques) nas emendas
        let inMono = entrada.copiarCanal(0), outMono = saida.copiarCanal(0)
        let maxSaltoIn = zip(inMono, inMono.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        let maxSaltoOut = zip(outMono, outMono.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        #expect(maxSaltoOut <= maxSaltoIn * 1.5 + 0.01, "pico de derivada cresceu demais: in=\(maxSaltoIn) out=\(maxSaltoOut)")
    }

    @Test("respeita zona morta (<= 6 ms), protege síncopes (> 45 ms) e ignora stutter/nenhum")
    func protecoesESecoes() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let entrada = try gerarSilabas(bpm: 120.0, compassos: 2, deslocamentosMs: [2.0, 62.0, -60.0], freqHz: 220.0)
        let res = try await motor.diagnosticar("voz_micro_quant", parametros: #"{"bpm":120.0,"compassos":2}"#, entrada: entrada)
        let j = try #require(try LeitorJSON.ler(res.json).objeto)
        #expect((j["ataques_ajustados"]?.comoDoublePython ?? -1) == 0)
        #expect(try #require(res.audio).copiarCanal(0) == entrada.copiarCanal(0))

        // Seção stutter com ataques deslocados continua bit a bit intacta
        let deslocada = try gerarSilabas(bpm: 120.0, compassos: 2, deslocamentosMs: [22.0, -20.0], freqHz: 220.0)
        let resStutter = try await motor.diagnosticar(
            "voz_micro_quant",
            parametros: #"{"bpm":120.0,"secoes":[{"nome":"s","compassos":2,"vocal":"stutter"}]}"#,
            entrada: deslocada)
        #expect(try #require(resStutter.audio).copiarCanal(0) == deslocada.copiarCanal(0))
    }

    @Test("no render: altera só vocal e master, é determinística e compõe limpo com F-SWING-VOCAL e F-VOZ-ESTUDIO")
    func renderEComposicao() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoDaVoz(kit: .house, swing: 0.35, modo: .normal)
        let semFlag = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                        opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: []))
        let comFlag1 = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                         opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: ["F-VOZ-MICRO-QUANT"]))
        let comFlag2 = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                         opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: ["F-VOZ-MICRO-QUANT"]))
        let composicao = try await musica.motor.renderizar(
            analise: musica.analise, plano: plano, stems: musica.stems,
            opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: ["F-VOZ-MICRO-QUANT", "F-SWING-VOCAL", "F-VOZ-ESTUDIO"]))

        #expect(comFlag1.flagsEfetivas == ["F-VOZ-MICRO-QUANT"] && comFlag1.avisos.isEmpty)
        let a = ImpressaoDoRender(semFlag), b1 = ImpressaoDoRender(comFlag1), b2 = ImpressaoDoRender(comFlag2)
        #expect(b1.audio["vocal"] == b2.audio["vocal"] && b1.audio["master"] == b2.audio["master"])
        for bus in ["bateria", "baixo", "harmonia", "chops", "sintes", "fx"] where a.audio[bus] != nil {
            #expect(a.audio[bus] == b1.audio[bus], "alterou bus não declarado \(bus)")
        }
        #expect(composicao.flagsEfetivas == ["F-SWING-VOCAL", "F-VOZ-ESTUDIO", "F-VOZ-MICRO-QUANT"])
        #expect(composicao.master.amostras == semFlag.master.amostras)
    }
}
