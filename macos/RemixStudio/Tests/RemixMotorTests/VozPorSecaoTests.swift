import Foundation
import Testing
@testable import RemixCore

// Tarefa 34.8 (Componente 12, Requisitos 36.3 e 49.3): a F-VOZ-POR-SECAO dá à voz um ganho por seção, em Short-term contra a música da seção
// (`L-VOZ-POR-SECAO-ALVO-FUNK-LU` e `L-VOZ-POR-SECAO-ALVO-HOUSE-LU`), e abaixa a faixa de presença (1,6–4 kHz) das camadas novas em
// `L-VOZ-DESMASCARAR-DB` quando a voz está ativa. O sintoma é o 6 da triagem: um ganho só para a voz do remix inteiro (o bus vocal em −7,7 LUFS no
// build e −9,6 no drop de "Guess") e a voz só 2,8 a 4,3 dB acima do resto na presença. Que a flag sozinha não muda a bateria nem o baixo é a
// Propriedade 28 (`IsolamentoDasFlagsTests`).

private let flag: Set<FlagDoMotor.ID> = ["F-VOZ-POR-SECAO"]

/// Três seções com voz: "rala", com só um chimbal fantasma por baixo; "leve", com o kick e o 808; e "cheia", com o kick, o 808, a harmonia
/// original, supersaw, pluck e chops. O ganho único da voz (LUFS integrado contra a música inteira) deixa a voz alta na "leve" e baixa na
/// "cheia"; na "rala", o alvo contra a música enterraria a voz, e o ganho da seção para em `L-VOZ-POR-SECAO-DESVIO-MAX-DB` abaixo do único.
/// A "cheia" não tem clap nem chimbal, para a presença do resto vir das camadas novas.
private func planoDaVoz(kit: Kit) -> Plano {
    var rala = SecaoDoPlano(nome: "rala", compassos: 4)
    rala.fonte = "S2"
    rala.vocal = .normal
    rala.hat = "..o...o...o...o."
    var leve = SecaoDoPlano(nome: "leve", compassos: 4)
    leve.fonte = "S3"
    leve.vocal = .normal
    leve.kick = "x...x...x...x..."
    leve.baixo.padrao = "x...x...x...x..."
    leve.baixo.timbre = .b808
    var cheia = SecaoDoPlano(nome: "cheia", compassos: 4)
    cheia.fonte = "S4"
    cheia.vocal = .normal
    cheia.kick = "x...x...x...x..."
    cheia.baixo.padrao = "x...x...x...x..."
    cheia.baixo.timbre = .b808
    cheia.harmoniaOriginal = true
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    var pluck = Sinte(instrumento: .pluck)
    pluck.papel = .arpejo
    pluck.padrao = "x.x.x.x.x.x.x.x."
    cheia.sintes = [saw, pluck]
    var chops = Chops(padrao: "..x...x...x...x.")
    chops.graus = [1, 3, 5]
    cheia.chops = chops
    var plano = Plano(bpm: 118, secoes: [rala, leve, cheia])
    plano.kit = kit
    return plano
}

private func renderizar(_ musica: MusicaSinteticaDeRender, _ plano: Plano, flags: Set<FlagDoMotor.ID> = []) async throws -> ResultadoDoRender {
    try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                      opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: flags))
}

/// A soma dos buses dados (os que existem), do tamanho do master.
private func soma(_ r: ResultadoDoRender, _ nomes: [String]) throws -> AudioNativo {
    let buses = nomes.compactMap { r.buses[$0] }
    return try AudioNativo.construir(canais: 2, amostras: r.master.amostras, taxa: 44100) { canal, saida in
        for bus in buses { bus.comCanal(canal) { x in for i in 0..<min(x.count, saida.count) { saida[i] += x[i] } } }
    }
}

/// Uma métrica v2 de cada seção do plano, medida no áudio dado.
private func porSecao(_ musica: MusicaSinteticaDeRender, _ audio: AudioNativo, _ plano: Plano, _ metrica: OpcoesDeMedicao.Metrica,
                      _ caminho: String...) async throws -> [String: Double] {
    let medidas = try await musica.motor.medir(audio, opcoes: OpcoesDeMedicao(plano: plano, metricas: [metrica]))
    var saida: [String: Double] = [:]
    for secao in plano.secoes {
        guard var atual = medidas.secao(secao.nome).map(JSONValor.objeto) else { continue }
        for chave in caminho { atual = atual.objeto?[chave] ?? .nulo }
        if let valor = atual.comoDoublePython { saida[secao.nome] = valor }
    }
    return saida
}

private func mediana(_ valores: [Double]) -> Double {
    let ordenados = valores.sorted()
    guard !ordenados.isEmpty else { return .nan }
    let meio = ordenados.count / 2
    return ordenados.count % 2 == 1 ? ordenados[meio] : (ordenados[meio - 1] + ordenados[meio]) / 2
}

@Suite("F-VOZ-POR-SECAO (tarefa 34.8)", .serialized)
struct VozPorSecaoTests {
    @Test("a F-VOZ-POR-SECAO está no catálogo do motor: sintoma 6, buses vocal, sintes, harmonia, chops, fx e master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-VOZ-POR-SECAO" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-VOZ-POR-SECAO", sintomas: [6], busesAlterados: ["vocal", "sintes", "harmonia", "chops", "fx", "master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("ganho da voz por seção: com a flag, a voz menos a música da seção, em Short-term (P50), fica no alvo calibrável na leve e na cheia, no funk e no house; na rala, o ganho para no limite abaixo do único; sem a flag, as seções ficam longe do alvo; a bateria e o baixo não mudam")
    func ganhoPorSecao() async throws {
        let limiares = try Limiares.doBundle()
        let limite = try limiares.valor("L-VOZ-POR-SECAO-DESVIO-MAX-DB")
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        for kit in [Kit.funk, .house] {
            let alvo = try limiares.valor(kit == .funk ? "L-VOZ-POR-SECAO-ALVO-FUNK-LU" : "L-VOZ-POR-SECAO-ALVO-HOUSE-LU")
            let plano = planoDaVoz(kit: kit)
            let semFlag = try await renderizar(musica, plano)
            let comFlag = try await renderizar(musica, plano, flags: flag)
            #expect(comFlag.flagsEfetivas == ["F-VOZ-POR-SECAO"] && comFlag.avisos.isEmpty, "\(comFlag.flagsEfetivas) \(comFlag.avisos)")
            // a música de que sai o ganho é a do render sem a flag: as camadas antes do desmascaramento, que só a flag faz
            let musicaDaSecao = try await porSecao(musica, try soma(semFlag, ["bateria", "baixo", "harmonia", "chops", "sintes"]), plano,
                                                   .shortTerm, "lufs_short_term", "p50")
            let vozSem = try await porSecao(musica, try #require(semFlag.buses["vocal"]), plano, .shortTerm, "lufs_short_term", "p50")
            let vozCom = try await porSecao(musica, try #require(comFlag.buses["vocal"]), plano, .shortTerm, "lufs_short_term", "p50")
            var desvioSem: [String: Double] = [:], desvioCom: [String: Double] = [:]
            for secao in plano.secoes.map(\.nome) {
                let m = try #require(musicaDaSecao[secao], "\(kit) \(secao): a música sem Short-term")
                desvioSem[secao] = try #require(vozSem[secao], "\(kit) \(secao)") - m - alvo
                desvioCom[secao] = try #require(vozCom[secao], "\(kit) \(secao)") - m - alvo
            }
            let ganhoDaRala = try #require(vozCom["rala"]) - (try #require(vozSem["rala"]))
            print("F-VOZ-POR-SECAO \(kit): voz menos música menos o alvo (\(alvo) LU), por seção, sem a flag \(desvioSem) e com ela \(desvioCom); na rala, a voz muda \(ganhoDaRala) dB")
            // sem a flag, o ganho único deixa a leve e a cheia de lados opostos do alvo, longe dele
            #expect((desvioSem["leve"] ?? 0) - (desvioSem["cheia"] ?? 0) >= 2, "\(kit): sem a flag, a leve e a cheia deviam se afastar: \(desvioSem)")
            for secao in ["leve", "cheia"] {
                #expect(abs(desvioCom[secao] ?? .nan) <= 1, "\(kit): com a flag, a voz da \(secao) ficou longe do alvo: \(desvioCom)")
            }
            // na rala, o alvo pediria muito mais que o limite, e a voz desce o limite
            #expect((desvioSem["rala"] ?? 0) > limite + 2, "\(kit): a rala devia pedir mais que o limite: \(desvioSem)")
            #expect(abs(ganhoDaRala + limite) <= 0.5, "\(kit): na rala, a voz mudou \(ganhoDaRala) dB, e o limite é \(limite) dB")
            let a = ImpressaoDoRender(semFlag), b = ImpressaoDoRender(comFlag)
            #expect(a.audio["bateria"] == b.audio["bateria"] && a.audio["baixo"] == b.audio["baixo"], "\(kit): a flag mudou a bateria ou o baixo")
        }
    }

    @Test("desmascaramento com o SMR por compasso: com a flag, a presença (1,6–4 kHz) das camadas novas cai onde a voz canta, até L-VOZ-DESMASCARAR-DB, o resto delas não muda, e o SMR da voz por compasso sobe na seção cheia, fora o ganho da voz")
    func desmascaramento() async throws {
        let desmascarar = try Limiares.doBundle().valor("L-VOZ-DESMASCARAR-DB")
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoDaVoz(kit: .house)
        let semFlag = try await renderizar(musica, plano)
        let comFlag = try await renderizar(musica, plano, flags: flag)
        for bus in ["harmonia", "chops", "sintes"] {
            let antes = try #require(semFlag.buses[bus], "o plano devia ter o bus \(bus)")
            let depois = try #require(comFlag.buses[bus])
            let presencaAntes = try await porSecao(musica, antes, plano, .bandas, "bandas_db", "presenca_1600_4000")
            let presencaDepois = try await porSecao(musica, depois, plano, .bandas, "bandas_db", "presenca_1600_4000")
            let graveAntes = try await porSecao(musica, antes, plano, .bandas, "bandas_db", "medio_grave_120_500")
            let graveDepois = try await porSecao(musica, depois, plano, .bandas, "bandas_db", "medio_grave_120_500")
            let queda = try #require(presencaAntes["cheia"]) - (try #require(presencaDepois["cheia"]))
            let foraDaPresenca = try #require(graveDepois["cheia"]) - (try #require(graveAntes["cheia"]))
            print("F-VOZ-POR-SECAO \(bus): a presença cai \(queda) dB na seção cheia; de 120 a 500 Hz, muda \(foraDaPresenca) dB")
            // a queda da seção inteira depende de quanto dela a voz canta: ela fica acima de 1 dB e nunca passa de L-VOZ-DESMASCARAR-DB
            #expect(queda >= 1 && queda <= desmascarar + 0.1, "\(bus): a presença caiu \(queda) dB, e a flag abaixa até \(desmascarar) dB")
            #expect(abs(foraDaPresenca) <= 0.2, "\(bus): fora da presença, o bus mudou \(foraDaPresenca) dB")
        }
        // o SMR por compasso das métricas v2 sobe também porque o ganho da voz da seção muda; tira-se esse ganho, medido na presença da voz
        let vozAntes = try await porSecao(musica, try #require(semFlag.buses["vocal"]), plano, .bandas, "bandas_db", "presenca_1600_4000")
        let vozDepois = try await porSecao(musica, try #require(comFlag.buses["vocal"]), plano, .bandas, "bandas_db", "presenca_1600_4000")
        let ganhoDaVoz = try #require(vozDepois["cheia"]) - (try #require(vozAntes["cheia"]))
        let metricasSem = try #require(semFlag.metricasV2, "o render sem a flag não trouxe as métricas v2")
        let metricasCom = try #require(comFlag.metricasV2, "o render com a flag não trouxe as métricas v2")
        let smrSem = try #require(metricasSem.lista(secao: "cheia", "smr_presenca_db_por_compasso"))
        let smrCom = try #require(metricasCom.lista(secao: "cheia", "smr_presenca_db_por_compasso"))
        let subidas = zip(smrSem, smrCom).compactMap { sem, com in sem.flatMap { s in com.map { $0 - s } } }
        print("F-VOZ-POR-SECAO: SMR por compasso na seção cheia, sem a flag \(smrSem) e com ela \(smrCom); a voz da seção muda \(ganhoDaVoz) dB")
        #expect(!subidas.isEmpty && subidas.count == smrSem.count, "SMR sem medida: \(smrSem) \(smrCom)")
        #expect(mediana(subidas) - ganhoDaVoz >= 1.5, "fora o ganho da voz, o SMR mediano subiu só \(mediana(subidas) - ganhoDaVoz) dB")
    }
}
