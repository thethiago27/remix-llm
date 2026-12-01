import Foundation
import Testing
@testable import RemixCore

// Tarefa 27.1: os testes pytest do motor que não tinham um equivalente direto em Swift (a tabela fica em `Tests/RASTREIO-PYTEST.md`). As notas dos
// sintes (`render.resolver_notas_camada`) já tinham os valores exatos contra o Python nos bytes do MIDI (MIDITests); aqui ficam as mesmas perguntas
// dos pytest, com as mesmas análises e camadas, pelo `rm_diagnostico("resolver_notas_camada")`. Vêm junto a análise de uma música curta que começa em
// t = 0 e o render com buses contra o render sem eles.

private func texto(_ valor: JSONValor) -> String { EscritorJSON.escrever(valor, indentacao: nil) }

private func classe(_ nota: Double) -> Int { ((Int(nota) % 12) + 12) % 12 }

/// As notas da única camada de `secao` no `compasso` e na `batida`, com o tom do plano (ou, sem ele, o da análise) e as notas `anterior` da condução.
private func notas(_ analise: Analise, _ secao: SecaoDoPlano, tom: Tonalidade? = nil, compasso: Int, batida: Int = 0, anterior: [Double] = []) throws -> [Double] {
    var plano = Plano(bpm: analise.bpm, secoes: [secao])
    plano.tom = tom
    let parametros = #"{"analise": \#(texto(analise.paraDict())), "plano": \#(texto(plano.paraDict())), "secao": 0, "camada": 0, "compasso": \#(compasso), "batida": \#(batida), "anterior": \#(anterior)}"#
    return valores(try diagnosticar("resolver_notas_camada", parametros), "notas")
}

private func secao(_ nome: String, _ compassos: Int, fonte: String = "", camada: Sinte) -> SecaoDoPlano {
    var s = SecaoDoPlano(nome: nome, compassos: compassos)
    s.fonte = fonte
    s.sintes = [camada]
    return s
}

private func sinte(_ instrumento: Instrumento, _ papel: Papel, _ padrao: String, graus: [Int] = [], voicing: Voicing = .triade, seguirOriginal: Bool = true) -> Sinte {
    var s = Sinte(instrumento: instrumento)
    s.papel = papel
    s.padrao = padrao
    s.graus = graus
    s.voicing = voicing
    s.seguirOriginal = seguirOriginal
    return s
}

private let lam = Acorde(tonica: 9, qualidade: .menor), fa = Acorde(tonica: 5, qualidade: .maior), sol = Acorde(tonica: 7, qualidade: .maior)

/// `analise` de tests/test_plano.py (118 BPM, Lá menor, 5 seções) com os acordes Lám, Fá, Dó5 e Sol repetidos nos 48 compassos.
private let analiseComAcordes = Analise(
    bpm: 118, tonalidade: Tonalidade(tonica: 9, modo: .menor), iniciosCompasso: (0...48).map { Double($0 * 240) / 118 },
    secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 8, energia: 0, vocal: 0),
             Secao(id: "S2", rotulo: "B", compassoInicio: 8, compassos: 16, energia: 0.6, vocal: 1),
             Secao(id: "S3", rotulo: "C", compassoInicio: 24, compassos: 8, energia: 1, vocal: 1),
             Secao(id: "S4", rotulo: "B", compassoInicio: 32, compassos: 8, energia: 0.6, vocal: 1),
             Secao(id: "S5", rotulo: "C", compassoInicio: 40, compassos: 8, energia: 1, vocal: 1)],
    duracao: 100, acordes: Array(repeating: [lam, fa, Acorde(tonica: 0, qualidade: .cinco), sol], count: 12).flatMap { $0 })

/// `analise_base` de tests/test_sprint4.py: 120 BPM, Dó maior, 3 seções, baixo e acordes Lám, Fá, Dó e Sol.
private let analiseBase = Analise(
    bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: (0...32).map { Double($0) * 2 },
    secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 8, energia: 0.1, vocal: 0),
             Secao(id: "S2", rotulo: "B", compassoInicio: 8, compassos: 16, energia: 0.6, vocal: 1),
             Secao(id: "S3", rotulo: "C", compassoInicio: 24, compassos: 8, energia: 1, vocal: 1)],
    duracao: 64, notasBaixo: Array(repeating: [9, 5, 0, 7], count: 8).flatMap { $0 },
    acordes: Array(repeating: [lam, fa, Acorde(tonica: 0, qualidade: .maior), sol], count: 8).flatMap { $0 })

@Suite("Rastreio dos pytest: notas, análise curta e buses do motor (tarefa 27.1)")
struct RastreioPytestMotorTests {
    @Test("test_notas_dos_sintes_seguem_os_acordes: acordes, power chord, arpejo e melodia seguem Lám, Fá, Dó5 e Sol da seção S2")
    func notasSeguemOsAcordes() throws {
        let acordes = sinte(.supersaw, .acordes, "x" + String(repeating: ".", count: 15))
        let drop = secao("drop", 8, fonte: "S2", camada: acordes)
        let porCompasso = try (0..<4).map { Set(try notas(analiseComAcordes, drop, compasso: $0).map(classe)).sorted() }
        #expect(porCompasso == [[0, 4, 9], [0, 5, 9], [0, 7], [2, 7, 11]])

        var cinco = acordes
        cinco.voicing = .cinco
        #expect(classe(try notas(analiseComAcordes, secao("drop", 8, fonte: "S2", camada: cinco), compasso: 0)[1]) == 4, "Lá5: Lá, Mi, Lá")

        let arpejo = secao("drop", 8, fonte: "S2", camada: sinte(.pluck, .arpejo, String(repeating: "x", count: 16)))
        #expect(try (0..<4).map { classe(try notas(analiseComAcordes, arpejo, compasso: 0, batida: $0)[0]) } == [9, 0, 4, 9])

        let melodia = secao("drop", 8, fonte: "S2", camada: sinte(.piano, .melodia, String(repeating: "x", count: 16), graus: [1, 3, 5, 8]))
        let tons = try (0..<4).map { try notas(analiseComAcordes, melodia, compasso: 0, batida: $0)[0] }
        #expect(tons.map(classe) == [9, 0, 4, 9] && tons[3] - tons[0] == 12)
    }

    @Test("test_acorde_diminuto_diatonico_no_sinte: o grau 7 em Dó maior e o grau 2 em Lá menor são Si diminuto (Si, Ré, Fá), sem Fá#")
    func acordeDiminuto() throws {
        let analise = Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: (0...16).map { Double($0) * 2 },
                              secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 16, energia: 1, vocal: 1)], duracao: 32)
        let vii = secao("drop", 4, camada: sinte(.piano, .acordes, "x...............", graus: [7], seguirOriginal: false))
        #expect(try notas(analise, vii, compasso: 0).map(classe).sorted() == [2, 5, 11])
        let ii = secao("drop", 4, camada: sinte(.piano, .acordes, "x...............", graus: [2], seguirOriginal: false))
        #expect(try notas(analise, ii, tom: Tonalidade(tonica: 9, modo: .menor), compasso: 0).map(classe).sorted() == [2, 5, 11])
    }

    @Test("test_voicing_7_tetrades_diatonicas: em Dó maior, I, V, VI e VII com voicing 7 são Cmaj7, G7, Am7 e Bm7b5")
    func voicing7() throws {
        let drop = secao("drop", 4, camada: sinte(.piano, .acordes, "x...............", graus: [1, 5, 6, 7], voicing: .setima, seguirOriginal: false))
        let porCompasso = try (0..<4).map { try notas(analiseBase, drop, compasso: $0).map(classe).sorted() }
        #expect(porCompasso == [[0, 4, 7, 11], [2, 5, 7, 11], [0, 4, 7, 9], [2, 5, 9, 11]])
    }

    @Test("test_analise_comecando_em_zero_alinha_todos_compassos: 16 s a 120 BPM com batida desde t = 0 dão um baixo, um acorde e uma seção para cada compasso")
    func analiseComecandoEmZero() async throws {
        // o sinal do pytest: Lá menor (220, 261,63 e 329,63 Hz), o 55 Hz e um kick em cada batida desde t = 0, a 22.050 Hz
        let taxa = 22050.0, n = Int(taxa * 16)
        var y = (0..<n).map { i -> Double in
            let t = Double(i) / taxa
            return 0.15 * (sin(2 * .pi * 220 * t) + sin(2 * .pi * 261.63 * t) + sin(2 * .pi * 329.63 * t)) + 0.25 * sin(2 * .pi * 55 * t)
        }
        for batida in 0..<32 {
            let a = Int(Double(batida) * 0.5 * taxa)
            for k in 0..<min(Int(0.15 * taxa), n - a) {
                let tk = Double(k) / taxa
                y[a + k] += 0.6 * sin(2 * .pi * (50 + 100 * exp(-tk / 0.02)) * tk) * exp(-tk / 0.05)
            }
        }
        let audio = try AudioNativo.construir(canais: 1, amostras: n, taxa: taxa) { _, b in for i in 0..<n { b[i] = Float(y[i]) } }
        let analise = try await MotorNativo(threads: 2, cacheDeCompassosMB: 16).analisar(EntradaDaAnalise(mix: audio))
        #expect(analise.nCompassos > 0)
        #expect(analise.iniciosCompasso[0] >= 0)
        #expect(analise.notasBaixo.count == analise.nCompassos && analise.acordes.count == analise.nCompassos,
                "\(analise.notasBaixo.count) e \(analise.acordes.count) para \(analise.nCompassos) compassos")
        #expect(analise.secoes.reduce(0) { $0 + $1.compassos } == analise.nCompassos)
    }

    @Test("test_renderizar_com_buses_exporta_stems_e_casa_com_renderizar: pedir os buses não muda o master, e cada bus tem o tamanho do master e só valores finitos")
    func busesCasamComOMaster() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = try Plano(json: ResumoDoRenderDePython("regras_big_room").plano)
        let pedidos = ["vocal", "bateria", "baixo", "sintes", "fx"]
        let semBuses = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems)
        let comBuses = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems, opcoes: OpcoesDeRender(buses: pedidos))
        #expect(semBuses.master.amostras == comBuses.master.amostras)
        for c in 0..<2 {
            #expect(semBuses.master.copiarCanal(c).map(\.bitPattern) == comBuses.master.copiarCanal(c).map(\.bitPattern), "o master mudou no canal \(c)")
        }
        #expect(Set(comBuses.buses.keys).isSuperset(of: pedidos), "\(comBuses.buses.keys.sorted())")
        for (nome, bus) in comBuses.buses {
            #expect(bus.amostras == comBuses.master.amostras && bus.canais == comBuses.master.canais, "\(nome): \(bus.canais) × \(bus.amostras)")
            #expect((0..<bus.canais).allSatisfy { bus.copiarCanal($0).allSatisfy(\.isFinite) }, "\(nome) tem NaN ou infinito")
        }
    }

    @Test("test_voice_leading_reduz_saltos_e_preserva_classes: a condução mantém as classes de cada compasso e anda menos que os acordes soltos")
    func conducaoReduzSaltos() throws {
        let drop = secao("drop", 4, fonte: "S3", camada: sinte(.piano, .acordes, "x...............", voicing: .triade, seguirOriginal: true))
        let soltos = try (0..<4).map { try notas(analiseBase, drop, compasso: $0) }
        var conduzidos: [[Double]] = []
        for k in 0..<4 { conduzidos.append(try notas(analiseBase, drop, compasso: k, anterior: conduzidos.last ?? [])) }
        #expect(conduzidos.map { $0.map(classe).sorted() } == soltos.map { $0.map(classe).sorted() })
        func salto(_ acordes: [[Double]]) -> Double {
            zip(acordes, acordes.dropFirst()).reduce(0) { $0 + abs($1.1.reduce(0, +) / Double($1.1.count) - $1.0.reduce(0, +) / Double($1.0.count)) }
        }
        #expect(salto(conduzidos) < salto(soltos), "com condução \(salto(conduzidos)), soltos \(salto(soltos))")
    }
}
