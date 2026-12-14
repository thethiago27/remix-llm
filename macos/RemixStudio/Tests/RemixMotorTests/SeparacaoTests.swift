import Accelerate
import CryptoKit
import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefas 25.1 e 25.2: separação com o demucs.cpp. Os pesos são os gerados na tarefa 2.10 (`.stems/referencias/pesos/`), usados só se
// o tamanho e o SHA-256 conferirem com os fixados no `GerenciadorDePesos`. Sem eles (clone limpo), as suítes ficam desligadas.

enum PesosLocais {
    static let url = Referencias.local("pesos/ggml-model-htdemucs-4s-f16.bin")

    /// Conferidos uma vez por processo: tamanho e SHA-256 do `PesoDoModelo.htdemucs`.
    static let conferidos: Bool = {
        guard let atributos = try? FileManager.default.attributesOfItem(atPath: url.path),
              (atributos[.size] as? NSNumber)?.int64Value == 83_994_361,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let bloco = try? handle.read(upToCount: 1 << 20), !bloco.isEmpty { hasher.update(data: bloco) }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return hex == "72b17c42d308982ddb5069bc3bf48b81a5aac4cb6516e4366c0fa7cef6df0064"
    }()
}

extension PesosLocais {
    /// B1: os testes pedidos por `REMIX_TESTES_LENTOS`, `REMIX_MEDIR` ou `REMIX_AUDICAO` ligam só pela variável; sem os pesos, reprovam alto
    /// (a suíte normal continua desligando os seus sem os pesos, como combinado).
    static func exigir() throws {
        try #require(conferidos, "pesos ausentes ou com hash errado em \(url.path) (83.994.361 bytes e o SHA-256 do GerenciadorDePesos): a variável pediu testes que separam")
    }
}

/// Os bits de cada canal de cada stem, para comparar duas separações sem tolerância.
func bitsDosStems(_ s: StemsSeparados) -> [[[UInt32]]] {
    [s.drums, s.bass, s.other, s.vocals].map { a in (0..<a.canais).map { a.copiarCanal($0).map(\.bitPattern) } }
}

/// Quantas amostras diferem, bit a bit, entre duas separações (0 = iguais). Não imprime os vetores.
func amostrasDiferentes(_ a: StemsSeparados, _ b: StemsSeparados) -> Int {
    zip(bitsDosStems(a), bitsDosStems(b)).reduce(0) { total, par in
        total + zip(par.0, par.1).reduce(0) { $0 + zip($1.0, $1.1).filter { $0 != $1 }.count + abs($1.0.count - $1.1.count) }
    }
}

/// `segundos` da música de teste a partir de `inicio` (50 s cai no refrão, com os 4 stems tocando), em estéreo a 44.100 Hz,
/// e os 4 stems do gerador no mesmo trecho.
func trechoDaMusicaDeTeste(_ motor: MotorNativo, inicio: Double = 50, segundos: Double) async throws -> (mix: AudioNativo, stems: StemsSeparados) {
    let (mix, stems) = try await motor.gerarMusicaDeTeste()
    func estereo(_ a: AudioNativo) async throws -> AudioNativo {
        try await motor.converter(try a.recorte(inicio: inicio, fim: inicio + segundos), taxa: 44100, canais: 2)
    }
    return (try await estereo(mix), StemsSeparados(drums: try await estereo(stems.drums), bass: try await estereo(stems.bass),
                                                    other: try await estereo(stems.other), vocals: try await estereo(stems.vocals)))
}

/// Correlação de Pearson entre dois áudios (todos os canais em sequência).
func correlacao(_ a: AudioNativo, _ b: AudioNativo) -> Double {
    var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0, n = 0.0
    for c in 0..<min(a.canais, b.canais) {
        let x = a.copiarCanal(c), y = b.copiarCanal(c)
        for i in 0..<min(x.count, y.count) {
            let u = Double(x[i]), v = Double(y[i])
            sa += u; sb += v; saa += u * u; sbb += v * v; sab += u * v; n += 1
        }
    }
    let cov = sab - sa * sb / n, va = saa - sa * sa / n, vb = sbb - sb * sb / n
    return va > 0 && vb > 0 ? cov / (va * vb).squareRoot() : 0
}

@Suite("Separação com o demucs.cpp (pesos locais)", .serialized, .enabled(if: PesosLocais.conferidos))
struct SeparacaoComPesosTests {
    @Test("a mesma entrada gera os mesmos stems, bit a bit, com 1 segmento e com 2 em paralelo (semente fixa do deslocamento)")
    func determinismo() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, _) = try await trechoDaMusicaDeTeste(motor, segundos: 3)
        for segmentos in [1, 2] {
            let opcoes = OpcoesDaSeparacao(segmentos: segmentos)
            let primeira = try await motor.separar(mix, pesos: PesosLocais.url, opcoes: opcoes)
            let segunda = try await motor.separar(mix, pesos: PesosLocais.url, opcoes: opcoes)
            let diferentes = amostrasDiferentes(primeira, segunda)
            #expect(diferentes == 0, "\(segmentos) segmento(s): duas separações da mesma entrada diferem em \(diferentes) amostras")
        }
    }

    @Test("os stems saem no tamanho e na taxa do mix, na ordem drums, bass, other, vocals: a bateria e o baixo ficam mais parecidos com a origem deles")
    func tamanhoTaxaEOrdem() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, origem) = try await trechoDaMusicaDeTeste(motor, segundos: 6)
        var fracoes: [Double] = []
        let caixa = CaixaDeFracoes()
        let s = try await motor.separar(mix, pesos: PesosLocais.url, opcoes: OpcoesDaSeparacao(segmentos: 2)) { caixa.anotar($0.fracao) }
        fracoes = caixa.valores
        let separados = [s.drums, s.bass, s.other, s.vocals], originais = [origem.drums, origem.bass, origem.other, origem.vocals]
        for (nome, stem) in zip(["drums", "bass", "other", "vocals"], separados) {
            #expect(stem.amostras == mix.amostras && stem.taxa == 44100 && stem.canais == 2, "\(nome): \(stem.canais) canais, \(stem.amostras) amostras, \(stem.taxa) Hz")
        }
        // a "voz" sintética do gerador não é reconhecida como voz pelo htdemucs (correlação ~0 com todos os stems): a ordem é
        // conferida pela bateria e pelo baixo, que ele separa bem
        for (k, nome) in ["drums", "bass"].enumerated() {
            let propria = correlacao(separados[k], originais[k])
            let outras = (0..<4).filter { $0 != k }.map { correlacao(separados[k], originais[$0]) }
            #expect(propria > (outras.max() ?? 0), "\(nome): correlação com a própria origem \(propria), com as outras \(outras)")
        }
        #expect(fracoes.last == 1.0, "o progresso não chegou a 1")
        #expect(zip(fracoes, fracoes.dropFirst()).allSatisfy { $0 <= $1 + 1e-9 }, "o progresso andou para trás: \(fracoes)")
    }

    @Test("silêncio separa em quatro stems de zeros, sem NaN")
    func silencio() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let mudo = try AudioNativo.construir(canais: 2, amostras: 44100 * 2, taxa: 44100) { _, _ in }
        for segmentos in [1, 2] {
            let s = try await motor.separar(mudo, pesos: PesosLocais.url, opcoes: OpcoesDaSeparacao(segmentos: segmentos))
            for stem in [s.drums, s.bass, s.other, s.vocals] {
                #expect((0..<2).allSatisfy { stem.copiarCanal($0).allSatisfy { $0 == 0 } })
            }
        }
    }
}

/// Junta as frações do callback de progresso, que chega de outra thread.
final class CaixaDeFracoes: @unchecked Sendable {
    private let trava = NSLock()
    private var lista: [Double] = []
    func anotar(_ f: Double) { trava.lock(); lista.append(f); trava.unlock() }
    var valores: [Double] { trava.lock(); defer { trava.unlock() }; return lista }
}

@Suite("rm_separar: entradas e erros")
struct SeparacaoEntradasTests {
    @Test("pesos ausentes dão erro de arquivo; mix mono, a 22.050 Hz ou opções inválidas dão erro de entrada; os stems ficam nulos")
    func erros() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let estereo = try AudioNativo.construir(canais: 2, amostras: 44100, taxa: 44100) { _, b in for i in b.indices { b[i] = Float(sin(Double(i) * 0.05)) * 0.3 } }
        let inexistente = FileManager.default.temporaryDirectory.appendingPathComponent("nao-existe-\(UUID().uuidString).bin")
        await #expect(throws: ErroDoMotor.arquivo("Não foi possível abrir os pesos do htdemucs (\(inexistente.path)).")) {
            _ = try await motor.separar(estereo, pesos: inexistente)
        }
        let lixo = FileManager.default.temporaryDirectory.appendingPathComponent("pesos-lixo-\(UUID().uuidString).bin")
        try Data("isto não é um ggml".utf8).write(to: lixo)
        defer { try? FileManager.default.removeItem(at: lixo) }
        await #expect(throws: ErroDoMotor.arquivo("Os pesos do htdemucs são inválidos (\(lixo.path)).")) {
            _ = try await motor.separar(estereo, pesos: lixo)
        }
        let mono = try AudioNativo.construir(canais: 1, amostras: 44100, taxa: 44100) { _, _ in }
        await #expect(throws: ErroDoMotor.entrada("rm_separar: o mix precisa ser estéreo a 44.100 Hz.")) {
            _ = try await motor.separar(mono, pesos: lixo)
        }
        let a22k = try AudioNativo.construir(canais: 2, amostras: 22050, taxa: 22050) { _, _ in }
        await #expect(throws: ErroDoMotor.entrada("rm_separar: o mix precisa ser estéreo a 44.100 Hz.")) {
            _ = try await motor.separar(a22k, pesos: lixo)
        }

        // pela ABI: opções inválidas e os quatro stems nulos depois do erro
        let motorC = rm_motor_criar(nil)
        defer { rm_motor_destruir(motorC) }
        for opcoes in [#"{"segmentos": 0}"#, #"{"segmentos": "4"}"#, #"{"blas_multithread": 1}"#, "[1]", "{"] {
            var stems: [OpaquePointer?] = [OpaquePointer(bitPattern: 1), nil, nil, nil]
            var erro: OpaquePointer?
            let status = stems.withUnsafeMutableBufferPointer { rm_separar(motorC, nil, lixo.path, estereo.handle, opcoes, $0.baseAddress, &erro) }
            #expect(status == RM_ERRO_ENTRADA, "\(opcoes)")
            #expect(stems.allSatisfy { $0 == nil })
            _ = consumir(erro)
        }
    }

    @Test("os segmentos efetivos caem quando a música é curta: cada um precisa de 1,5 s e o último de 0,75 s")
    func segmentosEfetivos() throws {
        func efetivos(_ amostras: Int, _ pedidos: Int) throws -> Int {
            let r = try diagnosticar("separacao_segmentos_efetivos", #"{"amostras": \#(amostras), "segmentos": \#(pedidos)}"#)
            return r["segmentos"] as! Int
        }
        #expect(try efetivos(44100 * 200, 8) == 8)
        #expect(try efetivos(44100 * 200, 1) == 1)
        #expect(try efetivos(66150 * 2, 2) == 2)        // 2 segmentos de exatamente 1,5 s
        #expect(try efetivos(66150 * 2 - 2, 2) == 1)    // dois a menos e o primeiro fica com menos de 1,5 s
        #expect(try efetivos(44100 * 4, 4) == 2)        // 4 s: 2 segmentos de 2 s
        #expect(try efetivos(100, 8) == 1)
    }

    // H1: com 2 ou mais segmentos, as threads do Accelerate disputam com as dos segmentos (tabela da 25.7: 2 segmentos levam 150,4 s
    // com o BLAS multithread e 122,7 s com o de uma thread; 8, 113,6 s contra 94,2 s); com 1 segmento, o multithread é 2,9 vezes mais rápido.
    @Test("com 2 ou mais segmentos o BLAS roda numa thread só e com 1 segmento, multithread; o valor explícito vale e vai assim para o rm_separar")
    func blasPeloNumeroDeSegmentos() {
        for segmentos in OpcoesDaSeparacao.segmentosOferecidos {
            let opcoes = OpcoesDaSeparacao(segmentos: segmentos)
            #expect(opcoes.blasMultithread == (segmentos == 1), "\(segmentos) segmento(s)")
            #expect(opcoes.json == #"{"segmentos": \#(segmentos), "blas_multithread": \#(segmentos == 1)}"#)
        }
        #expect(OpcoesDaSeparacao().blasMultithread, "o padrão do app (1 segmento) é multithread")
        #expect(OpcoesDaSeparacao(segmentos: 4, blasMultithread: true).blasMultithread, "o valor explícito (a medição da 25.7) vale")
        #expect(!OpcoesDaSeparacao(segmentos: 1, blasMultithread: false).blasMultithread)
    }
}
