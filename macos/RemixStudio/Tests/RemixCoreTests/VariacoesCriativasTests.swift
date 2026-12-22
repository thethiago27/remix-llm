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

    @Test("Os presets variam subida e resposta sem trocar a base", arguments: EstiloDeRegras.allCases)
    func presets(_ estilo: EstiloDeRegras) throws {
        let gerador = PlanejadorPorRegras(estilo: estilo)
        let dados = gerador.planejar(analise, stems: nil)
        #expect(dados == gerador.planejar(analise, stems: nil))
        let achados = lintMusical(dados, analise: analise, detalhes: nil, stems: nil, flags: [], limiares: try Limiares.doBundle())
        #expect(achados.filter { ["L-EMPILHAMENTO", "L-BUILDS-IGUAIS"].contains($0.regra) }.isEmpty)
        let secoes = try Plano(json: dados).secoes
        let subidas = secoes.filter { ["build", "breque"].contains($0.nome) }
        let drops = secoes.filter { $0.nome == "drop" }
        try #require(subidas.count == 2 && drops.count >= 2)
        #expect(Set(subidas[0].fx) != Set(subidas[1].fx))
        #expect(subidas.allSatisfy { $0.fx.contains(.pausaAntesDoDrop) })
        #expect(drops[0].kick == drops[1].kick && drops[0].baixo == drops[1].baixo)
        #expect(drops[1].hat.count == 32 && drops[1].hat.hasPrefix(drops[0].hat))
        #expect(drops[1].hat.suffix(16) != drops[0].hat)
    }

    /// Verso (S1) e refrão (S2) distintos, para conferir de onde sai cada seção.
    private func cancao(_ modo: Modo) -> Analise {
        Analise(bpm: 120, tonalidade: Tonalidade(tonica: 9, modo: modo), iniciosCompasso: (0...16).map { Double($0) * 2 },
                secoes: [Secao(id: "S1", rotulo: "A", compassoInicio: 0, compassos: 8, energia: 0.4, vocal: 0.9),
                         Secao(id: "S2", rotulo: "B", compassoInicio: 8, compassos: 8, energia: 0.9, vocal: 0.8)],
                duracao: 32, notasBaixo: Array(repeating: 9, count: 16), acordes: [])
    }

    @Test("Pop e synth-pop passam limpos no lint, com e sem harmonia", arguments: [EstiloDeRegras.pop, .synthPop], [Modo.maior, .menor])
    func popSemAchados(_ estilo: EstiloDeRegras, _ modo: Modo) throws {
        let analise = cancao(modo)
        for stems: Set<String>? in [nil, ["vocals", "drums", "bass", "other"]] {
            let dados = PlanejadorPorRegras(bpmAlvo: 120, estilo: estilo).planejar(analise, stems: stems)
            #expect(validarPlano(dados, analise: analise, stems: stems) == ResultadoValidacao())
            let achados = lintMusical(dados, analise: analise, detalhes: nil, stems: stems, flags: [], limiares: try Limiares.doBundle())
            #expect(achados.isEmpty, "\(achados.map { "\($0.regra): \($0.explicacao)" })")
        }
    }

    @Test("No pop, o verso é mais vazio que o refrão, e cada refrão ganha uma camada")
    func popCresce() throws {
        let secoes = try Plano(json: PlanejadorPorRegras(estilo: .pop).planejar(cancao(.maior), stems: nil)).secoes
        let verso = try #require(secoes.first { $0.nome == "verso" })
        let refroes = secoes.filter { $0.nome == "drop" }
        #expect(verso.fonte == "S1" && refroes.allSatisfy { $0.fonte == "S2" && $0.vocal == .normal })
        #expect(verso.sintes.isEmpty && verso.hat.isEmpty && verso.kick.count { $0 == "x" } < refroes[0].kick.count { $0 == "x" })
        #expect(refroes.map(\.sintes.count) == [1, 2, 3])
    }

    @Test("No synth-pop, a melodia só toca sem voz: na abertura e depois de cada refrão", arguments: [Modo.maior, .menor])
    func ganchoDoSynthPop(_ modo: Modo) throws {
        let secoes = try Plano(json: PlanejadorPorRegras(estilo: .synthPop).planejar(cancao(modo), stems: nil)).secoes
        let comMelodia = secoes.filter { $0.sintes.contains { $0.papel == .melodia } }
        #expect(comMelodia.count == 3 && comMelodia.allSatisfy { $0.vocal == .nenhum })
        for (i, s) in secoes.enumerated() where s.nome == "drop" { #expect(secoes[i + 1].nome == "gancho") }
    }

    @Test("O motor toca a bateria, o baixo e os sintes dos presets de pop e synth-pop", arguments: [EstiloDeRegras.pop, .synthPop])
    func popNoMotor(_ estilo: EstiloDeRegras) async throws {
        let analise = cancao(.menor)
        var secoes = try Plano(json: PlanejadorPorRegras(bpmAlvo: 120, estilo: estilo).planejar(analise, stems: nil)).secoes
            .filter { ["drop", "gancho"].contains($0.nome) }
        for i in secoes.indices { secoes[i].compassos = 2 }
        let vocal = try AudioNativo.construir(canais: 2, amostras: 32 * 44100, taxa: 44100) { _, b in b.initialize(repeating: 0) }
        let render = try await MotorNativo(threads: 1, cacheDeCompassosMB: 16).renderizar(
            analise: analise, plano: Plano(bpm: 120, secoes: secoes), stems: StemsDoRender(vocal: vocal),
            opcoes: OpcoesDeRender(buses: ["bateria", "baixo", "sintes"]))
        for bus in ["bateria", "baixo", "sintes"] {
            let amostras = try #require(render.buses[bus]).copiarCanal(0)
            #expect(amostras.allSatisfy(\.isFinite) && (amostras.map(abs).max() ?? 0) > 0.01, "\(bus)")
        }
    }

    @Test("A ferramenta de remix sugere campos aplicáveis, recusa entradas ruins e não registra")
    func ferramentaRemix() async throws {
        let ferramentas = FerramentasV2(skills: try CatalogoDeSkills.carregarDoBundle())
        let contexto = ContextoDaSessaoV2(analise: analise, detalhes: nil, stems: nil, flags: [], limiares: try Limiares.doBundle())
        var estado = EstadoDaSessaoV2()
        var consumo = ConsumoDoOrcamento(limites: .init())
        let nome = "sugerir_variacoes"
        #expect(ferramentas.declaracoes(flags: [], analise: analise).contains { $0.nome == nome })
        let plano = PlanejadorPorRegras().planejar(analise, stems: nil)
        var secoes = try #require(plano["secoes"]?.lista)
        secoes[4] = secoes[1]
        secoes[5] = secoes[2]
        let repetido = plano.comChave("secoes", .lista(secoes))
        func chamar(_ args: JSONValor) async throws -> ResultadoDeFerramenta {
            try await ferramentas.executar(.init(id: "1", nome: nome, argumentos: args), contexto: contexto,
                                           estado: &estado, orcamento: &consumo)
        }
        for args: JSONValor in [["plano_json": "{"], ["plano_json": "{}"], ["extra": 1]] {
            let resultado = try await chamar(args)
            #expect(!resultado.aceita)
        }
        let resultado = try await chamar(["plano_json": .texto(EscritorJSON.escrever(repetido))])
        try #require(resultado.aceita)
        let mudancas = try #require(LeitorJSON.ler(resultado.texto)["sugestoes"]?.lista)
        #expect(mudancas.map { $0["secao"] } == [5, 6])
        for item in mudancas {
            let numero = try #require(item["secao"]?.comoNumero)
            guard case .objeto(let campos) = item["campos"] else { Issue.record("Faltam os campos"); return }
            for (chave, valor) in campos.pares {
                #expect(["fx", "hat"].contains(chave))
                secoes[Int(numero) - 1] = secoes[Int(numero) - 1].comChave(chave, valor)
            }
        }
        let novo = plano.comChave("secoes", .lista(secoes))
        #expect(validarPlano(novo, analise: analise, stems: nil).ok)
        let segunda = try await chamar(["plano_json": .texto(EscritorJSON.escrever(novo))])
        #expect(try LeitorJSON.ler(segunda.texto)["sugestoes"] == [])
        #expect(estado.registros.isEmpty && estado.detectorDeLeitura.totalLeituras == 2)
    }

    @Test("Gemini clássico recebe a sugestão e mantém a decisão de registrar o original")
    func geminiClassico() async throws {
        let plano = PlanejadorPorRegras().planejar(analise, stems: nil)
        var secoes = try #require(plano["secoes"]?.lista)
        secoes[5] = secoes[2]
        let repetido = plano.comChave("secoes", .lista(secoes))
        let args: JSONValor = ["plano_json": .texto(EscritorJSON.escrever(repetido))]
        let transporte = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("sugerir_variacoes", args)], numero: 1),
            Turnos.chamadas([("registrar_plano", args)], numero: 2),
            Turnos.texto("Pronto", numero: 3),
        ])
        let produtor = try PlanejadorGemini(transporte: transporte, cofre: CofreDeChavesEmMemoria(chaveInicial: "teste"))
        let final = try await produtor.planejar(analise, pedido: "Repetir a bateria", stems: nil)
        #expect(final == repetido)
        let segunda = try #require(transporte.requisicoes.dropFirst().first)
        #expect(segunda.instrucaoDeSistema.contains("sugerir_variacoes"))
        let retorno = try #require(segunda.entradas.last)
        #expect(retorno["type"] == "function_result" && EscritorJSON.escrever(retorno).contains("chimbal"))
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

    @Test("Sem chimbal, sem repetição ou com bateria original, preserva o drop")
    func semVariacao() {
        var drop = SecaoDoPlano(nome: "Drop 1", compassos: 8)
        for padrao in ["", "................", "oooooooooooooooo"] {
            drop.hat = padrao
            #expect(VariacaoDeArranjo.sugerir(Plano(bpm: 120, secoes: [drop, drop])).isEmpty)
        }
        drop.hat = "..x...x...x...x."
        #expect(VariacaoDeArranjo.sugerir(Plano(bpm: 120, secoes: [drop])).isEmpty)
        drop.bateriaOriginal = true
        #expect(VariacaoDeArranjo.sugerir(Plano(bpm: 120, secoes: [drop, drop])).isEmpty)
    }

    @Test("O motor toca a resposta apenas no segundo compasso e mantém a duração")
    func renderDoDrop() async throws {
        let dados = PlanejadorPorRegras(bpmAlvo: 120).planejar(analise, stems: nil)
        let drops = try Plano(json: dados).secoes.filter { $0.nome == "drop" }
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let vocal = try AudioNativo.construir(canais: 2, amostras: 8 * 44100, taxa: 44100) { _, buffer in
            buffer.initialize(repeating: 0)
        }
        func bateria(_ drop: SecaoDoPlano) async throws -> [Float] {
            var curto = drop
            curto.compassos = 2
            let plano = Plano(bpm: 120, secoes: [curto])
            let render = try await motor.renderizar(analise: analise, plano: plano, stems: StemsDoRender(vocal: vocal),
                                                    opcoes: OpcoesDeRender(buses: ["bateria"]))
            return try #require(render.buses["bateria"]).copiarCanal(0)
        }
        try #require(drops.count == 2)
        let a = try await bateria(drops[0])
        let b = try await bateria(drops[1])
        let compasso = 2 * 44100
        try #require(a.count == b.count && a.count >= 2 * compasso)
        #expect(a.prefix(compasso).elementsEqual(b.prefix(compasso)))
        let diferenca = zip(a.dropFirst(compasso), b.dropFirst(compasso)).map { abs($0 - $1) }.max() ?? 0
        #expect(diferenca > 0.001)
    }
}
