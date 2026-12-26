import CoreML
import Foundation
import Synchronization
import Testing
@testable import RemixCore

// Frente 3A: refino vocal em 2º estágio com Mel-Band RoFormer em CoreML FP16 (testes offline com a fixture sintética
// `Tests/Referencias/roformer/roformer-fp16.mlmodelc`, cuja saída é `vocals = [0.6 * L, 0.4 * R]`).

private func sinalRoformer(_ n: Int) -> (esquerdo: [Float], direito: [Float]) {
    ((0..<n).map { Float(0.45 * sin(2 * Double.pi * 330 * Double($0) / 44100)) },
     (0..<n).map { Float(0.35 * sin(2 * Double.pi * 550 * Double($0) / 44100) + 0.08 * cos(Double($0) / 11)) })
}

private func audioRoformer(_ esquerdo: [Float], _ direito: [Float], taxa: Double = 44100) throws -> AudioNativo {
    try AudioNativo.construir(canais: 2, amostras: esquerdo.count, taxa: taxa) { canal, buffer in
        _ = buffer.update(fromContentsOf: canal == 0 ? esquerdo : direito)
    }
}

private final class ModeloRefinoFalso: ModeloDeRefinoVocal, @unchecked Sendable {
    let identificador = "roformer-falso"
    let bloco: Int
    private let trava = NSLock()
    private var chamadas = 0
    var contagem: Int { trava.withLock { chamadas } }

    init(bloco: Int) { self.bloco = bloco }

    static func conta(_ l: Float, _ r: Float) -> (Float, Float) {
        (0.6 * l + 0.12, 0.4 * r - 0.08)
    }

    func separarVocal(mix: [Float]) throws -> [Float] {
        trava.withLock { chamadas += 1 }
        var saida = [Float](repeating: 0, count: 2 * bloco)
        for i in 0..<bloco {
            let (l, r) = Self.conta(mix[i], mix[bloco + i])
            saida[i] = l
            saida[bloco + i] = r
        }
        return saida
    }
}

private final class RastreadorDeVida: @unchecked Sendable {
    private let trava = NSLock()
    private var _liberado = false
    private var _aberturasSeparador = 0
    private var _aberturasRefinador = 0
    private var _separadorJaLiberadoAoAbrirRefinador: Bool?

    func marcarSeparadorAberto() { trava.withLock { _aberturasSeparador += 1; _liberado = false } }
    func marcarSeparadorLiberado() { trava.withLock { _liberado = true } }
    func registrarAberturaDoRefinador() {
        trava.withLock {
            _aberturasRefinador += 1
            _separadorJaLiberadoAoAbrirRefinador = _liberado
        }
    }

    var aberturasSeparador: Int { trava.withLock { _aberturasSeparador } }
    var aberturasRefinador: Int { trava.withLock { _aberturasRefinador } }
    var separadorLiberadoAntesDoRefinador: Bool? { trava.withLock { _separadorJaLiberadoAoAbrirRefinador } }
}

private final class SeparadorObservado: ModeloDeSeparacao, @unchecked Sendable {
    let identificador = "htdemucs-observado"
    let bloco: Int
    private let interno: any ModeloDeSeparacao
    private let rastreador: RastreadorDeVida
    let previsoes = Mutex(0)

    init(interno: any ModeloDeSeparacao, rastreador: RastreadorDeVida) {
        self.interno = interno
        self.bloco = interno.bloco
        self.rastreador = rastreador
        rastreador.marcarSeparadorAberto()
    }

    deinit { rastreador.marcarSeparadorLiberado() }

    func separar(mix: [Float]) async throws -> [Float] {
        previsoes.withLock { $0 += 1 }
        return try await interno.separar(mix: mix)
    }
}

private final class Fracoes: @unchecked Sendable {
    private let trava = NSLock()
    private var guardadas: [Double] = []
    func guardar(_ f: Double) { trava.withLock { guardadas.append(f) } }
    var valores: [Double] { trava.withLock { guardadas } }
}

private let memoriaAlta = MemoriaDoSistema(disponivel: 64_000_000_000, fisica: 128_000_000_000)

@Suite("Refino vocal em 2º estágio (Mel-Band RoFormer CoreML, Frente 3A)")
struct RefinadorVocalCoreMLTests {
    @Test("conferência de memória usa orçamento de 600 MB + 24 B/amostra e recusa antes de abrir o modelo")
    func memoria() throws {
        #expect(RefinoVocalEmBlocos.memoriaNecessaria(amostras: 0) == 600_000_000)
        let n = 10_000_000
        #expect(RefinoVocalEmBlocos.memoriaNecessaria(amostras: n) == 600_000_000 + 24 * UInt64(n))
        let erro = #expect(throws: ErroDaSeparacaoCoreML.self) {
            try RefinoVocalEmBlocos.conferirMemoria(amostras: n, memoria: MemoriaDoSistema(disponivel: 700_000_000, fisica: 16_000_000_000))
        }
        #expect(erro == .memoria(necessaria: 840_000_000, limite: 700_000_000))
        try RefinoVocalEmBlocos.conferirMemoria(amostras: n, memoria: MemoriaDoSistema(disponivel: 840_000_000, fisica: 16_000_000_000))
    }

    @Test("sobreposição sin²/cos² recompõe termo constante em qualquer tamanho, reporta progresso até 1 e respeita cancelamento",
          arguments: [1, 63, 64, 65, 151, 1000])
    func sobreposicaoECancelamento(n: Int) async throws {
        let (l, r) = sinalRoformer(n)
        let modelo = ModeloRefinoFalso(bloco: 64)
        var fracoes: [Double] = []
        let vocals = try await RefinoVocalEmBlocos.separarVocal(try audioRoformer(l, r), modelo: modelo, progresso: { fracoes.append($0) })
        var maxDiff: Float = 0
        for i in 0..<n {
            let (el, er) = ModeloRefinoFalso.conta(l[i], r[i])
            maxDiff = max(maxDiff, abs(vocals[i] - el), abs(vocals[n + i] - er))
        }
        #expect(maxDiff <= 2e-6, "maxDiff=\(maxDiff)")
        let blocos = Array(stride(from: 0, to: max(n - 16, 1), by: 48)).count
        #expect(modelo.contagem == blocos)
        #expect(fracoes == (1...blocos).map { Double($0) / Double(blocos) })

        if blocos > 1 {
            let outro = ModeloRefinoFalso(bloco: 64)
            await #expect(throws: CancellationError.self) {
                _ = try await RefinoVocalEmBlocos.separarVocal(try audioRoformer(l, r), modelo: outro, cancelado: { outro.contagem >= 1 })
            }
            #expect(outro.contagem == 1)
        }
    }

    @Test("reconstruirOther calcula mix - vocals - drums - bass com proteção de faixa [-1, 1]")
    func reconstruirOther() throws {
        let mix = try audioRoformer([0.8, -0.9, 0.5], [0.2, 0.9, -0.7])
        let drums = try audioRoformer([0.2, 0.4, 0.1], [0.1, -0.3, 0.2])
        let bass = try audioRoformer([0.1, 0.3, 0.1], [0.05, -0.2, 0.3])
        let vocals: [Float] = [0.3, 0.1, 0.1, 0.05, -0.5, 0.2]
        let other = try RefinoVocalEmBlocos.reconstruirOther(mix: mix, vocalsRefinado: vocals, drums: drums, bass: bass)
        let ol = other.copiarCanal(0), or = other.copiarCanal(1)
        // L: [0.8-0.3-0.2-0.1=0.2, -0.9-0.1-0.4-0.3=-1.7->-1.0, 0.5-0.1-0.1-0.1=0.2]
        // R: [0.2-0.05-0.1-0.05=0.0, 0.9-(-0.5)-(-0.3)-(-0.2)=1.9->1.0, -0.7-0.2-0.2-0.3=-1.4->-1.0]
        #expect(abs(ol[0] - 0.2) < 1e-5 && ol[1] == -1.0 && abs(ol[2] - 0.2) < 1e-5)
        #expect(abs(or[0] - 0.0) < 1e-5 && or[1] == 1.0 && or[2] == -1.0)
    }

    @Test("ModeloDeRefinoVocalCoreML abre roformer-fp16.mlmodelc, lê saída Float16 pelos strides e recusa interfaces incompatíveis")
    func coreML() async throws {
        let n = 3 * 3072 + 123
        let (l, r) = sinalRoformer(n)
        let modelo = try ModeloDeRefinoVocalCoreML(compilado: Referencias.versionada("roformer/roformer-fp16.mlmodelc"), identificador: "roformer-teste")
        #expect(modelo.bloco == 4096 && modelo.identificador == "roformer-teste")
        let vocals = try await RefinoVocalEmBlocos.separarVocal(try audioRoformer(l, r), modelo: modelo)
        var maxDiff: Float = 0
        for i in 0..<n {
            maxDiff = max(maxDiff, abs(vocals[i] - 0.6 * l[i]), abs(vocals[n + i] - 0.4 * r[i]))
        }
        #expect(maxDiff <= 2e-3, "maxDiff=\(maxDiff)")

        let errado = #expect(throws: ErroDaSeparacaoCoreML.self) {
            _ = try ModeloDeRefinoVocalCoreML(compilado: Referencias.versionada("separacao-coreml/separacao-fp16.mlmodelc"), identificador: "x")
        }
        #expect(errado == .modelo("a interface não é mix [1, 2, L] em Float32 -> vocals [1, 2, L] em Float32 ou Float16"))

        let ausente = #expect(throws: ErroDaSeparacaoCoreML.self) {
            _ = try ModeloDeRefinoVocalCoreML(compilado: Referencias.versionada("roformer/nao-existe.mlmodelc"), identificador: "x")
        }
        guard case .modelo(let msg)? = ausente else { Issue.record("esperava ErroDaSeparacaoCoreML.modelo"); return }
        #expect(msg.hasPrefix("o CoreML não abriu nao-existe.mlmodelc"))
    }

    @Test("SeparadorCoreMLPro libera o HTDemucs antes de abrir o RoFormer, grava atomicamente em htdemucs-roformer/<chave>, reaproveita cache e respeita teto de memória")
    func separadorPro() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("roformer-pro-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }

        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let n = 22050 + 51
        let (l, r) = sinalRoformer(n)
        let musica = raiz.appendingPathComponent("musica.wav")
        try await motor.gravarWAV(try audioRoformer(l, r), em: musica, bits: 32)
        let chave = try chaveDaMusica(musica)

        let rastreador = RastreadorDeVida()
        let compHT = Referencias.versionada("separacao-coreml/separacao-fp32.mlmodelc")
        let compRF = Referencias.versionada("roformer/roformer-fp16.mlmodelc")
        func criar(deNovo: Bool = false, memoria: MemoriaDoSistema = memoriaAlta) -> SeparadorCoreMLPro {
            SeparadorCoreMLPro(
                motor: motor, caches: caches, separarDeNovo: deNovo, memoria: { memoria },
                carregarSeparador: {
                    let base = try ModeloDeSeparacaoCoreML(compilado: compHT, identificador: "ht-sint")
                    return SeparadorObservado(interno: base, rastreador: rastreador)
                },
                carregarRefinador: {
                    rastreador.registrarAberturaDoRefinador()
                    return try ModeloDeRefinoVocalCoreML(compilado: compRF, identificador: "rf-sint")
                }
            )
        }

        let stems = try await criar().separar(musica)
        #expect(stems.pasta == caches.pastaStemsRoformer(chave: chave))
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: stems.pasta.path)) == ["drums.wav", "bass.wav", "other.wav", "vocals.wav"])
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: stems.pasta.deletingLastPathComponent().path)) == [chave])
        #expect(rastreador.aberturasSeparador == 1 && rastreador.aberturasRefinador == 1)
        #expect(rastreador.separadorLiberadoAntesDoRefinador == true, "HTDemucs precisa ser liberado da RAM antes de carregar o RoFormer")

        // Verifica que vocals.wav veio do RoFormer (0.6*L, 0.4*R) e other.wav é residual clamp(mix - vocals - drums - bass)
        let vocals = try await motor.decodificar(stems.caminho("vocals"))
        let drums = try await motor.decodificar(stems.caminho("drums"))
        let bass = try await motor.decodificar(stems.caminho("bass"))
        let other = try await motor.decodificar(stems.caminho("other"))
        #expect(vocals.amostras == n && other.amostras == n)
        let vl = vocals.copiarCanal(0), vr = vocals.copiarCanal(1)
        let dl = drums.copiarCanal(0), bl = bass.copiarCanal(0), ol = other.copiarCanal(0)
        var diffV: Float = 0, diffO: Float = 0
        for i in 0..<n {
            diffV = max(diffV, abs(vl[i] - 0.6 * l[i]), abs(vr[i] - 0.4 * r[i]))
            let esperadoO = min(max(l[i] - vl[i] - dl[i] - bl[i], -1), 1)
            diffO = max(diffO, abs(ol[i] - esperadoO))
        }
        #expect(diffV <= 2e-3 && diffO <= 1e-5, "diffV=\(diffV), diffO=\(diffO)")

        // Cache hit não abre nenhum dos dois modelos
        _ = try await criar().separar(musica)
        #expect(rastreador.aberturasSeparador == 1 && rastreador.aberturasRefinador == 1)

        // Sem memória para o 1º estágio: falha antes de abrir qualquer modelo e preserva o cache anterior
        await #expect(throws: ErroDaSeparacaoCoreML.self) {
            _ = try await criar(deNovo: true, memoria: MemoriaDoSistema(disponivel: 100_000_000, fisica: 16_000_000_000)).separar(musica)
        }
        #expect(rastreador.aberturasSeparador == 1 && rastreador.aberturasRefinador == 1)
        #expect(Stems.doDemucs.allSatisfy(stems.tem))
    }

    @Test("com o refino na GPU e memória para os dois, os estágios rodam juntos e dão os mesmos stems; sem memória, um depois do outro")
    func proEmParalelo() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("roformer-paralelo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        let (l, r) = sinalRoformer(22050)
        let musica = raiz.appendingPathComponent("musica.wav")
        try await motor.gravarWAV(try audioRoformer(l, r), em: musica, bits: 32)

        func separar(_ nome: String, memoria: MemoriaDoSistema, fracoes: Fracoes = Fracoes()) async throws -> (stems: [[Float]], liberadoAntes: Bool?) {
            let rastreador = RastreadorDeVida()
            let stems = try await SeparadorCoreMLPro(
                motor: motor, caches: GerenciadorDeCaches(raiz: raiz.appendingPathComponent(nome)), refinadorNaGPU: true, memoria: { memoria },
                carregarSeparador: {
                    let base = try ModeloDeSeparacaoCoreML(compilado: Referencias.versionada("separacao-coreml/separacao-fp32.mlmodelc"), identificador: "ht")
                    return SeparadorObservado(interno: base, rastreador: rastreador)
                },
                carregarRefinador: {
                    rastreador.registrarAberturaDoRefinador()
                    return try ModeloDeRefinoVocalCoreML(compilado: Referencias.versionada("roformer/roformer-fp16.mlmodelc"), identificador: "rf")
                }
            ).separar(musica) { fracoes.guardar($0.fracao) }
            var canais: [[Float]] = []
            for nome in Stems.doDemucs {
                let audio = try await motor.decodificar(stems.caminho(nome))
                canais += [audio.copiarCanal(0), audio.copiarCanal(1)]
            }
            return (canais, rastreador.separadorLiberadoAntesDoRefinador)
        }
        let fracoes = Fracoes()
        let juntos = try await separar("juntos", memoria: memoriaAlta, fracoes: fracoes)
        let vistas = fracoes.valores
        #expect(vistas == vistas.sorted() && vistas.last == 1, "o progresso dos dois estágios nunca volta")
        // cabe cada estágio sozinho, mas não os dois
        let emSequencia = try await separar("sequencia", memoria: MemoriaDoSistema(disponivel: 700_000_000, fisica: 16_000_000_000))
        #expect(emSequencia.liberadoAntes == true)
        #expect(juntos.stems == emSequencia.stems)
    }

    @Test("guardar a voz do HTDemucs não muda a base nem a voz do Pro e não faz inferência a mais, com os estágios juntos ou em sequência",
          arguments: [true, false])
    func vozDoDemucs(juntos: Bool) async throws {
        let (l, r) = sinalRoformer(22_050)
        let mix = try audioRoformer(l, r)
        let compilado = Referencias.versionada("separacao-coreml/separacao-fp32.mlmodelc")
        func estimar(comVoz: Bool) async throws -> (base: SeparadorCoreMLPro.BaseDoDemucs, vocal: [Float], daBase: Int, doRefino: Int) {
            let demucs = SeparadorObservado(interno: try ModeloDeSeparacaoCoreML(compilado: compilado, identificador: "ht"), rastreador: RastreadorDeVida())
            let roformer = ModeloRefinoFalso(bloco: 4096)
            let pro = SeparadorCoreMLPro(
                motor: MotorNativo(threads: 2, cacheDeCompassosMB: 64), caches: GerenciadorDeCaches(raiz: FileManager.default.temporaryDirectory),
                refinadorNaGPU: juntos, memoria: { memoriaAlta }, carregarSeparador: { demucs }, carregarRefinador: { roformer })
            let (base, vocal) = try await pro.estimar(mix, comVozDoDemucs: comVoz)
            return (base, vocal, demucs.previsoes.withLock { $0 }, roformer.contagem)
        }
        let atual = try await estimar(comVoz: false), experiencia = try await estimar(comVoz: true)
        #expect(atual.base.vocals == nil)
        #expect(atual.daBase == experiencia.daBase && atual.doRefino == experiencia.doRefino && atual.daBase > 1)
        #expect(atual.vocal == experiencia.vocal)
        for canal in 0..<2 {
            #expect(atual.base.drums.copiarCanal(canal) == experiencia.base.drums.copiarCanal(canal))
            #expect(atual.base.bass.copiarCanal(canal) == experiencia.base.bass.copiarCanal(canal))
        }
        // a voz guardada é o quarto stem do HTDemucs no mesmo mix
        let voz = try #require(experiencia.base.vocals), n = mix.amostras
        let todos = try await SeparacaoEmBlocos.separar(mix, modelo: try ModeloDeSeparacaoCoreML(compilado: compilado, identificador: "ht"))
        #expect(voz.copiarCanal(0) == Array(todos[(6 * n)..<(7 * n)]) && voz.copiarCanal(1) == Array(todos[(7 * n)..<(8 * n)]))
    }

    @Test("a voz guardada entra na conta da memória antes de abrir os modelos")
    func memoriaDaVozDoDemucs() async throws {
        let (l, r) = sinalRoformer(22_050)
        let mix = try audioRoformer(l, r), justa = SeparacaoEmBlocos.memoriaNecessaria(amostras: 22_050)
        let pro = SeparadorCoreMLPro(
            motor: MotorNativo(threads: 2, cacheDeCompassosMB: 64), caches: GerenciadorDeCaches(raiz: FileManager.default.temporaryDirectory),
            memoria: { MemoriaDoSistema(disponivel: justa, fisica: 16_000_000_000) },
            carregarSeparador: { Issue.record("abriu o HTDemucs sem memória"); throw CancellationError() }, carregarRefinador: { ModeloRefinoFalso(bloco: 64) })
        await #expect(throws: ErroDaSeparacaoCoreML.memoria(necessaria: justa + 8 * 22_050, limite: justa)) {
            _ = try await pro.estimar(mix, comVozDoDemucs: true)
        }
    }

    @Test("o refino da GPU é o usado quando está na pasta; sem ele, o v1; e só o da GPU abre fora da CPU")
    func escolhaDoRefino() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("refino-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        #expect(try await ModelosOpcionais.refinoVocalInstalado(pasta: raiz) == nil)
        // um arquivo com o nome certo e o conteúdo errado não vale
        try Data("x".utf8).write(to: raiz.appendingPathComponent(#require(ModelosOpcionais.refinoVocal).arquivo))
        #expect(try await ModelosOpcionais.refinoVocalInstalado(pasta: raiz) == nil)
        #expect(ModelosOpcionais.refinoVocalNaGPU(raiz.appendingPathComponent("melband-roformer-vocals-gpu-v2.mlmodelc", isDirectory: true)))
        #expect(!ModelosOpcionais.refinoVocalNaGPU(raiz.appendingPathComponent("melband-roformer-vocals-fp16-v1.mlmodelc", isDirectory: true)))
    }
}

/// Devolve o próprio mix: a segunda estimativa igual à primeira.
private struct ModeloIdentidade: ModeloDeRefinoVocal {
    let identificador = "identidade"
    let bloco: Int
    func separarVocal(mix: [Float]) async throws -> [Float] { mix }
}

/// Guarda os blocos que recebeu e responde com `resposta`.
private final class ModeloEspiao: ModeloDeRefinoVocal {
    let identificador = "espiao"
    let bloco: Int
    let recebidos = Mutex<[[Float]]>([])
    private let resposta: @Sendable (Int, [Float]) throws -> [Float]

    init(bloco: Int, resposta: @escaping @Sendable (Int, [Float]) throws -> [Float] = { $1 }) {
        self.bloco = bloco
        self.resposta = resposta
    }

    func separarVocal(mix: [Float]) async throws -> [Float] {
        try resposta(recebidos.withLock { $0.append(mix); return $0.count }, mix)
    }
}

// Tarefa A3 do plano de 26/12/2026: a segunda passagem do RoFormer só nos trechos escolhidos.
@Suite("Segunda passagem seletiva no vocal (A3)")
struct RefinadorVocalCoreMLTestsDoSeletivo {
    private let n = 3 * 44_100 + 777

    /// O mix e uma voz da primeira passagem diferente dele.
    private func cena(_ n: Int) throws -> (mix: AudioNativo, l: [Float], r: [Float], antes: [Float]) {
        let (l, r) = sinalRoformer(n)
        return (try audioRoformer(l, r), l, r, l.map { 0.5 * $0 } + r.map { 0.7 * $0 })
    }

    @Test("fora dos trechos a voz é a mesma, bit a bit, nos dois canais; dentro ela muda")
    func foraDosTrechosEhIdentico() async throws {
        let c = try cena(n), trecho = 44_100..<88_200
        let depois = try await RefinoVocalSeletivo.aplicar(mix: c.mix, vocal: c.antes, trechos: [trecho], modelo: ModeloRefinoFalso(bloco: 4096))
        #expect(c.antes.prefix(100) == depois.prefix(100))
        for canal in 0..<2 {
            let base = canal * n
            #expect(c.antes[base..<(base + trecho.lowerBound)] == depois[base..<(base + trecho.lowerBound)])
            #expect(c.antes[(base + trecho.upperBound)..<(base + n)] == depois[(base + trecho.upperBound)..<(base + n)])
            #expect(c.antes[(base + 60_000)..<(base + 70_000)] != depois[(base + 60_000)..<(base + 70_000)])
        }
        #expect(try await RefinoVocalSeletivo.aplicar(mix: c.mix, vocal: c.antes, trechos: [], modelo: ModeloRefinoFalso(bloco: 4096)) == c.antes)
    }

    @Test("se a segunda estimativa é igual à primeira, nada muda", arguments: [64, 4096, 200_000])
    func identidade(bloco: Int) async throws {
        let (l, r) = sinalRoformer(n), antes = l + r
        let depois = try await RefinoVocalSeletivo.aplicar(mix: try audioRoformer(l, r), vocal: antes, trechos: [0..<44_100, 88_200..<n],
                                                           modelo: ModeloIdentidade(bloco: bloco))
        #expect(depois == antes)
    }

    @Test("no centro as duas estimativas valem metade cada, e o peso é o mesmo nos dois canais")
    func metadeNoCentro() async throws {
        let c = try cena(n)
        let depois = try await RefinoVocalSeletivo.aplicar(mix: c.mix, vocal: c.antes, trechos: [44_100..<88_200], modelo: ModeloRefinoFalso(bloco: 4096))
        for i in [66_149, 66_150] {
            let (vl, vr) = ModeloRefinoFalso.conta(c.l[i], c.r[i])
            #expect(abs(depois[i] - (c.antes[i] + vl) / 2) < 1e-5 && abs(depois[n + i] - (c.antes[n + i] + vr) / 2) < 1e-5)
        }
    }

    @Test("a troca entra e sai sem degrau, também na emenda de dois trechos vizinhos, que não volta a zero no meio")
    func semCliqueNaFronteira() async throws {
        let mudo = [Float](repeating: 0, count: n), antes = [Float](repeating: 0, count: 2 * n)
        let modelo = ModeloEspiao(bloco: 4096) { $1.map { _ in 1 } }  // a maior discordância possível: 0 contra 1
        let depois = try await RefinoVocalSeletivo.aplicar(mix: try audioRoformer(mudo, mudo), vocal: antes, trechos: [88_200..<132_300, 44_100..<88_200],
                                                           modelo: modelo)
        for canal in 0..<2 {
            let voz = Array(depois[(canal * n)..<((canal + 1) * n)])
            #expect(zip(voz, voz.dropFirst()).allSatisfy { abs($1 - $0) < 1e-4 })
            #expect(abs(voz[88_200] - 0.5) < 1e-6 && abs(voz.max()! - 0.5) < 1e-6)
        }
    }

    @Test("a grade da segunda passagem fica a meio avanço da primeira, com o contexto da sobreposição dos dois lados")
    func gradeDeslocada() async throws {
        // cada amostra do mix vale a posição dela, então o bloco recebido diz onde começou
        let n = 1000, posicoes = (0..<n).map { Float($0 + 1) }, modelo = ModeloEspiao(bloco: 64)
        _ = try await RefinoVocalSeletivo.aplicar(mix: try audioRoformer(posicoes, posicoes), vocal: posicoes + posicoes, trechos: [400..<500],
                                                  modelo: modelo)
        let inicios = modelo.recebidos.withLock { $0.map { Int($0[0]) - 1 } }
        // blocos de 64 com avanço de 48: a primeira grade começa em múltiplos de 48, e a segunda 24 antes
        #expect(inicios == [360, 408, 456])
    }

    @Test("o trecho que encosta no começo ou no fim da música é completado com zeros, e o preenchimento não entra na voz")
    func blocoFinalIncompleto() async throws {
        let n = 1003, c = try cena(n), modelo = ModeloEspiao(bloco: 64)
        let depois = try await RefinoVocalSeletivo.aplicar(mix: c.mix, vocal: c.antes, trechos: [0..<101, 903..<n], modelo: modelo)
        #expect(depois.count == 2 * n)
        let blocos = modelo.recebidos.withLock { $0 }
        #expect(blocos.allSatisfy { $0.count == 128 })
        #expect(blocos[0].prefix(24).allSatisfy { $0 == 0 } && blocos[0][24] == c.l[0])
        for i in [50, 953] { #expect(abs(depois[i] - (c.antes[i] + c.l[i]) / 2) < 1e-3) }
        #expect(depois[101..<903] == c.antes[101..<903])
    }

    @Test("cancelar durante a segunda passagem para no bloco seguinte e não devolve voz pela metade")
    func cancelarNaSegundaPassagem() async throws {
        let c = try cena(n), modelo = ModeloEspiao(bloco: 4096) { chamada, mix in
            if chamada == 2 { withUnsafeCurrentTask { $0?.cancel() } }
            return mix
        }
        let tarefa = Task { try await RefinoVocalSeletivo.aplicar(mix: c.mix, vocal: c.antes, trechos: [0..<44_100], modelo: modelo) }
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
        #expect(modelo.recebidos.withLock { $0.count } == 2)
    }

    @Test("o other refeito devolve a soma dos quatro stems ao mix, com a bateria e o baixo da primeira passagem")
    func somaDosQuatroStems() async throws {
        let c = try cena(n)
        let drums = try audioRoformer(c.l.map { 0.1 * $0 }, c.r.map { 0.2 * $0 }), bass = try audioRoformer(c.l.map { 0.05 * $0 }, c.r.map { 0.1 * $0 })
        let depois = try await RefinoVocalSeletivo.aplicar(mix: c.mix, vocal: c.antes, trechos: [30_000..<100_000], modelo: ModeloRefinoFalso(bloco: 4096))
        let other = try RefinoVocalEmBlocos.reconstruirOther(mix: c.mix, vocalsRefinado: depois, drums: drums, bass: bass)
        for canal in 0..<2 {
            let m = c.mix.copiarCanal(canal), d = drums.copiarCanal(canal), b = bass.copiarCanal(canal), o = other.copiarCanal(canal)
            // nada chega a ±1 aqui, então a soma tem de fechar em todas as amostras
            #expect(o.allSatisfy { abs($0) < 1 })
            #expect((0..<n).allSatisfy { abs(d[$0] + b[$0] + o[$0] + depois[canal * n + $0] - m[$0]) < 1e-6 })
        }
    }

    @Test("NaN do modelo ou da voz anterior, tamanho trocado e trecho fora da música são erro, e não uma troca")
    func entradaInvalida() async throws {
        let c = try cena(1000)
        var comNaN = c.antes
        comNaN[700] = .nan
        for (voz, trecho, modelo) in [(c.antes, 0..<500, ModeloEspiao(bloco: 64) { $1.map { _ in .nan } }), (comNaN, 0..<500, ModeloEspiao(bloco: 64)),
                                      (Array(c.antes.dropLast()), 0..<500, ModeloEspiao(bloco: 64)), (c.antes, 900..<1001, ModeloEspiao(bloco: 64))] {
            await #expect(throws: ErroDaSeparacaoCoreML.self) {
                _ = try await RefinoVocalSeletivo.aplicar(mix: c.mix, vocal: voz, trechos: [trecho], modelo: modelo)
            }
        }
    }
}
