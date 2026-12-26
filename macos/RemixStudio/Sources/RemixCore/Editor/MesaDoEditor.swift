import Foundation

/// Por que a mesa do editor não abre ou não toca, com a frase para a tela.
public enum ErroDaMesa: Error, LocalizedError, Equatable {
    case semStems
    case reprovado([String])
    case longa(Int)
    case semSecoes

    public var errorDescription: String? {
        switch self {
        case .semStems: "Os stems desta música não estão no disco. Rode Etapas ▸ Só analisar e tente de novo."
        case .reprovado(let erros):
            erros.count == 1 ? "O plano não passou na validação: \(erros[0])" : "O plano tem \(erros.count) erros. O primeiro: \(erros.first ?? "")"
        case .longa(let compassos): "A prévia vai até \(MesaDoEditor.compassosPorPrevia) compassos, e estas seções somam \(compassos)."
        case .semSecoes: "Escolha uma seção para ouvir."
        }
    }
}

/// Uma prévia para escutar: algumas seções do plano renderizadas em sequência, com o master e cada bus à parte, para o mudo e o solo.
public struct PreviaDoEditor: Sendable {
    /// As seções (a posição no plano), na ordem em que tocam.
    public let secoes: [Int]
    public let master: AudioNativo
    public let buses: [String: AudioNativo]
    /// Os marcos da prévia, que começa em 0 s, e o BPM do plano que ela tocou.
    public let marcos: [MarcoDoRemix]
    public let bpm: Double
    /// O texto do plano que ela tocou: a tela compara os volumes dele com os do plano editado.
    public let texto: String

    public var compassos: Int { marcos.reduce(0) { $0 + $1.compassos } }
}

/// A mesa do editor: a música de um projeto já analisado (stems, análise, detalhes, letra e catálogo de sons) carregada uma vez, para tocar prévias
/// de seções e dar as ferramentas ao chat. Não grava versão nem pasta de render. Ocupa a memória dos stems: quem abre fecha soltando a referência.
public actor MesaDoEditor {
    /// O mesmo teto da prévia dos planejadores.
    public static let compassosPorPrevia = OrcamentoV2.compassosPorPreviaMaximo

    public nonisolated let projeto: Projeto.ID
    nonisolated let ferramentas: FerramentasV2
    nonisolated let contexto: ContextoDaSessaoV2
    private let motor: MotorDasFerramentasNativo

    init(projeto: Projeto.ID, ferramentas: FerramentasV2, contexto: ContextoDaSessaoV2, motor: MotorDasFerramentasNativo) {
        self.projeto = projeto
        self.ferramentas = ferramentas
        self.contexto = contexto
        self.motor = motor
    }

    /// As primeiras seções de `secoes` que cabem numa prévia, para ouvir uma proposta que mexe na música toda.
    public nonisolated static func queCabem(_ secoes: [Int], em documento: DocumentoDoPlano) -> [Int] {
        var livres = compassosPorPrevia
        return secoes.filter { indice in
            guard let secao = documento.secoes.first(where: { $0.indice == indice }), secao.compassos <= livres else { return false }
            livres -= secao.compassos
            return true
        }
    }

    /// Renderiza as seções pedidas do plano de `texto`. O nível automático do master sai só delas, então o volume pode diferir um pouco do remix.
    public func previa(_ texto: String, secoes: [Int]) async throws -> PreviaDoEditor {
        let pedidas = Array(Set(secoes)).sorted()
        guard !pedidas.isEmpty else { throw ErroDaMesa.semSecoes }
        let dados: JSONValor
        switch EditorDoPlano.verificar(texto, analise: contexto.analise, stems: contexto.stems, flags: contexto.flags, sons: contexto.contextoDeValidacaoDeSons) {
        case .jsonInvalido(let mensagem, _, _): throw ErroDaMesa.reprovado([mensagem])
        case .reprovado(let erros): throw ErroDaMesa.reprovado(erros)
        case .aprovado(let plano, _): dados = plano
        }
        let plano = try Plano(json: dados).filtrarSecoes(pedidas.map { String($0 + 1) }.joined(separator: ","))
        guard plano.totalCompassos <= Self.compassosPorPrevia else { throw ErroDaMesa.longa(plano.totalCompassos) }
        let render = try await motor.escutar(plano)
        return PreviaDoEditor(secoes: pedidas, master: render.master, buses: render.buses, marcos: render.marcos, bpm: plano.bpm, texto: texto)
    }
}

extension MotorDasFerramentasNativo {
    /// O render para o ouvido: o master e todos os buses, sem métricas. Não guarda nada.
    func escutar(_ plano: Plano) async throws -> ResultadoDoRender {
        var opcoes = opcoes
        opcoes.buses = Pipeline.buses
        opcoes.metricas = false
        opcoes.metricasV2 = false
        return try await motor.renderizar(analise: analise, plano: plano, stems: try stemsComSons(plano), opcoes: opcoes)
    }
}

extension Pipeline {
    /// Abre a mesa de um projeto. Só lê stems que já estão no disco e nunca separa a música: sem eles, lança `ErroDaMesa.semStems`. A letra só
    /// entra se `comLetra` (já transcrita), para a mesa não esperar uma transcrição.
    public func abrirMesaDoEditor(projeto id: Projeto.ID, opcoes pedidas: OpcoesDoJob, comLetra: Bool,
                                  aoInformar: @escaping @Sendable (String) -> Void = { _ in }) async throws -> MesaDoEditor {
        let (fluxo, eventos) = AsyncStream<EventoDoJob>.makeStream()
        let leitura = Task { for await e in fluxo { if case .etapa(let texto, _) = e { aoInformar(texto) } } }
        defer {
            eventos.finish()
            leitura.cancel()
        }
        var opcoes = pedidas
        opcoes.separarDeNovo = false
        opcoes.recalcularAnalise = false
        opcoes.letraParaOPlanejador = comLetra
        let projeto = try await repositorio.carregar(id)
        let contexto = try await contextoDoJob(.analisar, id: id, projeto: projeto, opcoes: opcoes, eventos: eventos)
        let achados = opcoes.separador == .stemsProntos ? nil
            : caches.buscarStems(chave: contexto.chaveDaMusica, pastaDoProjeto: contexto.pastaDoProjeto, separador: opcoes.separador)
        if opcoes.separador != .stemsProntos {
            // conferidos antes de `stemsDoJob`, que separaria a música de novo diante de um stem ilegível
            guard let achados, await stemsIntegros(achados) else { throw ErroDaMesa.semStems }
        }
        let stems = try await stemsDoJob(contexto)
        let analise = try await analisar(contexto, stems: stems)
        let sons = try await carregarSessaoDeSons(preferencia: opcoes.timbres, trava: nil, flagAtiva: opcoes.flags.contains(LimitesDoPlano.flagDosSons),
                                                  exibirLog: false, eventos: eventos)
        let preparo = try await prepararFerramentasV2(analise: analise, musica: contexto.musica, stems: stems, opcoes: opcoes, audioExperimental: false,
                                                      projetoID: id, idiomaDaLetra: projeto.opcoes.idiomaDaLetra, sessaoDeSons: sons,
                                                      leitor: contexto.leitor, eventos)
        let sessao = preparo.ferramentas.contextoDaSessao(analise: analise, detalhes: preparo.detalhes, stems: stems.disponiveis, flags: opcoes.flags,
                                                          limiares: preparo.limiares)
        guard let motor = preparo.ferramentas.motor as? MotorDasFerramentasNativo else { throw ErroDoMotor.interno("A mesa do editor ficou sem o motor.") }
        return MesaDoEditor(projeto: id, ferramentas: preparo.ferramentas, contexto: sessao, motor: motor)
    }
}
