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
        try Data("x".utf8).write(to: raiz.appendingPathComponent(ModelosOpcionais.refinoVocalGPU.arquivo))
        #expect(try await ModelosOpcionais.refinoVocalInstalado(pasta: raiz) == nil)
        #expect(ModelosOpcionais.refinoVocalNaGPU(raiz.appendingPathComponent("melband-roformer-vocals-gpu-v2.mlmodelc", isDirectory: true)))
        #expect(!ModelosOpcionais.refinoVocalNaGPU(raiz.appendingPathComponent("melband-roformer-vocals-fp16-v1.mlmodelc", isDirectory: true)))
    }
}
