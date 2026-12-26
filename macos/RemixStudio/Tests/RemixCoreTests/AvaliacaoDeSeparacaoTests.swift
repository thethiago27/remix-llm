import Foundation
import Testing
@testable import RemixCore

// Tarefa A1 do plano de 26/12/2026 (separação vocal seletiva): a separação medida contra stems conhecidos. Os sinais sintéticos conferem as
// contas. A linha de base do Pro só sai com REMIX_ML_REAL=1 e o manifesto local (tools/conversao-coreml/README.md).

private let n = 44_100

/// Senoides com um número inteiro de ciclos em 1 s: energia n/2 e produto interno nulo entre frequências diferentes.
private func seno(_ frequencia: Double, _ ganho: Double = 0.2, amostras: Int = n) -> [Float] {
    (0..<amostras).map { Float(ganho * sin(2 * Double.pi * frequencia * Double($0) / 44_100)) }
}

private func audio(_ esquerdo: [Float], _ direito: [Float]) throws -> AudioNativo {
    try AudioNativo.construir(canais: 2, amostras: esquerdo.count, taxa: 44_100) { canal, buffer in
        _ = buffer.update(fromContentsOf: canal == 0 ? esquerdo : direito)
    }
}

private func somar(_ a: [Float], _ b: [Float], _ ganho: Float = 1) -> [Float] { zip(a, b).map { $0 + ganho * $1 } }

/// Os quatro stems, cada canal com a sua frequência, e o mix que eles somam.
private struct Cena {
    var stems: [String: (l: [Float], r: [Float])] = [
        "drums": (seno(100), seno(110)), "bass": (seno(50), seno(60)), "other": (seno(300), seno(330)), "vocals": (seno(700), seno(770)),
    ]
    func audios() throws -> [String: AudioNativo] { try stems.mapValues { try audio($0.l, $0.r) } }
    func mix() throws -> AudioNativo {
        let todos = Stems.doDemucs.compactMap { stems[$0] }
        return try audio(todos.dropFirst().reduce(todos[0].l) { somar($0, $1.l) }, todos.dropFirst().reduce(todos[0].r) { somar($0, $1.r) })
    }
}

@Suite("Avaliação da separação contra stems conhecidos")
struct AvaliacaoDeSeparacaoTests {
    @Test("sem voz na referência não há vazamento nem SDR vocal, e a voz inventada aparece na energia em silêncio")
    func silencioNaoVota() throws {
        var cena = Cena()
        cena.stems["vocals"] = ([Float](repeating: 0, count: n), [Float](repeating: 0, count: n))
        let referencia = try cena.audios(), mix = try cena.mix()
        var medidas = try MetricasDeSeparacao.medir(mix: mix, referencia: referencia, estimativa: referencia)
        #expect(medidas.vazamentoDB == nil)
        #expect(medidas.sdrPorStem["vocals"] == nil && medidas.sdrPorStem["drums"] != nil)
        #expect(medidas.energiaVocalEmSilencio == 0)

        var estimativa = referencia
        estimativa["vocals"] = try audio([Float](repeating: 0.1, count: n), [Float](repeating: 0, count: n))
        medidas = try MetricasDeSeparacao.medir(mix: mix, referencia: referencia, estimativa: estimativa)
        #expect(medidas.vazamentoDB == nil)
        #expect(abs(try #require(medidas.energiaVocalEmSilencio) - 0.01) < 1e-6)
    }

    @Test("a voz de referência a 0,1 na harmonia dá −20 dB de vazamento, com o sinal que tiver")
    func vozConhecidaNaHarmonia() throws {
        let cena = Cena()
        for sinal: Float in [0.1, -0.1] {
            var errada = cena
            let (other, voz) = (cena.stems["other"]!, cena.stems["vocals"]!)
            errada.stems["other"] = (somar(other.l, voz.l, sinal), somar(other.r, voz.r, sinal))
            let medidas = try MetricasDeSeparacao.medir(mix: cena.mix(), referencia: cena.audios(), estimativa: errada.audios())
            let vazamentoDB = try #require(medidas.vazamentoDB)
            #expect(abs(vazamentoDB + 20) < 0.01)
        }
    }

    @Test("vazamento e SDR ficam com o pior canal")
    func piorCanal() throws {
        let cena = Cena()
        var errada = cena
        let (other, voz) = (cena.stems["other"]!, cena.stems["vocals"]!)
        errada.stems["other"] = (somar(other.l, voz.l, 0.01), somar(other.r, voz.r, 0.1))
        let medidas = try MetricasDeSeparacao.medir(mix: cena.mix(), referencia: cena.audios(), estimativa: errada.audios())
        #expect(abs(try #require(medidas.vazamentoDB) + 20) < 0.01)
        #expect(abs(try #require(medidas.sdrPorStem["other"]) - 20) < 0.01)
    }

    @Test("a separação perfeita tem alvo e projeção nula: sai o piso e o teto, nunca infinito, e o JSON aceita")
    func separacaoPerfeita() throws {
        let cena = Cena()
        let medidas = try MetricasDeSeparacao.medir(mix: cena.mix(), referencia: cena.audios(), estimativa: cena.audios())
        #expect(medidas.vazamentoDB == MetricasDeSeparacao.pisoDoVazamento)
        #expect(medidas.sdrPorStem == ["drums": 120, "bass": 120, "other": 120, "vocals": 120])
        #expect(medidas.erroDeSoma < 1e-6 && medidas.amostrasLimitadas == 0)
        #expect(medidas.energiaVocalEmSilencio == nil, "não há trecho sem voz nesta cena")
        #expect(try JSONDecoder().decode(MedidasDeSeparacao.self, from: JSONEncoder().encode(medidas)) == medidas)
    }

    @Test("os canais trocados na voz derrubam o SDR para −3 dB")
    func canalTrocado() throws {
        let cena = Cena()
        var trocada = cena
        trocada.stems["vocals"] = (cena.stems["vocals"]!.r, cena.stems["vocals"]!.l)
        let medidas = try MetricasDeSeparacao.medir(mix: cena.mix(), referencia: cena.audios(), estimativa: trocada.audios())
        // o erro é a − b, com a e b ortogonais e de mesma energia: o dobro da energia da referência
        #expect(abs(try #require(medidas.sdrPorStem["vocals"]) + 3.0103) < 0.001)
        #expect(medidas.sdrPorStem["drums"] == 120)
    }

    @Test("uma amostra a menos, um stem que falta e um NaN são erro, e não uma medida")
    func entradasRecusadas() throws {
        let cena = Cena()
        let (mix, referencia) = (try cena.mix(), try cena.audios())
        func erro(_ mudar: (inout [String: AudioNativo]) throws -> Void) throws -> ErroDaMedicaoDeSeparacao? {
            var estimativa = referencia
            try mudar(&estimativa)
            return #expect(throws: ErroDaMedicaoDeSeparacao.self) {
                _ = try MetricasDeSeparacao.medir(mix: mix, referencia: referencia, estimativa: estimativa)
            }
        }
        #expect(try erro { $0["bass"] = try audio(seno(50, amostras: n - 1), seno(60, amostras: n - 1)) } == .formaDiferente("bass"))
        #expect(try erro { $0["bass"] = nil } == .stemAusente("bass"))
        #expect(try erro {
            var comNaN = seno(50)
            comNaN[7] = .nan
            $0["bass"] = try audio(comNaN, seno(60))
        } == .valorInvalido("bass"))
    }

    @Test("o erro da soma é o maior desvio contra o mix, e as amostras em ±1 contam como limitadas")
    func somaELimite() throws {
        let cena = Cena()
        var estimativa = cena
        estimativa.stems["other"]!.l[10] = 1
        estimativa.stems["other"]!.r[20] = -1
        let medidas = try MetricasDeSeparacao.medir(mix: cena.mix(), referencia: cena.audios(), estimativa: estimativa.audios())
        #expect(medidas.amostrasLimitadas == 2 && medidas.pico == 1)
        let desvio = max(abs(1 - Double(cena.stems["other"]!.l[10])), abs(-1 - Double(cena.stems["other"]!.r[20])))
        #expect(abs(medidas.erroDeSoma - desvio) < 1e-6)
    }
}

/// O que o manifesto da frente marca em cada faixa: intervalos em segundos e o tipo de material.
struct AnotacoesDeSeparacao: Codable, Sendable {
    enum Material: String, Codable, Sendable { case seco, com_ambiencia }
    let material: Material
    /// `voz`, `instrumental`, `coro` e `caudas`, cada um com os seus `[início, fim]`.
    let trechos: [String: [[Double]]]
}

/// Uma faixa medida: os trechos anotados e o custo.
struct FaixaSeparada: Codable, Sendable {
    struct Trecho: Codable, Sendable {
        let tipo: String
        let inicio: Double
        let fim: Double
        let medidas: MedidasDeSeparacao
        /// Quanto os stems de referência se afastam do mix. Se for grande, o mix foi masterizado e o SDR não vale.
        let erroDeSomaDaReferencia: Double
    }
    let id: String
    let grupo: String
    let material: AnotacoesDeSeparacao.Material
    let trechos: [Trecho]
    let segundosPorMinutoAFrio: Double
    let segundosPorMinutoAQuente: Double
    let picoDeMemoriaMB: Double
}

/// Os resumos por tipo de trecho. As faixas da mesma origem contam uma vez.
struct ResultadoDaSeparacao: Codable, Sendable {
    let faixas: [FaixaSeparada]
    let resumos: [String: ResumoDeMedidas]

    init(_ faixas: [FaixaSeparada]) {
        self.faixas = faixas
        func resumo(_ tipo: String, piorEhMaior: Bool, _ medida: (MedidasDeSeparacao) -> Double?) -> ResumoDeMedidas? {
            let porOrigem = Dictionary(grouping: faixas, by: \.grupo).values.map { grupo in
                ResumoDeMedidas(grupo.flatMap(\.trechos).filter { $0.tipo == tipo }.map { medida($0.medidas) }, piorEhMaior: piorEhMaior)?.mediana
            }
            return ResumoDeMedidas(porOrigem, piorEhMaior: piorEhMaior)
        }
        var resumos: [String: ResumoDeMedidas] = [:]
        for tipo in ["voz", "coro", "caudas"] {
            resumos["vazamento_db.\(tipo)"] = resumo(tipo, piorEhMaior: true) { $0.vazamentoDB }
            resumos["sdr_vocals_db.\(tipo)"] = resumo(tipo, piorEhMaior: false) { $0.sdrPorStem["vocals"] }
            resumos["sdr_other_db.\(tipo)"] = resumo(tipo, piorEhMaior: false) { $0.sdrPorStem["other"] }
        }
        resumos["energia_vocal_em_silencio.instrumental"] = resumo("instrumental", piorEhMaior: true) { $0.energiaVocalEmSilencio }
        self.resumos = resumos
    }
}

@Suite("Linha de base real da separação Pro (REMIX_ML_REAL=1 e o manifesto local)", .serialized,
       .enabled(if: AvaliacaoML.ligada && AvaliacaoML.temManifesto("separacao")))
struct LinhaDeBaseDaSeparacaoTests {
    @Test("mede o Pro atual nos trechos anotados da partição e grava o relatório da execução")
    func linhaDeBase() async throws {
        let manifesto = try ManifestoDeAvaliacao<AnotacoesDeSeparacao>.ler(frente: "separacao")
        let faixas = manifesto.faixas(AvaliacaoML.particao)
        try #require(!faixas.isEmpty, "o manifesto não tem faixas na partição \(AvaliacaoML.particao.rawValue)")
        let demucs = try #require(try await ModelosOpcionais.separacaoInstalada(), "o HTDemucs em CoreML não está instalado")
        let roformer = try #require(try await ModelosOpcionais.refinoVocalInstalado(), "o Mel-Band RoFormer não está instalado")
        let naGPU = ModelosOpcionais.refinoVocalNaGPU(roformer)

        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("linha-de-base-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let separador = SeparadorCoreMLPro(
            motor: motor, caches: GerenciadorDeCaches(raiz: raiz), separarDeNovo: true, refinadorNaGPU: naGPU,
            carregarSeparador: { try ModeloDeSeparacaoCoreML(compilado: demucs, identificador: ModelosOpcionais.identificadorDaSeparacao) },
            carregarRefinador: {
                try ModeloDeRefinoVocalCoreML(compilado: roformer, identificador: roformer.lastPathComponent, unidades: naGPU ? .cpuAndGPU : .cpuOnly)
            })

        var medidas: [FaixaSeparada] = [], erros: [String: String] = [:]
        for faixa in faixas {
            do {
                medidas.append(try await medir(faixa, manifesto: manifesto, motor: motor, separador: separador))
            } catch {
                erros[faixa.id] = "\(error)"
            }
        }
        let pesos = [ModelosOpcionais.separacaoCoreML!, naGPU ? ModelosOpcionais.refinoVocalGPU : ModelosOpcionais.refinoVocal!]
        let arquivo = try RelatorioDeAvaliacao(
            frente: "separacao", execucao: AvaliacaoML.execucao, modoSolicitado: "htdemucs-roformer", modoEfetivo: "htdemucs-roformer",
            manifestoSHA256: manifesto.sha256, pesos: Dictionary(uniqueKeysWithValues: pesos.map { ($0.arquivo, $0.sha256) }),
            parametros: ["particao": AvaliacaoML.particao.rawValue, "refino_na_gpu": "\(naGPU)"], recuos: [], erros: erros,
            faixas: ResultadoDaSeparacao(medidas)).gravar()
        print("linha de base da separação: \(arquivo.path)")
        #expect(erros.isEmpty)
    }

    private func medir(_ faixa: ManifestoDeAvaliacao<AnotacoesDeSeparacao>.Faixa, manifesto: ManifestoDeAvaliacao<AnotacoesDeSeparacao>,
                       motor: MotorNativo, separador: SeparadorCoreMLPro) async throws -> FaixaSeparada {
        func abrir(_ url: URL) async throws -> AudioNativo {
            try await motor.converter(try await motor.decodificar(url), taxa: SeparacaoEmBlocos.taxa, canais: 2)
        }
        let musica = try #require(manifesto.url(faixa, "mix"), "a faixa \(faixa.id) não tem mix")
        let mix = try await abrir(musica)
        var referencia: [String: AudioNativo] = [:]
        for nome in Stems.doDemucs { referencia[nome] = try await abrir(try #require(manifesto.url(faixa, nome), "a faixa \(faixa.id) não tem \(nome)")) }

        var tempos: [Double] = [], stems: Stems?
        for _ in 0..<2 {  // a primeira a frio, a segunda com os modelos já compilados pelo CoreML
            let comeco = ContinuousClock.now
            stems = try await separador.separar(musica)
            tempos.append(comeco.duration(to: .now) / .seconds(1) / (mix.duracao / 60))
        }
        var estimativa: [String: AudioNativo] = [:]
        for nome in Stems.doDemucs { estimativa[nome] = try await abrir(try #require(stems).caminho(nome)) }

        var trechos: [FaixaSeparada.Trecho] = []
        for (tipo, intervalos) in faixa.anotacoes.trechos.sorted(by: { $0.key < $1.key }) {
            for intervalo in intervalos {
                try #require(intervalo.count == 2 && intervalo[0] >= 0 && intervalo[0] < intervalo[1] && intervalo[1] <= mix.duracao + 0.01,
                             "o trecho \(intervalo) de \(faixa.id) está fora da música")
                let alcance = Int(intervalo[0] * mix.taxa)..<min(Int(intervalo[1] * mix.taxa), mix.amostras)
                let pedacoDoMix = try mix.recorte(alcance), alvo = try referencia.mapValues { try $0.recorte(alcance) }
                trechos.append(.init(tipo: tipo, inicio: intervalo[0], fim: intervalo[1],
                                     medidas: try MetricasDeSeparacao.medir(mix: pedacoDoMix, referencia: alvo,
                                                                            estimativa: try estimativa.mapValues { try $0.recorte(alcance) }),
                                     erroDeSomaDaReferencia: try MetricasDeSeparacao.medir(mix: pedacoDoMix, referencia: alvo, estimativa: alvo).erroDeSoma))
            }
        }
        return FaixaSeparada(id: faixa.id, grupo: faixa.grupo, material: faixa.anotacoes.material, trechos: trechos, segundosPorMinutoAFrio: tempos[0],
                             segundosPorMinutoAQuente: tempos[1], picoDeMemoriaMB: Double(memoriaDoProcesso().pico) / 1e6)
    }
}
