import Accelerate
import Foundation
import Testing
@testable import RemixCore

// Tarefas A2 e A3 do plano de 26/12/2026: a segunda passagem seletiva contra o Pro atual, nos mesmos mixes e com as mesmas previsões. Só mede: a
// escolha da cobertura sai da partição de desenvolvimento, e a de teste confirma uma estratégia só (REMIX_ML_ESTRATEGIA).

private let coberturas = [10, 25, 100]

/// O que cada estratégia fez numa faixa.
private struct FaixaDoEnsaio: Codable, Sendable {
    struct Trecho: Codable, Sendable {
        let tipo: String
        let medidas: MedidasDeSeparacao
    }
    let id: String
    let grupo: String
    let material: AnotacoesDeSeparacao.Material
    let trechos: [String: [Trecho]]
    /// Da voz errada do Pro (a energia do erro contra a referência), a parte que cai nos segundos escolhidos. Ao acaso, seria a própria cobertura.
    let erroCoberto: [String: Double]
    /// Dos segundos escolhidos, a parte em que a voz de referência vaza para `other` acima de −30 dB, e a mesma parte na faixa inteira.
    let escolhidosComVazamento: [String: Double]
    let vazamentoNaFaixa: Double
    let segundosDaBase: Double
    let segundosAMais: [String: Double]
    let maiorDegrauNovo: [String: Float]
}

private struct ResultadoDoEnsaio: Codable, Sendable {
    let faixas: [FaixaDoEnsaio]
    /// Estratégia -> medida -> o resumo das diferenças para o Pro, uma por origem.
    let deltas: [String: [String: ResumoDeMedidas]]
    let picoDeMemoriaMB: Double
}

@Suite("Ensaio real da segunda passagem seletiva (REMIX_ML_REAL=1 e o manifesto local)", .serialized,
       .enabled(if: AvaliacaoML.ligada && AvaliacaoML.temManifesto("separacao")))
struct EnsaioDoRefinoSeletivoTests {
    @Test("compara o Pro com a voz do HTDemucs, a média das duas redes e a segunda passagem em 10%, 25% e 100% da faixa")
    func ensaio() async throws {
        let manifesto = try ManifestoDeAvaliacao<AnotacoesDeSeparacao>.ler(frente: "separacao")
        let faixas = manifesto.faixas(AvaliacaoML.particao)
        try #require(!faixas.isEmpty)
        let todas = ["demucs", "media"] + coberturas.map { "seletivo-\($0)" }
        let escolhida = ProcessInfo.processInfo.environment["REMIX_ML_ESTRATEGIA"]
        try #require(AvaliacaoML.particao == .desenvolvimento || escolhida != nil, "a partição de teste só mede a estratégia já escolhida (REMIX_ML_ESTRATEGIA)")
        let estrategias = escolhida.map { [$0] } ?? todas
        try #require(estrategias.allSatisfy(todas.contains), "estratégia desconhecida")

        let demucs = try #require(try await ModelosOpcionais.separacaoInstalada(), "o HTDemucs em CoreML não está instalado")
        let roformer = try #require(try await ModelosOpcionais.refinoVocalInstalado(), "o Mel-Band RoFormer não está instalado")
        let naGPU = ModelosOpcionais.refinoVocalNaGPU(roformer)
        let refinador = try ModeloDeRefinoVocalCoreML(compilado: roformer, identificador: roformer.lastPathComponent, unidades: naGPU ? .cpuAndGPU : .cpuOnly)
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let pro = SeparadorCoreMLPro(
            motor: motor, caches: GerenciadorDeCaches(raiz: FileManager.default.temporaryDirectory), refinadorNaGPU: naGPU,
            carregarSeparador: { try ModeloDeSeparacaoCoreML(compilado: demucs, identificador: ModelosOpcionais.identificadorDaSeparacao) },
            carregarRefinador: { refinador })

        var medidas: [FaixaDoEnsaio] = [], erros: [String: String] = [:]
        for faixa in faixas {
            do {
                medidas.append(try await medir(faixa, manifesto: manifesto, motor: motor, pro: pro, refinador: refinador, estrategias: estrategias))
            } catch {
                erros[faixa.id] = "\(error)"
            }
        }
        let pesos = [ModelosOpcionais.separacaoCoreML!, naGPU ? ModelosOpcionais.refinoVocalGPU : ModelosOpcionais.refinoVocal!]
        let arquivo = try RelatorioDeAvaliacao(
            frente: "separacao", execucao: "ensaio-" + AvaliacaoML.execucao, modoSolicitado: estrategias.joined(separator: ","),
            modoEfetivo: estrategias.joined(separator: ","), manifestoSHA256: manifesto.sha256,
            pesos: Dictionary(uniqueKeysWithValues: pesos.map { ($0.arquivo, $0.sha256) }),
            parametros: ["particao": AvaliacaoML.particao.rawValue, "refino_na_gpu": "\(naGPU)", "janela_da_selecao": "44100",
                         "rampa_maxima": "\(RefinoVocalSeletivo.rampaMaxima)"],
            recuos: [], erros: erros,
            faixas: ResultadoDoEnsaio(faixas: medidas, deltas: Dictionary(uniqueKeysWithValues: estrategias.map { ($0, deltas(medidas, $0)) }),
                                      picoDeMemoriaMB: Double(memoriaDoProcesso().pico) / 1e6)).gravar()
        print("ensaio do refino seletivo: \(arquivo.path)")
        #expect(erros.isEmpty)
    }

    private func medir(_ faixa: ManifestoDeAvaliacao<AnotacoesDeSeparacao>.Faixa, manifesto: ManifestoDeAvaliacao<AnotacoesDeSeparacao>,
                       motor: MotorNativo, pro: SeparadorCoreMLPro, refinador: ModeloDeRefinoVocalCoreML, estrategias: [String]) async throws -> FaixaDoEnsaio {
        func abrir(_ nome: String) async throws -> AudioNativo {
            let url = try #require(manifesto.url(faixa, nome), "a faixa \(faixa.id) não tem \(nome)")
            return try await motor.converter(try await motor.decodificar(url), taxa: SeparacaoEmBlocos.taxa, canais: 2)
        }
        let mix = try await abrir("mix"), n = mix.amostras
        var referencia: [String: AudioNativo] = [:]
        for nome in Stems.doDemucs { referencia[nome] = try await abrir(nome) }

        let relogio = ContinuousClock()
        var comeco = relogio.now
        let (base, voz) = try await pro.estimar(mix, comVozDoDemucs: true)
        let segundosDaBase = comeco.duration(to: .now) / .seconds(1)
        let vozDoDemucs = try #require(base.vocals), plana = vozDoDemucs.copiarCanal(0) + vozDoDemucs.copiarCanal(1)
        let ordenados = try SelecaoDeTrechosVocais.ordenar(demucs: vozDoDemucs, roformer: try audio(voz, n), tamanho: 44_100)

        var vozes = ["pro": voz], aMais: [String: Double] = [:], degraus: [String: Float] = [:]
        for estrategia in estrategias {
            comeco = relogio.now
            let nova: [Float]
            switch estrategia {
            case "demucs": nova = plana
            case "media": nova = vDSP.multiply(0.5, vDSP.add(plana, voz))
            default:
                let cobertura = try #require(Double(estrategia.dropFirst("seletivo-".count)))
                nova = try await RefinoVocalSeletivo.aplicar(mix: mix, vocal: voz, trechos: SelecaoDeTrechosVocais.cobrir(ordenados, fracao: cobertura / 100, amostras: n),
                                                             modelo: refinador)
            }
            aMais[estrategia] = comeco.duration(to: .now) / .seconds(1)
            degraus[estrategia] = maiorDegrau(nova, n) - maiorDegrau(voz, n)
            vozes[estrategia] = nova
        }

        var trechos: [String: [FaixaDoEnsaio.Trecho]] = [:]
        for (estrategia, nova) in vozes {
            let estimativa = ["drums": base.drums, "bass": base.bass, "vocals": try audio(nova, n),
                              "other": try RefinoVocalEmBlocos.reconstruirOther(mix: mix, vocalsRefinado: nova, drums: base.drums, bass: base.bass)]
            trechos[estrategia] = try faixa.anotacoes.trechos.sorted { $0.key < $1.key }.flatMap { tipo, intervalos in
                try intervalos.map { intervalo in
                    let alcance = Int(intervalo[0] * mix.taxa)..<min(Int(intervalo[1] * mix.taxa), n)
                    return FaixaDoEnsaio.Trecho(tipo: tipo, medidas: try MetricasDeSeparacao.medir(
                        mix: try mix.recorte(alcance), referencia: try referencia.mapValues { try $0.recorte(alcance) },
                        estimativa: try estimativa.mapValues { try $0.recorte(alcance) }))
                }
            }
        }

        // o que a seleção acerta: o erro de verdade do Pro em cada segundo
        let segundos = stride(from: 0, to: n, by: 44_100).map { $0..<min($0 + 44_100, n) }
        let alvo = referencia["vocals"]!.copiarCanal(0) + referencia["vocals"]!.copiarCanal(1)
        let other = try RefinoVocalEmBlocos.reconstruirOther(mix: mix, vocalsRefinado: voz, drums: base.drums, bass: base.bass)
        var erro: [Range<Int>: Double] = [:], vaza = Set<Range<Int>>()
        for s in segundos {
            erro[s] = (0..<2).reduce(0.0) { soma, canal in
                let i = (canal * n + s.lowerBound)..<(canal * n + s.upperBound)
                return soma + Double(vDSP.distanceSquared(voz[i], alvo[i]))
            }
            let medidas = try MetricasDeSeparacao.medir(
                mix: try mix.recorte(s), referencia: try referencia.mapValues { try $0.recorte(s) },
                estimativa: ["drums": try base.drums.recorte(s), "bass": try base.bass.recorte(s), "other": try other.recorte(s), "vocals": try audio(voz, n).recorte(s)])
            if (medidas.vazamentoDB ?? -.infinity) > -30 { vaza.insert(s) }
        }
        var coberto: [String: Double] = [:], comVazamento: [String: Double] = [:]
        let erroTotal = max(erro.values.reduce(0, +), 1e-30)
        for cobertura in coberturas {
            let escolhidos = SelecaoDeTrechosVocais.cobrir(ordenados, fracao: Double(cobertura) / 100, amostras: n)
            coberto["\(cobertura)"] = escolhidos.reduce(0) { $0 + (erro[$1] ?? 0) } / erroTotal
            comVazamento["\(cobertura)"] = escolhidos.isEmpty ? 0 : Double(escolhidos.count(where: vaza.contains)) / Double(escolhidos.count)
        }
        return FaixaDoEnsaio(id: faixa.id, grupo: faixa.grupo, material: faixa.anotacoes.material, trechos: trechos, erroCoberto: coberto,
                             escolhidosComVazamento: comVazamento, vazamentoNaFaixa: Double(vaza.count) / Double(segundos.count),
                             segundosDaBase: segundosDaBase, segundosAMais: aMais, maiorDegrauNovo: degraus)
    }

    /// Candidata − Pro em cada medida, com um valor por origem.
    private func deltas(_ faixas: [FaixaDoEnsaio], _ estrategia: String) -> [String: ResumoDeMedidas] {
        func resumo(_ tipos: Set<String>, piorEhMaior: Bool, _ medida: (MedidasDeSeparacao) -> Double?) -> ResumoDeMedidas? {
            let pares = faixas.flatMap { faixa in
                zip(faixa.trechos["pro"] ?? [], faixa.trechos[estrategia] ?? []).filter { tipos.contains($0.0.tipo) }.map {
                    ParDeMedida(origem: faixa.grupo, controle: medida($0.0.medidas), candidata: medida($0.1.medidas))
                }
            }
            return ResumoDeMedidas(Array(ParDeMedida.deltasPorOrigem(pares).values), piorEhMaior: piorEhMaior)
        }
        let comVoz: Set = ["voz", "coro"]
        return ["vazamento_db": resumo(comVoz, piorEhMaior: true) { $0.vazamentoDB },
                "vazamento_db.caudas": resumo(["caudas"], piorEhMaior: true) { $0.vazamentoDB },
                "sdr_vocals_db": resumo(comVoz, piorEhMaior: false) { $0.sdrPorStem["vocals"] },
                "sdr_vocals_db.coro": resumo(["coro"], piorEhMaior: false) { $0.sdrPorStem["vocals"] },
                "sdr_other_db": resumo(comVoz, piorEhMaior: false) { $0.sdrPorStem["other"] },
                "sdr_other_db.instrumental": resumo(["instrumental"], piorEhMaior: false) { $0.sdrPorStem["other"] },
                "energia_vocal_em_silencio": resumo(["instrumental"], piorEhMaior: true) { $0.energiaVocalEmSilencio },
                "amostras_limitadas": resumo(["voz", "coro", "instrumental", "caudas"], piorEhMaior: true) { Double($0.amostrasLimitadas) }].compactMapValues { $0 }
    }

    private func audio(_ plana: [Float], _ n: Int) throws -> AudioNativo {
        try AudioNativo.construir(canais: 2, amostras: n, taxa: SeparacaoEmBlocos.taxa) { canal, destino in
            _ = destino.update(fromContentsOf: plana[(canal * n)..<((canal + 1) * n)])
        }
    }

    private func maiorDegrau(_ voz: [Float], _ n: Int) -> Float {
        (0..<2).map { canal in
            let x = voz[(canal * n)..<((canal + 1) * n)]
            return vDSP.maximumMagnitude(vDSP.subtract(x.dropFirst(), x.dropLast()))
        }.max() ?? 0
    }
}
