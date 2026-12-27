import Foundation

// Tarefa 45.6: o que o Pipeline pede a um planejador v2, seja o Gemini v2 (o loop é do app) ou uma CLI, o Claude Code ou o Codex (o loop é dela, e
// o app supervisiona). As duas sessões usam as mesmas ferramentas, skills e orçamento e devolvem o mesmo `ResultadoDoPlanejamentoV2`.

public protocol PlanejadorAgentico: Sendable {
    /// O rótulo para a tela e o log (`gemini-4-hydrogen [thinking=high] v2`, `claude opus [effort=high]`).
    var rotuloDoModelo: String { get }
    /// O modelo como entra na versão do plano (o id do Gemini; o apelido do Claude; o modelo principal da Meta).
    var idDoModelo: String { get }
    /// O modelo gravado na versão `.revisao` quando o planejador usa um modelo distinto na revisão (ex.: Muse Ember na Meta).
    var idDoModeloDaRevisao: String { get }
    /// A origem da versão do plano.
    var origemDoPlano: OrigemDoPlano { get }
    /// O transporte gravado na versão do plano; `nil` quando não há (o Claude Code e o Codex).
    var transporteGravado: String? { get }
    /// Como o log e a etapa chamam o planejador: "Gemini v2", "Claude Code".
    var nomeParaOUsuario: String { get }

    func planejarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, stems: Set<String>?, flags: Set<FlagDoMotor.ID>,
                    limiares: Limiares) async throws -> ResultadoDoPlanejamentoV2

    func revisarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, planoAtual: JSONValor, relatorio: RelatorioDoVerificador,
                   stems: Set<String>?, flags: Set<FlagDoMotor.ID>, limiares: Limiares, restante: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2
}

public extension PlanejadorAgentico {
    var idDoModeloDaRevisao: String { idDoModelo }
}

extension PlanejadorGeminiV2: PlanejadorAgentico {
    public var idDoModelo: String { modelo.id }
    public var origemDoPlano: OrigemDoPlano { .geminiV2 }
    public var transporteGravado: String? { TipoDeTransporte.interactions.rawValue }
    public var nomeParaOUsuario: String { "Gemini v2" }
}

extension PlanejadorPorCLI: PlanejadorAgentico {
    public var idDoModelo: String { cli.idDoModelo }
    public var origemDoPlano: OrigemDoPlano { cli.origemDoPlano }
    public var transporteGravado: String? { nil }
    public var nomeParaOUsuario: String { cli.nome }
}
