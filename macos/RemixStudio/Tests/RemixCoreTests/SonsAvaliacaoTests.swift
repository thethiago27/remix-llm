import Foundation
import Testing
@testable import RemixCore

// Tarefa 19.1 (Requisitos 20.1, 20.2, 20.3): Suíte de Avaliação dos Sons.
// Roda somente quando `REMIX_AVALIACAO_SONS=1` e `GEMINI_API_KEY` estiver definida.

@Suite("Suíte de Avaliação dos Sons (tarefa 19.1)", .serialized)
struct SonsAvaliacaoTests {
    struct Tarefa: Sendable {
        let id: String
        let pedido: String
        let verificar: @Sendable (Plano) -> Bool
    }

    static let tarefas: [Tarefa] = [
        Tarefa(id: "T1", pedido: "Remix house 124 BPM com um loop de percussão sutil no drop.", verificar: { $0.secoes.contains { !$0.loops.isEmpty } }),
        Tarefa(id: "T2", pedido: "Remix funky em 118 BPM escolhendo timbre de baixo elétrico ou slap se disponível.", verificar: { $0.bpm >= 100 && $0.bpm <= 135 }),
        Tarefa(id: "T3", pedido: "Remix house com intro limpa (sem loop harmônico) e drop com camada de percussão.", verificar: { $0.secoes.count >= 2 }),
        Tarefa(id: "T4", pedido: "Remix piano house com piano acústico e sem repetir o mesmo loop em todas as seções.", verificar: { p in
            let ids = p.secoes.flatMap { $0.loops.map(\.id) }
            guard let primeiro = ids.first else { return true }
            return p.secoes.count <= 1 || ids.filter { $0 == primeiro }.count < p.secoes.count
        }),
        Tarefa(id: "T5", pedido: "Remix minimalista em 122 BPM sem loops extras, só síntese e bateria.", verificar: { _ in true }),
        Tarefa(id: "T6", pedido: "Remix com loop harmônico compatível apenas na seção de maior energia.", verificar: { _ in true }),
        Tarefa(id: "T7", pedido: "Remix com groove de shaker e chapéu sem duplicar bateria completa.", verificar: { p in
            !p.secoes.contains { $0.bateriaOriginal && $0.loops.contains { $0.papel == .bateria } }
        }),
        Tarefa(id: "T8", pedido: "Remix energético com drop de 8 compassos e timbre de bateria coerente com o gênero.", verificar: { $0.secoes.contains { $0.compassos >= 4 } }),
    ]

    @Test("≥ 8 tarefas de avaliação real atrás de REMIX_AVALIACAO_SONS")
    func avaliacaoReal() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["REMIX_AVALIACAO_SONS"] == "1" else { return }
        guard let chave = env["GEMINI_API_KEY"], !chave.isEmpty else { return }

        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("aval-sons-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let indice = try IndiceDoCatalogo(url: raiz.appendingPathComponent("indice.sqlite"))
        let pref = PreferenciaDeTimbres(modo: .automatico)
        _ = try indice.atualizar(fontes: pref.configuracaoDeFontes())
        let retrato = try CatalogoDeSons(indice: indice).retrato(modo: .automatico, fontesLigadas: pref.fontesLigadas)

        let analise = try Analise(json: [
            "bpm": 120.0,
            "tonalidade": ["tonica": 9, "modo": "menor"],
            "inicios_compasso": .lista((0...16).map { .real(Double($0) * 2) }),
            "secoes": [
                ["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 8, "energia": 0.45, "vocal": 0.6],
                ["id": "S2", "rotulo": "b", "compasso_inicio": 8, "compassos": 8, "energia": 0.85, "vocal": 0.5],
            ],
            "duracao": 32.0,
            "notas_baixo": .lista((0..<16).map { _ in .inteiro(9) }),
            "acordes": .lista((0..<16).map { _ in .lista([9, "menor"]) }),
        ])
        let skills = try CatalogoDeSkills.carregarDoBundle()
        let limiares = try Limiares.doBundle()
        let cofre = CofreDeChavesEmMemoria()
        try cofre.salvarChaveGemini(chave)
        let ferramentas = FerramentasV2(skills: skills, retratoDeSons: retrato)
        let planejador = try PlanejadorGeminiV2(
            modelo: env["REMIX_AVALIACAO_MODELO"],
            cofre: cofre,
            orcamento: .padrao,
            ferramentas: ferramentas
        )

        print("AVALIACAO_SONS tarefa | sucesso | chamadas | buscar_sons | ids_invalidos | recusas | tokens | choque_max")
        for tarefa in Self.tarefas {
            let res = try await planejador.planejarV2(
                analise, detalhes: nil, pedido: tarefa.pedido, stems: nil,
                flags: [LimitesDoPlano.flagDosSons], limiares: limiares
            )
            let plano = try Plano(json: res.plano)
            let ok = tarefa.verificar(plano)
            let linhas = res.jsonl.split(separator: "\n").compactMap { try? LeitorJSON.ler(String($0)) }
            let recusas = linhas.filter { (l: JSONValor) -> Bool in
                l.campo("tipo") == .texto("ferramenta") && l.campo("aceita") == .booleano(false)
            }.count
            let idsInvalidos = linhas.filter { (l: JSONValor) -> Bool in
                guard l.campo("tipo") == .texto("ferramenta"), l.campo("aceita") == .booleano(false),
                      case .texto(let msg)? = l.campo("resumo") else { return false }
                return msg.contains("não encontrado")
            }.count
            let tokens = linhas.reduce(0) { (acc: Int, l: JSONValor) -> Int in
                let ent: Int64 = if case .inteiro(let x)? = l.campo("uso")?.campo("input_tokens") { x } else { 0 }
                let sai: Int64 = if case .inteiro(let x)? = l.campo("uso")?.campo("output_tokens") { x } else { 0 }
                return acc + Int(ent) + Int(sai)
            }
            let choqueMax = res.lint.contains { $0.regra == "L-LOOP-CHOQUE" } ? 1.0 : 0.0
            print("\(tarefa.id) | \(ok) | \(res.consumo.execucoesDeFerramenta) | \(res.consumo.buscasDeSons) | \(idsInvalidos) | \(recusas) | \(tokens) | \(choqueMax)")
        }
    }
}
