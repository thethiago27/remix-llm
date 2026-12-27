import Foundation
import Testing
@testable import RemixCore

// Fase 6 do editor completo (26/12/2026): o chat edita uma cópia do plano, a resposta traz a proposta e os loops, e nada entra no plano sem o
// usuário aplicar. Offline: o Gemini roteirizado e o Claude Code simulado.

private func som(_ nome: String, _ papel: PapelDoLoop, tipo: TipoDeRecurso = .loop) -> RecursoDeSom {
    RecursoDeSom(id: "\(tipo.rawValue):apple/\(nome.lowercased())", tipo: tipo, fonte: .appleLoops, raiz: URL(fileURLWithPath: "/tmp/nada"), caminhoRelativo: nome,
                 nome: nome.capitalized, pacote: "P", compassos: 4, bpmOriginal: tipo == .loop ? 120 : nil, papelPadrao: papel, papeisPermitidos: [papel])
}

private let plano = """
{"versao": 2, "estilo": "house", "bpm": 120, "kit": "house", "transpor_semitons": 0, "swing": 0.0, "justificativa": "teste", "nota": "minha",
 "secoes": [
  {"nome": "intro", "compassos": 4, "fonte": "S1", "vocal": "normal"},
  {"nome": "drop", "compassos": 8, "fonte": "S2", "vocal": "normal", "loops": [{"id": "loop:apple/kick"}, {"id": "loop:apple/bass", "volume": 0.8}]}
 ]}
"""

private struct Cenario {
    let ferramentas: FerramentasV2
    let contexto: ContextoDaSessaoV2

    init() throws {
        let analise = try Analise(json: [
            "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"], "inicios_compasso": .lista((0...8).map { .real(Double($0) * 2) }),
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.4, "vocal": 0.6],
                       ["id": "S2", "rotulo": "b", "compasso_inicio": 4, "compassos": 4, "energia": 0.85, "vocal": 0.5]],
            "duracao": 16.0, "notas_baixo": .lista((0..<8).map { _ in .inteiro(0) }), "acordes": .lista((0..<8).map { _ in .lista([0, "maior"]) }),
        ])
        let retrato = RetratoDoCatalogo(recursos: [som("kick", .bateria), som("bass", .baixo), som("shaker", .percussao), som("crash", .bateria, tipo: .batida)])
        ferramentas = FerramentasV2(skills: try CatalogoDeSkills.carregarDoBundle(), retratoDeSons: retrato)
        contexto = ferramentas.contextoDaSessao(analise: analise, detalhes: nil, stems: ["vocals", "drums", "bass", "other"],
                                                flags: [LimitesDoPlano.flagDosSons], limiares: try Limiares.doBundle())
    }

    func executor(_ texto: String = plano) -> FerramentasDaConversa {
        FerramentasDaConversa(plano: texto, ferramentas: ferramentas, contexto: contexto, orcamento: MesaDoEditor.orcamentoDaMensagem, aoInformar: { _ in })
    }

    func responder(_ texto: String, com provedor: ProvedorDJ, secao: Int? = 1, conversa: ConversaDoEditor = ConversaDoEditor(),
                   orcamento: OrcamentoV2 = MesaDoEditor.orcamentoDaMensagem, etapas: Protegido<[String]> = Protegido([])) async throws -> MensagemDaConversa {
        try await SessaoDaConversa.responder(PedidoDaConversa(texto: texto, plano: plano, secao: secao, conversa: conversa), com: provedor,
                                             ferramentas: ferramentas, contexto: contexto, orcamento: orcamento) { e in etapas.mudar { $0.append(e) } }
    }
}

private func gemini(_ transporte: TransporteRoteirizado) throws -> ProvedorDJ {
    try .gemini(transporte: transporte, cofre: CofreDeChavesEmMemoria(chaveInicial: "chave-do-chat"))
}

private func editar(_ operacoes: JSONValor...) -> (String, JSONValor) { ("editar_plano", ["operacoes": .lista(operacoes)]) }

private func chamar(_ e: FerramentasDaConversa, _ chamada: (String, JSONValor)) async -> String {
    await e.execute(ChamadaDeFuncao(id: "c", nome: chamada.0, argumentos: chamada.1))
}

@Suite("Chat do editor: operações em JSON")
struct OperacaoDoPlanoEmJSONTests {
    @Test("cada operação do esquema abre, com as posições contadas de 1")
    func abrem() throws {
        let casos: [(JSONValor, OperacaoDoPlano)] = [
            (["op": "adicionar_loop", "secao": 2, "id": "x", "papel": "baixo", "volume": 0.9, "entra": 1, "sai": 4.0],
             .adicionarLoop(secao: 1, id: "x", papel: .baixo, volume: 0.9, entra: 1, sai: 4)),
            (["op": "trocar_loop", "secao": 2, "loop": 1, "id": "y"], .trocarLoop(secao: 1, loop: 0, id: "y")),
            (["op": "mover_loop", "secao": 2, "loop": 1, "entra": 3], .moverLoop(secao: 1, loop: 0, paraSecao: 1, entra: 3, sai: nil)),
            (["op": "mover_loop", "secao": 2, "loop": 1, "para_secao": 1], .moverLoop(secao: 1, loop: 0, paraSecao: 0, entra: nil, sai: nil)),
            (["op": "volume_do_loop", "secao": 2, "loop": 2, "volume": 1.2], .volumeDoLoop(secao: 1, loop: 1, 1.2)),
            (["op": "papel_do_loop", "secao": 2, "loop": 2, "papel": "textura"], .papelDoLoop(secao: 1, loop: 1, .textura)),
            (["op": "tirar_loop", "secao": 2, "loop": 2], .tirarLoop(secao: 1, loop: 1)),
            (["op": "criar_secao", "posicao": 3, "nome": "ponte", "compassos": 8, "fonte": "S1"], .criarSecao(em: 2, nome: "ponte", compassos: 8, fonte: "S1")),
            (["op": "duplicar_secao", "secao": 1], .duplicarSecao(0)),
            (["op": "dividir_secao", "secao": 2, "compasso": 4], .dividirSecao(1, depoisDoCompasso: 4)),
            (["op": "apagar_secao", "secao": 1], .apagarSecao(0)),
            (["op": "mover_secao", "secao": 2, "posicao": 1], .moverSecao(1, para: 0)),
            (["op": "redimensionar_secao", "secao": 1, "compassos": 16], .redimensionarSecao(0, compassos: 16)),
            (["op": "campo_da_secao", "secao": 1, "campo": "vocal", "valor": "nenhum"], .campoDaSecao(0, .vocal, .texto("nenhum"))),
            (["op": "campo_da_secao", "secao": 1, "campo": "bateria_original", "valor": "true"], .campoDaSecao(0, .bateriaOriginal, .booleano(true))),
            (["op": "campo_da_secao", "secao": 1, "campo": "fx", "valor": "[\"riser\"]"], .campoDaSecao(0, .fx, .lista([.texto("riser")]))),
            (["op": "campo_da_secao", "secao": 1, "campo": "chops"], .campoDaSecao(0, .chops, nil)),
            (["op": "volume_do_canal", "canal": "voz", "volume": 0.8], .volumeDoCanal(secao: nil, .voz, 0.8)),
            (["op": "adicionar_batida", "secao": 2, "id": "z", "compasso": 1, "tempo": 4.5], .adicionarBatida(secao: 1, id: "z", compasso: 1, tempo: 4.5)),
            (["op": "tirar_batida", "secao": 2, "batida": 1], .tirarBatida(secao: 1, batida: 0)),
            (["op": "instrumento_da_secao", "secao": 2, "tipo": "baixo", "complexidade": 30.0],
             .ajustarInstrumento(secao: 1, .baixo, ObjetoJSON([("complexidade", 30)]))),
            (["op": "tirar_instrumento", "secao": 2, "tipo": "baixo"], .tirarInstrumento(secao: 1, .baixo)),
            (["op": "regenerar_camada", "camada": "baixo", "secao": 1], .regenerar(secao: 0, [.baixo])),
            (["op": "campo_do_plano", "campo": "bpm", "valor": "124"], .campoDoPlano(.bpm, .inteiro(124))),
        ]
        for (json, esperada) in casos { #expect(try OperacaoDoPlano.ler(json) == esperada) }
        let cobertas = Set(casos.compactMap { if case .texto(let op)? = $0.0.campo("op") { op } else { nil } })
        #expect(cobertas == Set(OperacaoDoPlano.formatos.map(\.op)), "uma operação do esquema ficou sem caso")
    }

    @Test("o que falta ou não existe volta com a lista do que é aceito")
    func recusas() {
        func erro(_ json: JSONValor) -> String {
            do throws(ErroDeEdicao) { _ = try OperacaoDoPlano.ler(json); return "" } catch { return error.errorDescription ?? "" }
        }
        #expect(erro(["op": "explodir"]).contains("adicionar_loop"))
        #expect(erro(["op": "tirar_loop", "secao": 1]).contains("loop"))
        #expect(erro(["op": "apagar_secao", "secao": 0]).contains("conta de 1"))
        #expect(erro(["op": "campo_da_secao", "secao": 1, "campo": "loops"]).contains("vocal"))
        #expect(erro(["op": "volume_do_canal", "canal": "baixo", "volume": 1]).contains("harmonia"))
        #expect(erro(["op": "dividir_secao", "secao": 1, "compasso": 2.5]).contains("inteiro"))
    }

    @Test("o volume em decibéis usa a vírgula")
    func decibeis() {
        #expect([1, 0.8, 1.5, 0].map { TextoDoVolume.decibeis($0) } == ["0,0 dB", "-1,9 dB", "+3,5 dB", "mudo"])
    }
}

@Suite("Chat do editor: ferramentas sobre a cópia")
struct FerramentasDaConversaTests {
    @Test("editar_plano aplica em ordem na cópia, conta o que mudou e preserva o que o app não conhece")
    func edita() async throws {
        let e = try Cenario().executor()
        let saida = await chamar(e, editar(["op": "adicionar_loop", "secao": 2, "id": "loop:apple/shaker", "entra": 5],
                                           ["op": "tirar_loop", "secao": 2, "loop": 1],
                                           ["op": "volume_do_canal", "canal": "voz", "volume": 0.8, "secao": 2]))
        #expect(!saida.hasPrefix(#"{"error""#), "\(saida)")
        let proposta = try #require(await e.proposta())
        #expect(proposta.mudancas == ["Seção 2 (drop): entra “Shaker”, do compasso 5 ao fim", "Seção 2 (drop): sai “Kick”", "Seção 2 (drop): voz em -1,9 dB"])
        #expect(proposta.secoesTocadas == [1] && proposta.situacao == .pendente)
        #expect(proposta.plano.contains(#""nota": "minha""#))
        #expect(proposta.vale(para: plano) && proposta.vale(para: DocumentoDoPlano(texto: plano).formaCanonica ?? ""))
        #expect(!proposta.vale(para: plano.replacingOccurrences(of: "\"bpm\": 120", with: "\"bpm\": 121")))
    }

    @Test("uma operação ruim no meio não aplica nenhuma, e um plano que ficaria inválido também é recusado")
    func tudoOuNada() async throws {
        let e = try Cenario().executor()
        let meio = await chamar(e, editar(["op": "apagar_secao", "secao": 1], ["op": "tirar_loop", "secao": 9, "loop": 1]))
        #expect(meio.hasPrefix(#"{"error""#) && meio.contains("Operação 2 de 2"))
        let foraDoCatalogo = await chamar(e, editar(["op": "adicionar_loop", "secao": 1, "id": "loop:apple/inventado"]))
        #expect(foraDoCatalogo.hasPrefix(#"{"error""#) && foraDoCatalogo.contains("inventado"), "\(foraDoCatalogo)")
        #expect(await e.proposta() == nil)
        #expect(await chamar(e, ("editar_plano", ["operacoes": []])).hasPrefix(#"{"error""#))
        #expect(await chamar(e, ("registrar_plano", ["plano_json": "{}"])).contains("desconhecida"))
    }

    @Test("um erro que o plano da tela já tinha não impede as outras edições")
    func erroAntigo() async throws {
        let quebrado = plano.replacingOccurrences(of: "\"loop:apple/bass\"", with: "\"loop:apple/sumiu\"")
        let e = try Cenario().executor(quebrado)
        let saida = await chamar(e, editar(["op": "redimensionar_secao", "secao": 1, "compassos": 8]))
        #expect(saida.contains("erros_que_ja_existiam"), "\(saida)")
        #expect(await e.proposta()?.secoesTocadas == [0])
    }

    @Test("mostrar_loops só aceita o que está no catálogo, sem repetir; o lint confere a cópia, e não o plano da tela")
    func loopsELint() async throws {
        let e = try Cenario().executor()
        let saida = await chamar(e, ("mostrar_loops", ["ids": ["loop:apple/shaker", "loop:nada", "loop:apple/shaker", "loop:apple/kick"]]))
        #expect(saida.contains("fora_do_catalogo"))
        #expect(await e.loops == ["loop:apple/shaker", "loop:apple/kick"])
        #expect(await chamar(e, ("mostrar_loops", ["ids": ["loop:nada"]])).hasPrefix(#"{"error""#))
        #expect(await !chamar(e, ("lint_musical", [:])).hasPrefix(#"{"error""#))
        #expect(await e.proposta() == nil)
        // sem o motor (stems fora do disco), a prévia nem é oferecida
        #expect(!e.declaracoes.contains { $0.nome == "previa_secoes" } && !e.declaracoes.contains { $0.nome == "registrar_plano" })
    }

    @Test("mudar um campo do plano toca todas as seções; mover uma seção igual não toca nenhuma")
    func secoesTocadas() throws {
        let original = DocumentoDoPlano(texto: plano)
        func tocadas(_ op: OperacaoDoPlano) throws -> [Int] {
            PropostaDoEditor.secoesTocadas(de: original, para: DocumentoDoPlano(texto: try EdicaoDoPlano.aplicar([op], em: plano).texto))
        }
        #expect(try tocadas(.campoDoPlano(.bpm, .inteiro(124))) == [0, 1])
        #expect(try tocadas(.moverSecao(0, para: 1)) == [])
        #expect(try tocadas(.duplicarSecao(1)) == [2])
    }
}

@Suite("Chat do editor: a resposta")
struct RespostaDaConversaTests {
    @Test("pelo Gemini: a proposta e os loops voltam na mensagem, e o pedido leva a seção, o plano, a conversa e o catálogo")
    func peloGemini() async throws {
        let transporte = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("mostrar_loops", ["ids": ["loop:apple/shaker"]]), editar(["op": "adicionar_loop", "secao": 2, "id": "loop:apple/shaker"])], numero: 1),
            Turnos.texto("Coloquei um shaker no drop.", numero: 2),
        ])
        var conversa = ConversaDoEditor()
        conversa.anexar(MensagemDaConversa(autor: .usuario, texto: "o drop está vazio"))
        conversa.anexar(MensagemDaConversa(autor: .assistente, texto: "erro de rede", falhou: true))
        let etapas = Protegido<[String]>([])
        let resposta = try await Cenario().responder("põe percussão aqui", com: try gemini(transporte), conversa: conversa, etapas: etapas)
        #expect(resposta.texto == "Coloquei um shaker no drop." && resposta.autor == .assistente && !resposta.falhou)
        #expect(resposta.loops == ["loop:apple/shaker"])
        #expect(resposta.proposta?.mudancas.count == 1)
        #expect(etapas.mudar { $0 }.contains("Montando a proposta…"))
        let enviado = "\(try #require(transporte.requisicoes.first))"
        for trecho in ["põe percussão aqui", "Seção escolhida na tela: 2 (drop)", "o drop está vazio", "Catálogo de Sons"] {
            #expect(enviado.contains(trecho), "\(trecho)")
        }
        #expect(!enviado.contains("erro de rede") && !enviado.contains("/tmp/nada"), "nem falhas antigas nem caminhos de arquivo")
    }

    @Test("uma pergunta sem mudança não traz proposta; sem orçamento, a proposta que ficou pronta ainda vale")
    func semPropostaESemOrcamento() async throws {
        let conversa = try await Cenario().responder("qual o BPM?", com: try gemini(TransporteRoteirizado(turnos: [Turnos.texto("120 BPM.", numero: 1)])))
        #expect(conversa.proposta == nil && conversa.loops.isEmpty && conversa.texto == "120 BPM.")
        var orcamento = MesaDoEditor.orcamentoDaMensagem
        orcamento.chamadasDeModelo = 1
        let transporte = TransporteRoteirizado { _, n in Turnos.chamadas([editar(["op": "duplicar_secao", "secao": 2])], numero: n + 1) }
        let resposta = try await Cenario().responder("dobra o drop", com: try gemini(transporte), orcamento: orcamento)
        #expect(transporte.requisicoes.count == 1 && resposta.proposta != nil && resposta.texto.contains("proposta"))
    }

    @Test("pelo Claude Code: as mesmas ferramentas, atrás do servidor MCP, na assinatura")
    func peloClaude() async throws {
        let sim = ClaudeCodeSimulado(passos: [.chamadas([editar(["op": "campo_do_plano", "campo": "bpm", "valor": "124"])]), .texto("Subi para 124 BPM.")])
        let provedor = ProvedorDJ.claudeCode(modelo: .sonnet, executavel: URL(fileURLWithPath: "/usr/local/bin/claude"), executor: sim, ambiente: ["ANTHROPIC_API_KEY": "sk-nao"])
        let cenario = try Cenario()
        let resposta = try await cenario.responder("mais rápido", com: provedor)
        #expect(resposta.texto == "Subi para 124 BPM." && resposta.modelo == "claude sonnet")
        #expect(resposta.proposta?.mudancas == ["BPM: 124"] && resposta.proposta?.secoesTocadas == [0, 1])
        #expect(Set(sim.registro.ferramentas) == Set(cenario.executor().declaracoes.map(\.nome)))
        #expect(sim.registro.sistema.contains(SessaoDoClaudeCode.prefixo + "editar_plano") && !sim.registro.sistema.contains("propose_plan"))
        #expect(sim.registro.ambiente["ANTHROPIC_API_KEY"] == nil)
    }

    @Test("pelo Codex: as mesmas ferramentas; um comando no meio encerra a sessão, e o erro diz Codex")
    func peloCodex() async throws {
        func provedor(_ sim: CodexSimulado) -> ProvedorDJ {
            .porCLI(CodexSimulado.cli(), executavel: URL(fileURLWithPath: "/usr/local/bin/codex"), executor: sim, ambiente: [:])
        }
        let edicao: CodexSimulado.Passo = .chamadas([editar(["op": "campo_do_plano", "campo": "bpm", "valor": "124"])])
        let sim = CodexSimulado(passos: [edicao, .texto("Subi para 124 BPM.")])
        let cenario = try Cenario()
        let resposta = try await cenario.responder("mais rápido", com: provedor(sim))
        #expect(resposta.texto == "Subi para 124 BPM." && resposta.modelo == "gpt-6.3-astra [effort=high]" && resposta.proposta?.mudancas == ["BPM: 124"])
        #expect(Set(sim.registro.ferramentas) == Set(cenario.executor().declaracoes.map(\.nome)))
        let fora = CodexSimulado(passos: [.item(["id": "x", "type": "command_execution", "command": "ls"]), .mudo])
        await #expect(throws: ErroDoCodex(.isolamento("um item `command_execution`"))) { _ = try await cenario.responder("oi", com: provedor(fora)) }
        let recusado = CodexSimulado(passos: [.erro("model is not supported")])
        await #expect(throws: ErroDoCodex(.sessao("model is not supported"))) { _ = try await cenario.responder("oi", com: provedor(recusado)) }
    }

    @Test("com o Codex de verdade: o Astra muda o BPM pela ferramenta do app", .enabled(if: CodexReal.ligado))
    func peloCodexReal() async throws {
        let localizador = LocalizadorDoCodex()
        let executavel = try localizador.localizarOuFalhar()
        let provedor = ProvedorDJ.codex(modelo: .astra, esforco: .low, executavel: executavel, conferirAntes: { try await localizador.conferir(executavel) })
        let resposta = try await Cenario().responder("Muda só o BPM do remix para 124, mais nada.", com: provedor)
        print("CODEX-REAL chat: \(resposta.modelo ?? "?") | \(resposta.proposta?.mudancas ?? []) | \(resposta.texto)")
        #expect(resposta.proposta?.mudancas == ["BPM: 124"] && !resposta.texto.isEmpty)
    }

    @Test("sem chave, a resposta falha com o que configurar; cancelar não devolve mensagem")
    func semChaveECancelada() async throws {
        let semChave = try ProvedorDJ.gemini(transporte: TransporteRoteirizado(turnos: []), cofre: CofreDeChavesEmMemoria())
        await #expect(throws: (any Error).self) { _ = try await Cenario().responder("oi", com: semChave) }
        let sim = ClaudeCodeSimulado(passos: [.mudo])
        let provedor = ProvedorDJ.claudeCode(executavel: URL(fileURLWithPath: "/usr/local/bin/claude"), executor: sim, ambiente: [:])
        let cenario = try Cenario()
        let tarefa = Task { try await cenario.responder("oi", com: provedor) }
        while sim.registro.sessoes == 0 { try await Task.sleep(for: .milliseconds(5)) }
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
    }

    @Test("a conversa volta do disco igual, com a situação da proposta; um arquivo estragado dá uma conversa vazia")
    func disco() throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("conversa-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        #expect(ConversaDoEditor.ler(pastaDoProjeto: pasta).mensagens.isEmpty)
        var conversa = ConversaDoEditor()
        let data = Date(timeIntervalSince1970: 1_800_000_000)
        let proposta = PropostaDoEditor(base: "b", plano: "{}", mudancas: ["m"], avisos: [], secoesTocadas: [0])
        let resposta = MensagemDaConversa(autor: .assistente, texto: "ok", criadaEm: data, proposta: proposta, loops: ["x"], modelo: "m")
        conversa.anexar(MensagemDaConversa(autor: .usuario, texto: "oi", criadaEm: data))
        conversa.anexar(resposta)
        conversa.marcar(resposta.id, .aplicada)
        try conversa.gravar(pastaDoProjeto: pasta)
        #expect(ConversaDoEditor.ler(pastaDoProjeto: pasta) == conversa)
        #expect(conversa.mensagens.last?.proposta?.situacao == .aplicada && conversa.resumo().contains("proposta aplicada: m"))
        try Data("{".utf8).write(to: pasta.appendingPathComponent(ConversaDoEditor.arquivo))
        #expect(ConversaDoEditor.ler(pastaDoProjeto: pasta).mensagens.isEmpty)
        for i in 0..<250 { conversa.anexar(MensagemDaConversa(autor: .usuario, texto: "\(i)")) }
        #expect(conversa.mensagens.count == ConversaDoEditor.maximoDeMensagens && conversa.mensagens.last?.texto == "249")
    }
}

@Suite("Mesa do editor", .serialized)
struct MesaDoEditorTests {
    @Test("toca só as seções pedidas, com o master e os buses, sem gravar versão nem render; sem stems no disco, não separa a música")
    func previa() async throws {
        let bancada = try BancadaDoEditor()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .regras
        opcoes.bpmAlvo = 124
        let planejado = try #require(try await executarNoEditor(pipeline, .planejar, projeto.id, opcoes).plano)
        let antes = try await bancada.repositorio.carregar(projeto.id)
        let mesa = try await pipeline.abrirMesaDoEditor(projeto: projeto.id, opcoes: opcoes, comLetra: false)
        let texto = EscritorJSON.escrever(planejado, indentacao: 2)
        let documento = DocumentoDoPlano(texto: texto)
        let previa = try await mesa.previa(texto, secoes: [1])
        #expect(previa.secoes == [1] && previa.compassos == documento.secoes[1].compassos && previa.marcos.first?.inicioS == 0)
        #expect(previa.master.duracao >= Double(previa.compassos) * 240 / previa.bpm)
        #expect(previa.buses["vocal"] != nil || previa.buses["harmonia"] != nil, "\(previa.buses.keys)")
        await #expect(throws: ErroDaMesa.semSecoes) { _ = try await mesa.previa(texto, secoes: []) }
        await #expect(throws: ErroDaMesa.self) { _ = try await mesa.previa(texto, secoes: documento.secoes.map(\.indice)) }
        await #expect(throws: ErroDaMesa.self) { _ = try await mesa.previa("{", secoes: [0]) }
        let depois = try await bancada.repositorio.carregar(projeto.id)
        #expect(depois.versoesDoPlano.count == antes.versoesDoPlano.count && depois.renders == antes.renders)

        try FileManager.default.removeItem(at: bancada.repositorio.pastaDeStems(projeto.id))
        await #expect(throws: ErroDaMesa.semStems) { _ = try await pipeline.abrirMesaDoEditor(projeto: projeto.id, opcoes: opcoes, comLetra: false) }
    }
}
