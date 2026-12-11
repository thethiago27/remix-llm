import Accelerate
@preconcurrency import AVFoundation
import Foundation

// Tarefa 48.3 (design de 10/12/2026, seção 5.5): o master Dolby Atmos em ADM BWF (RF64, 48 kHz, 24 bits, 22 canais), em duas passadas por
// blocos, sem nunca guardar os 22 canais da música inteira na memória. A primeira passada reamostra os 9 buses para 48 kHz (AVAudioConverter,
// qualidade máxima, algoritmo de masterização), monta o bed 7.1.2 e os 12 objetos, mede o loudness no fold-down 5.1 (LFE fora) e o true peak
// de cada canal e do LoRo, e guarda os 22 canais em float num temporário em disco. A segunda lê o temporário, aplica o mesmo ganho a todos os
// canais, converte para 24 bits com dither TPDF (menos nas amostras exatamente zero, para o silêncio ficar limpo) e grava o `data`; depois vêm o
// `axml` e o `chna`, e o arquivo troca de nome de uma vez.

public struct OpcoesDoExportadorAtmos: Sendable {
    public var quadrosPorBloco = 65_536
    public var alvoLUFS = -18.0
    public var tetoTruePeakDBTP = -1.0
    /// O ganho nunca sobe mais que isto, mesmo que a faixa fique abaixo do alvo.
    public var boostMaximoDB = 6.0
    public var sementeDoDither: UInt64 = 0x5EED_A7_0048
    public var dataDeOrigem = Date()
    public init() {}
}

/// O que limitou o ganho abaixo do que levaria ao alvo.
public enum LimiteDoGanhoAtmos: String, Sendable, Hashable {
    case truePeak = "true_peak"
    case boostMaximo = "boost_maximo"
    case silencio
}

public struct ResultadoDoExportadorAtmos: Sendable, Hashable {
    /// Quadros de 48 kHz.
    public let quadros: Int
    /// Depois do ganho; `nil` em silêncio ou abaixo de 0,4 s.
    public let lufsIntegrado51: Double?
    /// Depois do ganho, o maior entre os 22 canais e o LoRo; `nil` em silêncio.
    public let truePeakDBTP: Double?
    public let ganhoGlobalDB: Double
    public let limitadoPor: LimiteDoGanhoAtmos?
    /// Os 12 objetos, `true` quando o bus do par não existe ou é silêncio (um bloco estático só e os canais zerados).
    public let objetosMudos: [Bool]
    /// Os blocos de cada objeto, os mesmos do `axml`.
    public let blocos: [[BlocoDoObjeto]]
}

public enum ErroDoExportadorAtmos: Error, LocalizedError, Equatable {
    case cenaInvalida([String])
    case taxasDiferentes
    case conversor(String)
    case arquivo(String)

    public var errorDescription: String? {
        switch self {
        case .cenaInvalida(let p): "Cena espacial inválida: \(p.joined(separator: "; "))."
        case .taxasDiferentes: "Os buses do master Atmos têm taxas de amostragem diferentes."
        case .conversor(let m): "Falha na conversão para 48 kHz: \(m)"
        case .arquivo(let m): "Falha ao gravar o master Atmos: \(m)"
        }
    }
}

/// Um bus estéreo do render convertido para 48 kHz em streaming, lido em pedaços de qualquer tamanho; depois do fim, zeros. Sem o bus, só zeros.
final class FonteReamostrada {
    private let audio: AudioNativo?
    private let conversor: AVAudioConverter?
    private let formatoDeEntrada: AVAudioFormat?
    private let formatoDeSaida: AVAudioFormat?
    private let totalDeEntrada: Int
    private var posicaoDeEntrada = 0
    private var fimDoFluxo = false
    private var fila: [[Float]] = [[], []]
    private var cabeca = 0

    init(_ audio: AudioNativo?) throws {
        self.audio = audio
        totalDeEntrada = audio?.amostras ?? 0
        guard let audio, audio.taxa != Double(PalcoAtmos.taxa) else {
            conversor = nil
            formatoDeEntrada = nil
            formatoDeSaida = nil
            fimDoFluxo = audio == nil
            return
        }
        guard let entrada = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: audio.taxa, channels: 2, interleaved: false),
              let saida = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(PalcoAtmos.taxa), channels: 2, interleaved: false),
              let conversor = AVAudioConverter(from: entrada, to: saida) else {
            throw ErroDoExportadorAtmos.conversor("não deu para criar o conversor de \(audio.taxa) Hz para 48 kHz")
        }
        conversor.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        conversor.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        self.conversor = conversor
        formatoDeEntrada = entrada
        formatoDeSaida = saida
    }

    private var disponivel: Int { fila[0].count - cabeca }

    /// Lê exatamente `n` quadros de cada canal em `saida[0]` e `saida[1]` (a partir do índice 0).
    func ler(_ n: Int, em saida: inout [[Double]]) throws {
        if let conversor {
            try produzir(n, conversor)
        } else if let audio, !fimDoFluxo {  // já em 48 kHz: copia direto
            let m = min(n - disponivel, totalDeEntrada - posicaoDeEntrada)
            if m > 0 {
                for c in 0..<2 {
                    audio.comCanal(min(c, audio.canais - 1)) { fila[c] += $0[posicaoDeEntrada..<(posicaoDeEntrada + m)] }
                }
                posicaoDeEntrada += m
            }
            if posicaoDeEntrada >= totalDeEntrada { fimDoFluxo = true }
        }
        let m = min(n, disponivel)
        for c in 0..<2 {
            fila[c].withUnsafeBufferPointer { f in
                saida[c].withUnsafeMutableBufferPointer { s in
                    if m > 0 { vDSP_vspdp(f.baseAddress! + cabeca, 1, s.baseAddress!, 1, vDSP_Length(m)) }
                    for i in m..<n { s[i] = 0 }
                }
            }
        }
        cabeca += m
        if cabeca > 1 << 20 && cabeca > fila[0].count / 2 {
            for c in 0..<2 { fila[c].removeFirst(cabeca) }
            cabeca = 0
        }
    }

    private func produzir(_ minimo: Int, _ conversor: AVAudioConverter) throws {
        guard let formatoDeEntrada, let formatoDeSaida, let audio else { return }
        while disponivel < minimo && !fimDoFluxo {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: formatoDeSaida, frameCapacity: AVAudioFrameCount(max(minimo - disponivel, 4096))) else {
                throw ErroDoExportadorAtmos.conversor("sem memória para o buffer de saída")
            }
            var erro: NSError?
            let status = conversor.convert(to: buffer, error: &erro) { pedido, estado in
                let n = min(Int(pedido), self.totalDeEntrada - self.posicaoDeEntrada, 8192)
                guard n > 0, let entrada = AVAudioPCMBuffer(pcmFormat: formatoDeEntrada, frameCapacity: AVAudioFrameCount(n)) else {
                    estado.pointee = .endOfStream
                    return nil
                }
                entrada.frameLength = AVAudioFrameCount(n)
                for c in 0..<2 {
                    let destino = entrada.floatChannelData![c]
                    audio.comCanal(min(c, audio.canais - 1)) { origem in
                        destino.update(from: origem.baseAddress! + self.posicaoDeEntrada, count: n)
                    }
                }
                self.posicaoDeEntrada += n
                estado.pointee = .haveData
                return entrada
            }
            if status == .error { throw ErroDoExportadorAtmos.conversor(erro?.localizedDescription ?? "erro desconhecido") }
            let produzidos = Int(buffer.frameLength)
            if produzidos > 0 {
                for c in 0..<2 { fila[c] += UnsafeBufferPointer(start: buffer.floatChannelData![c], count: produzidos) }
            }
            if status == .endOfStream || (produzidos == 0 && posicaoDeEntrada >= totalDeEntrada) { fimDoFluxo = true }
        }
    }
}

/// SplitMix64: o dither é o mesmo a cada exportação com a mesma semente.
struct GeradorDoDither {
    private var estado: UInt64
    init(semente: UInt64) { estado = semente }

    /// TPDF de ±1 LSB: a soma de duas uniformes em [0, 1) menos 1, das duas metades de um sorteio de 64 bits.
    mutating func tpdf() -> Double {
        estado &+= 0x9E37_79B9_7F4A_7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z & 0xFFFF_FFFF) * 0x1p-32 + Double(z >> 32) * 0x1p-32 - 1
    }
}

public enum ExportadorADMBWF {
    /// Grava o master em `destino` (um temporário na mesma pasta, renomeado no fim). `buses` são os do render a 44,1 kHz, pelos nomes de
    /// `PalcoAtmos.busesDoExportador`; um ausente vale silêncio.
    public static func exportar(buses: [String: AudioNativo], cena: CenaEspacialAtmos, destino: URL,
                                opcoes: OpcoesDoExportadorAtmos = OpcoesDoExportadorAtmos()) throws -> ResultadoDoExportadorAtmos {
        let problemas = cena.problemas
        guard problemas.isEmpty else { throw ErroDoExportadorAtmos.cenaInvalida(problemas) }
        let presentes = PalcoAtmos.busesDoExportador.compactMap { buses[$0] }
        let taxa = presentes.first?.taxa ?? 44_100
        guard presentes.allSatisfy({ $0.taxa == taxa }) else { throw ErroDoExportadorAtmos.taxasDiferentes }
        let total = Int((Double(presentes.map(\.amostras).max() ?? 0) * Double(PalcoAtmos.taxa) / taxa).rounded())

        func mudo(_ audio: AudioNativo?) -> Bool {
            guard let audio, audio.amostras > 0 else { return true }
            return (0..<audio.canais).allSatisfy { c in
                audio.comCanal(c) { b in
                    var maior: Float = 0
                    vDSP_maxmgv(b.baseAddress!, 1, &maior, vDSP_Length(b.count))
                    return maior == 0
                }
            }
        }
        let mudos = PalcoAtmos.pares.flatMap { par -> [Bool] in let m = mudo(buses[par.bus]); return [m, m] }
        let blocos = BlocosDoADM.blocos(cena, total: total, mudos: mudos)

        let pasta = destino.deletingLastPathComponent()
        let temporarioFloat = pasta.appendingPathComponent(".\(destino.lastPathComponent).f32.tmp")
        let temporarioWAV = pasta.appendingPathComponent(".\(destino.lastPathComponent).tmp")
        defer { try? FileManager.default.removeItem(at: temporarioFloat) }
        do {
            let medida = try primeiraPassada(buses: buses, blocos: blocos, mudos: mudos, total: total, temporario: temporarioFloat,
                                             quadrosPorBloco: max(1, opcoes.quadrosPorBloco))
            var ganho = 1.0
            var limite: LimiteDoGanhoAtmos?
            if let lufs = medida.lufs {
                ganho = pow(10, (opcoes.alvoLUFS - lufs) / 20)
                let maximo = pow(10, opcoes.boostMaximoDB / 20)
                if ganho > maximo {
                    ganho = maximo
                    limite = .boostMaximo
                }
            } else {
                limite = .silencio
            }
            // 0,01 dB de folga para o arredondamento a 24 bits e o dither nunca passarem do teto
            let teto = pow(10, (opcoes.tetoTruePeakDBTP - 0.01) / 20)
            if medida.truePeak > 0 && medida.truePeak * ganho > teto {
                ganho = teto / medida.truePeak
                limite = .truePeak
            }
            let xml = EscritorADM.xml(total: total, blocos: blocos)
            try segundaPassada(temporario: temporarioFloat, destino: temporarioWAV, total: total, ganho: ganho, xml: xml, opcoes: opcoes)
            guard rename(temporarioWAV.path, destino.path) == 0 else {
                throw ErroDoExportadorAtmos.arquivo("não deu para renomear o temporário (\(String(cString: strerror(errno))))")
            }
            let ganhoDB = 20 * log10(ganho)
            return ResultadoDoExportadorAtmos(quadros: total, lufsIntegrado51: medida.lufs.map { $0 + ganhoDB },
                                              truePeakDBTP: medida.truePeak > 0 ? 20 * log10(medida.truePeak * ganho) : nil,
                                              ganhoGlobalDB: ganhoDB, limitadoPor: limite, objetosMudos: mudos, blocos: blocos)
        } catch {
            try? FileManager.default.removeItem(at: temporarioWAV)
            throw error
        }
    }

    // MARK: Primeira passada

    /// Os 22 canais de um bloco, a partir dos 9 buses a 48 kHz: o bed (L, R com o chão, o baixo e o lado da voz; C com o meio da voz vezes √2;
    /// o LFE com o baixo mono passa-baixa; os surrounds e os de cima em silêncio) e os objetos, cada par com o seu bus.
    private static func primeiraPassada(buses: [String: AudioNativo], blocos: [[BlocoDoObjeto]], mudos: [Bool], total: Int, temporario: URL,
                                        quadrosPorBloco: Int) throws -> (lufs: Double?, truePeak: Double) {
        let fontes = try PalcoAtmos.busesDoExportador.map { try FonteReamostrada(buses[$0]) }
        guard FileManager.default.createFile(atPath: temporario.path, contents: nil), let arquivo = try? FileHandle(forWritingTo: temporario) else {
            throw ErroDoExportadorAtmos.arquivo("não deu para criar o temporário \(temporario.lastPathComponent)")
        }
        defer { try? arquivo.close() }
        let lfe = CadeiaDeBiquads.passaBaixaDeQuartaOrdem(corteHz: PalcoAtmos.corteDoLFEHz, taxa: Double(PalcoAtmos.taxa))
        let ganhoDoLFE = pow(10, PalcoAtmos.ganhoDoLFEDB / 20)
        let medicao = MedicaoDoPalco(blocos: blocos, total: total, ignorar: mudos)
        let b = min(quadrosPorBloco, max(total, 1))
        var estereo = [[Double]](repeating: [Double](repeating: 0, count: b), count: 2)
        var lidos = [[[Double]]](repeating: [[Double]](repeating: [Double](repeating: 0, count: b), count: 2), count: fontes.count)
        var canais = [[Double]](repeating: [Double](repeating: 0, count: b), count: PalcoAtmos.totalDeCanais)
        var intercalado = [Float](repeating: 0, count: b * PalcoAtmos.totalDeCanais)
        let raiz2 = 2.0.squareRoot()

        var feito = 0
        while feito < total {
            if Task.isCancelled { throw CancellationError() }
            let m = min(b, total - feito)
            for (f, fonte) in fontes.enumerated() {
                try fonte.ler(m, em: &estereo)
                lidos[f] = estereo
            }
            let (chao, baixo, seco) = (lidos[0], lidos[1], lidos[2])
            for i in 0..<m {
                let lado = (seco[0][i] - seco[1][i]) / 2, centro = (seco[0][i] + seco[1][i]) / 2
                canais[0][i] = chao[0][i] + baixo[0][i] + lado
                canais[1][i] = chao[1][i] + baixo[1][i] - lado
                canais[2][i] = raiz2 * centro
                canais[3][i] = (baixo[0][i] + baixo[1][i]) / 2
                for c in 4..<PalcoAtmos.canaisDoBed { canais[c][i] = 0 }
            }
            canais[3].withUnsafeMutableBufferPointer { lfe.filtrar($0.baseAddress!, $0.baseAddress!, m) }
            for i in 0..<m { canais[3][i] *= ganhoDoLFE }
            for (p, _) in PalcoAtmos.pares.enumerated() {
                let par = lidos[PalcoAtmos.busesDoBed.count + p]
                for lado in 0..<2 {
                    let c = PalcoAtmos.canaisDoBed + 2 * p + lado
                    for i in 0..<m { canais[c][i] = mudos[2 * p + lado] ? 0 : par[lado][i] }
                }
            }

            medicao.adicionar(canais, m)

            intercalado.withUnsafeMutableBufferPointer { saida in
                for c in 0..<PalcoAtmos.totalDeCanais {
                    canais[c].withUnsafeBufferPointer { vDSP_vdpsp($0.baseAddress!, 1, saida.baseAddress! + c, vDSP_Stride(PalcoAtmos.totalDeCanais), vDSP_Length(m)) }
                }
            }
            do {
                try intercalado.withUnsafeBytes { try arquivo.write(contentsOf: Data(bytes: $0.baseAddress!, count: m * PalcoAtmos.totalDeCanais * 4)) }
            } catch {
                throw ErroDoExportadorAtmos.arquivo("não deu para gravar o temporário: \(error.localizedDescription)")
            }
            feito += m
        }
        return medicao.finalizar()
    }

    // MARK: Segunda passada

    private static func segundaPassada(temporario: URL, destino: URL, total: Int, ganho: Double, xml: String,
                                       opcoes: OpcoesDoExportadorAtmos) throws {
        guard let leitura = try? FileHandle(forReadingFrom: temporario) else { throw ErroDoExportadorAtmos.arquivo("o temporário sumiu") }
        defer { try? leitura.close() }
        guard FileManager.default.createFile(atPath: destino.path, contents: nil), let saida = try? FileHandle(forWritingTo: destino) else {
            throw ErroDoExportadorAtmos.arquivo("não deu para criar \(destino.lastPathComponent)")
        }
        defer { try? saida.close() }
        let canais = PalcoAtmos.totalDeCanais
        let bytesPorQuadro = canais * 3
        let tamanhoDoData = UInt64(total) * UInt64(bytesPorQuadro)

        var cabecalho = Data()
        cabecalho.append(contentsOf: Array("RF64".utf8))
        cabecalho.anexar(UInt32.max)
        cabecalho.append(contentsOf: Array("WAVE".utf8))
        cabecalho.append(contentsOf: Array("ds64".utf8))
        cabecalho.anexar(UInt32(28))
        cabecalho.append(contentsOf: [UInt8](repeating: 0, count: 28))  // os tamanhos de 64 bits, gravados no fim
        let bext = EscritorADM.bext(data: opcoes.dataDeOrigem)
        cabecalho.append(contentsOf: Array("bext".utf8))
        cabecalho.anexar(UInt32(bext.count))
        cabecalho.append(bext)
        let fmt = EscritorADM.fmt()
        cabecalho.append(contentsOf: Array("fmt ".utf8))
        cabecalho.anexar(UInt32(fmt.count))
        cabecalho.append(fmt)
        cabecalho.append(contentsOf: Array("data".utf8))
        cabecalho.anexar(UInt32.max)

        var dither = GeradorDoDither(semente: opcoes.sementeDoDither)
        let escala = 8_388_608.0 * ganho
        do {
            try saida.write(contentsOf: cabecalho)
            let b = min(max(1, opcoes.quadrosPorBloco), max(total, 1))
            var bytes = [UInt8](repeating: 0, count: b * bytesPorQuadro)
            var feito = 0
            while feito < total {
                if Task.isCancelled { throw CancellationError() }
                let m = min(b, total - feito)
                guard let dados = try leitura.read(upToCount: m * canais * 4), dados.count == m * canais * 4 else {
                    throw ErroDoExportadorAtmos.arquivo("o temporário acabou antes da hora")
                }
                dados.withUnsafeBytes { cru in
                    let f = cru.bindMemory(to: Float.self)
                    bytes.withUnsafeMutableBufferPointer { saidaBytes in
                        for k in 0..<(m * canais) {
                            let d = dither.tpdf()  // um sorteio por amostra de cada canal, sempre: a sequência não depende do bloco
                            let x = f[k]
                            var q: Int32 = 0
                            if x != 0 {
                                q = Int32(max(-8_388_608, min(8_388_607, (Double(x) * escala + d).rounded())))
                            }
                            let u = UInt32(bitPattern: q)
                            saidaBytes[3 * k] = UInt8(truncatingIfNeeded: u)
                            saidaBytes[3 * k + 1] = UInt8(truncatingIfNeeded: u >> 8)
                            saidaBytes[3 * k + 2] = UInt8(truncatingIfNeeded: u >> 16)
                        }
                    }
                }
                try bytes.withUnsafeBytes { try saida.write(contentsOf: Data(bytes: $0.baseAddress!, count: m * bytesPorQuadro)) }
                feito += m
            }
            // o data tem 66 bytes por quadro, sempre par; o axml pode ser ímpar
            var resto = Data()
            let xmlBytes = Data(xml.utf8)
            resto.append(contentsOf: Array("axml".utf8))
            resto.anexar(UInt32(xmlBytes.count))
            resto.append(xmlBytes)
            if xmlBytes.count % 2 == 1 { resto.append(0) }
            let chna = EscritorADM.chna()
            resto.append(contentsOf: Array("chna".utf8))
            resto.anexar(UInt32(chna.count))
            resto.append(chna)
            try saida.write(contentsOf: resto)
            let tamanhoDoArquivo = try saida.offset()
            var ds64 = Data()
            ds64.anexar(tamanhoDoArquivo - 8)
            ds64.anexar(tamanhoDoData)
            ds64.anexar(UInt64(total))
            ds64.anexar(UInt32(0))
            try saida.seek(toOffset: 20)
            try saida.write(contentsOf: ds64)
            try saida.synchronize()
        } catch let erro as ErroDoExportadorAtmos {
            throw erro
        } catch let erro as CancellationError {
            throw erro
        } catch {
            throw ErroDoExportadorAtmos.arquivo(error.localizedDescription)
        }
    }
}
