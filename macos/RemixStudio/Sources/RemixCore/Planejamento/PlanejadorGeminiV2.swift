import Foundation

// Tarefa 40.2 (Componente 11, Algoritmo 8, Função 13, Requisitos 40.1 a 40.6 e 43.4): o planejador Gemini v2, com as skills e as ferramentas do
// v2, um orçamento por sessão e o critério de parada na ordem do Componente 11 (o laço é a `SessaoAgenticaV2`, comum com a Meta). Usa o mesmo
// transporte do clássico (Interactions API por padrão, `store=false` por padrão) e o mesmo `HistoricoDaSessao`. O clássico não muda: é a linha
// de base do A/B.

public struct PlanejadorGeminiV2: Sendable {
    public typealias RegistradorDeLog = @Sendable (String) -> Void
    public typealias ObservadorDeProgresso = @Sendable (Double) -> Void

    public let modelo: ModeloGemini
    public let nivel: NivelDeRaciocinio?
    public let transporte: any TransporteGemini
    public let cofre: any CofreDeChaves
    public let guardarNoServidor: Bool
    public let orcamento: OrcamentoV2
    public let ferramentas: FerramentasV2
    public let construtorDeInstrucoes: ConstrutorDeInstrucoes
    public let juiz: (any JuizDeResposta)?
    public let maxRejeicoesDoJuiz: Int
    private let aoRegistrarLog: RegistradorDeLog?
    private let aoProgredir: ObservadorDeProgresso?

    /// Valida o modelo e o nível antes de qualquer requisição, como o clássico. `nil` usa o `gemini-4-hydrogen` e o nível padrão dele.
    public init(modelo: String? = nil, nivel: NivelDeRaciocinio? = nil, transporte: any TransporteGemini = TransporteInteractions(),
                cofre: any CofreDeChaves = CofreDeChavesKeychain(), guardarNoServidor: Bool = false, orcamento: OrcamentoV2 = .padrao,
                ferramentas: FerramentasV2, construtorDeInstrucoes: ConstrutorDeInstrucoes = ConstrutorDeInstrucoes(),
                juiz: (any JuizDeResposta)? = nil, maxRejeicoesDoJuiz: Int = 1,
                aoRegistrarLog: RegistradorDeLog? = nil, aoProgredir: ObservadorDeProgresso? = nil) throws {
        let resolvido = try CatalogoGemini.resolver(modelo)
        self.modelo = resolvido
        self.nivel = try CatalogoGemini.nivelParaEnviar(solicitado: nivel, para: resolvido)
        self.transporte = transporte
        self.cofre = cofre
        self.guardarNoServidor = guardarNoServidor
        self.orcamento = orcamento.limitado
        self.ferramentas = ferramentas
        self.construtorDeInstrucoes = construtorDeInstrucoes
        self.juiz = juiz
        self.maxRejeicoesDoJuiz = max(0, maxRejeicoesDoJuiz)
        self.aoRegistrarLog = aoRegistrarLog
        self.aoProgredir = aoProgredir
    }

    public var rotuloDoModelo: String {
        if let nivel { return "\(modelo.id) [thinking=\(nivel.rawValue)] v2" }
        return "\(modelo.id) v2"
    }

    /// Função 13: planeja com as skills e as ferramentas. Devolve um plano válido e o registro, ou lança `PlanoInvalido`, `ErroGemini` ou
    /// `CancellationError`.
    public func planejarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, stems: Set<String>?, flags: Set<FlagDoMotor.ID>,
                           limiares: Limiares) async throws -> ResultadoDoPlanejamentoV2 {
        try await sessao.planejar(conversa(), chave: try cofre.chaveGemini(), analise: analise, detalhes: detalhes, pedido: pedido, stems: stems,
                                  flags: flags, limiares: limiares, orcamento: orcamento)
    }

    /// A revisão com o relatório do verificador, numa sessão nova com o orçamento que sobrou (`restante`).
    public func revisarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, planoAtual: JSONValor, relatorio: RelatorioDoVerificador,
                          stems: Set<String>?, flags: Set<FlagDoMotor.ID>, limiares: Limiares, restante: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2 {
        try await sessao.revisar(conversa(), chave: try cofre.chaveGemini(), analise: analise, detalhes: detalhes, pedido: pedido, planoAtual: planoAtual,
                                 relatorio: relatorio, stems: stems, flags: flags, limiares: limiares, restante: restante)
    }

    private var sessao: SessaoAgenticaV2 {
        SessaoAgenticaV2(ferramentas: ferramentas, construtorDeInstrucoes: construtorDeInstrucoes, juiz: juiz, maxRejeicoesDoJuiz: maxRejeicoesDoJuiz,
                         aoRegistrarLog: aoRegistrarLog, aoProgredir: aoProgredir)
    }

    private func conversa() -> ConversaGeminiV2 {
        ConversaGeminiV2(transporte: transporte, modelo: modelo.id, nivel: nivel, historico: HistoricoDaSessao(guardarNoServidor: guardarNoServidor))
    }
}

/// A conversa do Gemini v2 pela Interactions API: o `HistoricoDaSessao` (com `store=false`, o histórico inteiro; com `store=true`, só as entradas
/// novas e o id anterior) e o áudio experimental de `ouvir_previa`.
struct ConversaGeminiV2: ConversaV2 {
    typealias Provedor = ProvedorGemini

    let transporte: any TransporteGemini
    let modelo: String
    let nivel: NivelDeRaciocinio?
    var historico: HistoricoDaSessao
    let aceitaAudio = true

    var idsDasInteracoes: [String] { historico.idsDasInteracoes }

    var rotulos: RotulosDaSessaoV2 {
        RotulosDaSessaoV2(
            prefixo: "Gemini v2",
            chamada: "\(modelo)\(nivel.map { " [thinking=\($0.rawValue)]" } ?? "") (\(historico.guardarNoServidor ? "store=true" : "store=false"))",
            provedor: "gemini", camposDoModelo: [], camposDoJuiz: [],
            semPlano: "O Gemini encerrou sem registrar um plano válido via registrar_plano.")
    }

    mutating func anexarUsuario(_ texto: String) {
        historico.anexarEntrada(.entradaDoUsuario(texto: texto))
    }

    mutating func anexarResultado(de chamada: ChamadaDeFuncao, _ resultado: ResultadoDeFerramenta) {
        historico.anexarEntrada(.resultadoDeFuncao(id: chamada.id, nome: chamada.nome, texto: resultado.texto, audio: resultado.audio))
    }

    mutating func registrarTurno(_ turno: TurnoDoModelo) {
        historico.registrarTurno(turno)
    }

    func enviar(instrucao: String, ferramentas: [DeclaracaoDeFerramenta], chave: String) async throws -> TurnoDoModelo {
        let requisicao = RequisicaoAoModelo(
            modelo: modelo, instrucaoDeSistema: instrucao, ferramentas: ferramentas, nivel: nivel,
            entradas: historico.entradasParaEnviar(), guardarNoServidor: historico.guardarNoServidor,
            interacaoAnterior: historico.interacaoAnteriorParaEnviar)
        return try await transporte.enviar(requisicao, chave: chave)
    }

    /// Error Scenario 19: um 400 que cita o áudio, com áudio no que foi enviado, tira os blocos de áudio do histórico.
    mutating func retirarAudioRecusado(_ erro: ErroGemini) -> String? {
        guard case .http(400, let mensagem) = erro, historico.entradasParaEnviar().contains(where: \.temAudio), Self.citaAudio(mensagem) else {
            return nil
        }
        historico.removerAudio()
        return mensagem
    }

    /// O 400 fala do bloco de áudio (Error Scenario 19).
    static func citaAudio(_ mensagem: String) -> Bool {
        let m = mensagem.lowercased()
        return m.contains("audio") || m.contains("áudio") || m.contains("inline_data") || m.contains("mime")
    }
}
