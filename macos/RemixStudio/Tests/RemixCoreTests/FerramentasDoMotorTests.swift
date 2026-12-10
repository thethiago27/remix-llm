import Foundation
import Testing
@testable import RemixCore

// Tarefa 39.4 (Componente 11, Requisitos 39.1, 39.3, 39.5 e 43.2): previa_secoes, verificar_plano e ouvir_previa com o motor simulado (formato,
// recusas e orçamento) e uma vez com o motor nativo na música de teste; o orçamento e o registro `sessao-llm.jsonl`.

private func ferramentas(_ motor: MotorSimulado = MotorSimulado(), audio: Bool = false) throws -> FerramentasV2 {
    FerramentasV2(motor: motor, skills: try CatalogoDeSkills.carregarDoBundle(), audioExperimental: audio)
}

private let base = BancadaDeFerramentas.textoDoPlano(PlanosDeLint.base)

@Suite("Ferramentas do motor do v2 (39.4)", .serialized)
struct FerramentasDoMotorTests {
    @Test("declarações: com o motor entram previa_secoes e verificar_plano; ouvir_previa e com_audio só com o áudio experimental ligado")
    func declaracoes() throws {
        let analise = try PlanosDeLint.analise()
        let sem = try ferramentas().declaracoes(flags: [], analise: analise)
        #expect(sem.map(\.nome) == FerramentasV2.nomesLocais + ["previa_secoes", "verificar_plano"])
        #expect(sem.first { $0.nome == "previa_secoes" }?.parametros?["properties"]?["com_audio"] == nil)
        let com = try ferramentas(audio: true).declaracoes(flags: [], analise: analise)
        #expect(com.map(\.nome) == FerramentasV2.nomesLocais + ["previa_secoes", "verificar_plano", "ouvir_previa"])
        #expect(com.first { $0.nome == "previa_secoes" }?.parametros?["properties"]?["com_audio"] != nil)
        var desligado = EstadoDaSessaoV2()
        desligado.desligarAudio(motivo: "400")
        #expect(!(try ferramentas(audio: true).declaracoes(flags: [], analise: analise, estado: desligado).map(\.nome).contains("ouvir_previa")))
    }

    @Test("previa_secoes: até 32 compassos, métricas v2 com id_previa e o orçamento de prévias; seções erradas, plano inválido e prévia longa são recusados")
    func previa() async throws {
        let motor = MotorSimulado()
        var curto = OrcamentoV2.padrao
        curto.previas = 2
        var s = SessaoDeFerramentas(ferramentas: try ferramentas(motor), contexto: try BancadaDeFerramentas.contexto(), orcamento: curto)
        let r = try await s.chamar("previa_secoes", ["plano_json": base, "secoes": "build_1,drop_1"])
        let json = try BancadaDeFerramentas.json(r.texto)
        #expect(r.aceita && json["id_previa"] == "P1" && json["secoes"] == ["build_1", "drop_1"] && json["compassos"] == 24)
        #expect(json["metricas"]?["secoes"]?.lista?.map { $0["nome"] } == ["build_1", "drop_1"])
        #expect(motor.renders.map(\.secoes) == [["build_1", "drop_1"]] && s.consumo.previas == 1)
        let longa = try await s.chamar("previa_secoes", ["plano_json": base, "secoes": "drop_1,drop_2,build_1"])
        #expect(!longa.aceita && longa.texto.contains("até 32 compassos") && longa.texto.contains("40") && s.consumo.previas == 1)
        let errada = try await s.chamar("previa_secoes", ["plano_json": base, "secoes": "refrao"])
        #expect(!errada.aceita && errada.texto.contains("Nenhuma seção corresponde"))
        let invalido = try await s.chamar("previa_secoes", ["plano_json": BancadaDeFerramentas.textoDoPlano(PlanosDeLint.mudando(PlanosDeLint.base, "bpm", 500)),
                                                           "secoes": "1"])
        #expect(!invalido.aceita && invalido.texto.contains("não passou na validação"))
        let semAudio = try await s.chamar("previa_secoes", ["plano_json": base, "secoes": "1", "com_audio": true])
        #expect(!semAudio.aceita && semAudio.texto.contains("não aceita 'com_audio'"))
        let lista = try await s.chamar("previa_secoes", ["plano": PlanosDeLint.base, "secoes": ["2", "3"]])
        #expect(lista.aceita)
        let jsonDaLista = try BancadaDeFerramentas.json(lista.texto)
        #expect(jsonDaLista["id_previa"] == "P2")
        let esgotada = try await s.chamar("previa_secoes", ["plano_json": base, "secoes": "1"])
        #expect(!esgotada.aceita && esgotada.texto.contains("orçamento de prévias esgotado") && s.consumo.previas == 2)
        #expect(motor.renders.count == 2 && s.consumo.dentroDosLimites)
        #expect(s.estado.registros.isEmpty)
    }

    @Test("verificar_plano: só com plano registrado; o relatório do verificador com os portões, a verificação no registro e o orçamento de verificações")
    func verificar() async throws {
        let motor = MotorSimulado(reprovar: { $0.secoes.count == 6 })
        var s = SessaoDeFerramentas(ferramentas: try ferramentas(motor), contexto: try BancadaDeFerramentas.contexto())
        let semPlano = try await s.chamar("verificar_plano")
        #expect(!semPlano.aceita && semPlano.texto.contains("nenhum plano registrado") && s.consumo.verificacoes == 0)
        _ = try await s.chamar("registrar_plano", ["plano_json": base])
        let r = try BancadaDeFerramentas.json(try await s.chamar("verificar_plano").texto)
        #expect(r["aprovado"] == true && r["registro"] == 1 && r["portoes"]?.lista != nil && r["reparos_sugeridos"] == [])
        #expect(s.estado.ultimoRegistroValidoEVerificado && motor.renders.last?.tipo == "inteiro" && motor.renders.last?.secoes.count == 7)
        // um plano de 6 seções sai com NaN no master: o portão duro V-NAO-FINITO reprova
        var seis = PlanosDeLint.base
        if case .objeto(var o) = seis, case .lista(var secoes)? = o["secoes"] { secoes.removeLast(); o["secoes"] = .lista(secoes); seis = .objeto(o) }
        _ = try await s.chamar("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(seis)])
        let reprovado = try BancadaDeFerramentas.json(try await s.chamar("verificar_plano").texto)
        #expect(reprovado["aprovado"] == false && reprovado["portoes"]?.lista?.contains { $0["id"] == "V-NAO-FINITO" } == true)
        #expect(!s.estado.ultimoRegistroValidoEVerificado && s.estado.melhorPlano()?.numero == 1)
        let esgotada = try await s.chamar("verificar_plano")
        #expect(!esgotada.aceita && esgotada.texto.contains("orçamento de verificações esgotado") && s.consumo.verificacoes == 2)
    }

    @Test("ouvir_previa: só com o áudio experimental; um trecho mono de até 15 s de uma prévia com áudio, com o contexto; as recusas e o orçamento de trechos")
    func ouvir() async throws {
        var desligado = SessaoDeFerramentas(ferramentas: try ferramentas(), contexto: try BancadaDeFerramentas.contexto())
        let semAudio = try await desligado.chamar("ouvir_previa", ["id_previa": "P1", "compasso_inicial": 1, "compassos": 2])
        #expect(!semAudio.aceita && semAudio.texto.contains("ferramenta desconhecida") && semAudio.audio == nil)
        var curto = OrcamentoV2.padrao
        curto.trechosDeAudio = 1
        var s = SessaoDeFerramentas(ferramentas: try ferramentas(audio: true), contexto: try BancadaDeFerramentas.contexto(), orcamento: curto)
        _ = try await s.chamar("previa_secoes", ["plano_json": base, "secoes": "build_1,drop_1", "com_audio": true])
        _ = try await s.chamar("previa_secoes", ["plano_json": base, "secoes": "intro"])
        let r = try await s.chamar("ouvir_previa", ["id_previa": "P1", "compasso_inicial": 7, "compassos": 4])
        let audio = try #require(r.audio)
        #expect(r.aceita && audio.mime == "audio/wav" && audio.canais == 1 && audio.taxa == 16000)
        #expect(abs(audio.duracaoS - 4 * 240 / 118) < 0.01)
        let contexto = try BancadaDeFerramentas.json(r.texto)
        #expect(contexto["secoes"] == ["build_1", "drop_1"] && contexto["compassos"] == [7, 10] && contexto["o_que_observar"] != nil)
        let longo = try await s.chamar("ouvir_previa", ["id_previa": "P1", "compasso_inicial": 1, "compassos": 8])
        #expect(!longo.aceita && longo.texto.contains("o máximo é 15 s"))
        let semGuardar = try await s.chamar("ouvir_previa", ["id_previa": "P2", "compasso_inicial": 1, "compassos": 2])
        #expect(!semGuardar.aceita && semGuardar.texto.contains("sem com_audio"))
        let fora = try await s.chamar("ouvir_previa", ["id_previa": "P1", "compasso_inicial": 23, "compassos": 4])
        #expect(!fora.aceita && fora.texto.contains("tem 24 compassos"))
        let inexistente = try await s.chamar("ouvir_previa", ["id_previa": "P9", "compasso_inicial": 1, "compassos": 1])
        #expect(!inexistente.aceita && inexistente.texto.contains("P1, P2"))
        let esgotado = try await s.chamar("ouvir_previa", ["id_previa": "P1", "compasso_inicial": 1, "compassos": 2])
        #expect(!esgotado.aceita && esgotado.texto.contains("orçamento de trechos de áudio esgotado") && s.consumo.trechosDeAudio == 1)
        // o registro diz o tamanho do áudio, nunca os bytes
        let linha = try #require(s.estado.linhas.first { $0["nome"] == "ouvir_previa" && $0["aceita"] == true })
        #expect(linha["audio"]?.texto?.contains("audio/wav, 16000 Hz") == true && (linha["resultado"]?.texto?.count ?? 0) < 400)
    }

    @Test("o function_result com áudio tem o texto e o bloco de áudio; semAudio tira o bloco; o WAV tem o cabeçalho e 2 bytes por amostra")
    func resultadoComAudio() throws {
        let trecho = TrechoParaLLM.wav([0, 0.5, -0.5, 1, 2], taxa: 16000)
        #expect(trecho.dados.count == 44 + 10 && trecho.dados.prefix(4) == Data("RIFF".utf8))
        let bloco = JSONValor.resultadoDeFuncao(id: "c1", nome: "ouvir_previa", texto: "contexto", audio: trecho)
        #expect(bloco.temAudio && bloco["result"]?.lista?.count == 2)
        #expect(bloco["result"]?.lista?.last?["mime_type"] == "audio/wav" && bloco["result"]?.lista?.last?["data"] == .texto(trecho.dados.base64EncodedString()))
        #expect(!bloco.semAudio().temAudio && bloco.semAudio()["result"]?.lista?.count == 1)
        #expect(JSONValor.resultadoDeFuncao(id: "c1", nome: "x", texto: "t", audio: nil) == JSONValor.resultadoDeFuncao(id: "c1", nome: "x", texto: "t"))
    }

    @Test("motor nativo na música de teste: a prévia de build_1 e drop_1 com métricas v2, o trecho a 16 kHz mono e a verificação do plano inteiro")
    func motorNativo() async throws {
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 256)
        let (_, separados) = try await motor.gerarMusicaDeTeste()
        let stems = StemsDoRender(vocal: try await motor.converter(separados.vocals, taxa: 44100, canais: 2),
                                  bateria: try await motor.converter(separados.drums, taxa: 44100, canais: 2))
        let analise = try PlanosDeLint.analise()
        let nativo = MotorDasFerramentasNativo(motor: motor, analise: analise, stems: stems, flags: [], detalhes: nil, limiteDeMemoriaMB: nil)
        let f = FerramentasV2(motor: nativo, skills: try CatalogoDeSkills.carregarDoBundle(), audioExperimental: true)
        var s = SessaoDeFerramentas(ferramentas: f, contexto: try BancadaDeFerramentas.contexto())
        let inicio = Date()
        let previa = try BancadaDeFerramentas.json(try await s.chamar("previa_secoes", ["plano_json": base, "secoes": "build_1,drop_1", "com_audio": true]).texto)
        #expect(previa["metricas"]?["secoes"]?.lista?.map { $0["nome"] } == ["build_1", "drop_1"])
        #expect(previa["metricas"]?["secoes"]?.lista?.last?["lufs_short_term"]?["p50"]?.comoDoublePython != nil)
        let ouvido = try await s.chamar("ouvir_previa", ["id_previa": "P1", "compasso_inicial": 9, "compassos": 2])
        let audio = try #require(ouvido.audio)
        #expect(audio.taxa == 16000 && audio.canais == 1 && abs(audio.duracaoS - 2 * 240 / 118) < 0.05)
        _ = try await s.chamar("registrar_plano", ["plano_json": base])
        let verificacao = try BancadaDeFerramentas.json(try await s.chamar("verificar_plano").texto)
        #expect(verificacao["aprovado"] != nil && s.estado.registros.last?.verificacao != nil)
        #expect(previa["master_estudio"] == nil && verificacao["master_estudio"] == nil)
        print("MOTOR NATIVO 39.4: prévia, trecho e verificação em \(String(format: "%.1f", Date().timeIntervalSince(inicio))) s; verificador: \(EscritorJSON.escrever(verificacao["portoes"] ?? .nulo, indentacao: nil))")
    }

    @Test("previa_secoes e verificar_plano incluem master_estudio apenas quando o motor o retorna (F-MASTER-ESTUDIO)")
    func masterEstudioNasFerramentas() async throws {
        let falso = RelatorioMasterEstudio(
            perfil: "rave", largura: 0.7, cola: 0.65, fatorSpread: 1.21,
            correlacaoAntes: 0.9, correlacaoDepois: 0.82,
            ganhosMatchEqDb: [1.1, 0.4, -0.5, -0.2, 0.3, -0.7],
            releaseEstagio2Ms: 92.0, reducaoPicoDb: 1.4)
        let simCom = FerramentasV2(motor: MotorSimulado(masterEstudio: { _ in falso }), skills: try CatalogoDeSkills.carregarDoBundle())
        var sCom = SessaoDeFerramentas(ferramentas: simCom, contexto: try BancadaDeFerramentas.contexto())
        let rPrevia = try BancadaDeFerramentas.json(try await sCom.chamar("previa_secoes", ["plano_json": base, "secoes": "build_1"]).texto)
        #expect(rPrevia["master_estudio"]?["perfil"] == "rave" && rPrevia["master_estudio"]?["fator_spread"]?.comoDoublePython == 1.21)
        _ = try await sCom.chamar("registrar_plano", ["plano_json": base])
        let rVerif = try BancadaDeFerramentas.json(try await sCom.chamar("verificar_plano").texto)
        #expect(rVerif["master_estudio"]?["release_estagio2_ms"]?.comoDoublePython == 92.0)

        // Motor nativo real com F-MASTER-ESTUDIO e plano.master = {"perfil": "rave"}
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 128)
        let (_, separados) = try await motor.gerarMusicaDeTeste()
        let stems = StemsDoRender(vocal: try await motor.converter(separados.vocals, taxa: 44100, canais: 2),
                                  bateria: try await motor.converter(separados.drums, taxa: 44100, canais: 2))
        let analise = try PlanosDeLint.analise()
        let nativo = MotorDasFerramentasNativo(motor: motor, analise: analise, stems: stems, flags: ["F-MASTER-ESTUDIO"],
                                             detalhes: nil, limiteDeMemoriaMB: nil)
        let fNativo = FerramentasV2(motor: nativo, skills: try CatalogoDeSkills.carregarDoBundle())
        var sNativo = SessaoDeFerramentas(ferramentas: fNativo, contexto: try BancadaDeFerramentas.contexto(flags: ["F-MASTER-ESTUDIO"]))
        var planoObj = PlanosDeLint.base
        if case .objeto(var o) = planoObj {
            o["master"] = ["perfil": "rave", "largura": 0.75, "cola": 0.6]
            planoObj = .objeto(o)
        }
        let planoRave = BancadaDeFerramentas.textoDoPlano(planoObj)
        let previaNativa = try BancadaDeFerramentas.json(try await sNativo.chamar("previa_secoes", ["plano_json": planoRave, "secoes": "build_1"]).texto)
        let mePrevia = try #require(previaNativa["master_estudio"])
        #expect(mePrevia["perfil"] == "rave" && mePrevia["ganhos_match_eq_db"]?.lista?.count == 6)
        _ = try await sNativo.chamar("registrar_plano", ["plano_json": planoRave])
        let verifNativa = try BancadaDeFerramentas.json(try await sNativo.chamar("verificar_plano").texto)
        #expect(verifNativa["master_estudio"]?["perfil"] == "rave")
    }
}
