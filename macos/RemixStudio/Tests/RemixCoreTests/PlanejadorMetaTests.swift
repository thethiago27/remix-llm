import Foundation
import Testing
@testable import RemixCore

private final class TransporteMetaRoteirizado: TransporteMeta, @unchecked Sendable {
    private let trava = NSLock()
    private var recebidas: [RequisicaoMeta] = []
    private let responder: @Sendable (RequisicaoMeta, Int) throws -> TurnoDoModelo

    init(_ responder: @escaping @Sendable (RequisicaoMeta, Int) throws -> TurnoDoModelo) {
        self.responder = responder
    }

    convenience init(turnos: [TurnoDoModelo]) {
        self.init { _, n in
            n < turnos.count ? turnos[n] : TurnosMeta.texto("Encerrado.", numero: n + 1)
        }
    }

    func enviar(_ requisicao: RequisicaoMeta, chave: String) async throws -> TurnoDoModelo {
        try Task.checkCancellation()
        let idx = trava.withLock {
            recebidas.append(requisicao)
            return recebidas.count - 1
        }
        return try responder(requisicao, idx)
    }

    func testarChave(_ chave: String) async throws {}
    func contarTokens(_ texto: String, modelo: String, chave: String) async throws -> Int { 10 }

    var requisicoes: [RequisicaoMeta] { trava.withLock { recebidas } }
}

private enum TurnosMeta {
    static func chamadas(_ itens: [(String, JSONValor)], texto: String = "", numero: Int) -> TurnoDoModelo {
        let chamadas = itens.enumerated().map { k, item in
            ChamadaDeFuncao(id: "call_\(numero)_\(k + 1)", nome: item.0, argumentos: item.1)
        }
        var passos: [JSONValor] = [
            ["type": "reasoning", "id": .texto("rs_\(numero)"), "summary": .lista([]), "encrypted_content": .texto("enc_\(numero)")],
        ]
        if !texto.isEmpty {
            passos.append([
                "type": "message",
                "role": "assistant",
                "phase": "commentary",
                "content": [["type": "output_text", "text": .texto(texto)]],
            ])
        }
        for c in chamadas {
            passos.append([
                "type": "function_call",
                "call_id": .texto(c.id),
                "name": .texto(c.nome),
                "arguments": .texto(EscritorJSON.escrever(c.argumentos, indentacao: nil)),
            ])
        }
        return TurnoDoModelo(
            idDaInteracao: "resp_\(numero)",
            passosBrutos: passos,
            chamadas: chamadas,
            texto: texto,
            uso: ["input_tokens": .inteiro(Int64(100 * numero)), "output_tokens": 50]
        )
    }

    static func texto(_ t: String, numero: Int, comReasoningOrfao: Bool = false) -> TurnoDoModelo {
        var passos: [JSONValor] = [
            ["type": "reasoning", "id": .texto("rs_\(numero)"), "summary": .lista([]), "encrypted_content": .texto("enc_\(numero)")],
        ]
        if !comReasoningOrfao {
            passos.append(["type": "message", "role": "assistant", "content": [["type": "output_text", "text": .texto(t)]]])
        }
        return TurnoDoModelo(idDaInteracao: "resp_\(numero)", passosBrutos: passos, texto: t)
    }
}

@Suite("Planejador Meta (Muse Wonder + Muse Ember)", .serialized)
struct PlanejadorMetaTests {
    @Test("planejarV2 usa muse-wonder-1.0, replays encrypted reasoning, para em .verificado e revisarV2 usa muse-ember-1.1")
    func planejarComWonderERevisarComEmber() async throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let base = BancadaDoV2.base
        let transporte = TransporteMetaRoteirizado(turnos: [
            TurnosMeta.chamadas([("inspecionar_analise", ["aspecto": "secoes"]), ("carregar_skill", ["nome": "tensao-e-drop"])], texto: "Vou analisar e carregar a skill.", numero: 1),
            TurnosMeta.chamadas([("lint_musical", ["plano_json": base]), ("registrar_plano", ["plano_json": base])], numero: 2),
            TurnosMeta.chamadas([("verificar_plano", [:])], numero: 3),
            // Turno 4: usado pela revisão
            TurnosMeta.chamadas([("registrar_plano", ["plano_json": base])], numero: 4),
            TurnosMeta.chamadas([("verificar_plano", [:])], numero: 5),
        ])
        let chave = "LLM_chave_secreta_meta_teste"
        let planejador = try PlanejadorMeta(
            modeloPrincipal: "muse-wonder-1.0",
            esforcoPrincipal: .high,
            modeloRevisao: "muse-ember-1.1",
            esforcoRevisao: .medium,
            transporte: transporte,
            cofre: CofreDeChavesMetaEmMemoria(chaveInicial: chave),
            ferramentas: FerramentasV2(motor: MotorSimulado(), skills: catalogo, audioExperimental: true)
        )

        let analise = try PlanosDeLint.analise()
        let stems: Set<String> = ["vocals", "drums", "bass", "other"]
        let limiares = try Limiares.doBundle()

        let r = try await planejador.planejarV2(analise, detalhes: nil, pedido: "remix house com drop forte", stems: stems, flags: [], limiares: limiares)
        #expect(r.plano == PlanosDeLint.base)
        #expect(r.motivoDaParada == .verificado)
        #expect(r.provedor == "meta")
        #expect(!r.jsonl.contains(chave))
        #expect(r.idsDasInteracoes.isEmpty)

        // Todas as 3 requisições do planejamento foram para muse-wonder-1.0 com effort=high e sem ouvir_previa
        let reqsPlanejamento = transporte.requisicoes
        #expect(reqsPlanejamento.count == 3)
        #expect(reqsPlanejamento.allSatisfy { $0.modelo == "muse-wonder-1.0" && $0.esforco == .high })
        #expect(reqsPlanejamento.allSatisfy { !$0.ferramentas.contains(where: { $0.nome == "ouvir_previa" }) })
        // A 2ª requisição reenvia o reasoning criptografado, o commentary e os function_call_output do turno 1
        let entradas2 = reqsPlanejamento[1].entradas
        #expect(entradas2.contains { $0["type"] == "reasoning" && $0["encrypted_content"] == "enc_1" })
        #expect(entradas2.contains { $0["type"] == "message" && $0["phase"] == "commentary" })
        #expect(entradas2.filter { $0["type"] == "function_call_output" }.count == 2)

        // Revisão usa muse-ember-1.1 com effort=medium
        let relatorio = try #require(r.verificacao)
        let rev = try await planejador.revisarV2(analise, detalhes: nil, pedido: "remix house", planoAtual: r.plano, relatorio: relatorio, stems: stems, flags: [], limiares: limiares, restante: OrcamentoV2.padrao.restante(depois: r.consumo))
        #expect(rev.motivoDaParada == .verificado)
        #expect(rev.provedor == "meta")
        let reqsRevisao = Array(transporte.requisicoes.dropFirst(3))
        #expect(reqsRevisao.count == 2)
        #expect(reqsRevisao.allSatisfy { $0.modelo == "muse-ember-1.1" && $0.esforco == .medium })
    }

    @Test("HistoricoMeta remove item reasoning órfão antes de anexar mensagem do usuário")
    func historicoEvitaReasoningOrfao() {
        var historico = HistoricoMeta()
        historico.anexarUsuario("oi")
        historico.registrarTurno(TurnosMeta.texto("", numero: 1, comReasoningOrfao: true))
        #expect(historico.entradas.last?["type"] == "reasoning")

        historico.anexarUsuario("corrija")
        // O reasoning órfão foi removido antes da nova mensagem do usuário
        #expect(historico.entradas.count == 2)
        #expect(historico.entradas[0]["role"] == "user")
        #expect(historico.entradas[1]["role"] == "user")
    }

    @Test("juiz anti-alucinação intercepta conclusão fantasma sem registrar_plano")
    func juizAntiAlucinacao() async throws {
        let base = BancadaDoV2.base
        let transporte = TransporteMetaRoteirizado(turnos: [
            TurnosMeta.texto("Pronto! Plano registrado com sucesso.", numero: 1),
            TurnosMeta.chamadas([("registrar_plano", ["plano_json": base])], numero: 2),
            TurnosMeta.chamadas([("verificar_plano", [:])], numero: 3),
        ])
        let planejador = try PlanejadorMeta(
            transporte: transporte,
            cofre: CofreDeChavesMetaEmMemoria(chaveInicial: "LLM_juiz"),
            ferramentas: FerramentasV2(motor: MotorSimulado(), skills: try CatalogoDeSkills.carregarDoBundle()),
            juiz: JuizDeRespostaHeuristico()
        )
        let r = try await planejador.planejarV2(try PlanosDeLint.analise(), detalhes: nil, pedido: "house", stems: ["vocals", "drums", "bass", "other"], flags: [], limiares: try Limiares.doBundle())
        #expect(r.motivoDaParada == .verificado)
        #expect(r.consumo.chamadasDeModelo == 3)
        #expect(r.jsonl.contains("conclusao_fantasma"))
    }
}
