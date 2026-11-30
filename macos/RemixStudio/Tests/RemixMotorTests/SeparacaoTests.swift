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

    // A3: a junção dos segmentos em paralelo (`separacao.cpp`, o mesmo laço para qualquer número) contra 1 segmento, em 10 s de música real,
    // pela SNR e pelo nível dos 4 stems juntos. Metas calibradas em Guess e confirmadas em Hot & Sexy (`segmentos_contra_um` no manifesto).
    // Só 2 segmentos: cada segmento em paralelo aloca os buffers de um trecho de 7,8 s do demucs.cpp, seja qual for o tamanho do áudio.
    // Medido em 10 s: 1 segmento, +3,0 GB; 2 segmentos, +4,9 GB. Pela mesma conta, 4 e 8 pediriam cerca de 9 e 16 GB, e a máquina tinha
    // 6 GB livres (fase6-correcoes.md). Shortcut: com memória para isso, a lista vira [2, 4]; 8 também pede trechos de 12 s ou mais.
    @Test("2 segmentos em paralelo dão os stems de 1 segmento, pela SNR e pelo nível, em 10 s de Guess (calibração) e de Hot & Sexy (confirmação)",
          .enabled(if: MusicaReal.todas.allSatisfy(\.temMP3)), arguments: MusicaReal.todas.map(\.chave))
    func segmentosContraUm(chave: String) async throws {
        let musica = try #require(MusicaReal.todas.first { $0.chave == chave })
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let mix = try (try await mixDaSeparacao(try #require(try musica.mp3DoMix()), motor: motor)).recorte(inicio: 60, fim: 70)
        let um = try await motor.separar(mix, pesos: PesosLocais.url, opcoes: OpcoesDaSeparacao(segmentos: 1))
        let metas = try manifestoDaSeparacao()["segmentos_contra_um"] as? [String: Any]
        for segmentos in [2] {
            let efetivos = try diagnosticar("separacao_segmentos_efetivos", #"{"amostras": \#(mix.amostras), "segmentos": \#(segmentos)}"#)["segmentos"] as? Int
            #expect(efetivos == segmentos, "10 s com \(segmentos) segmentos pedidos rodam com \(String(describing: efetivos))")
            let varios = try await motor.separar(mix, pesos: PesosLocais.url, opcoes: OpcoesDaSeparacao(segmentos: segmentos))
            let (snr, nivel) = compararComUmSegmento(um, varios)
            print(String(format: "SEGMENTOS %@ 60–70 s, %d contra 1: SNR %.2f dB, nível %+.3f dB", chave, segmentos, snr, nivel))
            guard let metaDaSNR = metas?["meta_snr_db"] as? Double, let toleranciaDoNivel = metas?["tolerancia_nivel_db"] as? Double else {
                Issue.record("sem segmentos_contra_um (meta_snr_db e tolerancia_nivel_db) no manifesto: \(chave), \(segmentos) segmentos, SNR \(snr) dB, nível \(nivel) dB")
                continue
            }
            #expect(snr >= metaDaSNR, "\(chave), \(segmentos) contra 1 segmento: SNR \(snr) dB abaixo da meta \(metaDaSNR) dB")
            #expect(abs(nivel) <= toleranciaDoNivel, "\(chave), \(segmentos) contra 1 segmento: nível \(nivel) dB, fora de ±\(toleranciaDoNivel) dB")
        }
    }
}

/// A SNR e o nível dos stems de `varios` segmentos contra os de 1 segmento, somando os 4 stems e os canais (A3): a SNR da diferença e
/// 10·log10 da energia de `varios` sobre a de `um` (−6 dB é metade da amplitude).
func compararComUmSegmento(_ um: StemsSeparados, _ varios: StemsSeparados) -> (snr: Double, nivel: Double) {
    var sinal = 0.0, energia = 0.0, erro = 0.0
    for (a, b) in zip([um.drums, um.bass, um.other, um.vocals], [varios.drums, varios.bass, varios.other, varios.vocals]) {
        for c in 0..<a.canais {
            let x = a.copiarCanal(c)
            var y = b.copiarCanal(c)
            sinal += produtoInterno(x, x)
            energia += produtoInterno(y, y)
            let n = min(x.count, y.count)
            y.withUnsafeMutableBufferPointer { py in x.withUnsafeBufferPointer { px in
                vDSP_vsub(px.baseAddress!, 1, py.baseAddress!, 1, py.baseAddress!, 1, vDSP_Length(n))  // y -= x
            } }
            erro += produtoInterno(y, y)
        }
    }
    return (erro > 0 ? 10 * log10(sinal / erro) : .infinity, 10 * log10(energia / sinal))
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

// Tarefa 25.6 (REMIX_TESTES_LENTOS=1): a música sintética e as duas músicas reais separadas inteiras, com as opções padrão do app
// (`OpcoesDaSeparacao()`), e a SNR de cada stem contra os stems do Python acima da meta calibrada no manifesto
// (`tolerancias_definitivas.primitivas.separacao`). Na música sintética, os "stems do Python" são os do gerador da GUI
// (`web._gerar_musica_demo`), que é o que o Python usa para ela; nas reais, os do Demucs 4.1.0 em `.stems/htdemucs/`.
// Os stems nativos ficam em `~/Library/Caches/RemixStudio/audicao/fase6/` (fora dos caches do app), onde a tarefa 25.8 os reaproveita.

let testesLentosLigados = ProcessInfo.processInfo.environment["REMIX_TESTES_LENTOS"] == "1"

enum PastaDaFase6 {
    static let raiz = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/RemixStudio/audicao/fase6", directoryHint: .isDirectory)
    static var caches: GerenciadorDeCaches { GerenciadorDeCaches(raiz: raiz.appending(path: "caches", directoryHint: .isDirectory)) }
    static var observado: URL { raiz.appending(path: "snr_observado.json") }
}

/// SNR em dB de `estimado` contra `referencia`, somando os canais; uma referência mono vale para os dois canais do estimado.
/// `ganho`: a SNR depois do ganho de mínimos quadrados (o Demucs do Python reescala o stem que passaria de 0 dBFS).
func snrDoStem(referencia: AudioNativo, estimado: AudioNativo) -> (snr: Double, comGanho: Double) {
    var sinal = 0.0, erro = 0.0, cruzado = 0.0, energiaEstimada = 0.0
    let n = min(referencia.amostras, estimado.amostras)
    for c in 0..<estimado.canais {
        let r = referencia.copiarCanal(min(c, referencia.canais - 1)), e = estimado.copiarCanal(c)
        for i in 0..<n {
            let a = Double(r[i]), b = Double(e[i])
            sinal += a * a; erro += (a - b) * (a - b); cruzado += a * b; energiaEstimada += b * b
        }
    }
    let ganho = energiaEstimada > 0 ? cruzado / energiaEstimada : 0
    let erroComGanho = sinal - 2 * ganho * cruzado + ganho * ganho * energiaEstimada
    func db(_ s: Double, _ e: Double) -> Double { e > 0 ? 10 * log10(s / e) : .infinity }
    return (db(sinal, erro), db(sinal, max(erroComGanho, 0)))
}

/// O bloco `tolerancias_definitivas.primitivas.separacao` do manifesto.
func manifestoDaSeparacao() throws -> [String: Any] {
    let primitivas = (try Referencias.manifesto()["tolerancias_definitivas"] as? [String: Any])?["primitivas"] as? [String: Any]
    return try #require(primitivas?["separacao"] as? [String: Any])
}

/// As metas calibradas do manifesto: `metas_db[musica][stem]` (SNR simples) ou `metas_com_ganho_db` (depois do ganho de mínimos quadrados).
func metasDeSeparacao(_ chave: String = "metas_db") throws -> [String: [String: Double]] {
    (try manifestoDaSeparacao()[chave] as? [String: [String: Double]]) ?? [:]
}

/// Acrescenta as SNR observadas de uma música ao `snr_observado.json` (para calibrar e registrar a meta).
func registrarObservado(_ musica: String, _ valores: [String: [String: Double]]) throws {
    var tudo = (try? JSONSerialization.jsonObject(with: Data(contentsOf: PastaDaFase6.observado)) as? [String: Any]) ?? [:]
    tudo[musica] = valores
    try FileManager.default.createDirectory(at: PastaDaFase6.raiz, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: tudo, options: [.prettyPrinted, .sortedKeys]).write(to: PastaDaFase6.observado, options: .atomic)
}

/// Σ a[i]·b[i] em Double, em blocos de 65.536 amostras (o vDSP soma em float só dentro do bloco).
func produtoInterno(_ a: [Float], _ b: [Float]) -> Double {
    let n = min(a.count, b.count)
    var total = 0.0
    a.withUnsafeBufferPointer { pa in
        b.withUnsafeBufferPointer { pb in
            var inicio = 0
            while inicio < n {
                let k = min(1 << 16, n - inicio)
                var parcial: Float = 0
                vDSP_dotpr(pa.baseAddress! + inicio, 1, pb.baseAddress! + inicio, 1, &parcial, vDSP_Length(k))
                total += Double(parcial)
                inicio += k
            }
        }
    }
    return total
}

/// O RMS de todos os canais, em dBFS (−∞ para um áudio só de zeros).
func rmsDBFS(_ a: AudioNativo) -> Double {
    let energia = (0..<a.canais).reduce(0.0) { total, c in let x = a.copiarCanal(c); return total + produtoInterno(x, x) }
    return 10 * log10(energia / Double(a.canais * a.amostras))
}

/// A SNR em dB do mix contra a soma dos stems, somando os canais: um stem que some ou muda de nível tira a parte dele da soma (A1).
func snrDaSoma(_ stems: [AudioNativo], mix: AudioNativo) -> Double {
    var sinal = 0.0, erro = 0.0
    for c in 0..<mix.canais {
        let m = mix.copiarCanal(c)
        var resto = m
        for stem in stems {
            let x = stem.copiarCanal(c)
            let n = min(resto.count, x.count)
            resto.withUnsafeMutableBufferPointer { r in x.withUnsafeBufferPointer { px in
                vDSP_vsub(px.baseAddress!, 1, r.baseAddress!, 1, r.baseAddress!, 1, vDSP_Length(n))  // resto -= x
            } }
        }
        sinal += produtoInterno(m, m)
        erro += produtoInterno(resto, resto)
    }
    return erro > 0 ? 10 * log10(sinal / erro) : .infinity
}

/// O nível de cada stem pelo mix (A2), em dB: com c, os ganhos de mínimos quadrados que refazem o mix com os stems (mix ≈ Σ c·stem),
/// o nível é −20·log10(c). −6 dB quer dizer que o stem saiu com metade da amplitude que refaz o mix. Não depende da referência, que o
/// Python reescalou. Um stem só de zeros fica fora do sistema (nan), e um ganho que não é positivo também dá nan.
func niveisPeloMix(_ stems: [AudioNativo], mix: AudioNativo) -> [Double] {
    let n = stems.count
    var g = [[Double]](repeating: [Double](repeating: 0, count: n), count: n), b = [Double](repeating: 0, count: n)
    for c in 0..<mix.canais {
        let m = mix.copiarCanal(c), x = stems.map { $0.copiarCanal(c) }
        for i in 0..<n {
            b[i] += produtoInterno(x[i], m)
            for j in i..<n { g[i][j] += produtoInterno(x[i], x[j]) }
        }
    }
    let usados = (0..<n).filter { g[$0][$0] > 0 }
    // eliminação de Gauss com pivô parcial no sistema dos stems com energia (4×4 no máximo)
    var a = usados.map { i in usados.map { j in g[min(i, j)][max(i, j)] } + [b[i]] }
    let k = usados.count
    for col in 0..<k {
        let pivo = (col..<k).max { abs(a[$0][col]) < abs(a[$1][col]) } ?? col
        a.swapAt(col, pivo)
        for linha in (col + 1)..<k {
            let f = a[linha][col] / a[col][col]
            for j in col...k { a[linha][j] -= f * a[col][j] }
        }
    }
    var ganhos = [Double](repeating: .nan, count: k)
    for linha in stride(from: k - 1, through: 0, by: -1) {
        let resto = ((linha + 1)..<k).reduce(a[linha][k]) { $0 - a[linha][$1] * ganhos[$1] }
        ganhos[linha] = resto / a[linha][linha]
    }
    var niveis = [Double](repeating: .nan, count: n)
    for (posicao, i) in usados.enumerated() where ganhos[posicao] > 0 { niveis[i] = -20 * log10(ganhos[posicao]) }
    return niveis
}

/// O que a conferência mede numa música. Por stem: a SNR simples (`snr_db`) e a SNR com ganho (`snr_com_ganho_db`) contra a referência, o
/// RMS (`rms_dbfs`) e o nível pelo mix (`nivel_db`). Em `soma`: a SNR do mix (o que a separação recebeu) contra a soma dos 4 stems nativos
/// (`snr_contra_mix_db`).
func medirSeparacao(nativos: [String: AudioNativo], referencias: [String: AudioNativo], mix: AudioNativo) throws -> [String: [String: Double]] {
    var observado: [String: [String: Double]] = [:]
    let estimados = try Stems.doDemucs.map { try #require(nativos[$0]) }
    let niveis = niveisPeloMix(estimados, mix: mix)
    for (k, nome) in Stems.doDemucs.enumerated() {
        let (snr, comGanho) = snrDoStem(referencia: try #require(referencias[nome]), estimado: estimados[k])
        observado[nome] = ["snr_db": snr, "snr_com_ganho_db": comGanho, "rms_dbfs": rmsDBFS(estimados[k]), "nivel_db": niveis[k]]
    }
    observado["soma"] = ["snr_contra_mix_db": snrDaSoma(estimados, mix: mix)]
    return observado
}

/// As falhas de uma música contra o manifesto, uma frase por falha (vazio: passou). Valem para todo stem a energia mínima e, para a música,
/// a soma dos 4 stems contra o mix; o nível pelo mix e as metas de SNR valem para os stems fora de `nao_se_aplica`, que guarda o motivo de
/// cada exceção.
func falhasDaSeparacao(_ musica: String, _ observado: [String: [String: Double]]) throws -> [String] {
    let separacao = try manifestoDaSeparacao()
    let naoSeAplica = (separacao["nao_se_aplica"] as? [String: [String: String]])?[musica] ?? [:]
    let pisoDoRMS = try #require((separacao["energia_minima"] as? [String: Any])?["rms_minimo_dbfs"] as? Double)
    let metaDaSoma = try #require((separacao["soma_dos_stems"] as? [String: Any])?["meta_db"] as? Double)
    let toleranciaDoNivel = try #require((separacao["nivel_pelo_mix"] as? [String: Any])?["tolerancia_db"] as? Double)
    var falhas: [String] = []
    for nome in Stems.doDemucs {
        let rms = try #require(observado[nome]?["rms_dbfs"])
        if !(rms >= pisoDoRMS) { falhas.append("\(musica)/\(nome): mudo, RMS \(rms) dBFS abaixo do piso \(pisoDoRMS) dBFS") }
    }
    for nome in Stems.doDemucs where naoSeAplica[nome] == nil {
        let nivel = try #require(observado[nome]?["nivel_db"])
        if !(abs(nivel) <= toleranciaDoNivel) { falhas.append("\(musica)/\(nome): nível \(nivel) dB pelo mix, fora de ±\(toleranciaDoNivel) dB") }
    }
    let soma = try #require(observado["soma"]?["snr_contra_mix_db"])
    if !(soma >= metaDaSoma) { falhas.append("\(musica)/soma: o mix contra a soma dos 4 stems dá \(soma) dB, abaixo da meta \(metaDaSoma) dB") }
    // a SNR simples e a SNR depois do ganho de mínimos quadrados (o Python reescalou os stems que passavam de 0 dBFS)
    for (campo, chaveDasMetas) in [("snr_db", "metas_db"), ("snr_com_ganho_db", "metas_com_ganho_db")] {
        let metas = try metasDeSeparacao(chaveDasMetas)[musica] ?? [:]
        for nome in Stems.doDemucs where naoSeAplica[nome] == nil {
            let snr = try #require(observado[nome]?[campo])
            guard let meta = metas[nome] else { falhas.append("\(musica)/\(nome): sem \(chaveDasMetas) no manifesto (observado \(snr) dB)"); continue }
            if !(snr >= meta) { falhas.append("\(musica)/\(nome): \(campo) \(snr) dB abaixo da meta \(meta) dB") }
        }
    }
    return falhas
}

/// 10 s do refrão da música de teste como uma separação perfeita: o mix e os stems do gerador, em estéreo.
func separacaoPerfeita(_ motor: MotorNativo) async throws -> (mix: AudioNativo, stems: [String: AudioNativo]) {
    let (mix, s) = try await trechoDaMusicaDeTeste(motor, segundos: 10)
    return (mix, ["drums": s.drums, "bass": s.bass, "other": s.other, "vocals": s.vocals])
}

@Suite("Conferência da separação: um stem mudo ou no nível errado reprova (achados A1 e A2)")
struct ConferenciaDaSeparacaoTests {
    @Test("um stem só de zeros reprova na conferência da música sintética, seja qual for o stem; a separação perfeita passa")
    func stemMudoReprova() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await separacaoPerfeita(motor)
        let perfeita = try falhasDaSeparacao("sintetica", try medirSeparacao(nativos: stems, referencias: stems, mix: mix))
        #expect(perfeita.isEmpty, "\(perfeita)")
        let mudo = try AudioNativo.construir(canais: 2, amostras: mix.amostras, taxa: 44100) { _, _ in }
        for nome in Stems.doDemucs {
            var nativos = stems
            nativos[nome] = mudo
            let falhas = try falhasDaSeparacao("sintetica", try medirSeparacao(nativos: nativos, referencias: stems, mix: mix))
            #expect(falhas.contains { $0.hasPrefix("sintetica/\(nome):") }, "\(nome) só de zeros passou na sintética: \(falhas)")
        }
    }

    // Com as metas de Guess, onde os 4 stems têm nível conferido: a meta simples da bateria de lá (1,9 dB) aceita um stem com metade do ganho.
    @Test("um stem com metade do ganho (−6 dB) reprova pelo nível, mesmo com a SNR com ganho perfeita, seja qual for o stem")
    func stemComMetadeDoGanhoReprova() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await separacaoPerfeita(motor)
        let perfeita = try falhasDaSeparacao("guess", try medirSeparacao(nativos: stems, referencias: stems, mix: mix))
        #expect(perfeita.isEmpty, "\(perfeita)")
        for nome in Stems.doDemucs {
            let stem = try #require(stems[nome])
            var nativos = stems
            nativos[nome] = try stem.recorte(inicio: 0, fim: stem.duracao, ganhoDB: -20 * log10(2.0))
            let medida = try medirSeparacao(nativos: nativos, referencias: stems, mix: mix)
            #expect((medida[nome]?["snr_com_ganho_db"] ?? 0) > 100, "\(nome): só reescalado, a SNR com ganho fica perfeita")
            let falhas = try falhasDaSeparacao("guess", medida)
            #expect(falhas.contains { $0.hasPrefix("guess/\(nome): nível") }, "\(nome) com metade do ganho passou pelo nível: \(falhas)")
        }
    }

    @Test("nenhuma meta de SNR do manifesto fica em 0 dB ou abaixo: 0 dB é a nota exata de um stem mudo, nas duas SNR")
    func nenhumaMetaPassaUmStemMudo() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await separacaoPerfeita(motor)
        let mudo = try AudioNativo.construir(canais: 2, amostras: mix.amostras, taxa: 44100) { _, _ in }
        let nota = snrDoStem(referencia: try #require(stems["drums"]), estimado: mudo)
        #expect(nota.snr == 0 && nota.comGanho == 0, "a SNR de um stem mudo: \(nota)")
        for chave in ["metas_db", "metas_com_ganho_db"] {
            for (musica, metas) in try metasDeSeparacao(chave) {
                for (stem, meta) in metas { #expect(meta > 0, "\(chave).\(musica).\(stem) = \(meta) dB: um stem mudo passa") }
            }
        }
    }
}

/// O que a separação recebe de um arquivo: decodificado e convertido para 44.100 Hz estéreo, como no `SeparadorNativo`.
func mixDaSeparacao(_ arquivo: URL, motor: MotorNativo) async throws -> AudioNativo {
    try await motor.converter(try await motor.decodificar(arquivo), taxa: 44100, canais: 2)
}

/// `medirSeparacao` dos stems nativos lidos dos WAV float32; imprime e devolve os valores.
func medirSNR(_ musica: String, referencias: [String: AudioNativo], nativos: Stems, mix: AudioNativo, motor: MotorNativo) async throws -> [String: [String: Double]] {
    var estimados: [String: AudioNativo] = [:]
    for nome in Stems.doDemucs {
        let referencia = try #require(referencias[nome])
        let estimado = try await motor.decodificar(nativos.caminho(nome))
        #expect(abs(estimado.amostras - referencia.amostras) <= 1152,
                "\(musica)/\(nome): \(estimado.amostras) amostras nativas contra \(referencia.amostras) da referência")
        estimados[nome] = estimado
    }
    let observado = try medirSeparacao(nativos: estimados, referencias: referencias, mix: mix)
    for nome in Stems.doDemucs {
        let o = try #require(observado[nome])
        print(String(format: "SEPARAÇÃO %@ %@: SNR %.2f dB (com ganho ajustado %.2f dB), RMS %.2f dBFS", musica, nome,
                     o["snr_db"] ?? .nan, o["snr_com_ganho_db"] ?? .nan, o["rms_dbfs"] ?? .nan))
    }
    print(String(format: "SEPARAÇÃO %@: o mix contra a soma dos 4 stems, %.2f dB", musica, observado["soma"]?["snr_contra_mix_db"] ?? .nan))
    return observado
}

/// Os stems de referência de cada música: os do gerador (sintética) e os do Demucs do Python (reais).
func referenciasDaSeparacao(_ musica: String, motor: MotorNativo) async throws -> [String: AudioNativo] {
    if musica == "sintetica" {
        let (_, stems) = try await motor.gerarMusicaDeTeste()
        return ["drums": stems.drums, "bass": stems.bass, "other": stems.other, "vocals": stems.vocals]
    }
    let pasta = try #require(MusicaReal.todas.first { $0.chave == musica }).stems()
    var referencias: [String: AudioNativo] = [:]
    for nome in Stems.doDemucs { referencias[nome] = try await motor.decodificar(pasta.appending(path: "\(nome).wav")) }
    return referencias
}

/// O arquivo da música que a separação lenta separou (a chave do cache vem dele).
func arquivoDaMusicaSeparada(_ musica: String) throws -> URL {
    if musica == "sintetica" { return PastaDaFase6.raiz.appending(path: "sintetica/musica_teste.wav") }
    let real = try #require(MusicaReal.todas.first { $0.chave == musica })
    return try #require(try real.mp3DoMix())
}

@Suite("Separação de músicas inteiras contra os stems do Python (REMIX_TESTES_LENTOS=1)", .serialized, .enabled(if: testesLentosLigados))
struct SeparacaoLentaTests {
    @Test("música sintética: a mesma separação em duas execuções (em memória e pelo SeparadorNativo, em arquivo) e a SNR contra os stems do gerador")
    func sintetica() async throws {
        try PesosLocais.exigir()
        try Referencias.exigirLocais()
        let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 64)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let pasta = PastaDaFase6.raiz.appending(path: "sintetica", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let musica = pasta.appending(path: "musica_teste.wav")
        try await motor.gravarWAV(mix, em: musica, bits: 16)  // o musica_teste.wav da GUI (PCM_16)
        let entrada = try await motor.converter(try await motor.decodificar(musica), taxa: 44100, canais: 2)
        let pesos = GerenciadorDePesos(pasta: pasta.appending(path: "Modelos"))
        _ = try await pesos.usarArquivoLocal(PesosLocais.url)

        let relogio = ContinuousClock()
        var primeira: StemsSeparados?
        let t1 = try await relogio.measure { primeira = try await motor.separar(entrada, pesos: PesosLocais.url, opcoes: OpcoesDaSeparacao()) }
        var nativos: Stems?
        let t2 = try await relogio.measure {
            nativos = try await SeparadorNativo(motor: motor, caches: PastaDaFase6.caches, pesos: pesos, separarDeNovo: true).separar(musica)
        }
        let doArquivo = try #require(nativos)
        let lidos = StemsSeparados(drums: try await motor.decodificar(doArquivo.caminho("drums")), bass: try await motor.decodificar(doArquivo.caminho("bass")),
                                   other: try await motor.decodificar(doArquivo.caminho("other")), vocals: try await motor.decodificar(doArquivo.caminho("vocals")))
        let diferentes = amostrasDiferentes(try #require(primeira), lidos)
        #expect(diferentes == 0, "duas execuções da separação da música sintética diferem em \(diferentes) amostras")
        print("SEPARAÇÃO sintetica (\(String(format: "%.1f", mix.duracao)) s): \(t1) em memória, \(t2) pelo SeparadorNativo com gravação; \(diferentes) amostras diferentes entre as duas")
        try registrarObservado("sintetica", try await medirSNR("sintetica", referencias: ["drums": stems.drums, "bass": stems.bass, "other": stems.other,
                                                                                       "vocals": stems.vocals], nativos: doArquivo, mix: entrada, motor: motor))
    }

    @Test("músicas reais: a separação nativa do MP3 contra os stems do Demucs do Python, stem por stem", arguments: MusicaReal.todas.map(\.chave))
    func real(chave: String) async throws {
        try PesosLocais.exigir()
        try Referencias.exigirLocais()
        let musica = try #require(MusicaReal.todas.first { $0.chave == chave })
        let mp3 = try #require(try musica.mp3DoMix())
        let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 64)
        let pesos = GerenciadorDePesos(pasta: PastaDaFase6.raiz.appending(path: "Modelos"))
        _ = try await pesos.usarArquivoLocal(PesosLocais.url)
        let relogio = ContinuousClock()
        var nativos: Stems?
        let t = try await relogio.measure {
            nativos = try await SeparadorNativo(motor: motor, caches: PastaDaFase6.caches, pesos: pesos, separarDeNovo: true).separar(mp3)
        }
        let referencias = try await referenciasDaSeparacao(chave, motor: motor)
        print("SEPARAÇÃO \(chave) (\(String(format: "%.1f", referencias["vocals"]!.duracao)) s): \(t) pelo SeparadorNativo, stems em \(try #require(nativos).pasta.path)")
        try registrarObservado(chave, try await medirSNR(chave, referencias: referencias, nativos: try #require(nativos),
                                                         mix: try await mixDaSeparacao(mp3, motor: motor), motor: motor))
    }

    @Test("a SNR de cada stem separado (os de cima, em `audicao/fase6/caches`) está acima da meta calibrada no manifesto",
          arguments: ["sintetica"] + MusicaReal.todas.map(\.chave))
    func metas(musica: String) async throws {
        try PesosLocais.exigir()
        try Referencias.exigirLocais()
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let nativos = Stems(pasta: PastaDaFase6.caches.pastaStemsNativos(chave: try chaveDaMusica(try arquivoDaMusicaSeparada(musica))))
        try #require(Stems.doDemucs.allSatisfy(nativos.tem), "\(musica): rode antes os testes de separação desta suíte")
        let observado = try await medirSNR(musica, referencias: try await referenciasDaSeparacao(musica, motor: motor), nativos: nativos,
                                           mix: try await mixDaSeparacao(try arquivoDaMusicaSeparada(musica), motor: motor), motor: motor)
        for falha in try falhasDaSeparacao(musica, observado) { Issue.record(Comment(rawValue: falha)) }
    }
}
