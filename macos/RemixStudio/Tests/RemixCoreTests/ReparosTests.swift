import Foundation
import Testing
@testable import RemixCore

// Tarefa 33.7 (Componente 12, Algoritmo 10, Requisitos 42.3, 42.4 e 42.5): os reparos determinísticos da tabela do Componente 12 e o laço de
// verificação, aqui com renders simulados (as métricas v2 de cada render vêm prontas). O laço de verdade, com o motor, está em `PipelineTests`;
// a propriedade dele (33.8), em `VerificadorTests`.

/// O limiares.json do bundle com mudanças: o valor e o status de alguns limiares.
func limiaresComMudancas(_ mudancas: [String: (valor: Double?, status: String?)]) throws -> Limiares {
    let texto = try String(contentsOf: try #require(Limiares.urlDoBundle), encoding: .utf8)
    guard case .objeto(var raiz) = try LeitorJSON.ler(texto), case .lista(let itens)? = raiz["limiares"] else { throw ErroDosLimiares.invalido("teste") }
    raiz["limiares"] = .lista(itens.map { item in
        guard case .objeto(var o) = item, case .texto(let id)? = o["id"], let mudanca = mudancas[id] else { return item }
        if let valor = mudanca.valor { o["valor"] = .real(valor) }
        if let status = mudanca.status { o["status"] = .texto(status) }
        return .objeto(o)
    })
    return try Limiares(json: .objeto(raiz))
}

/// O plano do verificador como JSON, com a seção `i` mudada por `mudar`.
private func planoJSON(_ analise: Analise, _ mudancas: [Int: (inout SecaoDoPlano) -> Void] = [:]) -> JSONValor {
    var plano = planoDoVerificador(analise)
    for (i, mudar) in mudancas { mudar(&plano.secoes[i]) }
    return plano.paraDict()
}

private func portao(_ id: String, _ secoes: [Int], reprova: Bool = true, tipo: PortaoDoVerificador.Tipo = .suave) -> PortaoDoVerificador {
    PortaoDoVerificador(id: id, tipo: tipo, secoes: secoes, valor: 1, limiar: "L-X", valorDoLimiar: 0, reprova: reprova, excesso: 1)
}

/// O que um reparo nunca pode mudar: as seções (nome e compassos, e então o total), o `bpm` e a `fonte` de cada seção.
private func estrutura(_ plano: JSONValor) throws -> [String] {
    let p = try Plano(json: plano)
    return ["bpm \(p.bpm)", "total \(p.totalCompassos)"] + p.secoes.map { "\($0.nome) \($0.compassos) \($0.fonte)" }
}

@Suite("Reparos e laço de verificação (tarefa 33.7)")
struct ReparosTests {
    @Test("cada portão suave reprovado tem o reparo da tabela do Componente 12, com a edição em caminho JSON, num plano válido que guarda seções, bpm, fonte e total de compassos")
    func reparosDaTabela() throws {
        let analise = try analiseDoVerificador()
        let casos: [(String, [Int], [Int: (inout SecaoDoPlano) -> Void], String)] = [
            ("V-GRAVE-SOMADO", [3], [2: { $0.baixo.timbre = .b808; $0.baixo.volume = 1.2 }], "/secoes/2/baixo/volume: 1.2 -> 1.1"),
            ("V-CHOQUE", [3], [2: { $0.baixo.seguirOriginal = true; $0.baixo.graus = [5, 4] }],
             "/secoes/2/baixo/seguir_original: true -> false; /secoes/2/baixo/graus: [5, 4] -> [1]"),
            ("V-SMR-DA-VOZ", [2], [1: { $0.harmoniaOriginal = true }], "/secoes/1/harmonia_original: true -> false"),
            ("V-SMR-DA-VOZ", [2], [1: { s in
                var a = Sinte(instrumento: .pluck); a.padrao = "x...x...x...x..."; a.graus = [1]; a.volume = 0.8
                var b = Sinte(instrumento: .supersaw); b.padrao = "x...x...x...x..."; b.graus = [1]; b.volume = 1.3
                s.sintes = [a, b]
            }], "/secoes/1/sintes/1/volume: 1.3 -> 1.2"),
            ("V-BUILD-MAIS-ALTO", [2, 3], [1: { $0.fx = [.riser, .sirene] }], "/secoes/1/fx: -sirene"),
            ("V-IMPACTO-DO-DROP", [3], [:], "/secoes/1/fx: +pausa_antes_do_drop"),
        ]
        for (id, secoes, mudancas, edicao) in casos {
            let antes = planoJSON(analise, mudancas)
            let relatorio = RelatorioDoVerificador(portoes: [portao(id, secoes)])
            let (depois, reparos) = try #require(Verificador().reparar(antes, relatorio: relatorio, analise: analise, stems: nil), "\(id): sem reparo")
            #expect(reparos == [ReparoAplicado(portao: id, edicao: edicao)], "\(id): \(reparos)")
            #expect(validarPlano(depois, analise: analise, stems: nil).ok, "\(id): o plano reparado é inválido")
            #expect(try estrutura(depois) == estrutura(antes), "\(id): o reparo mudou seção, bpm, fonte ou total")
            #expect(depois != antes, "\(id)")
        }
    }

    @Test("com a F-GRAVE-DUCK no job, o reparo do grave somado faz do kick o dono do grave da seção, com ducking 1, e não baixa o 808; sem a flag, baixa o volume como antes (tarefa 34.1)")
    func reparoDoGraveComAFlag() throws {
        let analise = try analiseDoVerificador()
        let relatorio = RelatorioDoVerificador(portoes: [portao("V-GRAVE-SOMADO", [3])])
        let antes = planoJSON(analise, [2: { $0.baixo.timbre = .b808; $0.baixo.volume = 1.2 }])
        let (depois, reparos) = try #require(Verificador().reparar(antes, relatorio: relatorio, analise: analise, stems: nil, flags: ["F-GRAVE-DUCK"]))
        #expect(reparos == [ReparoAplicado(portao: "V-GRAVE-SOMADO", edicao: #"/secoes/2/grave: ausente -> {"dono": "kick", "ducking": 1}"#)], "\(reparos)")
        #expect(depois["secoes"]?.lista?[2]["baixo"]?["volume"] == .real(1.2), "o reparo com a flag baixou o 808")
        #expect(validarPlano(depois, analise: analise, stems: nil).ok)
        #expect(try estrutura(depois) == estrutura(antes))
        // um dono que já existe vira o kick; com o kick dono e ducking 1, não há o que mudar
        var outro = try #require(antes.objeto)
        var secoes = try #require(outro["secoes"]?.lista)
        var secao = try #require(secoes[2].objeto)
        secao["grave"] = .objeto(ObjetoJSON([("dono", .texto("808"))]))
        secoes[2] = .objeto(secao)
        outro["secoes"] = .lista(secoes)
        let (_, doOutro) = try #require(Verificador().reparar(.objeto(outro), relatorio: relatorio, analise: analise, stems: nil, flags: ["F-GRAVE-DUCK"]))
        #expect(doOutro.map(\.edicao) == [#"/secoes/2/grave: {"dono": "808"} -> {"dono": "kick", "ducking": 1}"#], "\(doOutro)")
        #expect(Verificador().reparar(depois, relatorio: relatorio, analise: analise, stems: nil, flags: ["F-GRAVE-DUCK"]) == nil)
        // sem a flag, o reparo de sempre
        let (_, semFlag) = try #require(Verificador().reparar(antes, relatorio: relatorio, analise: analise, stems: nil))
        #expect(semFlag == [ReparoAplicado(portao: "V-GRAVE-SOMADO", edicao: "/secoes/2/baixo/volume: 1.2 -> 1.1")])
    }

    @Test("com a F-BREQUE-COM-CAUDA no job, o reparo do impacto do drop põe um breque de 1 tempo com cauda no build, no lugar da pausa; com pausa ou breque no build, não há o que mudar (tarefa 34.12)")
    func reparoDoImpactoComOBreque() throws {
        let analise = try analiseDoVerificador()
        let relatorio = RelatorioDoVerificador(portoes: [portao("V-IMPACTO-DO-DROP", [3])])
        let flags: Set<FlagDoMotor.ID> = ["F-BREQUE-COM-CAUDA"]
        let antes = planoJSON(analise)
        let (depois, reparos) = try #require(Verificador().reparar(antes, relatorio: relatorio, analise: analise, stems: nil, flags: flags))
        #expect(reparos == [ReparoAplicado(portao: "V-IMPACTO-DO-DROP", edicao: #"/secoes/1/breque: ausente -> {"tempos": 1, "cauda": true}"#)], "\(reparos)")
        #expect(depois["secoes"]?.lista?[1]["fx"]?.lista?.contains(.texto("pausa_antes_do_drop")) != true, "o reparo com a flag pôs a pausa")
        #expect(validarPlano(depois, analise: analise, stems: nil).ok)
        #expect(try estrutura(depois) == estrutura(antes))
        #expect(Verificador().reparar(depois, relatorio: relatorio, analise: analise, stems: nil, flags: flags) == nil)
        // o build com a pausa já tem a cauda com a flag: não há o que mudar
        let comPausa = planoJSON(analise, [1: { $0.fx = [.pausaAntesDoDrop] }])
        #expect(Verificador().reparar(comPausa, relatorio: relatorio, analise: analise, stems: nil, flags: flags) == nil)
        // sem a flag, o reparo de sempre
        let (_, semFlag) = try #require(Verificador().reparar(antes, relatorio: relatorio, analise: analise, stems: nil))
        #expect(semFlag == [ReparoAplicado(portao: "V-IMPACTO-DO-DROP", edicao: "/secoes/1/fx: +pausa_antes_do_drop")])
    }

    @Test("o reparo do build tira um efeito por rodada, na ordem sirene, riser e rolo de caixa; sem nada a mudar, reparar devolve nil")
    func semNadaAMudar() throws {
        let analise = try analiseDoVerificador()
        var plano = planoJSON(analise, [1: { $0.fx = [.roloDeCaixa, .riser, .sirene] }])
        var edicoes: [String] = []
        let build = RelatorioDoVerificador(portoes: [portao("V-BUILD-MAIS-ALTO", [2, 3])])
        while let (novo, reparos) = Verificador().reparar(plano, relatorio: build, analise: analise, stems: nil) {
            plano = novo
            edicoes += reparos.map(\.edicao)
        }
        #expect(edicoes == ["/secoes/1/fx: -sirene", "/secoes/1/fx: -riser", "/secoes/1/fx: -rolo_de_caixa"])
        let semReparo: [RelatorioDoVerificador] = [
            RelatorioDoVerificador(portoes: [portao("V-GRAVE-SOMADO", [3])]),  // sem 808 na seção
            RelatorioDoVerificador(portoes: [portao("V-EMENDAS", [2]), portao("V-ATRASO-DA-GRADE", [2])]),  // sem reparo na tabela
            RelatorioDoVerificador(portoes: [portao("V-IMPACTO-DO-DROP", [3], reprova: false)]),  // só aviso (B1)
            RelatorioDoVerificador(portoes: [portao("V-PICO", [], tipo: .duro)]),
            RelatorioDoVerificador(portoes: []),
        ]
        for r in semReparo { #expect(Verificador().reparar(planoJSON(analise), relatorio: r, analise: analise, stems: nil) == nil, "\(r.portoes.map(\.id))") }
        let noMinimo = planoJSON(analise, [2: { $0.baixo.timbre = .b808; $0.baixo.volume = 0.2 }])
        #expect(Verificador().reparar(noMinimo, relatorio: semReparo[0], analise: analise, stems: nil) == nil, "o 808 já está no mínimo da faixa")
    }

    @Test("um portão reprovado sem reparo possível não impede o reparo dos outros portões do mesmo relatório")
    func portaoSemReparoNaoImpedeOsOutros() throws {
        let analise = try analiseDoVerificador()
        // o SMR da seção 2 não tem o que mudar (sem sintes e sem harmonia_original); tirar a sirene do build vale
        let plano = planoJSON(analise, [1: { $0.fx = [.sirene] }])
        let r = RelatorioDoVerificador(portoes: [portao("V-SMR-DA-VOZ", [2]), portao("V-BUILD-MAIS-ALTO", [2, 3])])
        let (_, reparos) = try #require(Verificador().reparar(plano, relatorio: r, analise: analise, stems: ["vocals"]))
        #expect(reparos.map(\.portao) == ["V-BUILD-MAIS-ALTO"])
    }

    @Test("o laço aceita a rodada que reduz a dívida, descarta a que não reduz e para; um portão duro no render que fica vira o erro com a mensagem")
    func lacoComRendersSimulados() async throws {
        let analise = try analiseDoVerificador()
        let limiares = try limiaresComStatus("validado em teste")
        let tipado = planoDoVerificador(analise)
        let inicial = planoJSON(analise, [1: { $0.fx = [.riser, .sirene] }])
        // o build cai de -6 para -7 LUFS com a primeira rodada (aceita) e volta a -6,5 com a segunda (descartada)
        var builds = [-7.0, -6.5]
        func medir(_ build: Double, pico: Double = -1.0000003) throws -> MetricasV2 {
            var s = secoesLimpas()
            s[1].stP50 = build
            return try metricasSinteticas(s, pico: pico)
        }
        func verificar(_ plano: JSONValor, _ metricas: MetricasV2) throws -> RelatorioDoVerificador {
            try Verificador().verificar(metricas, master: masterDoPlano(tipado), plano: try Plano(json: plano), analise: analise, detalhes: nil, limiares: limiares)
        }
        let metricasIniciais = try medir(-6.0)
        let r = try await LacoDeVerificacao.executar(plano: inicial, render: metricasIniciais, relatorio: try verificar(inicial, metricasIniciais), analise: analise,
                                                     stems: nil, renderizar: { _ in try medir(builds.removeFirst()) }, verificar: verificar)
        #expect(r.relatorio.rodadasDeReparo == 2 && r.aceitas.count == 1 && builds.isEmpty)
        #expect(r.relatorio.reparosAplicados == [ReparoAplicado(portao: "V-BUILD-MAIS-ALTO", edicao: "/secoes/1/fx: -sirene")])
        let aceita = try #require(r.aceitas.first, "nenhuma rodada aceita")
        #expect(r.plano == aceita.plano && r.render == aceita.render && !r.relatorio.aprovado)

        await #expect(throws: ErroDoVerificador.self) {
            let comPico = try medir(-6.0, pico: 0.3)
            _ = try await LacoDeVerificacao.executar(plano: inicial, render: comPico, relatorio: try verificar(inicial, comPico), analise: analise, stems: nil,
                                                     renderizar: { _ in Issue.record("renderizou com portão duro reprovado"); return comPico }, verificar: verificar)
        }
        let erro = ErroDoVerificador.portaoDuro(portao: "V-VOZ-AUSENTE", secao: 3, plano: inicial, relatorio: RelatorioDoVerificador(portoes: []))
        #expect(erro.localizedDescription == "O render reprovou num portão duro (V-VOZ-AUSENTE, seção 3).")
        #expect(ErroDoVerificador.portaoDuro(portao: "V-PICO", secao: nil, plano: inicial, relatorio: RelatorioDoVerificador(portoes: [])).localizedDescription
                == "O render reprovou num portão duro (V-PICO).")
    }

    @Test("o relatório volta do verificador.json com os portões, a situação, as rodadas e os reparos")
    func relatorioDoArquivo() throws {
        var r = RelatorioDoVerificador(portoes: [portao("V-BUILD-MAIS-ALTO", [2, 3]), portao("V-CHOQUE", [2], reprova: false)])
        r.rodadasDeReparo = 2
        r.reparosAplicados = [ReparoAplicado(portao: "V-BUILD-MAIS-ALTO", edicao: "/secoes/1/fx: -sirene")]
        let lido = try RelatorioDoVerificador(json: try LeitorJSON.ler(EscritorJSON.escrever(r.paraDict(), indentacao: 2)))
        #expect(lido.portoes.map(\.id) == ["V-BUILD-MAIS-ALTO", "V-CHOQUE"] && lido.portoes.map(\.reprova) == [true, false])
        #expect(lido.portoes[0].secoes == [2, 3] && lido.rodadasDeReparo == 2 && lido.reparosAplicados == r.reparosAplicados)
        #expect(lido.dividaGravada == r.divida && !lido.aprovado)
    }
}
