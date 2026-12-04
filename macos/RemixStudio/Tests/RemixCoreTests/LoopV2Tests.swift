import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 40.3 — Property 32: o loop v2 respeita orçamento e parada (Requisitos 40.1, 40.2 e 40.4). Para toda sequência gerada de respostas do
// modelo, com transporte e motor simulados: nenhum limite do OrcamentoV2 é ultrapassado; uma ferramenta sem orçamento responde e não executa; o
// plano devolvido é válido e, se alguma verificação passou, é um dos verificados; dois registros seguidos com a mesma impressão digital encerram a
// sessão; só registrar_plano muda o plano; ouvir_previa não aparece com o áudio desligado; e a chave não aparece em nenhum registro.

/// `GeradoresDeSessaoV2` (design, Testing Strategy): roteiros de turnos com chamadas às ferramentas do v2, com argumentos válidos e inválidos, turnos
/// malformados, turnos só de texto e a chave no meio, um orçamento pequeno sorteado, o áudio ligado ou não e, às vezes, um 400 no áudio.
enum GeradoresDeSessaoV2 {
    static let chave = "AIzaChaveGerada-9f8e7d6c5b"

    struct Cenario {
        let turnos: [TurnoDoModelo]
        let orcamento: OrcamentoV2
        let audio: Bool
        let recusarAudio: Bool
        let guardar: Bool
    }

    static var planos: [JSONValor] {
        [BancadaDoV2.base,
         BancadaDeFerramentas.textoDoPlano(PlanosDeLint.mudando(PlanosDeLint.base, secao: 3, "compassos", 12)),
         BancadaDeFerramentas.textoDoPlano(PlanosDeLint.mudando(PlanosDeLint.base, secao: 2, "fx", .textos(["filtro_fechando", "riser", "sirene"]))),
         PlanosDeLint.mudando(PlanosDeLint.base, "swing", 0.12)]
    }
    static let ruins: [JSONValor] = [BancadaDeFerramentas.textoDoPlano(PlanosDeLint.mudando(PlanosDeLint.base, "bpm", 500)), "{\"bpm\": ", 7, .texto("[]")]

    static func chamada(_ g: inout GeradorAleatorio, audio: Bool) -> (String, JSONValor) {
        switch g.inteiro(14) {
        case 0: return ("obter_schema_plano", g.sorte(0.8) ? [:] : ["x": 1])
        case 1: return ("carregar_skill", ["nome": .texto(g.escolher(["tensao-e-drop", "forma-e-fraseado", "grave-808-e-kick", "nada", chave]))])
        case 2: return ("inspecionar_analise", ["aspecto": .texto(g.escolher(["secoes", "harmonia", "confianca", "outro"]))])
        case 3: return ("lint_musical", ["plano_json": g.sorte(0.8) ? g.escolher(planos) : g.escolher(ruins)])
        case 4, 5, 6: return ("registrar_plano", ["plano_json": g.sorte(0.85) ? g.escolher(planos) : g.escolher(ruins)])
        case 7, 8: return ("verificar_plano", g.sorte(0.9) ? [:] : ["plano": 1])
        case 9:
            var args: JSONValor = ["plano_json": g.escolher(planos), "secoes": .texto(g.escolher(["build_1,drop_1", "1", "drop_1,drop_2,build_1", "refrao"]))]
            if audio, g.sorte(0.6) { args = args.comChave("com_audio", true) }
            return ("previa_secoes", args)
        case 10: return ("ouvir_previa", ["id_previa": .texto(g.escolher(["P1", "P2", "P9"])), "compasso_inicial": .inteiro(Int64(1 + g.inteiro(10))),
                                          "compassos": .inteiro(Int64(1 + g.inteiro(9)))])
        case 11: return (g.escolher(["apagar_tudo", "executar", chave]), [:])
        case 12: return ("lint_musical", .texto("plano_json=\(chave)"))
        default: return ("registrar_plano", ["plano_json": BancadaDoV2.base])
        }
    }

    static func cenario(_ g: inout GeradorAleatorio) -> Cenario {
        let audio = g.sorte(0.4)
        var turnos: [TurnoDoModelo] = []
        for n in 1...(1 + g.inteiro(12)) {
            switch g.inteiro(10) {
            case 0: turnos.append(Turnos.malformado(numero: n))
            case 1: turnos.append(Turnos.texto(g.sorte(0.5) ? "Terminei, \(chave)." : "Pronto.", numero: n))
            default:
                let chamadas = (0..<(1 + g.inteiro(4))).map { _ in chamada(&g, audio: audio) }
                turnos.append(Turnos.chamadas(chamadas, texto: g.sorte(0.2) ? "pensando com \(chave)" : "", numero: n))
            }
        }
        let orcamento = OrcamentoV2(chamadasDeModelo: 1 + g.inteiro(8), execucoesDeFerramenta: 1 + g.inteiro(20), skills: g.inteiro(3), previas: g.inteiro(3),
                                    compassosPorPrevia: g.escolher([16, 24, 32]), verificacoes: g.inteiro(3), trechosDeAudio: g.inteiro(3),
                                    segundosPorTrecho: g.escolher([8.0, 15.0]))
        return Cenario(turnos: turnos, orcamento: orcamento, audio: audio, recusarAudio: audio && g.sorte(0.3), guardar: g.sorte(0.3))
    }
}

private final class Coleta: @unchecked Sendable {
    private let trava = NSLock()
    private var linhas: [String] = []
    private var motivos: [String: Int] = [:]
    func anotar(_ s: String) { trava.withLock { linhas.append(s) } }
    func anotarMotivo(_ m: String) { trava.withLock { motivos[m, default: 0] += 1 } }
    var todas: [String] { trava.withLock { linhas } }
    var porMotivo: [String: Int] { trava.withLock { motivos } }
}

@Suite("Loop v2 (Property 32)", .serialized)
struct LoopV2Tests {
    @Test("propriedade: orçamento, recusas, melhor plano, parada sem progresso, só registrar_plano muda o plano, ouvir_previa só com áudio e sem a chave")
    func propriedade32() async throws {
        let analise = try PlanosDeLint.analise()
        let stems: Set<String> = ["vocals", "drums", "bass", "other"]
        let resumo = Coleta()
        await propertyCheck(count: 250, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var g = GeradorAleatorio(semente: semente)
            let c = GeradoresDeSessaoV2.cenario(&g)
            let transporte = TransporteRoteirizado { requisicao, n in
                if c.recusarAudio, requisicao.entradas.contains(where: \.temAudio) {
                    throw ErroGemini.http(status: 400, mensagem: "Invalid value: audio is not supported in function_result.")
                }
                return n < c.turnos.count ? c.turnos[n] : Turnos.texto("Encerrado.", numero: n + 1)
            }
            let motor = MotorSimulado(reprovar: { $0.totalCompassos == 68 })  // o plano com drop de 12 sai com NaN no master
            let linhas = Coleta()
            let planejador = try BancadaDoV2.planejador(transporte, motor: motor, audio: c.audio, orcamento: c.orcamento,
                                                         chave: GeradoresDeSessaoV2.chave, guardar: c.guardar, log: { linhas.anotar($0) })
            let resultado: ResultadoDoPlanejamentoV2
            do {
                resultado = try await BancadaDoV2.planejar(planejador)
            } catch let erro as PlanoInvalido {
                // sem plano registrado: nenhuma requisição além do orçamento e nenhuma chave na mensagem
                #expect(transporte.requisicoes.count <= c.orcamento.chamadasDeModelo)
                #expect(!erro.erros.joined().contains(GeradoresDeSessaoV2.chave))
                resumo.anotarMotivo("sem plano")
                return
            }
            resumo.anotarMotivo(resultado.motivoDaParada.rawValue)
            let limites = c.orcamento.limitado
            // nenhum limite ultrapassado, e o motor só rodou com orçamento
            #expect(resultado.consumo.dentroDosLimites && transporte.requisicoes.count <= limites.chamadasDeModelo)
            #expect(transporte.requisicoes.count == resultado.consumo.chamadasDeModelo)
            #expect(motor.renders.filter { $0.tipo == "previa" }.count == resultado.consumo.previas)
            #expect(motor.renders.filter { $0.tipo == "inteiro" }.count == resultado.consumo.verificacoes)
            let ferramentas = resultado.jsonl.split(separator: "\n").compactMap { try? LeitorJSON.ler(String($0)) }.filter { $0["tipo"] == "ferramenta" }
            #expect(ferramentas.filter { $0["aceita"] == true }.count <= limites.execucoesDeFerramenta)
            #expect(ferramentas.count >= resultado.consumo.execucoesDeFerramenta)
            // o plano devolvido é válido e, se alguma verificação passou, é um dos verificados aprovados
            #expect(validarPlano(resultado.plano, analise: analise, stems: stems).ok)
            let devolvido = try #require(resultado.registros.first { $0.numero == resultado.registro })
            #expect(devolvido.plano == resultado.plano)
            if resultado.registros.contains(where: \.verificadoEAprovado) { #expect(devolvido.verificadoEAprovado) }
            else { #expect(resultado.registro == resultado.registros.count) }
            // parada sem progresso: os dois últimos registros iguais, e só então (o verificado tem precedência)
            let ultimosIguais = resultado.registros.count >= 2
                && resultado.registros[resultado.registros.count - 1].impressaoDigital == resultado.registros[resultado.registros.count - 2].impressaoDigital
            if resultado.motivoDaParada != .verificado { #expect((resultado.motivoDaParada == .semProgresso) == ultimosIguais) }
            // só registrar_plano muda o plano registrado
            var anterior: JSONValor = .nulo
            for linha in ferramentas {
                if linha["nome"] != "registrar_plano" { #expect(linha["plano_registrado"] == anterior) }
                anterior = linha["plano_registrado"] ?? .nulo
            }
            // ouvir_previa só nas declarações com o áudio ligado, e não depois de desligado na sessão
            let requisicoes = transporte.requisicoes
            if !c.audio { #expect(requisicoes.allSatisfy { !$0.ferramentas.map(\.nome).contains("ouvir_previa") && !$0.instrucaoDeSistema.contains("ouvir_previa(") }) }
            if c.audio, resultado.audioDesligado == nil { #expect(requisicoes.allSatisfy { $0.ferramentas.map(\.nome).contains("ouvir_previa") }) }
            if !c.audio { #expect(resultado.consumo.trechosDeAudio == 0 && requisicoes.allSatisfy { !$0.entradas.contains(where: \.temAudio) }) }
            // a chave não aparece no registro, nos vereditos nem no log
            #expect(!resultado.jsonl.contains(GeradoresDeSessaoV2.chave))
            #expect(!resultado.vereditosDeAudio.contains { $0.texto.contains(GeradoresDeSessaoV2.chave) })
            #expect(!linhas.todas.contains { $0.contains(GeradoresDeSessaoV2.chave) })
        }
        print("LOOP V2 P32: motivos de parada \(resumo.porMotivo.sorted { $0.key < $1.key })")
        let motivos = resumo.porMotivo
        for m in ["verificado", "sem_progresso", "sem_chamada", "orcamento_de_modelo", "sem plano"] { #expect((motivos[m] ?? 0) > 0, "\(m) nunca aconteceu") }
    }
}
