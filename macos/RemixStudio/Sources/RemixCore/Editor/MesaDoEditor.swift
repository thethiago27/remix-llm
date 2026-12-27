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
    nonisolated let motor: MotorDasFerramentasNativo
    private var preparoDosSons: PreparoDosSons?
    private var sonsPreparados: [ChaveDoSom: SomPreparado] = [:]
    private var preparoDosMusicos: PreparoDosSons?
    private var musicosPreparados: [ChaveDoSom: SomDaEscuta] = [:]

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
        let plano = try aprovado(texto).filtrarSecoes(pedidas.map { String($0 + 1) }.joined(separator: ","))
        guard plano.totalCompassos <= Self.compassosPorPrevia else { throw ErroDaMesa.longa(plano.totalCompassos) }
        let render = try await motor.escutar(plano)
        return PreviaDoEditor(secoes: pedidas, master: render.master, buses: render.buses, marcos: render.marcos, bpm: plano.bpm, texto: texto)
    }

    private func aprovado(_ texto: String) throws -> Plano {
        switch EditorDoPlano.verificar(texto, analise: contexto.analise, stems: contexto.stems, flags: contexto.flags, sons: contexto.contextoDeValidacaoDeSons) {
        case .jsonInvalido(let mensagem, _, _): throw ErroDaMesa.reprovado([mensagem])
        case .reprovado(let erros): throw ErroDaMesa.reprovado(erros)
        case .aprovado(let plano, _): return try Plano(json: plano)
        }
    }

    // MARK: Escuta ao vivo

    /// Os loops, as batidas e os músicos do plano, prontos para tocar. Cada loop é preparado uma vez por andamento, tom e papel.
    public func sonsDaEscuta(_ texto: String) async throws -> [ChaveDoSom: SomDaEscuta] {
        let plano = try aprovado(texto)
        let tabela = Dictionary(try await motor.stemsComLoops(plano).loops.map { ($0.id, $0) }) { a, _ in a }
        let reverb: JSONValor? = if case .objeto(let raiz)? = try? LeitorJSON.ler(texto) { raiz["reverb"] } else { nil }
        let preparo = PreparoDosSons(bpm: plano.bpm, funk: plano.kit == .funk, flags: motor.opcoes.flags, reverb: reverb)
        if preparo != preparoDosSons {
            preparoDosSons = preparo
            sonsPreparados = [:]
        }
        var pedidos: [ChaveDoSom: LoopDoCatalogoDoRender] = [:]
        for secao in plano.secoes {
            for chave in secao.loops.map({ ChaveDoSom(id: $0.id, papel: $0.papel) }) + secao.batidas.map({ ChaveDoSom(id: $0.id, papel: nil) }) {
                guard var som = tabela[chave.id] else { continue }
                som.papel = chave.papel ?? som.papel
                pedidos[chave] = som
            }
        }
        let faltam = pedidos.filter { sonsPreparados[$0.key]?.semitons != $0.value.semitons || sonsPreparados[$0.key]?.ganho != $0.value.ganho }
        let novos: [ChaveDoSom: SomPreparado] = try await withThrowingTaskGroup(of: (ChaveDoSom, SomPreparado)?.self) { grupo in
            for (chave, pedido) in faltam {
                grupo.addTask {
                    guard let audio = try await MotorNativo.prepararSom(pedido, preparo) else { return nil }
                    let som = SomDaEscuta(audio: audio, compassos: pedido.compassos, bus: SomDaEscuta.bus(pedido.papel), rms: NivelDaEscuta.rmsDoQueSoa(audio))
                    return (chave, SomPreparado(som: som, semitons: pedido.semitons, ganho: pedido.ganho))
                }
            }
            return try await grupo.reduce(into: [ChaveDoSom: SomPreparado]()) { if let (chave, som) = $1 { $0[chave] = som } }
        }
        // outra chamada pode ter trocado o andamento durante a espera
        if preparo == preparoDosSons { sonsPreparados.merge(novos) { _, novo in novo } }
        return pedidos.reduce(into: try await musicosDaEscuta(texto, plano, preparo)) { saida, pedido in
            saida[pedido.key] = (novos[pedido.key] ?? sonsPreparados[pedido.key])?.som
        }
    }

    /// A parte de cada músico do plano, com o tratamento do bus dela. Só as do plano de agora ficam guardadas: uma seção inteira pesa, e a sessão de
    /// instrumentos já guarda o som seco das últimas.
    private func musicosDaEscuta(_ texto: String, _ plano: Plano, _ preparo: PreparoDosSons) async throws -> [ChaveDoSom: SomDaEscuta] {
        guard let instrumentos = motor.instrumentos, plano.temInstrumentos else {
            musicosPreparados = [:]
            return [:]
        }
        var preparo = preparo
        preparo.parte = true
        if preparo != preparoDosMusicos {
            preparoDosMusicos = preparo
            musicosPreparados = [:]
        }
        let documento = DocumentoDoPlano(texto: texto), raiz = ChaveDaEscuta.raiz(documento.json)
        let geracao = instrumentos.preparo(plano)
        var lugares: [(chave: ChaveDoSom, ultimo: ChaveDoSom)] = [], faltam: [(ChaveDoSom, ParteGerada)] = []
        for (i, secao) in plano.secoes.enumerated() {
            guard let noDocumento = documento.secoes.first(where: { $0.indice == i }) else { continue }
            for musico in secao.instrumentos {
                let chave = ChaveDoSom.musico(musico, na: noDocumento.objeto, raiz: raiz)
                lugares.append((chave, .ultimo(musico.tipo, secao: i, compassos: secao.compassos)))
                guard musicosPreparados[chave] == nil, !faltam.contains(where: { $0.0 == chave }), let parte = geracao.parte(musico, naSecao: i),
                      !parte.notas.isEmpty else { continue }
                faltam.append((chave, parte))
            }
        }
        let tocadas = try await instrumentos.tocar(faltam.map(\.1), bpm: plano.bpm)
        let novos = try await withThrowingTaskGroup(of: (ChaveDoSom, SomDaEscuta)?.self) { grupo in
            for ((chave, _), parte) in zip(faltam, tocadas) {
                let papel = SomDaEscuta.papel(parte.tipo), seco = LoopDoCatalogoDoRender(id: "musico", audio: parte.audio, compassos: 0, semitons: 0, ganho: 1, papel: papel)
                grupo.addTask { [preparo] in
                    guard let audio = try await MotorNativo.prepararSom(seco, preparo) else { return nil }
                    return (chave, SomDaEscuta(audio: audio, compassos: 0, bus: SomDaEscuta.bus(papel), rms: NivelDaEscuta.rmsDoQueSoa(audio)))
                }
            }
            return try await grupo.reduce(into: [ChaveDoSom: SomDaEscuta]()) { if let (chave, som) = $1 { $0[chave] = som } }
        }
        let todos = musicosPreparados.merging(novos) { _, novo in novo }.filter { par in lugares.contains { $0.chave == par.key } }
        if preparo == preparoDosMusicos { musicosPreparados = todos }
        return lugares.reduce(into: todos) { saida, lugar in saida[lugar.ultimo] = todos[lugar.chave] }
    }

    /// Renderiza as camadas de uma seção sozinha: chega em menos de um segundo, antes do render completo.
    public func camadasDaEscuta(_ texto: String, secao: Int) async throws -> CamadasDaEscuta {
        let plano = try aprovado(texto).filtrarSecoes(String(secao + 1))
        let render = try await motor.escutar(plano, buses: Array(CamadasDaEscuta.canais.values))
        return CamadasDaEscuta(documento: DocumentoDoPlano(texto: texto), indices: [secao], bpm: plano.bpm, audios: Self.audios(render), master: nil)
    }

    /// Renderiza a música inteira: o master, que é o som do remix, e as camadas com os níveis casados com ele.
    public func camadasDaEscuta(_ texto: String) async throws -> (camadas: CamadasDaEscuta, sons: [ChaveDoSom: SomDaEscuta]) {
        let plano = try aprovado(texto)
        let sons = try await sonsDaEscuta(texto)
        let render = try await motor.escutar(plano, buses: Array(CamadasDaEscuta.canais.values) + ["sintes"])
        try Task.checkCancellation()
        let documento = DocumentoDoPlano(texto: texto)
        let camadas = CamadasDaEscuta(documento: documento, bpm: plano.bpm, audios: Self.audios(render), master: render.master)
        return (try Self.nivelar(camadas, documento, sons, sintes: render.buses["sintes"]), sons)
    }

    private static func audios(_ render: ResultadoDoRender) -> [String: AudioNativo] { CamadasDaEscuta.canais.compactMapValues { render.buses[$0] } }

    /// Mede a soma ao vivo do próprio plano renderizado contra o render, para uma edição não dar um salto de volume.
    private static func nivelar(_ camadas: CamadasDaEscuta, _ documento: DocumentoDoPlano, _ sons: [ChaveDoSom: SomDaEscuta],
                                sintes: AudioNativo?) throws -> CamadasDaEscuta {
        guard let master = camadas.master else { return camadas }
        var camadas = camadas
        func soma(_ toca: (String) -> Bool) throws -> AudioNativo {
            try EscutaAoVivoNativa.misturar(MontagemDaEscuta.somar(documento, completas: camadas, sons: sons, toca: toca).trechos, quadros: master.amostras)
        }
        camadas.rmsDaBase = NivelDaEscuta.rmsDoQueSoa(try soma { $0 == "bateria" || $0 == "baixo" })
        if let sintes {
            // medidos sem o ganho automático, que é o que se procura
            camadas.ganhoDosSintes = 1
            let aoVivo = NivelDaEscuta.rms(try soma { $0 == "sintes" }), doRender = NivelDaEscuta.rms(sintes)
            camadas.ganhoDosSintes = aoVivo > 1e-6 && doRender > 1e-6 ? min(8, max(0.02, doRender / aoVivo)) : nil
        }
        camadas.nivelamento = GanhosDaEscuta.nivelamento(rmsDoMaster: NivelDaEscuta.rms(master), rmsDosBuses: NivelDaEscuta.rms(try soma { _ in true }))
        return camadas
    }
}

/// Um som da escuta com o que o fez: o tom escolhido muda quando a seção que o cita muda de `fonte`.
private struct SomPreparado: Sendable {
    let som: SomDaEscuta
    let semitons: Double
    let ganho: Double
}

extension MotorDasFerramentasNativo {
    /// O render para o ouvido: o master e os buses pedidos, sem métricas. Não guarda nada.
    func escutar(_ plano: Plano, buses: [String] = Pipeline.buses) async throws -> ResultadoDoRender {
        var opcoes = opcoes
        opcoes.buses = buses
        opcoes.metricas = false
        opcoes.metricasV2 = false
        return try await motor.renderizar(analise: analise, plano: plano, stems: try await stemsComSons(plano), opcoes: opcoes)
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
