import Foundation
import Testing
@testable import RemixCore

@Suite("Variações de arranjo e set")
struct VariacoesCriativasTests {
    private let analise = Analise(
        bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: [0, 2, 4, 6, 8],
        secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 4, energia: 0.9, vocal: 0.8)],
        duracao: 8, notasBaixo: [0, 0, 0, 0], acordes: []
    )

    /// Dois loops de bateria e dois de percussão no andamento dos presets.
    private let retrato = RetratoDoCatalogo(recursos: [("beat-a", PapelDoLoop.bateria), ("beat-b", .bateria), ("shaker-a", .percussao), ("shaker-b", .percussao)].map {
        RecursoDeSom(id: "loop:apple/\($0.0)", tipo: .loop, fonte: .appleLoops, raiz: URL(fileURLWithPath: "/tmp"), caminhoRelativo: "\($0.0).caf", nome: $0.0,
                     genero: "House", beatCount: 8, compassos: 2, bpmOriginal: 124, timeSignature: "4/4", papelPadrao: $0.1, papeisPermitidos: [$0.1])
    })

    @Test("Os presets só tocam loops do catálogo e stems, e o segundo drop e o segundo build trocam de loop", arguments: EstiloDeRegras.allCases)
    func presets(_ estilo: EstiloDeRegras) throws {
        let gerador = PlanejadorPorRegras(estilo: estilo)
        let flags: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDosSons]
        let dados = gerador.planejar(analise, stems: nil, flags: flags, retrato: retrato)
        #expect(dados == gerador.planejar(analise, stems: nil, flags: flags, retrato: retrato))
        #expect(PartesRemovidas.citadas(em: dados).isEmpty)
        let res = validarPlano(dados, analise: analise, stems: nil, flags: flags, sons: ContextoDeValidacaoDeSons(retrato: retrato))
        #expect(res.ok, "\(res.erros)")
        let achados = lintMusical(dados, analise: analise, detalhes: nil, stems: nil, flags: flags, limiares: try Limiares.doBundle(), retrato: retrato)
        #expect(achados.filter { ["L-EMPILHAMENTO", "L-BUILDS-IGUAIS"].contains($0.regra) }.isEmpty)
        let secoes = try Plano(json: dados).secoes
        let subidas = secoes.filter { ["build", "breque"].contains($0.nome) }
        let drops = secoes.filter { $0.nome == "drop" }
        try #require(subidas.count == 2 && drops.count >= 2)
        #expect(subidas.allSatisfy { $0.fx.contains(.pausaAntesDoDrop) })
        func loop(_ secao: SecaoDoPlano, _ papel: PapelDoLoop) -> String? { secao.loops.first { $0.papel == papel }?.id }
        #expect(loop(drops[0], .bateria) != nil && loop(drops[drops.count - 1], .bateria) != nil)
        #expect(loop(drops[0], .bateria) != loop(drops[drops.count - 1], .bateria))
        #expect(subidas.allSatisfy { loop($0, .percussao) != nil })
    }

    @Test("Sem catálogo, os presets tocam os stems originais no lugar dos loops, e nenhuma seção fica muda", arguments: EstiloDeRegras.allCases)
    func presetsSemCatalogo(_ estilo: EstiloDeRegras) throws {
        for stems: Set<String> in [["vocals", "drums", "other"], ["vocals"]] {
            let dados = PlanejadorPorRegras(estilo: estilo).planejar(analise, stems: stems)
            #expect(validarPlano(dados, analise: analise, stems: stems).ok)
            let secoes = try Plano(json: dados).secoes
            #expect(secoes.allSatisfy { $0.loops.isEmpty })
            #expect(secoes.contains { $0.bateriaOriginal } == stems.contains("drums") && secoes.contains { $0.harmoniaOriginal } == stems.contains("other"))
            #expect(secoes.allSatisfy { $0.vocal != .nenhum || $0.chops != nil || $0.bateriaOriginal || $0.harmoniaOriginal })
        }
    }

    /// Verso (S1) e refrão (S2) distintos, para conferir de onde sai cada seção.
    private func cancao(_ modo: Modo) -> Analise {
        Analise(bpm: 120, tonalidade: Tonalidade(tonica: 9, modo: modo), iniciosCompasso: (0...16).map { Double($0) * 2 },
                secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 8, energia: 0.4, vocal: 0.9),
                         Secao(id: "S2", rotulo: "B", compassoInicio: 8, compassos: 8, energia: 0.9, vocal: 0.8)],
                duracao: 32, notasBaixo: Array(repeating: 9, count: 16), acordes: [])
    }

    @Test("Pop e synth-pop com os stems passam limpos no lint, fora o resto da voz na harmonia da intro e do outro", arguments: [EstiloDeRegras.pop, .synthPop], [Modo.maior, .menor])
    func popSemAchados(_ estilo: EstiloDeRegras, _ modo: Modo) throws {
        let analise = cancao(modo)
        for stems: Set<String> in [["vocals", "drums", "bass", "other"]] {
            let dados = PlanejadorPorRegras(bpmAlvo: 120, estilo: estilo).planejar(analise, stems: stems)
            #expect(validarPlano(dados, analise: analise, stems: stems) == ResultadoValidacao())
            let achados = lintMusical(dados, analise: analise, detalhes: nil, stems: stems, flags: [], limiares: try Limiares.doBundle())
            // Sem catálogo e com a música toda cantada, a intro (e o outro do synth-pop) toca só a harmonia de um trecho cantado, e o
            // L-VOZ-NA-HARMONIA (26/12/2026) avisa disso com razão. É o único achado aceito aqui.
            let outros = achados.filter { $0.regra != "L-VOZ-NA-HARMONIA" }
            #expect(outros.isEmpty, "\(outros.map { "\($0.regra): \($0.explicacao)" })")
        }
    }

    @Test("O DJ pode aplicar cada alternativa na mesma janela sem reordenar")
    func ferramentaDJ() async throws {
        let lista = try (0...1).map { try makeSyntheticAnalysis(file: "/m/\($0).wav", bpm: 124, key: MusicalKey.parse("8A"), vocalRatio: 0) }
        let analises = Dictionary(uniqueKeysWithValues: lista.map { ($0.file, $0) })
        let base = try await AutoMixPlannerV2().planSet(analyses: lista, options: .init(transitionBeats: 16)).plan
        let nome = "suggest_transitions"
        let dj = AutoMixDJToolExecutor(plan: base, analyses: analises)
        for (executor, indice) in [(dj, -1), (dj, 1), (AutoMixDJToolExecutor(plan: base), 0)] {
            let erro = await executor.execute(.init(id: "1", nome: nome, argumentos: ["index": .inteiro(Int64(indice))]))
            #expect(try LeitorJSON.ler(erro)["error"] != nil)
            #expect(executor.toolCalls.isEmpty)
        }
        let texto = await dj.execute(.init(id: "2", nome: nome, argumentos: ["index": 0]))
        #expect(dj.workingPlan == base && dj.toolCalls.map(\.name) == [nome])
        let opcoes = try #require(LeitorJSON.ler(texto)["alternatives"]?.lista)
        try #require(!opcoes.isEmpty)
        for opcao in opcoes {
            let copia = AutoMixDJToolExecutor(plan: base, analyses: analises)
            let args = try #require(opcao["update_transition"])
            let retorno = await copia.execute(.init(id: "3", nome: "update_transition", argumentos: args))
            #expect(try LeitorJSON.ler(retorno)["ok"] == true)
            let proposta = copia.workingPlan
            try proposta.validate()
            #expect(proposta.tracks == base.tracks && proposta.transitions[0].beats == base.transitions[0].beats)
            #expect(proposta.transitions[0].style != base.transitions[0].style)
            #expect(proposta.transitions[0].curves != base.transitions[0].curves || proposta.transitions[0].fxOut != base.transitions[0].fxOut)
            let auditoria = MixAuditor.audit(plan: proposta, analyses: analises).transitions[0]
            #expect(opcao["audit_score"]?.comoNumero == auditoria.score)
            #expect(auditoria.score >= MixAuditor.audit(plan: base, analyses: analises).transitions[0].score)
        }
    }

    @Test("O DJ preserva loops manuais nos dois decks e transições com stems")
    func passagensEspeciais() async throws {
        let lista = try (0...1).map { try makeSyntheticAnalysis(file: "/m/\($0).wav", bpm: 124, key: MusicalKey.parse("8A"), vocalRatio: 0) }
        let analises = Dictionary(uniqueKeysWithValues: lista.map { ($0.file, $0) })
        let base = try await AutoMixPlannerV2().planSet(analyses: lista, options: .init(transitionBeats: 16)).plan
        let edicoes: [(String, JSONValor)] = [
            ("set_loop", ["transition_index": 0, "deck": "a", "at_beat": 0, "length_beats": 2]),
            ("set_loop", ["transition_index": 0, "deck": "b", "at_beat": 0, "length_beats": 2]),
            ("update_transition", ["index": 0, "stem_mode": "vocal_duck_a"]),
        ]
        for (nome, argumentos) in edicoes {
            let dj = AutoMixDJToolExecutor(plan: base, analyses: analises)
            let edicao = await dj.execute(.init(id: "1", nome: nome, argumentos: argumentos))
            try #require(LeitorJSON.ler(edicao)["ok"] == true)
            let editado = dj.workingPlan
            let resposta = await dj.execute(.init(id: "2", nome: "suggest_transitions", argumentos: ["index": 0]))
            #expect(try LeitorJSON.ler(resposta)["alternatives"] == [])
            #expect(dj.workingPlan == editado)
        }
    }
}

extension VariacoesCriativasTests {
    @Test("Em dez faixas, as alternativas circulam e escolhas explícitas e modo sutil prevalecem")
    func setLongo() async throws {
        let faixas = try (0..<10).map {
            try makeSyntheticAnalysis(file: "/m/\($0).wav", bpm: 124, key: MusicalKey.parse("8A"), vocalRatio: 0)
        }
        let gerador = AutoMixPlannerV2()
        let opcoes = PlanOptions(transitionBeats: 16, allowLoops: false)
        let ordem = faixas.map(\.file)
        let plano = try await gerador.planSet(analyses: faixas, options: opcoes, directives: .init(order: ordem)).plan
        let estilos = plano.transitions.map(\.style)
        #expect(Set(estilos).count >= 4)
        #expect(!MixAuditor.audit(plan: plano).issues.contains { $0.code == "STYLE_REPETITION" })
        let fixas = Dictionary(uniqueKeysWithValues: plano.transitions.indices.map { i in
            (i, TransitionChoice(cueOutA: plano.tracks[i].cueOut, cueInB: plano.tracks[i + 1].cueIn, beats: 16, style: .bassSwap))
        })
        let dirigido = try await gerador.planSet(analyses: faixas, options: opcoes, directives: .init(order: ordem, choices: fixas)).plan
        #expect(dirigido.transitions.allSatisfy { $0.style == .bassSwap })
        var sutil = opcoes
        sutil.creativity = .subtle
        let suave = try await gerador.planSet(analyses: faixas, options: sutil, directives: .init(order: ordem)).plan
        #expect(Set(suave.transitions.map(\.style)).count == 1)
        #expect(plano.tracks == suave.tracks)
        #expect(plano.transitions.map(\.beats) == suave.transitions.map(\.beats))
    }

    @Test("A variação automática e o DJ usam o mesmo corte quando os tons conflitam")
    func conflitoHarmonico() async throws {
        let faixas = try ["8A", "8A", "8A", "2A"].enumerated().map { i, tom in
            try makeSyntheticAnalysis(file: "/m/\(i).wav", bpm: 124, key: MusicalKey.parse(tom), vocalRatio: 0)
        }
        let opcoes = PlanOptions(transitionBeats: 16, allowPitchShift: false, allowLoops: false)
        let plano = try await AutoMixPlannerV2().planSet(
            analyses: faixas, options: opcoes, directives: .init(order: faixas.map(\.file))
        ).plan
        #expect(plano.transitions.map(\.style) == [.bassSwap, .bassSwap, .echoOut])
        let analises = Dictionary(uniqueKeysWithValues: faixas.map { ($0.file, $0) })
        let repetido = try MixPlanEditor.editTransition(plano, index: 2, request: .init(style: .bassSwap), analyses: analises)
        let dj = AutoMixDJToolExecutor(plan: repetido, analyses: analises, opcoes: opcoes)
        let texto = await dj.execute(.init(id: "1", nome: "suggest_transitions", argumentos: ["index": 2]))
        let alternativas = try #require(LeitorJSON.ler(texto)["alternatives"]?.lista)
        #expect(alternativas.map { $0["update_transition"]?["style"] } == [.texto(TransitionStyle.echoOut.rawValue)])
        #expect(dj.workingPlan == repetido)
    }

    @Test("Preserva a proteção de voz, o drop marcado e o corte entre andamentos distantes")
    func restricoesDJ() throws {
        let opcoes = PlanOptions()
        let janela = WindowDecision(cueOutA: 128, cueInB: 40, beats: 16, archetype: "outro_x_intro",
                                    vocalOverlap: 0, harmonicClash: 0, tivSimilarity: 1, energyJump: 0, score: 1, swapBeat: 8)
        func alternativas(_ estilo: TransitionStyle, bpm: Double = 124, vocal: Double = 0, drop: Int? = nil) throws -> [TransitionStyle] {
            let a = try makeSyntheticAnalysis(file: "/a", bpm: 124, key: MusicalKey.parse("8A"), vocalRatio: vocal)
            let b = try makeSyntheticAnalysis(file: "/b", bpm: bpm, key: MusicalKey.parse("8A"), vocalRatio: vocal, dropBeat: drop)
            let fatos = StyleRules.ruleFacts(buildTrackFacts(a), buildTrackFacts(b), janela, options: opcoes)
            return StyleRules.variations(for: estilo, facts: fatos, camelotScore: 1, options: opcoes, recent: [], next: nil, hasLoop: false)
        }
        #expect(try alternativas(.echoOut, vocal: 1).isEmpty)
        #expect(try alternativas(.stemVocalBridge).isEmpty)
        #expect(try alternativas(.dropSwap, drop: 48) == [.riserDropSwap])
        #expect(try alternativas(.echoOut, bpm: 150) == [.vinylBrakeCut])
    }
}
