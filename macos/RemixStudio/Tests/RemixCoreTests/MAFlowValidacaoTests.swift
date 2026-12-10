import Foundation
import Testing
@testable import RemixCore

// Testes do Pilar 4 (inspirado em MAFlow / MAFlowSkillBridge da Parte 4):
// ConstrutorDeInstrucoes, DeltaDoPlano + RenderizadorDeDeltaDeContexto, AuditoriaDeExecucao e JuizDeResposta + RegistroDeRejeicoes.

@Suite("MAFlow: prompting modular, delta rendering, auditoria e juiz anti-alucinação")
struct MAFlowValidacaoTests {
    @Test("ConstrutorDeInstrucoes mantém paridade byte a byte com Prompts.sistemaV2 no modo padrão e suporta diretrizes e skill pré-carregada")
    func construtorDeInstrucoes() throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let padrao = ConstrutorDeInstrucoes()
        let plano = padrao.planejar(orcamento: .padrao, audio: false, catalogo: catalogo)
        #expect(plano.textoFinal == Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: catalogo))
        #expect(plano.tokensEstimados > 500)
        #expect(plano.secoes.map(\.id) == ["regras_e_ferramentas", "fluxo_do_produtor", "catalogo_de_skills"])

        let comAuditoria = ConstrutorDeInstrucoes(formato: .prosaPrimeiro, diretrizes: .padraoAuditoria)
        let planoAud = comAuditoria.planejar(orcamento: .padrao, audio: true, catalogo: catalogo,
                                             skillPreCarregada: "tensao-e-drop", deltaDeContexto: "Plano: 1 seção editada.")
        #expect(planoAud.secoes.first?.id == "fluxo_do_produtor")
        #expect(planoAud.secoes.contains { $0.id == "skill_pre_carregada:tensao-e-drop" })
        #expect(planoAud.secoes.contains { $0.id == "diretrizes_conversa" })
        #expect(planoAud.secoes.contains { $0.id == "diretrizes_seguranca" })
        #expect(planoAud.secoes.last?.id == "delta_de_contexto")
        #expect(planoAud.tokensEstimados > plano.tokensEstimados)
    }

    @Test("CacheDeSnapshot, DeltaDePlano e DeltaDeLint calculam diff exato e enriquecem registrar_plano a partir do 2º registro")
    func deltaDoPlanoELint() async throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let ferramentas = FerramentasV2(skills: catalogo)
        var s = SessaoDeFerramentas(ferramentas: ferramentas, contexto: try BancadaDeFerramentas.contexto())

        let planoComAviso = PlanosDeLint.mudando(PlanosDeLint.base, secao: 3, "compassos", 12)
        let r1 = try BancadaDeFerramentas.json(try await s.chamar("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(planoComAviso)]).texto)
        #expect(r1["registrado"] == true && r1["registro"] == 1)
        #expect(r1["delta_plano"] == nil, "1º registro não deve ter delta anterior")

        // 2º registro corrige a seção 3 (12 -> 8 compassos), resolvendo L-FRASE-8
        let r2 = try BancadaDeFerramentas.json(try await s.chamar("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(PlanosDeLint.base)]).texto)
        #expect(r2["registrado"] == true && r2["registro"] == 2)
        let alteradas = try #require(r2["delta_plano"]?["secoes_alteradas"]?.lista)
        #expect(alteradas.count == 1 && alteradas.first?["campos_alterados"] == .textos(["compassos"]))
        let resolvidos = try #require(r2["delta_lint"]?["resolvidos"]?.lista).compactMap(\.texto)
        #expect(resolvidos.contains { $0.hasPrefix("L-FRASE-8") }, "delta_lint não registrou resolução: \(resolvidos)")
        #expect(r2["resumo_delta"]?.texto?.contains("compassos") == true)
    }

    @Test("AuditoriaDeExecucao: ReadBackDetector bloqueia leitura duplicada quando ativo, reseta após mutação e anota conteúdo carregado")
    func auditoriaDeExecucao() async throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let ferramentas = FerramentasV2(skills: catalogo, bloquearLeituraDuplicada: true)
        var s = SessaoDeFerramentas(ferramentas: ferramentas, contexto: try BancadaDeFerramentas.contexto())

        let primeira = try await s.chamar("inspecionar_analise", ["aspecto": "secoes"])
        #expect(primeira.aceita)
        #expect(s.estado.detectorDeLeitura.leiturasConsecutivas == 1)
        #expect(s.estado.conteudoCarregado.entradas.contains(.init(tipo: .analise, nome: "secoes")))

        // Repetição idêntica sem mutação intermediária -> recusada
        let duplicada = try await s.chamar("inspecionar_analise", ["aspecto": "secoes"])
        #expect(!duplicada.aceita && duplicada.texto.contains("leitura idêntica"))

        // Mutação (`registrar_plano`) zera contador e libera leitura novamente
        let reg = try await s.chamar("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(PlanosDeLint.base)])
        #expect(reg.aceita)
        #expect(s.estado.detectorDeLeitura.leiturasConsecutivas == 0 && s.estado.detectorDeLeitura.totalMutacoes == 1)
        let aposMutacao = try await s.chamar("inspecionar_analise", ["aspecto": "secoes"])
        #expect(aposMutacao.aceita)

        // CoEmitMutationGuard
        let turnoSoLeitura = GuardaDeMutacaoCoEmitida.analisar(chamadas: ["inspecionar_analise", "lint_musical"])
        #expect(turnoSoLeitura.apenasLeituras && !turnoSoLeitura.houveMutacao)
        let turnoMisto = GuardaDeMutacaoCoEmitida.analisar(chamadas: ["inspecionar_analise", "registrar_plano"])
        #expect(turnoMisto.houveMutacao && turnoMisto.misturouMutacaoELeitura)
    }

    @Test("JuizDeResposta + BounceLedger interceptam conclusão fantasma e recusa falsa no PlanejadorGeminiV2 e recuperam na retentativa")
    func juizAntiAlucinacaoNoLoopV2() async throws {
        let heuristico = JuizDeRespostaHeuristico()
        #expect(await heuristico.alegaTrabalhoConcluido("Pronto, já registrei o plano e apliquei as alterações."))
        #expect(!(await heuristico.alegaTrabalhoConcluido("Vou analisar as seções primeiro.")))
        #expect(await heuristico.recusaComoNaoSuportado("Desculpe, não tenho ferramentas e não consigo fazer isso."))

        // 1. Conclusão fantasma no turno 1 -> juiz pede correção -> turno 2 registra o plano com sucesso!
        let transporteFantasma = TransporteRoteirizado { _, n in
            if n == 0 { return Turnos.texto("Pronto! Plano registrado com sucesso.", numero: 1) }
            if n == 1 { return Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base])], numero: 2) }
            return Turnos.texto("Concluído.", numero: 3)
        }
        let ferramentas = FerramentasV2(motor: MotorSimulado(), skills: try CatalogoDeSkills.carregarDoBundle())
        let planejador = try PlanejadorGeminiV2(transporte: transporteFantasma, cofre: CofreDeChavesEmMemoria(chaveInicial: "chave-teste"),
                                                orcamento: .padrao, ferramentas: ferramentas,
                                                juiz: JuizDeRespostaHeuristico(), maxRejeicoesDoJuiz: 1)
        let res = try await BancadaDoV2.planejar(planejador)
        #expect(res.plano == PlanosDeLint.base)
        #expect(res.jsonl.contains("\"motivo\": \"conclusao_fantasma\""))

        // 2. Recusa falsa no turno 1 -> juiz lembra ferramentas -> turno 2 registra o plano!
        let transporteRecusa = TransporteRoteirizado { _, n in
            if n == 0 { return Turnos.texto("Não tenho acesso nem ferramentas, não consigo fazer isso.", numero: 1) }
            if n == 1 { return Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base])], numero: 2) }
            return Turnos.texto("Pronto.", numero: 3)
        }
        let planejador2 = try PlanejadorGeminiV2(transporte: transporteRecusa, cofre: CofreDeChavesEmMemoria(chaveInicial: "chave-teste"),
                                                 orcamento: .padrao, ferramentas: ferramentas,
                                                 juiz: JuizDeRespostaHeuristico(), maxRejeicoesDoJuiz: 1)
        let res2 = try await BancadaDoV2.planejar(planejador2)
        #expect(res2.plano == PlanosDeLint.base)
        #expect(res2.jsonl.contains("\"motivo\": \"recusa_falsa\""))

        // 3. BounceLedger respeita teto máximo (sem loop infinito quando modelo persiste na alucinação)
        var ledger = RegistroDeRejeicoes(maximo: 1)
        #expect(ledger.registrar(.conclusaoFantasma) == true)
        #expect(ledger.registrar(.conclusaoFantasma) == false)
    }
}
