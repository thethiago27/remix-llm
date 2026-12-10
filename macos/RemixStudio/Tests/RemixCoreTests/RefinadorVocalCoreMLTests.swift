import CoreML
import Foundation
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

    init(interno: any ModeloDeSeparacao, rastreador: RastreadorDeVida) {
        self.interno = interno
        self.bloco = interno.bloco
        self.rastreador = rastreador
        rastreador.marcarSeparadorAberto()
    }

    deinit { rastreador.marcarSeparadorLiberado() }

    func separar(mix: [Float]) throws -> [Float] { try interno.separar(mix: mix) }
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
    func sobreposicaoECancelamento(n: Int) throws {
        let (l, r) = sinalRoformer(n)
        let modelo = ModeloRefinoFalso(bloco: 64)
        var fracoes: [Double] = []
        let vocals = try RefinoVocalEmBlocos.separarVocal(try audioRoformer(l, r), modelo: modelo, progresso: { fracoes.append($0) })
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
            #expect(throws: CancellationError.self) {
                _ = try RefinoVocalEmBlocos.separarVocal(try audioRoformer(l, r), modelo: outro, cancelado: { outro.contagem >= 1 })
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
    func coreML() throws {
        let n = 3 * 3072 + 123
        let (l, r) = sinalRoformer(n)
        let modelo = try ModeloDeRefinoVocalCoreML(compilado: Referencias.versionada("roformer/roformer-fp16.mlmodelc"), identificador: "roformer-teste")
        #expect(modelo.bloco == 4096 && modelo.identificador == "roformer-teste")
        let vocals = try RefinoVocalEmBlocos.separarVocal(try audioRoformer(l, r), modelo: modelo)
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
}
