import Foundation

// Planejador agêntico da Meta Model API (Muse Wonder + Muse Ember) sobre a Responses API em modo stateless com replay
// criptografado de raciocínio (`store: false`, `include: ["reasoning.encrypted_content"]`).
// Reusa a mesma infraestrutura v2 de skills, ferramentas locais, RAG on-device, letra alinhada, orçamento e juiz anti-alucinação: o laço é a
// `SessaoAgenticaV2`, comum com o Gemini v2, e aqui fica só a `ConversaMetaV2` (o histórico stateless e o envio pela Responses API).

/// Histórico stateless no formato da Meta Responses API (`input`), preservando itens `reasoning` (criptografados),
/// `message` (incluindo `phase: "commentary"`) e `function_call` / `function_call_output`.
public struct HistoricoMeta: Sendable, Equatable {
    public private(set) var entradas: [JSONValor] = []

    public init() {}

    /// Anexa uma mensagem do usuário garantindo a invariante da Responses API:
    /// um item `reasoning` nunca pode preceder diretamente uma mensagem `user` sem uma `message` ou `function_call` intermediária.
    public mutating func anexarUsuario(_ texto: String) {
        while let ultimo = entradas.last, Self.ehItemDeRaciocinio(ultimo) {
            entradas.removeLast()
        }
        entradas.append(.entradaUsuarioMeta(texto: texto))
    }

    public mutating func anexarResultadoDeFuncao(callId: String, texto: String) {
        entradas.append(.resultadoFuncaoMeta(callId: callId, texto: texto))
    }

    public mutating func registrarTurno(_ turno: TurnoDoModelo) {
        entradas.append(contentsOf: turno.passosBrutos)
    }

    private static func ehItemDeRaciocinio(_ item: JSONValor) -> Bool {
        guard case .objeto(let obj) = item, case .texto(let tipo) = obj["type"] else { return false }
        return tipo == "reasoning"
    }
}

public struct PlanejadorMeta: PlanejadorAgentico {
    public typealias RegistradorDeLog = @Sendable (String) -> Void
    public typealias ObservadorDeProgresso = @Sendable (Double) -> Void

    public static let provedor = "meta"
    public static let transporteNome = "responses"

    public let modeloPrincipal: ModeloMeta
    public let esforcoPrincipal: EsforcoMeta?
    public let modeloRevisao: ModeloMeta
    public let esforcoRevisao: EsforcoMeta?
    public let transporte: any TransporteMeta
    public let cofre: any CofreDeChavesMeta
    public let orcamento: OrcamentoV2
    public let ferramentas: FerramentasV2
    public let construtorDeInstrucoes: ConstrutorDeInstrucoes
    public let juiz: (any JuizDeResposta)?
    public let maxRejeicoesDoJuiz: Int
    private let aoRegistrarLog: RegistradorDeLog?
    private let aoProgredir: ObservadorDeProgresso?

    /// Valida ambos os modelos (principal e revisão) e seus esforços antes de qualquer requisição.
    /// Por padrão: `muse-wonder-1.0` no planejamento principal e `muse-ember-1.1` na revisão pós-verificador.
    public init(
        modeloPrincipal: String? = nil,
        esforcoPrincipal: EsforcoMeta? = .high,
        modeloRevisao: String? = nil,
        esforcoRevisao: EsforcoMeta? = .high,
        transporte: any TransporteMeta = TransporteMetaResponses(),
        cofre: any CofreDeChavesMeta = CofreDeChavesMetaKeychain(),
        orcamento: OrcamentoV2 = .padrao,
        ferramentas: FerramentasV2,
        construtorDeInstrucoes: ConstrutorDeInstrucoes = ConstrutorDeInstrucoes(),
        juiz: (any JuizDeResposta)? = nil,
        maxRejeicoesDoJuiz: Int = 1,
        aoRegistrarLog: RegistradorDeLog? = nil,
        aoProgredir: ObservadorDeProgresso? = nil
    ) throws {
        let principal = try CatalogoMeta.resolver(modeloPrincipal, padrao: CatalogoMeta.modeloPadraoPrincipal)
        let revisao = try CatalogoMeta.resolver(modeloRevisao, padrao: CatalogoMeta.modeloPadraoRevisao)
        self.modeloPrincipal = principal
        self.esforcoPrincipal = try CatalogoMeta.esforcoParaEnviar(solicitado: esforcoPrincipal, para: principal)
        self.modeloRevisao = revisao
        self.esforcoRevisao = try CatalogoMeta.esforcoParaEnviar(solicitado: esforcoRevisao, para: revisao)
        self.transporte = transporte
        self.cofre = cofre
        self.orcamento = orcamento.limitado
        self.ferramentas = ferramentas
        self.construtorDeInstrucoes = construtorDeInstrucoes
        self.juiz = juiz
        self.maxRejeicoesDoJuiz = max(0, maxRejeicoesDoJuiz)
        self.aoRegistrarLog = aoRegistrarLog
        self.aoProgredir = aoProgredir
    }

    // MARK: - PlanejadorAgentico

    public var rotuloDoModelo: String {
        let base = esforcoPrincipal.map { "\(modeloPrincipal.id) [effort=\($0.rawValue)]" } ?? modeloPrincipal.id
        if modeloRevisao.id != modeloPrincipal.id {
            return "\(base) · rev: \(modeloRevisao.id)"
        }
        return base
    }

    public var idDoModelo: String { modeloPrincipal.id }
    public var idDoModeloDaRevisao: String { modeloRevisao.id }
    public var origemDoPlano: OrigemDoPlano { .meta }
    public var transporteGravado: String? { Self.transporteNome }
    public var nomeParaOUsuario: String { "Meta" }

    /// Planejamento principal usando `modeloPrincipal` (padrão: `muse-wonder-1.0`).
    public func planejarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, stems: Set<String>?, flags: Set<FlagDoMotor.ID>,
                           limiares: Limiares) async throws -> ResultadoDoPlanejamentoV2 {
        try await sessao.planejar(conversa(modelo: modeloPrincipal, esforco: esforcoPrincipal, papel: "planejamento"), chave: try cofre.chaveMeta(),
                                  analise: analise, detalhes: detalhes, pedido: pedido, stems: stems, flags: flags, limiares: limiares, orcamento: orcamento)
    }

    /// Revisão pós-verificador usando `modeloRevisao` (padrão: `muse-ember-1.1`) com o orçamento restante.
    public func revisarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, planoAtual: JSONValor, relatorio: RelatorioDoVerificador,
                          stems: Set<String>?, flags: Set<FlagDoMotor.ID>, limiares: Limiares, restante: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2 {
        try await sessao.revisar(conversa(modelo: modeloRevisao, esforco: esforcoRevisao, papel: "revisão"), chave: try cofre.chaveMeta(),
                                 analise: analise, detalhes: detalhes, pedido: pedido, planoAtual: planoAtual, relatorio: relatorio, stems: stems, flags: flags,
                                 limiares: limiares, restante: restante)
    }

    private var sessao: SessaoAgenticaV2 {
        SessaoAgenticaV2(ferramentas: ferramentas, construtorDeInstrucoes: construtorDeInstrucoes, juiz: juiz, maxRejeicoesDoJuiz: maxRejeicoesDoJuiz,
                         aoRegistrarLog: aoRegistrarLog, aoProgredir: aoProgredir)
    }

    private func conversa(modelo: ModeloMeta, esforco: EsforcoMeta?, papel: String) -> ConversaMetaV2 {
        ConversaMetaV2(transporte: transporte, modelo: modelo.id, esforco: esforco, papel: papel)
    }
}

/// A conversa da Meta pela Responses API em modo stateless: o `HistoricoMeta` inteiro vai em cada requisição, sem áudio e sem ids guardados.
struct ConversaMetaV2: ConversaV2 {
    typealias Provedor = ProvedorMeta

    let transporte: any TransporteMeta
    let modelo: String
    let esforco: EsforcoMeta?
    /// "planejamento" ou "revisão", no log.
    let papel: String
    var historico = HistoricoMeta()

    var rotulos: RotulosDaSessaoV2 {
        RotulosDaSessaoV2(
            prefixo: "Meta (\(papel))",
            chamada: "\(modelo)\(esforco.map { " [effort=\($0.rawValue)]" } ?? "") (store=false)",
            provedor: PlanejadorMeta.provedor,
            camposDoModelo: [("provedor", .texto(PlanejadorMeta.provedor)), ("modelo", .texto(modelo))],
            camposDoJuiz: [("provedor", .texto(PlanejadorMeta.provedor))],
            semPlano: "O modelo Meta (\(modelo)) encerrou sem registrar um plano válido via registrar_plano.")
    }

    mutating func anexarUsuario(_ texto: String) {
        historico.anexarUsuario(texto)
    }

    mutating func anexarResultado(de chamada: ChamadaDeFuncao, _ resultado: ResultadoDeFerramenta) {
        historico.anexarResultadoDeFuncao(callId: chamada.id, texto: resultado.texto)
    }

    mutating func registrarTurno(_ turno: TurnoDoModelo) {
        historico.registrarTurno(turno)
    }

    func enviar(instrucao: String, ferramentas: [DeclaracaoDeFerramenta], chave: String) async throws -> TurnoDoModelo {
        try await transporte.enviar(RequisicaoMeta(modelo: modelo, instrucaoDeSistema: instrucao, ferramentas: ferramentas, esforco: esforco,
                                                   entradas: historico.entradas), chave: chave)
    }
}
