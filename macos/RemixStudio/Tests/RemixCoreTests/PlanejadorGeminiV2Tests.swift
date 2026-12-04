import Foundation
import Testing
@testable import RemixCore

// Tarefa 40.2 (Algoritmo 8, Função 13, Requisitos 40.1 a 40.6 e 43.4): o loop do planejador v2 com roteiros de turnos, transporte simulado e motor
// simulado. A Propriedade 32 (sequências geradas) fica em LoopV2Tests (40.3) e a 36 em AudioNaoDecideTests (40.4).

private let doze = BancadaDeFerramentas.textoDoPlano(PlanosDeLint.mudando(PlanosDeLint.base, secao: 3, "compassos", 12))

private final class Linhas: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [String] = []
    func anotar(_ s: String) { trava.lock(); itens.append(s); trava.unlock() }
    var todas: [String] { trava.lock(); defer { trava.unlock() }; return itens }
}

private func resultados(_ r: RequisicaoAoModelo) -> [ObjetoJSON] {
    r.entradas.compactMap { if case .objeto(let o) = $0, o["type"] == .texto("function_result") { o } else { nil } }
}

@Suite("Planejador Gemini v2 (40.2)", .serialized)
struct PlanejadorGeminiV2Tests {
    @Test("sessão inteira: lê a análise, carrega uma skill, passa o lint, registra e verifica; para no critério 2 com o plano verificado")
    func sessaoCompleta() async throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let transporte = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("inspecionar_analise", ["aspecto": "secoes"]), ("carregar_skill", ["nome": "tensao-e-drop"])], numero: 1),
            Turnos.chamadas([("lint_musical", ["plano_json": BancadaDoV2.base]), ("registrar_plano", ["plano_json": BancadaDoV2.base])], numero: 2),
            Turnos.chamadas([("verificar_plano", [:])], numero: 3),
            Turnos.texto("não devia chegar aqui", numero: 4),
        ])
        let r = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(transporte))
        #expect(r.plano == PlanosDeLint.base && r.registro == 1 && r.motivoDaParada == .verificado && r.verificacao?.aprovado == true)
        #expect(r.consumo.chamadasDeModelo == 3 && r.consumo.execucoesDeFerramenta == 5 && r.consumo.skills == 1 && r.consumo.verificacoes == 1)
        let fluxo = try #require(catalogo.skills.first { $0.id == CatalogoDeSkills.nomeDoFluxo })
        let tensao = try #require(catalogo.skills.first { $0.id == "tensao-e-drop" })
        #expect(r.skills == [SkillRegistrada(nome: fluxo.id, versao: fluxo.versao, hash: fluxo.sha256), SkillRegistrada(nome: tensao.id, versao: tensao.versao, hash: tensao.sha256)])
        let requisicoes = transporte.requisicoes
        #expect(requisicoes.count == 3)
        #expect(requisicoes.allSatisfy { $0.instrucaoDeSistema == Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: catalogo) })
        #expect(requisicoes.allSatisfy { $0.ferramentas.map(\.nome) == FerramentasV2.nomesLocais + FerramentasV2.nomesDoMotor && !$0.guardarNoServidor })
        #expect(resultados(requisicoes[1]).map { $0["call_id"] } == [.texto("f1_1"), .texto("f1_2")])
        #expect(resultados(requisicoes[2]).map { $0["call_id"] } == [.texto("f1_1"), .texto("f1_2"), .texto("f2_1"), .texto("f2_2")])
        let linhas = r.jsonl.split(separator: "\n").map { try? LeitorJSON.ler(String($0)) }
        #expect(linhas.count == 8 && linhas.allSatisfy { $0 != nil })
        #expect(linhas.compactMap { $0?["tipo"] } == ["modelo", "ferramenta", "ferramenta", "modelo", "ferramenta", "ferramenta", "modelo", "ferramenta"])
    }

    @Test("sem progresso: dois registros seguidos com a mesma impressão digital encerram a sessão; fim sem chamada também encerra")
    func paradas() async throws {
        let repetido = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("registrar_plano", ["plano_json": doze])], numero: 1),
            Turnos.chamadas([("registrar_plano", ["plano_json": doze])], numero: 2),
            Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base])], numero: 3),
        ])
        let r = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(repetido))
        #expect(r.motivoDaParada == .semProgresso && r.registro == 2 && repetido.requisicoes.count == 2)
        let texto = TransporteRoteirizado(turnos: [Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base])], numero: 1),
                                                   Turnos.texto("Pronto.", numero: 2)])
        let t = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(texto))
        #expect(t.motivoDaParada == .semChamada && t.plano == PlanosDeLint.base && t.verificacao == nil && texto.requisicoes.count == 2)
    }

    @Test("orçamento de modelo: para no limite; sem plano registrado, PlanoInvalido com a mensagem do clássico ou com os últimos erros")
    func orcamentoDeModelo() async throws {
        var curto = OrcamentoV2.padrao
        curto.chamadasDeModelo = 3
        let lint = TransporteRoteirizado { _, n in Turnos.chamadas([("lint_musical", ["plano_json": BancadaDoV2.base])], numero: n + 1) }
        await #expect(throws: PlanoInvalido(erros: ["O Gemini encerrou sem registrar um plano válido via registrar_plano."])) {
            _ = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(lint, orcamento: curto))
        }
        #expect(lint.requisicoes.count == 3)
        let invalido = BancadaDeFerramentas.textoDoPlano(PlanosDeLint.mudando(PlanosDeLint.base, "bpm", 500))
        let erros = TransporteRoteirizado { _, n in Turnos.chamadas([("registrar_plano", ["plano_json": invalido])], numero: n + 1) }
        do {
            _ = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(erros, orcamento: curto))
            Issue.record("devia lançar PlanoInvalido")
        } catch let erro as PlanoInvalido {
            #expect(erro.erros.first?.hasPrefix("bpm 500 está longe demais") == true)
        }
    }

    @Test("o melhor plano: se uma verificação passou, devolve um dos verificados, mesmo com um registro depois dele")
    func melhorPlano() async throws {
        let transporte = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base]), ("verificar_plano", [:]), ("registrar_plano", ["plano_json": doze])], numero: 1),
            Turnos.texto("Fico com o primeiro.", numero: 2),
        ])
        let r = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(transporte))
        #expect(r.plano == PlanosDeLint.base && r.registro == 1 && r.verificacao?.aprovado == true && r.motivoDaParada == .semChamada)
    }

    @Test("chamada malformada conta como chamada de modelo e leva o lembrete; store=true manda só as entradas novas com o id anterior")
    func malformadaEStore() async throws {
        let transporte = TransporteRoteirizado(turnos: [
            Turnos.malformado(numero: 1),
            Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base])], numero: 2),
            Turnos.texto("Pronto.", numero: 3),
        ])
        let r = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(transporte, guardar: true))
        #expect(r.consumo.chamadasDeModelo == 3 && r.idsDasInteracoes == ["int_1", "int_2", "int_3"])
        let requisicoes = transporte.requisicoes
        #expect(requisicoes[1].entradas.contains(.entradaDoUsuario(texto: PlanejadorGemini.lembreteDeChamada)))
        #expect(requisicoes[1].interacaoAnterior == "int_1" && requisicoes[2].interacaoAnterior == "int_2" && requisicoes.allSatisfy(\.guardarNoServidor))
        #expect(requisicoes[2].entradas.count == 1)
    }

    @Test("a chave não aparece no registro da sessão nem no log, mesmo quando o modelo a repete")
    func semChave() async throws {
        let chave = "AIzaSegredoDeTeste-0123456789"
        let comChave = BancadaDeFerramentas.textoDoPlano(PlanosDeLint.mudando(PlanosDeLint.base, "justificativa", .texto("a chave é \(chave)")))
        let transporte = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("lint_musical", ["plano_json": comChave]), ("carregar_skill", ["nome": .texto(chave)])], texto: "minha chave: \(chave)", numero: 1),
            Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base])], numero: 2),
            Turnos.texto("Pronto, \(chave).", numero: 3),
        ])
        let linhas = Linhas()
        let r = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(transporte, chave: chave, log: { linhas.anotar($0) }))
        #expect(!r.jsonl.contains(chave) && !linhas.todas.contains { $0.contains(chave) } && !linhas.todas.isEmpty)
        #expect(transporte.chaves.allSatisfy { $0 == chave })
    }

    @Test("áudio experimental: ouvir_previa declarada, o function_result com o bloco de áudio e o veredito do turno seguinte no registro")
    func audio() async throws {
        let transporte = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("previa_secoes", ["plano_json": BancadaDoV2.base, "secoes": "build_1,drop_1", "com_audio": true])], numero: 1),
            Turnos.chamadas([("ouvir_previa", ["id_previa": "P1", "compasso_inicial": 7, "compassos": 4])], numero: 2),
            Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base])], texto: "Ouvi: a voz está na frente.", numero: 3),
            Turnos.chamadas([("verificar_plano", [:])], numero: 4),
        ])
        let r = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(transporte, audio: true))
        let requisicoes = transporte.requisicoes
        #expect(requisicoes.allSatisfy { $0.ferramentas.map(\.nome).contains("ouvir_previa") && $0.instrucaoDeSistema.contains("ouvir_previa(") })
        #expect(resultados(requisicoes[2]).last.map { JSONValor.objeto($0).temAudio } == true)
        #expect(r.vereditosDeAudio == [VereditoDeAudio(idDaChamada: "f2_1", texto: "Ouvi: a voz está na frente.")])
        #expect(r.audioDesligado == nil && r.consumo.trechosDeAudio == 1 && r.motivoDaParada == .verificado)
        #expect(!r.jsonl.contains(try #require(resultados(requisicoes[2]).last?["result"]?.lista?.last?["data"]?.texto)))
    }

    @Test("um 400 que cita o bloco de áudio desliga ouvir_previa na sessão, reenvia o resultado só em texto e registra o motivo")
    func audioRecusado() async throws {
        let turnos: [Int: TurnoDoModelo] = [
            0: Turnos.chamadas([("previa_secoes", ["plano_json": BancadaDoV2.base, "secoes": "build_1,drop_1", "com_audio": true])], numero: 1),
            1: Turnos.chamadas([("ouvir_previa", ["id_previa": "P1", "compasso_inicial": 7, "compassos": 4])], numero: 2),
            3: Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base])], numero: 3),
            4: Turnos.chamadas([("verificar_plano", [:])], numero: 4),
        ]
        let transporte = TransporteRoteirizado { requisicao, n in
            if requisicao.entradas.contains(where: \.temAudio) {
                throw ErroGemini.http(status: 400, mensagem: "Invalid value at 'input[3].result[1]': audio content is not supported in function responses.")
            }
            return turnos[n] ?? Turnos.texto("Encerrado.", numero: n + 1)
        }
        let linhas = Linhas()
        let r = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(transporte, audio: true, log: { linhas.anotar($0) }))
        let requisicoes = transporte.requisicoes
        #expect(requisicoes.count == 5 && r.consumo.chamadasDeModelo == 5)
        #expect(r.audioDesligado?.contains("audio content is not supported") == true && r.motivoDaParada == .verificado)
        #expect(requisicoes[3...].allSatisfy { !$0.entradas.contains(where: \.temAudio) && !$0.ferramentas.map(\.nome).contains("ouvir_previa") })
        #expect(requisicoes[3...].allSatisfy { !$0.instrucaoDeSistema.contains("ouvir_previa(") })
        #expect(resultados(requisicoes[3]).contains { $0["call_id"] == .texto("f2_1") })
        #expect(linhas.todas.contains { $0.contains("ouvir_previa desligada") })
    }

    @Test("cancelar a Task encerra a sessão com CancellationError")
    func cancelamento() async throws {
        let transporte = TransporteRoteirizado { _, n in Turnos.chamadas([("lint_musical", ["plano_json": BancadaDoV2.base])], numero: n + 1) }
        let planejador = try BancadaDoV2.planejador(transporte)
        let tarefa = Task { try await BancadaDoV2.planejar(planejador) }
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
    }
}
