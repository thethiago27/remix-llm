import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.8, Property 33 (Requisitos 42.2, 42.3 e 42.5): o verificador termina e não piora o plano. Para todo plano válido e todas as
// métricas geradas: `verificar` é determinístico; `aprovado` é verdadeiro se e somente se nenhum portão reprovou, e um portão com limiar
// "a validar" nunca reprova (B1); o laço de reparo faz no máximo 2 rodadas; todo plano que ele manda renderizar é válido e tem as mesmas seções,
// bpm, fontes e total de compassos; cada rodada aceita reduz estritamente a dívida; e um portão duro reprovado sempre vira erro, nunca um render
// entregue. Os renders são simulados: cada um devolve métricas sorteadas para as seções do plano. O laço com o motor está em `PipelineTests`.

private let nomesDeSecao = ["intro", "verso", "build", "drop", "break", "build_2", "drop_2", "outro"]
private let padroes = ["x...x...x...x...", "....x.......x...", "x.o.x..ox.o.x..."]
private let idsDosPortoesSuaves = ["L-DROP-IMPACTO-MIN-LU", "L-BUILD-MAIOR-QUE-DROP-LU", "L-SMR-MIN-DB", "L-SMR-FRACAO-MAX", "L-GRAVE-SOMA-MENOS-808-MAX-DB",
                                   "L-CHOQUE-MAX", "L-EMENDA-QUEDA-MAX-DB", "L-GRADE-ATRASO-MAX-MS"]

/// Um plano válido sorteado para a análise sintética, com campos que os reparos mexem (808, seguir_original, harmonia_original, sintes, fx).
private func planoSorteado(_ g: inout GeradorAleatorio, _ analise: Analise) -> Plano? {
    var secoes: [SecaoDoPlano] = []
    for i in 0..<(3 + g.inteiro(4)) {
        var s = SecaoDoPlano(nome: nomesDeSecao[min(i, nomesDeSecao.count - 1)], compassos: 4 * (1 + g.inteiro(4)))
        s.fonte = g.escolher(analise.secoes).id
        s.vocal = g.escolher(ModoVocal.allCases)
        s.harmoniaOriginal = g.sorte(0.3)
        s.kick = g.escolher(padroes)
        s.baixo.padrao = g.escolher(padroes + [""])
        s.baixo.timbre = g.escolher(TimbreDoBaixo.allCases)
        s.baixo.volume = g.escolher([0.2, 0.6, 1.0, 1.3])
        s.baixo.seguirOriginal = g.sorte(0.4)
        s.baixo.graus = [1 + g.inteiro(7)]
        s.fx = Efeito.allCases.filter { _ in g.sorte(0.3) }
        for _ in 0..<g.inteiro(3) {
            var camada = Sinte(instrumento: g.escolher(Instrumento.allCases))
            camada.padrao = g.escolher(padroes)
            camada.graus = [1 + g.inteiro(7)]
            camada.volume = g.escolher([0.2, 0.8, 1.0, 1.5])
            s.sintes.append(camada)
        }
        secoes.append(s)
    }
    let plano = Plano(bpm: 120, secoes: secoes)
    return validarPlano(plano.paraDict(), analise: analise, stems: nil).ok ? plano : nil
}

/// As métricas de um render sorteado do plano: quase sempre dentro dos portões duros, às vezes fora; os suaves passam ou não.
private func renderSorteado(_ g: inout GeradorAleatorio, _ plano: Plano) throws -> (MetricasV2, SinalDoMaster) {
    var secoes: [SecaoMedida] = []
    for (i, s) in plano.secoes.enumerated() {
        var m = SecaoMedida()
        m.nome = s.nome
        m.compassos = s.compassos
        m.stP50 = -14 + Double(g.inteiro(100)) / 10
        m.impacto = i > 0 && s.nome.contains("drop") ? -4 + Double(g.inteiro(80)) / 10 : nil
        m.smr = (0..<s.compassos).map { _ in g.sorte(0.2) ? nil : -50 + Double(g.inteiro(650)) / 10 }
        m.grave = g.sorte(0.2) ? nil : -1 + Double(g.inteiro(70)) / 10
        m.choque = (0..<s.compassos).map { _ in Double(g.inteiro(50)) / 100 }
        m.emendas = g.sorte(0.2) ? nil : -Double(g.inteiro(250)) / 10
        m.vozLUFS = s.vocal != .nenhum && g.sorte(0.05) ? nil : -30 + Double(g.inteiro(220)) / 10
        secoes.append(m)
    }
    let pico = g.sorte(0.1) ? -0.9 + Double(g.inteiro(14)) / 10 : -1.0000003
    let truePeak = g.sorte(0.1) ? Double(1 + g.inteiro(10)) / 10 : -1.2 + Double(g.inteiro(7)) / 10
    let esperadas = Verificador.amostrasEsperadas(plano)
    let master = g.sorte(0.05) ? SinalDoMaster(canais: 2, amostras: esperadas + g.escolher([-1, 1]), finito: true)
        : SinalDoMaster(canais: 2, amostras: esperadas, finito: !g.sorte(0.03))
    return (try metricasSinteticas(secoes, pico: pico, truePeak: truePeak), master)
}

/// O que um reparo nunca muda: o bpm, o total de compassos e, por seção, o nome, os compassos e a fonte.
private func estrutura(_ plano: Plano) -> [String] {
    ["bpm \(plano.bpm)", "total \(plano.totalCompassos)"] + plano.secoes.map { "\($0.nome) \($0.compassos) \($0.fonte)" }
}

@Suite("O verificador termina e não piora o plano (Property 33)")
struct VerificadorTests {
    @Test("para todo plano válido e todas as métricas sorteadas: verificar é determinístico, aprovado só sem portão reprovado e um portão 'a validar' nunca reprova")
    func verificarDeterministico() throws {
        let analise = try analiseDoVerificador()
        var g = GeradorAleatorio(semente: 0x33_08_01)
        var casos = 0, reprovados = 0, avisos = 0, tentativas = 0
        while casos < 300 {
            tentativas += 1
            try #require(tentativas < 5000, "o sorteador de planos quase não dá plano válido")
            guard let plano = planoSorteado(&g, analise) else { continue }
            let mudancas = Dictionary(uniqueKeysWithValues: idsDosPortoesSuaves.map { ($0, (valor: Double?.none, status: Optional(g.sorte(0.5) ? Verificador.statusAValidar : "validado em teste"))) })
            let limiares = try limiaresComMudancas(mudancas)
            let (metricas, master) = try renderSorteado(&g, plano)
            let a = try Verificador().verificar(metricas, master: master, plano: plano, analise: analise, detalhes: nil, limiares: limiares)
            let b = try Verificador().verificar(metricas, master: master, plano: plano, analise: analise, detalhes: nil, limiares: limiares)
            #expect(a == b && EscritorJSON.escrever(a.paraDict(), indentacao: nil) == EscritorJSON.escrever(b.paraDict(), indentacao: nil), "caso \(casos)")
            #expect(a.aprovado == a.portoes.allSatisfy { !$0.reprova }, "caso \(casos)")
            #expect(a.paraDict().objeto?["aprovado"] == .booleano(a.aprovado))
            for p in a.portoes {
                let lidos = ([p.limiar] + (p.id == "V-SMR-DA-VOZ" ? ["L-SMR-MIN-DB"] : [])).compactMap { $0 }.compactMap { limiares.entrada($0) }
                if lidos.contains(where: { $0.status == Verificador.statusAValidar }) { #expect(!p.reprova, "caso \(casos): \(p.id) com limiar a validar reprovou") }
                if p.tipo == .suave { #expect(p.excesso > 0, "caso \(casos): \(p.id) marcado sem violação") }
            }
            #expect(a.divida >= 0 && (a.aprovado ? a.divida == 0 : true), "caso \(casos)")
            reprovados += a.portoes.filter(\.reprova).count
            avisos += a.portoes.filter { !$0.reprova }.count
            casos += 1
        }
        print("PROPRIEDADE 33 (verificar): \(casos) casos, \(reprovados) portões reprovados e \(avisos) avisos")
        #expect(reprovados > 0 && avisos > 0, "o sorteio precisa exercitar os dois lados")
    }

    @Test("para todo plano válido e todos os renders sorteados: o laço faz no máximo 2 rodadas, só renderiza planos válidos com a mesma estrutura, cada rodada aceita reduz a dívida, e um portão duro sempre vira erro")
    func lacoTerminaENaoPiora() async throws {
        let analise = try analiseDoVerificador()
        let limiares = try limiaresComStatus("validado em teste")
        var g = GeradorAleatorio(semente: 0x33_08_02)
        var casos = 0, comRodada = 0, comAceita = 0, erros = 0, tentativas = 0
        while casos < 200 {
            tentativas += 1
            try #require(tentativas < 5000, "o sorteador de planos quase não dá plano válido")
            guard let plano = planoSorteado(&g, analise) else { continue }
            let json = plano.paraDict()
            let inicial = try renderSorteado(&g, plano)
            let relatorioInicial = try Verificador().verificar(inicial.0, master: inicial.1, plano: plano, analise: analise, detalhes: nil, limiares: limiares)
            var renderizados: [JSONValor] = []
            var relatorios: [RelatorioDoVerificador] = []
            var gerador = g
            do {
                let r = try await LacoDeVerificacao.executar(
                    plano: json, render: inicial, relatorio: relatorioInicial, analise: analise, stems: nil,
                    renderizar: { novo in
                        renderizados.append(novo)
                        return try renderSorteado(&gerador, try Plano(json: novo))
                    },
                    verificar: { novo, feito in
                        let relatorio = try Verificador().verificar(feito.0, master: feito.1, plano: try Plano(json: novo), analise: analise, detalhes: nil, limiares: limiares)
                        relatorios.append(relatorio)
                        return relatorio
                    })
                #expect(!r.relatorio.temPortaoDuroReprovado, "caso \(casos): render entregue com portão duro reprovado")
                var divida = relatorioInicial.divida
                for rodada in r.aceitas {
                    #expect(rodada.relatorio.divida < divida, "caso \(casos): rodada aceita sem reduzir a dívida (\(rodada.relatorio.divida) contra \(divida))")
                    divida = rodada.relatorio.divida
                }
                #expect(r.relatorio.rodadasDeReparo == renderizados.count && r.aceitas.count <= renderizados.count, "caso \(casos)")
                #expect(r.relatorio.reparosAplicados == r.aceitas.flatMap(\.reparos), "caso \(casos)")
                if let ultima = r.aceitas.last { #expect(r.plano == ultima.plano && r.relatorio.portoes == ultima.relatorio.portoes, "caso \(casos)") }
                else { #expect(r.plano == json && r.relatorio.portoes == relatorioInicial.portoes, "caso \(casos)") }
                comAceita += r.aceitas.isEmpty ? 0 : 1
            } catch let erro as ErroDoVerificador {
                guard case .portaoDuro(let portao, _, _, let relatorio) = erro else { continue }
                #expect(relatorio.temPortaoDuroReprovado && relatorio.primeiroPortaoDuroReprovado?.id == portao, "caso \(casos)")
                if relatorioInicial.temPortaoDuroReprovado { #expect(renderizados.isEmpty, "caso \(casos): reparou com portão duro reprovado") }
                erros += 1
            }
            g = gerador
            #expect(renderizados.count <= LacoDeVerificacao.rodadasMaximas, "caso \(casos): \(renderizados.count) renders de reparo")
            for novo in renderizados {
                #expect(validarPlano(novo, analise: analise, stems: nil).ok, "caso \(casos): plano intermediário inválido")
                #expect(estrutura(try Plano(json: novo)) == estrutura(plano), "caso \(casos): o reparo mudou a estrutura do plano")
            }
            comRodada += renderizados.isEmpty ? 0 : 1
            casos += 1
        }
        print("PROPRIEDADE 33 (laço): \(casos) casos, \(comRodada) com rodada de reparo, \(comAceita) com rodada aceita e \(erros) com portão duro")
        #expect(comRodada > 0 && comAceita > 0 && erros > 0, "o sorteio precisa exercitar rodadas, aceites e portões duros")
    }
}
