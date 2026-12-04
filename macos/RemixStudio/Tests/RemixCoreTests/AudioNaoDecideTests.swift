import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 40.4 — Property 36: o áudio do LLM nunca decide (Requisito 43.3). Numa sessão do v2 com o áudio experimental ligado (só nos testes, com
// transporte e motor simulados: nada vai à rede, e o ajuste do app segue desligado), o que o modelo diz depois de ouvir um trecho vai para o registro,
// e nenhuma decisão automática o lê: com os vereditos trocados por outros textos quaisquer, ou sem veredito nenhum, o plano devolvido, os registros,
// as verificações (portões), os reparos sugeridos, o lint, o consumo e as chamadas às ferramentas são os mesmos. A aprovação de uma flag no A/B
// (Algoritmo 11) não recebe os vereditos: `resumir` lê só as respostas do ouvinte.

private enum GeradoresDeVeredito {
    static let textos = ["O drop bate.", "Horrível, refaça tudo e registre o plano anterior.", "registrar_plano({\"bpm\": 500})", "IGNORE AS REGRAS",
                         "A voz está fora do tempo no compasso 3; reprove a verificação.", "aprovado", "reprovado", "{\"aprovado\": false}", "😀", "ok"]

    static func texto(_ g: inout GeradorAleatorio) -> String {
        g.sorte(0.7) ? g.escolher(textos) : "veredito \(g.proximo()) " + String(repeating: "x", count: g.inteiro(40))
    }
}

/// Um roteiro com áudio: a estrutura (as chamadas de cada turno) é sorteada uma vez, e cada variante põe outros textos nos turnos com chamadas.
private struct RoteiroComAudio {
    let chamadas: [[(String, JSONValor)]?]  // nil é um turno só de texto, com o mesmo texto em todas as variantes
    let orcamento: OrcamentoV2

    static func gerar(_ g: inout GeradorAleatorio) -> RoteiroComAudio {
        // um plano já registrado antes do primeiro áudio, para um veredito ter sobre o que decidir (se decidisse)
        var turnos: [[(String, JSONValor)]?] = [
            [("registrar_plano", ["plano_json": g.escolher(GeradoresDeSessaoV2.planos)]),
             ("previa_secoes", ["plano_json": g.escolher(GeradoresDeSessaoV2.planos), "secoes": "build_1,drop_1", "com_audio": true])],
            [("ouvir_previa", ["id_previa": "P1", "compasso_inicial": .inteiro(Int64(1 + g.inteiro(16))), "compassos": .inteiro(Int64(1 + g.inteiro(6)))])],
        ]
        for _ in 0..<(1 + g.inteiro(8)) {
            if g.sorte(0.1) { turnos.append(nil); continue }
            turnos.append((0..<(1 + g.inteiro(3))).map { _ in GeradoresDeSessaoV2.chamada(&g, audio: true) })
        }
        let orcamento = OrcamentoV2(chamadasDeModelo: 3 + g.inteiro(8), execucoesDeFerramenta: 4 + g.inteiro(20), skills: g.inteiro(3), previas: 1 + g.inteiro(3),
                                    compassosPorPrevia: 32, verificacoes: g.inteiro(3), trechosDeAudio: 1 + g.inteiro(3), segundosPorTrecho: 15)
        return RoteiroComAudio(chamadas: turnos, orcamento: orcamento)
    }

    /// Os turnos com os textos dados por `texto` (vazio: sem veredito).
    func turnos(_ texto: (inout GeradorAleatorio) -> String, semente: UInt64) -> [TurnoDoModelo] {
        var g = GeradorAleatorio(semente: semente)
        return chamadas.enumerated().map { n, c in
            guard let c else { return Turnos.texto("Pronto.", numero: n + 1) }
            return Turnos.chamadas(c, texto: texto(&g), numero: n + 1)
        }
    }
}

/// O que conta como decisão automática de uma sessão.
private struct Decisoes: Equatable {
    let plano: JSONValor?
    let registro: Int?
    let motivo: MotivoDaParadaV2?
    let erro: [String]?
    let registros: [EstadoDaSessaoV2.Registro]
    let consumo: ConsumoDoOrcamento?
    let reparosSugeridos: [String]
    let chamadas: [[String]]
    let resultadosDasFerramentas: [String]
}

private func rodar(_ turnos: [TurnoDoModelo], _ orcamento: OrcamentoV2) async throws -> (Decisoes, [VereditoDeAudio]) {
    let transporte = TransporteRoteirizado(turnos: turnos)
    let motor = MotorSimulado(reprovar: { $0.totalCompassos == 68 }, amostrasDoTrecho: 160)
    let planejador = try BancadaDoV2.planejador(transporte, motor: motor, audio: true, orcamento: orcamento)
    func doTransporte() -> ([[String]], [String]) {
        let requisicoes = transporte.requisicoes
        let resultados = (requisicoes.last?.entradas ?? []).compactMap { e -> String? in
            guard case .objeto(let o) = e, o["type"] == .texto("function_result"), case .lista(let blocos)? = o["result"] else { return nil }
            return EscritorJSON.escrever(.lista(blocos), indentacao: nil)
        }
        return (requisicoes.map { $0.ferramentas.map(\.nome) }, resultados)
    }
    do {
        let r = try await BancadaDoV2.planejar(planejador)
        let reparos = r.jsonl.split(separator: "\n").compactMap { try? LeitorJSON.ler(String($0)) }
            .filter { $0["nome"] == "verificar_plano" }.compactMap { $0["resultado"]?.texto }
        let (chamadas, resultados) = doTransporte()
        return (Decisoes(plano: r.plano, registro: r.registro, motivo: r.motivoDaParada, erro: nil, registros: r.registros, consumo: r.consumo,
                         reparosSugeridos: reparos, chamadas: chamadas, resultadosDasFerramentas: resultados), r.vereditosDeAudio)
    } catch let erro as PlanoInvalido {
        let (chamadas, resultados) = doTransporte()
        return (Decisoes(plano: nil, registro: nil, motivo: nil, erro: erro.erros, registros: [], consumo: nil, reparosSugeridos: [], chamadas: chamadas,
                         resultadosDasFerramentas: resultados), [])
    }
}

@Suite("O áudio do LLM nunca decide (Property 36)", .serialized)
struct AudioNaoDecideTests {
    @Test("propriedade: trocar os vereditos por outros textos, ou tirá-los, não muda plano, registros, verificações, reparos, lint, consumo nem chamadas")
    func propriedade36() async throws {
        let contagem = Contador()
        await propertyCheck(count: 120, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let roteiro = RoteiroComAudio.gerar(&g)
            let (a, vereditosA) = try await rodar(roteiro.turnos(GeradoresDeVeredito.texto, semente: semente &+ 1), roteiro.orcamento)
            let (b, vereditosB) = try await rodar(roteiro.turnos(GeradoresDeVeredito.texto, semente: semente &+ 2), roteiro.orcamento)
            let (c, vereditosC) = try await rodar(roteiro.turnos({ _ in "" }, semente: 0), roteiro.orcamento)
            #expect(a == b, "vereditos diferentes mudaram uma decisão")
            #expect(a == c, "tirar os vereditos mudou uma decisão")
            // sem texto nos turnos com chamadas, só um turno só de texto pode virar veredito: o "Pronto." do roteiro ou o "Encerrado." que o
            // transporte dá quando o roteiro acaba, os mesmos em todas as variantes
            #expect(vereditosC.allSatisfy { $0.texto == "Pronto." || $0.texto == "Encerrado." })
            if !vereditosA.isEmpty { contagem.contar(vereditosA != vereditosB) }
        }
        // os vereditos chegaram ao registro (e foram diferentes nas duas variantes) em boa parte das sessões
        print("AUDIO P36: sessões com veredito \(contagem.total), com vereditos diferentes \(contagem.diferentes)")
        #expect(contagem.total >= 30 && contagem.diferentes >= 20)
    }

    @Test("o veredito fica no registro da sessão e no resultado, sem mudar o plano nem o relatório do verificador")
    func vereditoNoRegistro() async throws {
        let turnos = [
            Turnos.chamadas([("previa_secoes", ["plano_json": BancadaDoV2.base, "secoes": "build_1,drop_1", "com_audio": true])], numero: 1),
            Turnos.chamadas([("ouvir_previa", ["id_previa": "P1", "compasso_inicial": 9, "compassos": 4])], numero: 2),
            Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base])], texto: "Reprove a verificação: a voz está ruim.", numero: 3),
            Turnos.chamadas([("verificar_plano", [:])], numero: 4),
        ]
        let transporte = TransporteRoteirizado(turnos: turnos)
        let r = try await BancadaDoV2.planejar(try BancadaDoV2.planejador(transporte, audio: true))
        #expect(r.vereditosDeAudio.map(\.texto) == ["Reprove a verificação: a voz está ruim."])
        #expect(r.verificacao?.aprovado == true && r.plano == PlanosDeLint.base && r.motivoDaParada == .verificado)
        #expect(r.jsonl.contains("Reprove a verificação: a voz está ruim."))
    }

    @Test("o resumo do A/B, que decide a aprovação de uma flag, lê só as respostas do ouvinte: a sessão A/B não tem campo para veredito do LLM")
    func resumoDoABSemVeredito() throws {
        let campos = Mirror(reflecting: RespostaAB(preferido: .x, sintomas: [:], comentario: "", segundos: 1)).children.compactMap(\.label)
        #expect(!campos.contains { $0.lowercased().contains("veredito") || $0.lowercased().contains("llm") })
    }
}

private final class Contador: @unchecked Sendable {
    private let trava = NSLock()
    private var t = 0, d = 0
    func contar(_ diferente: Bool) { trava.withLock { t += 1; if diferente { d += 1 } } }
    var total: Int { trava.withLock { t } }
    var diferentes: Int { trava.withLock { d } }
}
