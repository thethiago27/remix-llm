@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import RemixCore

// Tarefa 48.3 (design de 10/12/2026, seções 3.3, 5.5 e 6): o exportador ADM BWF e o validador estrito. Os medidores conferidos contra os do
// motor (o `rm_medir_audio`, a porta do pyloudnorm, mede de 1 a 5 canais com os pesos 1,41 nos de trás, e o true peak sobreamostrado 4×); o
// arquivo gravado conferido pelo validador, por um leitor independente (o AVAudioFile do CoreAudio) e por arquivos estragados de propósito.

/// Ruído determinístico em [−1, 1).
private struct Ruido {
    var estado: UInt64
    mutating func proximo() -> Double {
        estado = estado &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(estado >> 11) * 0x1p-53 * 2 - 1
    }
}

private func audio(_ canais: Int, _ n: Int, taxa: Double, _ valor: (Int, Int) -> Double) throws -> AudioNativo {
    try AudioNativo.construir(canais: canais, amostras: n, taxa: taxa) { c, b in for i in 0..<n { b[i] = Float(valor(c, i)) } }
}

private func seno(_ f: Double, _ i: Int, _ taxa: Double, fase: Double = 0) -> Double { sin(2 * Double.pi * f * Double(i) / taxa + fase) }

/// Os 9 buses de uma música sintética de `segundos`, a `taxa`; `sem` deixa buses de fora e `mudos` os dá zerados.
private func busesSinteticos(segundos: Double, taxa: Double = 44_100, nivel: Double = 1, sem: Set<String> = [], mudos: Set<String> = []) throws -> [String: AudioNativo] {
    let n = Int(segundos * taxa)
    var ruido = Ruido(estado: 48)
    var buses: [String: AudioNativo] = [:]
    for (k, nome) in PalcoAtmos.busesDoExportador.enumerated() where !sem.contains(nome) {
        let tabela = (0..<(2 * n)).map { _ in ruido.proximo() }
        buses[nome] = try audio(2, n, taxa: taxa) { c, i in
            if mudos.contains(nome) { return 0 }
            let tom = 0.25 * seno(110 * Double(k + 1), i, taxa, fase: Double(c))
            let envelope = 0.6 + 0.4 * seno(0.7, i, taxa)
            return nivel * envelope * (tom + 0.08 * tabela[c * n + i])
        }
    }
    return buses
}

/// A batida das cenas de teste: 127,9 BPM, para as fronteiras não caírem exatas em 10 µs (um vão de arredondamento aparece).
private let batidaDeTeste = 0.4691

/// Uma cena com seções a cada 4 batidas: os objetos andam, uns devagar, outros parados.
private func cena(segundos: Double) -> CenaEspacialAtmos {
    let t = Int(segundos / batidaDeTeste) + 1
    let inicios = (0..<t).map { Double($0) * batidaDeTeste }
    let objetos = (0..<PalcoAtmos.totalDeObjetos).map { o in
        (0..<t).map { k -> PosicaoNoPalco in
            if o % 3 == 2 { return PosicaoNoPalco(x: o % 2 == 0 ? -0.6 : 0.6, y: 0.2, z: 0.4, tamanho: 0.2) }  // parado
            let a = Double(o) + Double(k) * 0.6
            return PosicaoNoPalco(x: 0.8 * sin(a), y: 0.7 * cos(a), z: 0.5 + 0.4 * sin(a / 2), tamanho: 0.3 + 0.2 * cos(a))
        }
    }
    return CenaEspacialAtmos(inicioDasBatidasS: inicios, abreSecao: (0..<t).map { $0 % 4 == 0 }, objetos: objetos)
}

private func pastaTemporaria() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("atmos-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let dataFixa = Date(timeIntervalSince1970: 1_797_000_000)

private func opcoes(bloco: Int = 65_536) -> OpcoesDoExportadorAtmos {
    var o = OpcoesDoExportadorAtmos()
    o.quadrosPorBloco = bloco
    o.dataDeOrigem = dataFixa
    return o
}

/// Os 22 canais do `data`, em [−1, 1), e o deslocamento do `data` no arquivo.
private func lerCanais(_ url: URL) throws -> (canais: [[Double]], inicioDoData: Int) {
    let d = try Data(contentsOf: url)
    func u32(_ k: Int) -> Int { Int(d[k]) | Int(d[k + 1]) << 8 | Int(d[k + 2]) << 16 | Int(d[k + 3]) << 24 }
    func u64(_ k: Int) -> Int { u32(k) | u32(k + 4) << 32 }
    let tamanhoDoData = u64(20 + 8)
    var k = 12
    while k + 8 <= d.count {
        let id = String(decoding: d[k..<(k + 4)], as: UTF8.self)
        let n = id == "data" ? tamanhoDoData : u32(k + 4)
        if id == "data" {
            let quadros = n / 66
            var canais = [[Double]](repeating: [Double](repeating: 0, count: quadros), count: 22)
            for i in 0..<quadros {
                for c in 0..<22 {
                    let j = k + 8 + 3 * (22 * i + c)
                    let u = UInt32(d[j]) | UInt32(d[j + 1]) << 8 | UInt32(d[j + 2]) << 16
                    canais[c][i] = Double(Int32(bitPattern: u << 8) >> 8) / 8_388_608
                }
            }
            return (canais, k + 8)
        }
        k += 8 + n + n % 2
    }
    throw ErroDoExportadorAtmos.arquivo("sem data")
}

@Suite("O exportador ADM BWF do master Atmos (tarefa 48.3)", .serialized)
struct ExportadorADMBWFTests {
    // MARK: Tempos e blocos

    @Test("os tempos do ADM: amostras de 48 kHz em unidades de 10 µs, texto HH:MM:SS.fffff e S.fffff, e as leituras de volta")
    func tempos() {
        #expect(TempoADM.unidades(amostra: 48_000) == 100_000 && TempoADM.unidades(amostra: 1) == 2 && TempoADM.unidades(amostra: 0) == 0)
        #expect(TempoADM.texto(TempoADM.unidades(amostra: 48_000 * 3_725 + 24_000)) == "01:02:05.50000")
        #expect(TempoADM.segundos(1_000) == "0.01000" && TempoADM.segundos(0) == "0.00000")
        #expect(TempoADM.ler("01:02:05.50000") == 372_550_000 && TempoADM.lerSegundos("0.01000") == 1_000)
        for errado in ["1:02:05.50000", "01:02:05.5000", "01:60:05.50000", "01:02:05,50000", "aa:02:05.50000"] { #expect(TempoADM.ler(errado) == nil, "\(errado)") }
        // amostras diferentes nunca dão o mesmo tempo
        let tempos = (0..<10_000).map { TempoADM.unidades(amostra: $0) }
        #expect(zip(tempos, tempos.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test("os blocos: o primeiro salta direto; uma batida igual (< 0,005) à do bloco aberto entra nele, e a deriva lenta abre bloco; interpolação de uma batida, e de 10 ms na seção; mudo é um bloco só")
    func blocos() {
        let p = { (x: Double) in PosicaoNoPalco(x: x, y: 0, z: 0.5, tamanho: 0.1) }
        // 6 batidas de 24.000 amostras; a 3ª abre seção
        let trajetoria = [p(0), p(0.004), p(0.008), p(0.008), p(0.5), p(0.5)]
        var objetos = [[PosicaoNoPalco]](repeating: [PosicaoNoPalco](repeating: p(0), count: 6), count: 12)
        objetos[0] = trajetoria
        objetos[1] = [p(0), p(0.3), p(0.6), p(0.9), p(1.2), p(-3)]  // fora da faixa: limitada
        let c = CenaEspacialAtmos(inicioDasBatidasS: (0..<6).map { Double($0) * 0.5 }, abreSecao: [true, false, false, true, false, false], objetos: objetos)
        #expect(c.problemas.isEmpty)
        let total = 6 * 24_000 - 100
        var mudos = [Bool](repeating: false, count: 12)
        mudos[2] = true
        let b = BlocosDoADM.blocos(c, total: total, mudos: mudos)
        #expect(b[0] == [BlocoDoObjeto(inicio: 0, fim: 48_000, posicao: p(0), interpolacao: 0),
                         BlocoDoObjeto(inicio: 48_000, fim: 96_000, posicao: p(0.008), interpolacao: 24_000),
                         BlocoDoObjeto(inicio: 96_000, fim: total, posicao: p(0.5), interpolacao: 24_000)])
        #expect(b[1].map(\.posicao.x) == [0, 0.3, 0.6, 0.9, 1.0, -1.0])
        #expect(b[1][3].interpolacao == BlocosDoADM.interpolacaoNaSecao && b[1][1].interpolacao == 24_000)
        #expect(b[1].last?.fim == total && b[1].last?.interpolacao == 24_000 - 100)  // a última batida é cortada pelo fim
        #expect(b[2] == [BlocoDoObjeto(inicio: 0, fim: total, posicao: p(0), interpolacao: 0)])
        #expect(b[3].count == 1)
        for lista in b {
            #expect(lista.first?.inicio == 0 && lista.last?.fim == total && lista.first?.interpolacao == 0)
            #expect(zip(lista, lista.dropFirst()).allSatisfy { $0.fim == $1.inicio && $1.interpolacao <= $1.fim - $1.inicio })
        }
        // a posição no instante: interpola do bloco anterior durante a interpolação
        var cursor = 0, x = [Double](repeating: 0, count: 4), y = x
        BlocosDoADM.posicoes(b[0], de: 48_000 + 12_000 - 1, n: 1, cursor: &cursor, x: &x, y: &y)
        #expect(abs(x[0] - 0.008 * Double(12_000 - 1) / 24_000) < 1e-12)
        BlocosDoADM.posicoes(b[0], de: 96_000 + 30_000, n: 2, cursor: &cursor, x: &x, y: &y)
        #expect(x[0] == 0.5 && x[1] == 0.5)
        #expect(!CenaEspacialAtmos(inicioDasBatidasS: [0.1], abreSecao: [true], objetos: objetos.map { Array($0.prefix(1)) }).problemas.isEmpty)

        // a grade acaba antes do áudio (a cauda): a última batida interpola na duração dela, não até o fim do arquivo
        var comCauda = c
        comCauda.fimDaUltimaBatidaS = 3.0
        #expect(comCauda.problemas.isEmpty)
        let longo = 6 * 24_000 + 30_000
        let semFim = BlocosDoADM.blocos(c, total: longo, mudos: mudos)
        let comFim = BlocosDoADM.blocos(comCauda, total: longo, mudos: mudos)
        #expect(semFim[1].last?.interpolacao == 24_000 + 30_000 && semFim[1].last?.fim == longo)
        #expect(comFim[1].last?.interpolacao == 24_000 && comFim[1].last?.fim == longo)
        #expect(Array(comFim[1].dropLast()) == Array(semFim[1].dropLast()))
        // o fim da grade depois do áudio não passa do arquivo; e o fim antes do início da última batida é um problema da cena
        comCauda.fimDaUltimaBatidaS = 9.0
        #expect(BlocosDoADM.blocos(comCauda, total: total, mudos: mudos)[1].last?.interpolacao == 24_000 - 100)
        comCauda.fimDaUltimaBatidaS = 2.5
        #expect(!comCauda.problemas.isEmpty)
    }

    // MARK: Medidores

    @Test("o loudness 5.1 bate com o do motor (a porta do pyloudnorm, com os pesos 1,41 nos de trás) a 0,01 LU, e dá o mesmo valor, bit a bit, com qualquer tamanho de bloco")
    func loudnessBateComOMotor() async throws {
        let taxa = 48_000.0, n = Int(3.3 * taxa)
        var ruido = Ruido(estado: 7)
        let tabela = (0..<(5 * n)).map { _ in ruido.proximo() }
        // L, R, C, Ls, Rs com níveis diferentes, e um trecho quase mudo no meio (a porta relativa trabalha)
        let niveis = [0.3, 0.2, 0.25, 0.15, 0.4]
        func valor(_ c: Int, _ i: Int) -> Double {
            let quieto = i > n / 3 && i < n / 2 ? 0.003 : 1
            return quieto * niveis[c] * (0.7 * tabela[c * n + i] + 0.3 * seno(220 * Double(c + 1), i, taxa))
        }
        let cinco = try audio(5, n, taxa: taxa, valor)
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let doMotor = try await motor.medir(cinco, opcoes: OpcoesDeMedicao(metricas: [.lufsIntegrado, .truePeak]))
        let lufsDoMotor = try #require(doMotor.numero("lufs_integrado"))
        var medidas: [Double] = []
        for bloco in [65_536, 997, 4_800] {
            let m = MedidorDeLoudness(pesos: MedidorDeLoudness.pesos51, taxa: taxa, total: n)
            var feito = 0
            while feito < n {
                let k = min(bloco, n - feito)
                let canais = (0..<5).map { c in (0..<k).map { valor(c, feito + $0) } }
                canais[0].withUnsafeBufferPointer { a in canais[1].withUnsafeBufferPointer { b in canais[2].withUnsafeBufferPointer { c in
                    canais[3].withUnsafeBufferPointer { d in canais[4].withUnsafeBufferPointer { e in
                        m.adicionar([a.baseAddress!, b.baseAddress!, c.baseAddress!, d.baseAddress!, e.baseAddress!], n: k)
                    } }
                } } }
                feito += k
            }
            medidas.append(try #require(m.integrado()))
        }
        print("ATMOS: LUFS 5.1 do motor \(lufsDoMotor), nosso \(medidas)")
        #expect(abs(medidas[0] - lufsDoMotor) < 0.01)
        #expect(medidas.allSatisfy { $0 == medidas[0] })
        // silêncio e curto demais: sem valor
        let mudo = MedidorDeLoudness(pesos: [1, 1], taxa: taxa, total: 100)
        #expect(mudo.integrado() == nil)
    }

    @Test("o true peak 4× bate com o do motor e acha o pico entre as amostras; não depende do tamanho do bloco")
    func truePeakBateComOMotor() async throws {
        let taxa = 48_000.0, n = 48_000
        // um seno em fs/4 com fase de 45°: as amostras ficam em 0,707 do pico
        func valor(_ c: Int, _ i: Int) -> Double { c == 0 ? 0.8 * seno(12_000, i, taxa, fase: Double.pi / 4) : 0.5 * seno(997, i, taxa) }
        let estereo = try audio(2, n, taxa: taxa, valor)
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let tpDoMotor = try #require(try await motor.medir(estereo, opcoes: OpcoesDeMedicao(metricas: [.truePeak])).numero("true_peak_dbtp"))
        var picos: [Double] = []
        for bloco in [65_536, 997, 7] {
            let medidores = [MedidorDeTruePeak(), MedidorDeTruePeak()]
            var feito = 0
            while feito < n {
                let k = min(bloco, n - feito)
                for c in 0..<2 { (0..<k).map { valor(c, feito + $0) }.withUnsafeBufferPointer { medidores[c].adicionar($0.baseAddress!, k) } }
                feito += k
            }
            picos.append(20 * log10(medidores.map { $0.finalizar() }.max()!))
        }
        print("ATMOS: true peak do motor \(tpDoMotor) dBTP, nosso \(picos)")
        #expect(abs(picos[0] - tpDoMotor) < 0.01)
        #expect(picos.allSatisfy { $0 == picos[0] })
        #expect(picos[0] > 20 * log10(0.8 * 0.70710678) + 2)  // bem acima do pico das amostras
    }

    // MARK: Reamostragem

    @Test("a reamostragem para 48 kHz põe o impulso no lugar (sem atraso), esvazia a cauda no fim e devolve sempre o número pedido de quadros")
    func reamostragem() throws {
        let n = 44_100
        let impulso = try audio(2, n, taxa: 44_100) { c, i in (c == 0 && i == 22_050) || (c == 1 && i == 44_000) ? 1 : 0 }
        let fonte = try FonteReamostrada(impulso)
        var saida = [[Double]](repeating: [Double](repeating: 0, count: 1_000), count: 2)
        var canais: [[Double]] = [[], []]
        for _ in 0..<49 {
            try fonte.ler(1_000, em: &saida)
            for c in 0..<2 { canais[c] += saida[c] }
        }
        #expect(canais[0].count == 49_000)
        let pico0 = canais[0].indices.max { abs(canais[0][$0]) < abs(canais[0][$1]) }!
        let pico1 = canais[1].indices.max { abs(canais[1][$0]) < abs(canais[1][$1]) }!
        print("ATMOS: impulso em 22050 (44,1 kHz) foi para \(pico0) (esperado 24000); em 44000 foi para \(pico1) (esperado \(44_000.0 * 48_000 / 44_100))")
        #expect(abs(pico0 - 24_000) <= 1)
        #expect(abs(Double(pico1) - 44_000.0 * 48_000 / 44_100) <= 1.5)
        #expect(canais[0][48_100...].allSatisfy { $0 == 0 })
    }

    // MARK: O arquivo

    @Test("o master sintético passa no validador estrito: 22 canais, 48 kHz, 24 bits, os chunks em ordem, o ADM do perfil Dolby, −18 LUFS no 5.1 e true peak ≤ −1 dBTP")
    func exportaEValida() throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let destino = pasta.appendingPathComponent("atmos_adm.wav")
        let buses = try busesSinteticos(segundos: 3, sem: ["sintes_espacial"], mudos: ["chops_espacial"])
        let r = try ExportadorADMBWF.exportar(buses: buses, cena: cena(segundos: 3), destino: destino, opcoes: opcoes())
        print("ATMOS: \(r.quadros) quadros, \(String(describing: r.lufsIntegrado51)) LUFS, \(String(describing: r.truePeakDBTP)) dBTP, ganho \(r.ganhoGlobalDB) dB, limite \(String(describing: r.limitadoPor))")
        #expect(r.quadros == 144_000)
        #expect(r.objetosMudos == [false, false, false, false, true, true, true, true, false, false, false, false])
        let v = try ValidadorADMBWF.validar(destino, ganhoLimitado: r.limitadoPor != nil)
        #expect(v.ok, "\(v.problemas)")
        #expect(v.quadros == r.quadros)
        #expect(abs((v.lufsIntegrado51 ?? 0) - (r.lufsIntegrado51 ?? 99)) < 0.02, "\(String(describing: v.lufsIntegrado51))")
        #expect((v.truePeakDBTP ?? 0) <= -1.0)
        if r.limitadoPor == nil { #expect(abs((r.lufsIntegrado51 ?? 0) + 18) < 0.01) }
        // os blocos do arquivo são os do exportador (a menos de uma amostra no arredondamento a 10 µs)
        for (lido, escrito) in zip(v.blocos, r.blocos) {
            #expect(lido.count == escrito.count)
            for (a, b) in zip(lido, escrito) {
                #expect(abs(a.inicio - b.inicio) <= 1 && abs(a.fim - b.fim) <= 1 && abs(a.interpolacao - b.interpolacao) <= 1)
                #expect(a.posicao.diferencaMaxima(b.posicao) <= 5e-7)  // 6 casas no XML
            }
        }
        // os objetos mudos e os canais 5–10 do bed: zero de verdade, sem o dither
        let (canais, _) = try lerCanais(destino)
        for c in [4, 5, 6, 7, 8, 9, 14, 15, 16, 17] { #expect(canais[c].allSatisfy { $0 == 0 }, "o canal \(c + 1) não ficou mudo") }
        for c in [0, 1, 2, 3, 10, 11, 12, 13, 18, 19, 20, 21] { #expect(canais[c].contains { $0 != 0 }, "o canal \(c + 1) ficou mudo") }
        // sem temporários na pasta
        #expect(try FileManager.default.contentsOfDirectory(atPath: pasta.path) == ["atmos_adm.wav"])
    }

    @Test("o mesmo master com blocos de 65.536 e de 997 quadros: os mesmos bytes")
    func blocoNaoMudaOArquivo() throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let buses = try busesSinteticos(segundos: 2.2)
        let a = pasta.appendingPathComponent("a.wav"), b = pasta.appendingPathComponent("b.wav")
        let ra = try ExportadorADMBWF.exportar(buses: buses, cena: cena(segundos: 2.2), destino: a, opcoes: opcoes(bloco: 65_536))
        let rb = try ExportadorADMBWF.exportar(buses: buses, cena: cena(segundos: 2.2), destino: b, opcoes: opcoes(bloco: 997))
        #expect(ra == rb)
        #expect(try Data(contentsOf: a) == Data(contentsOf: b))
    }

    @Test("o bed e os objetos saem de cada bus como o design manda: L = chão + baixo + lado da voz, R = chão + baixo − lado, C = √2·meio, LFE = baixo mono passa-baixa −12 dB, objetos nos canais 11–22")
    func mapeamentoDosCanais() throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let taxa = 48_000.0, n = 96_000
        // já a 48 kHz: sem a reamostragem, a conta é exata
        var buses: [String: AudioNativo] = [:]
        func bus(_ nome: String, _ l: @escaping (Int) -> Double, _ r: @escaping (Int) -> Double) throws { buses[nome] = try audio(2, n, taxa: taxa) { c, i in c == 0 ? l(i) : r(i) } }
        try bus("bateria_chao", { 0.2 * seno(100, $0, taxa) }, { 0.1 * seno(150, $0, taxa) })
        try bus("baixo_espacial", { 0.15 * seno(50, $0, taxa) }, { 0.15 * seno(50, $0, taxa) })
        try bus("vocal_seco", { 0.3 * seno(440, $0, taxa) }, { 0.1 * seno(440, $0, taxa) })
        for (p, par) in PalcoAtmos.pares.enumerated() {
            try bus(par.bus, { 0.05 * seno(1_000 + 100 * Double(p), $0, taxa) }, { 0.04 * seno(2_000 + 100 * Double(p), $0, taxa) })
        }
        let destino = pasta.appendingPathComponent("atmos_adm.wav")
        let r = try ExportadorADMBWF.exportar(buses: buses, cena: cena(segundos: 2), destino: destino, opcoes: opcoes())
        #expect(r.quadros == n)
        let g = pow(10, r.ganhoGlobalDB / 20)
        let (canais, _) = try lerCanais(destino)
        let lsb = 1.0 / 8_388_608
        func confere(_ c: Int, _ esperado: (Int) -> Double) {
            let erro = (0..<n).map { abs(canais[c][$0] - g * esperado($0)) }.max()!
            #expect(erro <= 2 * lsb, "canal \(c + 1): erro de \(erro / lsb) LSB")
        }
        confere(0) { 0.2 * seno(100, $0, taxa) + 0.15 * seno(50, $0, taxa) + 0.1 * seno(440, $0, taxa) }
        confere(1) { 0.1 * seno(150, $0, taxa) + 0.15 * seno(50, $0, taxa) - 0.1 * seno(440, $0, taxa) }
        confere(2) { 2.0.squareRoot() * 0.2 * seno(440, $0, taxa) }
        for (p, _) in PalcoAtmos.pares.enumerated() {
            confere(10 + 2 * p) { 0.05 * seno(1_000 + 100 * Double(p), $0, taxa) }
            confere(11 + 2 * p) { 0.04 * seno(2_000 + 100 * Double(p), $0, taxa) }
        }
        // o LFE: o seno de 50 Hz passa (a 50 Hz o Butterworth de 100 Hz tira 0,01 dB), 12 dB abaixo
        let segundaMetade = canais[3][(n / 2)...]
        let rms = (segundaMetade.reduce(0) { $0 + $1 * $1 } / Double(segundaMetade.count)).squareRoot()
        let esperado = g * 0.15 / 2.0.squareRoot() * pow(10, -12.0 / 20) / (1 + pow(0.5, 8)).squareRoot()
        #expect(abs(rms / esperado - 1) < 0.01, "LFE com \(rms), esperado \(esperado)")
    }

    @Test("o CoreAudio (AVAudioFile) lê o arquivo: 22 canais, 48 kHz, o mesmo número de quadros e as mesmas amostras")
    func leitorIndependente() throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let destino = pasta.appendingPathComponent("atmos_adm.wav")
        let r = try ExportadorADMBWF.exportar(buses: try busesSinteticos(segundos: 1.5), cena: cena(segundos: 1.5), destino: destino, opcoes: opcoes())
        let arquivo = try AVAudioFile(forReading: destino)
        #expect(arquivo.fileFormat.channelCount == 22)
        #expect(arquivo.fileFormat.sampleRate == 48_000)
        #expect(arquivo.length == AVAudioFramePosition(r.quadros))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: arquivo.processingFormat, frameCapacity: 4_096))
        try arquivo.read(into: buffer, frameCount: 4_096)
        let (canais, _) = try lerCanais(destino)
        var maior = 0.0
        for c in 0..<22 {
            for i in 0..<Int(buffer.frameLength) { maior = max(maior, abs(Double(buffer.floatChannelData![c][i]) - canais[c][i])) }
        }
        #expect(maior < 1e-6, "o CoreAudio leu amostras diferentes (\(maior))")
    }

    @Test("a projeção 5.1 da medição: um objeto atrás pesa 1,41 (+1,49 dB) contra o mesmo objeto na frente; esquerda e direita pesam igual; no meio, a média")
    func projecaoDosObjetos() throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let buses = try busesSinteticos(segundos: 2, sem: Set(PalcoAtmos.busesDoExportador).subtracting(["harmonia_espacial"]))
        func ganho(x: Double, y: Double) throws -> Double {
            let t = 5
            let parado = [PosicaoNoPalco](repeating: PosicaoNoPalco(x: x, y: y, z: 0.5, tamanho: 0), count: t)
            let c = CenaEspacialAtmos(inicioDasBatidasS: (0..<t).map { Double($0) * batidaDeTeste }, abreSecao: [Bool](repeating: false, count: t),
                                      objetos: [[PosicaoNoPalco]](repeating: parado, count: PalcoAtmos.totalDeObjetos))
            let r = try ExportadorADMBWF.exportar(buses: buses, cena: c, destino: pasta.appendingPathComponent("p.wav"), opcoes: opcoes())
            #expect(r.limitadoPor == nil)
            return r.ganhoGlobalDB
        }
        let frente = try ganho(x: 0, y: 1), atras = try ganho(x: 0, y: -1), meio = try ganho(x: 0, y: 0)
        let esquerda = try ganho(x: -1, y: 1), direita = try ganho(x: 1, y: 1)
        print("ATMOS: ganho na frente \(frente), atrás \(atras), no meio \(meio), à esquerda \(esquerda), à direita \(direita)")
        #expect(abs(frente - atras - 10 * log10(1.41)) < 1e-6)
        #expect(abs(frente - meio - 10 * log10((1 + 1.41) / 2)) < 1e-6)
        #expect(abs(esquerda - frente) < 1e-6 && abs(direita - frente) < 1e-6)
    }

    // MARK: O ganho

    @Test("o ganho: o pico alto segura em −1 dBTP (true_peak, LUFS abaixo do alvo), o sinal baixo sobe só 6 dB (boost_maximo), e o silêncio fica com ganho 0 dB")
    func limitesDoGanho() throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let n = 2 * 44_100
        // estalos fortes num fundo baixo: o true peak manda
        var picado: [String: AudioNativo] = [:]
        picado["vocal_seco"] = try audio(2, n, taxa: 44_100) { _, i in i % 4_410 == 0 ? 0.9 : 0.002 * seno(300, i, 44_100) }
        let a = pasta.appendingPathComponent("picado.wav")
        let ra = try ExportadorADMBWF.exportar(buses: picado, cena: cena(segundos: 2), destino: a, opcoes: opcoes())
        #expect(ra.limitadoPor == .truePeak)
        #expect((ra.lufsIntegrado51 ?? 0) < -18.5)
        let va = try ValidadorADMBWF.validar(a, ganhoLimitado: true)
        #expect(va.ok, "\(va.problemas)")
        #expect(try ValidadorADMBWF.validar(a, ganhoLimitado: false).problemas.contains { $0.contains("loudness") })

        let b = pasta.appendingPathComponent("baixo.wav")
        let rb = try ExportadorADMBWF.exportar(buses: try busesSinteticos(segundos: 2, nivel: 0.002), cena: cena(segundos: 2), destino: b, opcoes: opcoes())
        #expect(rb.limitadoPor == .boostMaximo && abs(rb.ganhoGlobalDB - 6) < 1e-9)
        #expect(try ValidadorADMBWF.validar(b, ganhoLimitado: true).ok)

        let c = pasta.appendingPathComponent("mudo.wav")
        let rc = try ExportadorADMBWF.exportar(buses: try busesSinteticos(segundos: 2, mudos: Set(PalcoAtmos.busesDoExportador)), cena: cena(segundos: 2),
                                               destino: c, opcoes: opcoes())
        #expect(rc.limitadoPor == .silencio && rc.ganhoGlobalDB == 0 && rc.lufsIntegrado51 == nil && rc.objetosMudos.allSatisfy { $0 })
        let vc = try ValidadorADMBWF.validar(c, ganhoLimitado: true)
        #expect(vc.ok, "\(vc.problemas)")
        #expect(try lerCanais(c).canais.allSatisfy { $0.allSatisfy { $0 == 0 } })
        // a cena inválida não grava nada
        #expect(throws: ErroDoExportadorAtmos.self) {
            try ExportadorADMBWF.exportar(buses: picado, cena: CenaEspacialAtmos(inicioDasBatidasS: [], abreSecao: [], objetos: []),
                                          destino: pasta.appendingPathComponent("nada.wav"), opcoes: opcoes())
        }
        #expect(!FileManager.default.fileExists(atPath: pasta.appendingPathComponent("nada.wav").path))
    }

    // MARK: O validador pega o que está errado

    @Test("o validador acusa um vão entre blocos, um bit depth errado no fmt, um UID errado no chna e ruído num canal do bed que devia ser mudo")
    func validadorAcusa() throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let certo = pasta.appendingPathComponent("certo.wav")
        let r = try ExportadorADMBWF.exportar(buses: try busesSinteticos(segundos: 2), cena: cena(segundos: 2), destino: certo, opcoes: opcoes())
        #expect(try ValidadorADMBWF.validar(certo, ganhoLimitado: r.limitadoPor != nil).ok)
        let original = try Data(contentsOf: certo)
        func estragado(_ nome: String, _ estragar: (inout Data) -> Void) throws -> [String] {
            var d = original
            estragar(&d)
            let url = pasta.appendingPathComponent(nome)
            try d.write(to: url)
            return try ValidadorADMBWF.validar(url, ganhoLimitado: true).problemas
        }
        func trocar(_ d: inout Data, _ de: String, _ para: String) {
            let alvo = Data(de.utf8)
            guard let faixa = d.range(of: alvo) else {
                Issue.record("sem \(de) no arquivo")
                return
            }
            d.replaceSubrange(faixa, with: Data(para.utf8))
        }
        let segundo = TempoADM.unidades(amostra: r.blocos[0][1].inicio)
        let vao = try estragado("vao.wav") { trocar(&$0, "rtime=\"\(TempoADM.texto(segundo))\"", "rtime=\"\(TempoADM.texto(segundo + 2))\"") }
        #expect(vao.contains { $0.contains("vão ou sobreposição") }, "\(vao)")
        let bits = try estragado("bits.wav") { $0[12 + 36 + 610 + 8 + 14] = 16 }
        #expect(bits.contains { $0.contains("wBitsPerSample") }, "\(bits)")
        let uid = try estragado("uid.wav") { trocar(&$0, "ATU_00000003AT_", "ATU_00000004AT_") }
        #expect(uid.contains { $0.contains("chna") }, "\(uid)")
        let (_, inicioDoData) = try lerCanais(certo)
        let ruido = try estragado("ruido.wav") { $0[inicioDoData + 100 * 66 + 4 * 3] = 1 }
        #expect(ruido.contains { $0.contains("RC_Lss") }, "\(ruido)")
        let fora = try estragado("fora.wav") { trocar(&$0, "<cartesian>1</cartesian>\n<position coordinate=\"X\">", "<cartesian>1</cartesian>\n<position coordinate=\"A\">") }
        #expect(fora.contains { $0.contains("coordenada A") }, "\(fora)")
    }
}
