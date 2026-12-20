import Foundation

// Tarefa 39.4 (Componente 11, D25, D26, Requisitos 39.1, 39.3, 39.5 e 43.2): as ferramentas do v2 que usam o motor. `previa_secoes` renderiza
// até 32 compassos com as métricas v2 (o cache de compassos esticados é o do `MotorNativo`, o mesmo do job); `verificar_plano` renderiza o último
// plano registrado inteiro e roda o verificador; `ouvir_previa`, só com o áudio experimental ligado, manda um trecho mono curto da prévia com o
// contexto. O resultado delas nunca muda o plano registrado, e nenhum portão ou reparo depende do que o modelo disser do áudio (Propriedade 36).

/// O motor que as ferramentas usam, atrás de um protocolo para os testes rodarem com um motor simulado.
public protocol MotorDasFerramentasV2: Sendable {
    /// Renderiza o plano (já filtrado nas seções da prévia) e devolve as métricas v2 (+ diagnóstico de master se `F-MASTER-ESTUDIO` ativa); com `guardarAudio`, guarda o master com o id da prévia.
    func previa(_ plano: Plano, id: String, guardarAudio: Bool) async throws -> (metricas: MetricasV2, masterEstudio: RelatorioMasterEstudio?)
    /// Renderiza o plano inteiro e devolve as métricas v2, o resumo do master e o diagnóstico opcional da `F-MASTER-ESTUDIO`, para o verificador.
    func renderInteiro(_ plano: Plano) async throws -> (metricas: MetricasV2, master: SinalDoMaster, masterEstudio: RelatorioMasterEstudio?)
    /// O trecho da prévia `id` de `inicioS` a `fimS`, em mono.
    func trecho(daPrevia id: String, inicioS: Double, fimS: Double) async throws -> TrechoParaLLM
    /// Trocas de timbre ocorridas desde a última consulta (Requisito 11.4).
    func consumirTrocasDeTimbre() async -> [(instrumento: String, falhou: String, usado: String)]
}

public extension MotorDasFerramentasV2 {
    func consumirTrocasDeTimbre() async -> [(instrumento: String, falhou: String, usado: String)] { [] }
}

/// Um trecho de áudio para o LLM (WAV PCM de 16 bits).
public struct TrechoParaLLM: Sendable, Equatable {
    public let mime: String
    public let dados: Data
    public let duracaoS: Double
    public let taxa: Int
    public let canais: Int

    public init(mime: String = "audio/wav", dados: Data, duracaoS: Double, taxa: Int, canais: Int) {
        self.mime = mime
        self.dados = dados
        self.duracaoS = duracaoS
        self.taxa = taxa
        self.canais = canais
    }

    /// O WAV PCM de 16 bits de amostras em [-1, 1] (as de fora são limitadas). As amostras vão num bloco só, em little-endian.
    public static func wav(_ amostras: [Float], taxa: Int, canais: Int = 1) -> TrechoParaLLM {
        var dados = Data(capacity: 44 + amostras.count * 2)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { dados.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { dados.append(contentsOf: $0) } }
        let bytes = UInt32(amostras.count * 2)
        dados.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); dados.append(contentsOf: Array("WAVE".utf8))
        dados.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(UInt16(canais)); u32(UInt32(taxa)); u32(UInt32(taxa * canais * 2))
        u16(UInt16(canais * 2)); u16(16)
        dados.append(contentsOf: Array("data".utf8)); u32(bytes)
        let pcm = amostras.map { x -> Int16 in Int16((max(-1, min(1, x.isFinite ? x : 0)) * 32767).rounded()).littleEndian }
        pcm.withUnsafeBytes { dados.append(contentsOf: $0) }
        return TrechoParaLLM(dados: dados, duracaoS: Double(amostras.count / max(canais, 1)) / Double(taxa), taxa: taxa, canais: canais)
    }
}

public extension JSONValor {
    /// `function_result` com o texto e, no modo experimental, o bloco de áudio da Interactions API (`{"type": "audio", "data", "mime_type"}`).
    static func resultadoDeFuncao(id: String, nome: String, texto: String, audio: TrechoParaLLM?) -> JSONValor {
        guard let audio else { return resultadoDeFuncao(id: id, nome: nome, texto: texto) }
        return .objeto(ObjetoJSON([
            ("type", "function_result"), ("name", .texto(nome)), ("call_id", .texto(id)),
            ("result", .lista([
                ["type": "text", "text": .texto(texto)],
                ["type": "audio", "data": .texto(audio.dados.base64EncodedString()), "mime_type": .texto(audio.mime)],
            ])),
        ]))
    }

    /// O mesmo resultado sem o bloco de áudio (Error Scenario 19).
    func semAudio() -> JSONValor {
        guard case .objeto(var o) = self, case .lista(let itens)? = o["result"] else { return self }
        o["result"] = .lista(itens.filter { item in
            if case .objeto(let b) = item, b["type"] == .texto("audio") { return false }
            return true
        })
        return .objeto(o)
    }

    /// O resultado de função tem um bloco de áudio.
    var temAudio: Bool {
        guard case .objeto(let o) = self, case .lista(let itens)? = o["result"] else { return false }
        return itens.contains { if case .objeto(let b) = $0 { b["type"] == .texto("audio") } else { false } }
    }
}

/// Uma prévia da sessão: as seções que ela renderizou, os compassos e se o áudio foi guardado para `ouvir_previa`.
public struct PreviaDaSessao: Sendable, Equatable {
    public let id: String
    public let plano: Plano
    public let comAudio: Bool
    public var compassos: Int { plano.totalCompassos }
}

/// O motor nativo das ferramentas: renderiza no `MotorNativo` do job, com os stems, as flags e os detalhes dele, e guarda o master das prévias
/// com áudio.
public actor MotorDasFerramentasNativo: MotorDasFerramentasV2 {
    /// Os trechos vão ao LLM a 16 kHz, mono: o áudio do modelo conta tokens por segundo, e a taxa não muda a conta.
    public static let taxaDoTrecho = 16_000.0

    let motor: MotorNativo
    let analise: Analise
    let stems: StemsDoRender
    let opcoes: OpcoesDeRender
    let sessaoDeSons: SessaoDeSonsDoJob?
    private var audios: [String: AudioNativo] = [:]

    /// `pesosDeSaturacao` (tarefa 47.9): a pasta dos modelos da F-SAT-NEURAL, a mesma do render do job, para a prévia medir o mesmo som.
    public init(motor: MotorNativo, analise: Analise, stems: StemsDoRender, flags: Set<FlagDoMotor.ID>, detalhes: DetalhesDaAnalise?,
                limiteDeMemoriaMB: Int?, pesosDeSaturacao: URL? = nil, sessaoDeSons: SessaoDeSonsDoJob? = nil) {
        self.motor = motor
        self.analise = analise
        self.stems = stems
        self.sessaoDeSons = sessaoDeSons
        opcoes = OpcoesDeRender(buses: [], metricasV2: true, limiteDeMemoriaMB: limiteDeMemoriaMB, flags: flags, detalhes: detalhes,
                                pesosDeSaturacao: pesosDeSaturacao)
    }

    private func stemsComSons(_ plano: Plano) throws -> StemsDoRender {
        guard let sessaoDeSons else { return stems }
        return try sessaoDeSons.aplicar(em: stems, plano: plano, analise: analise, detalhes: opcoes.detalhes, flags: opcoes.flags).stems
    }

    public func previa(_ plano: Plano, id: String, guardarAudio: Bool) async throws -> (metricas: MetricasV2, masterEstudio: RelatorioMasterEstudio?) {
        let stemsEfetivos = try stemsComSons(plano)
        let render = try await motor.renderizar(analise: analise, plano: plano, stems: stemsEfetivos, opcoes: opcoes)
        guard let metricas = render.metricasV2 else { throw ErroDoMotor.interno("A prévia não trouxe as métricas v2.") }
        if guardarAudio { audios[id] = render.master }
        return (metricas, render.masterEstudio)
    }

    public func renderInteiro(_ plano: Plano) async throws -> (metricas: MetricasV2, master: SinalDoMaster, masterEstudio: RelatorioMasterEstudio?) {
        let stemsEfetivos = try stemsComSons(plano)
        let render = try await motor.renderizar(analise: analise, plano: plano, stems: stemsEfetivos, opcoes: opcoes)
        guard let metricas = render.metricasV2 else { throw ErroDoMotor.interno("O render da verificação não trouxe as métricas v2.") }
        return (metricas, SinalDoMaster(render.master), render.masterEstudio)
    }

    public func consumirTrocasDeTimbre() async -> [(instrumento: String, falhou: String, usado: String)] {
        guard let sessaoDeSons else { return [] }
        let trocas = sessaoDeSons.trocasDeTimbre()
        sessaoDeSons.limparTrocasDeTimbre()
        return trocas
    }

    public func trecho(daPrevia id: String, inicioS: Double, fimS: Double) async throws -> TrechoParaLLM {
        guard let master = audios[id] else { throw ErroDoMotor.interno("A prévia \(id) não guardou o áudio.") }
        let mono = try await motor.converter(try master.recorte(inicio: inicioS, fim: fimS), taxa: Self.taxaDoTrecho, canais: 1)
        return TrechoParaLLM.wav(mono.copiarCanal(0), taxa: Int(Self.taxaDoTrecho))
    }
}

extension FerramentasV2 {
    public static let nomesDoMotor = ["previa_secoes", "verificar_plano"]
    public static let ouvirPrevia = "ouvir_previa"

    func declaracoesDoMotor(audio: Bool) -> [DeclaracaoDeFerramenta] {
        guard motor != nil else { return [] }
        var previa: [(String, JSONValor)] = [
            ("plano_json", Self.planoJSON),
            ("secoes", ["type": "string", "description": "As seções da prévia, por nome ou índice a partir de 1, separadas por vírgula, como no preview parcial: \"build_1,drop_1\" ou \"2,3\"."]),
        ]
        if audio { previa.append(("com_audio", ["type": "boolean", "description": "Guarda o áudio da prévia para ouvir_previa (modo experimental)."])) }
        var declaracoes = [
            DeclaracaoDeFerramenta(
                nome: "previa_secoes",
                descricao: "Renderiza só as seções pedidas (até \(OrcamentoV2.compassosPorPreviaMaximo) compassos) e devolve as métricas v2 por seção e por compasso, com o id_previa. Conta no orçamento de prévias.",
                parametros: Self.parametros(previa, requeridos: ["plano_json", "secoes"])),
            DeclaracaoDeFerramenta(
                nome: "verificar_plano",
                descricao: "Renderiza o último plano registrado inteiro e devolve o relatório do verificador: os portões (duros e suaves), a situação de cada um e os reparos sugeridos. Conta no orçamento de verificações.",
                parametros: nil),
        ]
        if audio {
            declaracoes.append(DeclaracaoDeFerramenta(
                nome: Self.ouvirPrevia,
                descricao: "Experimental: devolve um trecho mono curto (até \(TextoDoLint.numero(OrcamentoV2.segundosPorTrechoMaximo)) s) de uma prévia feita com com_audio, com o que observar nele. O que você disser do trecho vai para o registro e não decide nada.",
                parametros: Self.parametros([
                    ("id_previa", ["type": "string", "description": "O id_previa de previa_secoes, como P1."]),
                    ("compasso_inicial", ["type": "integer", "description": "O compasso da prévia onde o trecho começa, a partir de 1."]),
                    ("compassos", ["type": "integer", "description": "Quantos compassos ouvir."]),
                ], requeridos: ["id_previa", "compasso_inicial", "compassos"])))
        }
        return declaracoes
    }

    // MARK: previa_secoes

    func previaSecoes(_ argumentos: JSONValor, _ contexto: ContextoDaSessaoV2, estado: inout EstadoDaSessaoV2,
                      orcamento: inout ConsumoDoOrcamento) async throws -> ResultadoDeFerramenta {
        guard let motor else { return .recusa("ERRO: o motor não está disponível nesta sessão; siga com o lint.") }
        let audio = audioLigado(estado)
        let formato = "previa_secoes(plano_json: o plano como string JSON, secoes: nomes ou índices de 1 separados por vírgula, como \"build_1,drop_1\""
            + (audio ? ", com_audio?: true para ouvir com ouvir_previa)" : ")")
        let args: Argumentos
        switch Argumentos.ler(argumentos, ferramenta: "previa_secoes", chaves: audio ? ["plano_json", "secoes", "com_audio"] : ["plano_json", "secoes"],
                              formato: formato) {
        case .failure(let m): return .recusa(m.texto)
        case .success(let a): args = a
        }
        let dados: JSONValor
        switch args.plano() {
        case .failure(let m): return .recusa(m.texto)
        case .success(let p): dados = p
        }
        let selecao: String
        switch args.objeto["secoes"] {
        case .texto(let t)?: selecao = t
        case .lista(let itens)? where itens.allSatisfy({ if case .texto = $0 { true } else { false } }):
            selecao = itens.compactMap { if case .texto(let t) = $0 { t } else { nil } }.joined(separator: ",")
        default: return .recusa(args.recusa("falta 'secoes', as seções da prévia.").texto)
        }
        var comAudio = false
        switch args.objeto["com_audio"] {
        case nil, .nulo?: comAudio = false
        case .booleano(let b)?: comAudio = b
        default: return .recusa(args.recusa("'com_audio' é true ou false.").texto)
        }
        let validacao = validarPlano(dados, analise: contexto.analise, stems: contexto.stems, flags: contexto.flags,
                                     sons: contexto.contextoDeValidacaoDeSons)
        guard validacao.ok else {
            return .recusa("ERRO: o plano não passou na validação; corrija antes de pedir a prévia:\n- " + validacao.erros.joined(separator: "\n- "))
        }
        let filtrado: Plano
        do { filtrado = try Plano(json: dados).filtrarSecoes(selecao) } catch let erro as ErroDeSelecao { return .recusa("ERRO: \(erro.mensagem)") }
        catch { return .recusa("ERRO: \(Pipeline.descrever(error))") }
        let limite = orcamento.limites.compassosPorPrevia
        guard filtrado.totalCompassos <= limite else {
            let partes = filtrado.secoes.map { "\($0.nome) \($0.compassos)" }
            return .recusa("ERRO: a prévia aceita até \(limite) compassos, e as seções pedidas somam \(filtrado.totalCompassos) (\(partes.joined(separator: ", "))). Peça menos seções. Formato: \(formato).")
        }
        guard orcamento.contar(.previa) else { return .recusa(orcamento.motivoDaRecusa(.previa)) }
        let id = "P\(estado.previas.count + 1)"
        let retorno: (metricas: MetricasV2, masterEstudio: RelatorioMasterEstudio?)
        do { retorno = try await motor.previa(filtrado, id: id, guardarAudio: comAudio) }
        catch is CancellationError { throw CancellationError() }
        catch { return .recusa("ERRO: a prévia falhou no motor: \(Pipeline.descrever(error))") }
        let metricas = retorno.metricas
        estado.previas[id] = PreviaDaSessao(id: id, plano: filtrado, comAudio: comAudio)
        var paresSaida: [(String, JSONValor)] = [
            ("id_previa", .texto(id)), ("secoes", .textos(filtrado.secoes.map(\.nome))), ("compassos", .inteiro(Int64(filtrado.totalCompassos))),
            ("com_audio", .booleano(comAudio)),
            ("metricas", .objeto(ObjetoJSON([("global", .objeto(metricas.global)), ("secoes", .lista(metricas.secoes.map { .objeto($0) }))]))),
        ]
        if let master = retorno.masterEstudio { paresSaida.append(("master_estudio", master.paraJSON())) }
        let trocas = await motor.consumirTrocasDeTimbre()
        if !trocas.isEmpty {
            paresSaida.append(("trocas_de_timbre", .lista(trocas.map {
                .objeto(ObjetoJSON([("instrumento", .texto($0.instrumento)), ("falhou", .texto($0.falhou)), ("usado", .texto($0.usado))]))
            })))
        }
        let saida: JSONValor = .objeto(ObjetoJSON(paresSaida))
        return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(saida), aceita: true)
    }

    // MARK: verificar_plano

    func verificarPlano(_ argumentos: JSONValor, _ contexto: ContextoDaSessaoV2, estado: inout EstadoDaSessaoV2,
                        orcamento: inout ConsumoDoOrcamento) async throws -> ResultadoDeFerramenta {
        guard let motor else { return .recusa("ERRO: o motor não está disponível nesta sessão; registre o plano e encerre.") }
        if case .failure(let m) = Argumentos.ler(argumentos, ferramenta: "verificar_plano", chaves: [],
                                                 formato: "verificar_plano(), sem argumentos: usa o último plano registrado") {
            return .recusa(m.texto)
        }
        guard let registro = estado.registros.last else { return .recusa("ERRO: nenhum plano registrado; chame registrar_plano antes de verificar_plano.") }
        guard orcamento.contar(.verificacao) else { return .recusa(orcamento.motivoDaRecusa(.verificacao)) }
        let relatorio: RelatorioDoVerificador
        let masterEstudio: RelatorioMasterEstudio?
        do {
            let plano = try Plano(json: registro.plano)
            let render = try await motor.renderInteiro(plano)
            masterEstudio = render.masterEstudio
            relatorio = try Verificador().verificar(render.metricas, master: render.master, plano: plano, analise: contexto.analise,
                                                    detalhes: contexto.detalhes, limiares: contexto.limiares)
        } catch is CancellationError { throw CancellationError() }
        catch { return .recusa("ERRO: a verificação falhou: \(Pipeline.descrever(error))") }
        estado.anotarVerificacao(relatorio)
        let sugeridos = Verificador().reparar(registro.plano, relatorio: relatorio, analise: contexto.analise, stems: contexto.stems, flags: contexto.flags)?
            .reparos ?? []
        var saida = ObjetoJSON()
        saida["registro"] = .inteiro(Int64(registro.numero))
        if case .objeto(let r) = relatorio.paraDict() {
            for (chave, valor) in r.pares where chave != "rodadas_de_reparo" && chave != "reparos_aplicados" { saida[chave] = valor }
        }
        saida["reparos_sugeridos"] = .lista(sugeridos.map { ["portao": .texto($0.portao), "edicao": .texto($0.edicao)] })
        if let masterEstudio { saida["master_estudio"] = masterEstudio.paraJSON() }
        let trocas = await motor.consumirTrocasDeTimbre()
        if !trocas.isEmpty {
            saida["trocas_de_timbre"] = .lista(trocas.map {
                .objeto(ObjetoJSON([("instrumento", .texto($0.instrumento)), ("falhou", .texto($0.falhou)), ("usado", .texto($0.usado))]))
            })
        }
        return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(.objeto(saida)), aceita: true)
    }

    // MARK: ouvir_previa

    func ouvirPrevia(_ argumentos: JSONValor, estado: inout EstadoDaSessaoV2, orcamento: inout ConsumoDoOrcamento) async throws -> ResultadoDeFerramenta {
        guard let motor, audioLigado(estado) else { return .recusa(Self.mensagemDeFerramentaDesconhecida(Self.ouvirPrevia, disponiveis: nomesDisponiveis(estado))) }
        let formato = "ouvir_previa(id_previa: o id de uma prévia feita com com_audio, compasso_inicial: inteiro a partir de 1, compassos: inteiro)"
        let args: Argumentos
        switch Argumentos.ler(argumentos, ferramenta: Self.ouvirPrevia, chaves: ["id_previa", "compasso_inicial", "compassos"], formato: formato) {
        case .failure(let m): return .recusa(m.texto)
        case .success(let a): args = a
        }
        guard case .texto(let id)? = args.objeto["id_previa"] else { return .recusa(args.recusa("falta 'id_previa'.").texto) }
        guard let previa = estado.previas[id] else {
            let ids = estado.previas.keys.sorted()
            return .recusa(args.recusa("a prévia \(id) não existe" + (ids.isEmpty ? "; peça uma com previa_secoes e com_audio: true." : "; as da sessão são \(ids.joined(separator: ", ")).")).texto)
        }
        guard previa.comAudio else { return .recusa("ERRO: a prévia \(id) foi feita sem com_audio; peça a prévia de novo com com_audio: true.") }
        guard case .inteiro(let inicio)? = args.objeto["compasso_inicial"], case .inteiro(let n)? = args.objeto["compassos"], inicio >= 1, n >= 1,
              Int(inicio) + Int(n) - 1 <= previa.compassos else {
            return .recusa(args.recusa("a prévia \(id) tem \(previa.compassos) compassos; compasso_inicial e compassos são inteiros a partir de 1 dentro dela.").texto)
        }
        let porCompasso = 240 / previa.plano.bpm
        let duracao = Double(n) * porCompasso
        let maximo = orcamento.limites.segundosPorTrecho
        guard duracao <= maximo + 1e-9 else {
            return .recusa(args.recusa("o trecho teria \(TextoDoLint.numero(duracao)) s; o máximo é \(TextoDoLint.numero(maximo)) s (\(Int(maximo / porCompasso)) compassos nesta prévia).").texto)
        }
        guard orcamento.contar(.trecho) else { return .recusa(orcamento.motivoDaRecusa(.trecho)) }
        let inicioS = Double(inicio - 1) * porCompasso
        let trecho: TrechoParaLLM
        do { trecho = try await motor.trecho(daPrevia: id, inicioS: inicioS, fimS: inicioS + duracao) }
        catch is CancellationError { throw CancellationError() }
        catch { return .recusa("ERRO: o trecho não saiu do motor: \(Pipeline.descrever(error))") }
        let ultimo = Int(inicio) + Int(n) - 1
        var acumulado = 0
        var secoes: [String] = []
        for s in previa.plano.secoes {
            let primeiroDaSecao = acumulado + 1
            acumulado += s.compassos
            if acumulado >= Int(inicio), primeiroDaSecao <= ultimo { secoes.append(s.nome) }
        }
        let contexto: JSONValor = .objeto(ObjetoJSON([
            ("id_previa", .texto(id)), ("compassos", [.inteiro(inicio), .inteiro(Int64(ultimo))]), ("secoes", .textos(secoes)),
            ("duracao_s", .real(trecho.duracaoS)),
            ("o_que_observar", "Se a voz cai na grade e fica na frente, se o grave está limpo e se a transição bate como o plano pede. Responda em uma frase; o veredito vai para o registro e não decide nada."),
        ]))
        return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(contexto), aceita: true, audio: trecho)
    }

    func audioLigado(_ estado: EstadoDaSessaoV2) -> Bool { audioExperimental && motor != nil && !estado.audioDesligado }

    func nomesDisponiveis(_ estado: EstadoDaSessaoV2) -> [String] {
        var locais = Self.nomesLocais
        if rag != nil { locais.insert(Self.buscarConhecimento, at: 2) }
        if letra != nil { locais.append(Self.lerLetra) }
        if let retratoDeSons, !retratoDeSons.recursos.isEmpty { locais.append(Self.buscarSons) }
        return locais + (motor == nil ? [] : Self.nomesDoMotor) + (audioLigado(estado) ? [Self.ouvirPrevia] : [])
    }

    static func mensagemDeFerramentaDesconhecida(_ nome: String, disponiveis: [String]) -> String {
        "ERRO: ferramenta desconhecida '\(nome)'. Ferramentas: \(disponiveis.joined(separator: ", "))."
    }
}
