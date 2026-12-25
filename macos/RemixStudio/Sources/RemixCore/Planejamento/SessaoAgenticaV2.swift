import Foundation

// Tarefa 40.2 (Componente 11, Algoritmo 8, Função 13, Requisitos 40.1 a 40.6 e 43.4): o laço agêntico do planejador v2, um só para os
// provedores cujo laço roda no app (o Gemini v2 e a Meta). As skills, as ferramentas, o orçamento por sessão, o RAG, o juiz anti-alucinação
// e o critério de parada na ordem do Componente 11 ficam aqui; o que muda de um provedor para outro (o histórico no formato da API, o envio,
// o áudio e os rótulos do log e do jsonl) entra pela `ConversaV2` de cada um. O Claude Code também devolve `ResultadoDoPlanejamentoV2`, mas
// o laço dele é do `claude`.

/// Por que a sessão parou (o cancelamento, o critério 1, sai como `CancellationError`).
public enum MotivoDaParadaV2: String, Sendable, Equatable {
    /// Critério 2: o último plano registrado é válido e a última verificação dele passou nos portões.
    case verificado
    /// Critério 3: dois registros seguidos com a mesma impressão digital de achados.
    case semProgresso = "sem_progresso"
    /// Critério 4: o modelo terminou sem chamar ferramenta.
    case semChamada = "sem_chamada"
    /// Critério 5: o orçamento de chamadas de modelo acabou.
    case orcamentoDeModelo = "orcamento_de_modelo"
}

/// O que uma sessão do v2 devolve: o melhor plano, o lint e a verificação dele, as skills usadas, o consumo e o registro.
public struct ResultadoDoPlanejamentoV2: Sendable {
    public let plano: JSONValor
    /// O número do registro do plano devolvido na sessão.
    public let registro: Int
    public let lint: [AchadoDoLint]
    public let verificacao: RelatorioDoVerificador?
    /// As skills usadas (nome, versão e hash), para a versão do plano.
    public let skills: [SkillRegistrada]
    public let consumo: ConsumoDoOrcamento
    public let motivoDaParada: MotivoDaParadaV2
    /// O `sessao-llm.jsonl`, sem a chave.
    public let jsonl: String
    /// Os ids das interações guardadas no servidor (só com `store=true`), para apagar depois em Ajustes ▸ Qualidade.
    public let idsDasInteracoes: [String]
    public let vereditosDeAudio: [VereditoDeAudio]
    /// O motivo de o áudio experimental ter sido desligado na sessão (Error Scenario 19), se foi.
    public let audioDesligado: String?
    /// Todos os planos registrados na sessão, com o lint e a verificação de cada um (para o Diagnóstico e os testes).
    public let registros: [EstadoDaSessaoV2.Registro]
    /// Quem planejou: `gemini` ou `claude-code` (o Diagnóstico mostra o nome). O resumo da sessão só grava a chave quando não é o Gemini.
    public var provedor = "gemini"
}

extension OrcamentoV2 {
    /// O que sobra deste orçamento depois do consumo dado (para a revisão no mesmo job).
    public func restante(depois consumo: ConsumoDoOrcamento) -> OrcamentoV2 {
        var r = self
        r.chamadasDeModelo = max(0, chamadasDeModelo - consumo.chamadasDeModelo)
        r.execucoesDeFerramenta = max(0, execucoesDeFerramenta - consumo.execucoesDeFerramenta)
        r.skills = max(0, skills - consumo.skills)
        r.previas = max(0, previas - consumo.previas)
        r.verificacoes = max(0, verificacoes - consumo.verificacoes)
        r.trechosDeAudio = max(0, trechosDeAudio - consumo.trechosDeAudio)
        r.buscasDeSons = max(0, buscasDeSons - consumo.buscasDeSons)
        return r
    }
}

/// Os textos que identificam o provedor no log e no `sessao-llm.jsonl` de uma sessão.
struct RotulosDaSessaoV2: Sendable {
    /// O começo das linhas do log da sessão ("Gemini v2", "Meta (planejamento)").
    let prefixo: String
    /// O modelo e as opções na linha de cada chamada ("gemini-4-hydrogen [thinking=high] (store=false)").
    let chamada: String
    /// O provedor no resultado ("gemini", "meta").
    let provedor: String
    /// Os campos logo depois de `tipo` nas linhas `modelo` do jsonl. O Gemini não grava nenhum: o resumo da sessão assume Gemini sem eles.
    let camposDoModelo: [(String, JSONValor)]
    /// Os campos logo depois de `tipo` nas linhas `juiz` do jsonl.
    let camposDoJuiz: [(String, JSONValor)]
    /// O erro quando a sessão termina sem um plano registrado.
    let semPlano: String
}

/// A conversa de uma sessão com um provedor (a estratégia do Algoritmo 8): o histórico no formato da API dele e o envio pelo transporte.
protocol ConversaV2: Sendable {
    associatedtype Provedor: ProvedorDeLLM

    var rotulos: RotulosDaSessaoV2 { get }
    /// Se a conversa leva o áudio de `ouvir_previa`. Sem ele, a ferramenta sai das declarações e as instruções não falam dela.
    var aceitaAudio: Bool { get }
    /// Os ids das interações guardadas no servidor (só com `store=true`).
    var idsDasInteracoes: [String] { get }

    mutating func anexarUsuario(_ texto: String)
    mutating func anexarResultado(de chamada: ChamadaDeFuncao, _ resultado: ResultadoDeFerramenta)
    mutating func registrarTurno(_ turno: TurnoDoModelo)
    /// Envia o histórico com a instrução e as ferramentas. Os erros da API saem como `ErroDoProvedor<Provedor>`.
    func enviar(instrucao: String, ferramentas: [DeclaracaoDeFerramenta], chave: String) async throws -> TurnoDoModelo
    /// Error Scenario 19: se o erro é a recusa do áudio que está no histórico, tira o áudio do histórico e devolve a mensagem; senão `nil`.
    mutating func retirarAudioRecusado(_ erro: ErroDoProvedor<Provedor>) -> String?
}

extension ConversaV2 {
    var aceitaAudio: Bool { false }
    var idsDasInteracoes: [String] { [] }
    mutating func retirarAudioRecusado(_ erro: ErroDoProvedor<Provedor>) -> String? { nil }
}

/// O laço do v2 com os colaboradores que não dependem do provedor.
struct SessaoAgenticaV2: Sendable {
    typealias RegistradorDeLog = @Sendable (String) -> Void
    typealias ObservadorDeProgresso = @Sendable (Double) -> Void

    let ferramentas: FerramentasV2
    let construtorDeInstrucoes: ConstrutorDeInstrucoes
    let juiz: (any JuizDeResposta)?
    let maxRejeicoesDoJuiz: Int
    let aoRegistrarLog: RegistradorDeLog?
    let aoProgredir: ObservadorDeProgresso?

    /// Função 13: planeja com as skills e as ferramentas. Devolve um plano válido e o registro, ou lança `PlanoInvalido`, o
    /// `ErroDoProvedor` da conversa ou `CancellationError`.
    func planejar<C: ConversaV2>(_ conversa: C, chave: String, analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, stems: Set<String>?,
                                 flags: Set<FlagDoMotor.ID>, limiares: Limiares, orcamento: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2 {
        let retrato = flags.contains(LimitesDoPlano.flagDosSons) ? ferramentas.retratoDeSons : nil
        let contexto = ContextoDaSessaoV2(analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares, retrato: retrato)
        let resumoSons = resumoDeSons(analise: analise, flags: flags, retrato: retrato)
        let prompt = Prompts.planejarV2(analise: analise, pedido: pedido, stems: stems, flags: flags,
                                        resumoDaLetra: resumoDaLetra(analise), resumoDeSons: resumoSons)
        return try await executar(conversa, chave: chave, contexto: contexto, prompt: prompt, pedido: pedido, portoes: [], orcamento: orcamento)
    }

    /// A revisão com o relatório do verificador, numa sessão nova com o orçamento que sobrou (`restante`).
    func revisar<C: ConversaV2>(_ conversa: C, chave: String, analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, planoAtual: JSONValor,
                                relatorio: RelatorioDoVerificador, stems: Set<String>?, flags: Set<FlagDoMotor.ID>, limiares: Limiares,
                                restante: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2 {
        let retrato = flags.contains(LimitesDoPlano.flagDosSons) ? ferramentas.retratoDeSons : nil
        let contexto = ContextoDaSessaoV2(analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares, retrato: retrato)
        let resumoSons = resumoDeSons(analise: analise, flags: flags, retrato: retrato)
        let fichaSons: String? = (retrato != nil && flags.contains(LimitesDoPlano.flagDosSons))
            ? (try? Plano(json: planoAtual)).map { FerramentasV2.fichaDeSonsEmTexto(plano: $0, contexto: contexto) }
            : nil
        let prompt = Prompts.revisarV2(analise: analise, pedido: pedido, planoAtual: planoAtual, relatorio: relatorio.paraDict(), stems: stems, flags: flags,
                                       resumoDaLetra: resumoDaLetra(analise), resumoDeSons: resumoSons, fichaDeSons: fichaSons)
        return try await executar(conversa, chave: chave, contexto: contexto, prompt: prompt, pedido: pedido, portoes: relatorio.portoes.map(\.id),
                                  orcamento: restante)
    }

    /// O Resumo da Letra para o pedido, quando há Letra Alinhada no job (feature da Letra, 8.2); `nil` sem letra deixa o pedido byte a byte como hoje.
    private func resumoDaLetra(_ analise: Analise) -> String? {
        ferramentas.letra.map { Prompts.resumoDaLetra($0, analise: analise) }
    }

    private func resumoDeSons(analise: Analise, flags: Set<FlagDoMotor.ID>, retrato: RetratoDoCatalogo?) -> String? {
        guard flags.contains(LimitesDoPlano.flagDosSons), let retrato, !retrato.recursos.isEmpty else { return nil }
        return ResumoDoCatalogo.texto(retrato: retrato, analise: analise)
    }

    /// Algoritmo 8. O critério de parada, na ordem: cancelamento (sai como `CancellationError`), plano registrado e verificado, sem progresso, fim
    /// sem chamada de ferramenta e orçamento de modelo. O resultado é o melhor plano da sessão.
    func executar<C: ConversaV2>(_ inicial: C, chave: String, contexto: ContextoDaSessaoV2, prompt: String, pedido: String, portoes: [String],
                                 orcamento: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2 {
        typealias Erro = ErroDoProvedor<C.Provedor>
        var conversa = inicial
        let rotulos = conversa.rotulos
        let catalogo = ferramentas.skills
        conversa.anexarUsuario(prompt)
        var consumo = ConsumoDoOrcamento(limites: orcamento)
        var estado = EstadoDaSessaoV2()
        estado.audioDesligado = !conversa.aceitaAudio
        let limpar: @Sendable (String) -> String = { SanitizadorDeChave.sanitizar($0, chave: chave) }
        estado.sanitizador = limpar
        if let fluxo = catalogo.skills.first(where: { $0.id == CatalogoDeSkills.nomeDoFluxo }) { estado.anotarSkillDaInstrucao(fluxo) }
        var contextoRAG: String?
        if let rag = ferramentas.rag,
           let recuperado = try? await rag.contextoParaSessao(pedido: pedido, analise: contexto.analise, flags: contexto.flags, portoes: portoes) {
            contextoRAG = recuperado.texto
            log("RAG local: \(recuperado.totalResultados) trecho(s) no contexto (\(recuperado.citacoes.joined(separator: ", ")); \(recuperado.totalIndexado) indexados).", chave)
        }
        var motivo = MotivoDaParadaV2.orcamentoDeModelo
        var esperandoVeredito: String?
        var rejeicoes = RegistroDeRejeicoes(maximo: maxRejeicoesDoJuiz)

        // O histórico cresce por turno. Só a recusa de áudio muda as instruções e o catálogo de ferramentas desta sessão.
        let comSons = contexto.flags.contains(LimitesDoPlano.flagDosSons) && (ferramentas.retratoDeSons.map { !$0.recursos.isEmpty } ?? false)
        func prepararTurno() -> (instrucao: String, declaracoes: [DeclaracaoDeFerramenta]) {
            let plano = construtorDeInstrucoes.planejar(
                orcamento: consumo.limites, audio: ferramentas.audioLigado(estado), catalogo: catalogo,
                comBuscaRAG: ferramentas.rag != nil, comLetra: ferramentas.letra != nil, comSons: comSons, contextoRAG: contextoRAG
            )
            return (plano.textoFinal, ferramentas.declaracoes(flags: contexto.flags, analise: contexto.analise, estado: estado))
        }
        try Task.checkCancellation()
        var preparo = prepararTurno()
        laco: while consumo.podeChamarModelo {
            try Task.checkCancellation()
            consumo.contarModelo()
            let numero = consumo.chamadasDeModelo
            log("\(rotulos.prefixo) chamada \(numero): \(rotulos.chamada)", chave)
            let inicio = ContinuousClock.now
            let turno: TurnoDoModelo
            do {
                turno = try await conversa.enviar(instrucao: preparo.instrucao, ferramentas: preparo.declaracoes, chave: chave)
            } catch is CancellationError {
                throw CancellationError()
            } catch let erro as Erro {
                let limpo = erro.sanitizado(chave: chave)
                // Error Scenario 19: um 400 que cita o áudio desliga ouvir_previa na sessão, e o resultado volta só em texto
                if ferramentas.audioLigado(estado), let mensagem = conversa.retirarAudioRecusado(limpo) {
                    estado.desligarAudio(motivo: mensagem)
                    preparo = prepararTurno()
                    esperandoVeredito = nil
                    estado.anotar(Self.linhaDoModelo(numero: numero, turno: nil, erro: mensagem, duracao: inicio.duration(to: .now), rotulos: rotulos, limpar: limpar))
                    log("Áudio recusado \(C.Provedor.nome(.por)) (\(mensagem)); ouvir_previa desligada nesta sessão, resultado reenviado só em texto.", chave)
                    continue laco
                }
                log("Erro na \(C.Provedor.nomeDaAPI): \(limpo.errorDescription ?? String(describing: limpo))", chave)
                throw limpo
            } catch {
                let mensagem = SanitizadorDeChave.sanitizar(error.localizedDescription, chave: chave)
                log("Erro na \(C.Provedor.nomeDaAPI): \(mensagem)", chave)
                throw Erro.rede(mensagem)
            }
            conversa.registrarTurno(turno)
            estado.anotar(Self.linhaDoModelo(numero: numero, turno: turno, erro: nil, duracao: inicio.duration(to: .now), rotulos: rotulos, limpar: limpar))
            log("\(rotulos.prefixo) resposta \(numero): \(turno.chamadas.count) chamada(s) de ferramenta\(turno.idDaInteracao.map { ", id=\($0)" } ?? "")", chave)
            if let id = esperandoVeredito, !turno.texto.isEmpty {
                estado.anotarVeredito(VereditoDeAudio(idDaChamada: id, texto: turno.texto))
                esperandoVeredito = nil
            }
            if turno.chamadaMalformada {
                conversa.anexarUsuario(PlanejadorGemini.lembreteDeChamada)
                continue laco
            }
            if turno.chamadas.isEmpty {
                // um turno vazio ou bloqueado sem plano registrado é o erro do clássico; com plano, a sessão para como fim sem chamada
                if turno.texto.isEmpty, turno.passosBrutos.isEmpty || turno.motivoDeBloqueio != nil, estado.melhorPlano() == nil {
                    throw Erro.semCandidato(motivo: (turno.motivoDeBloqueio ?? turno.motivoDeFim).map { SanitizadorDeChave.sanitizar($0, chave: chave) })
                }
                // Juiz anti-alucinação (inspirado em OnDeviceResponseJudge + BounceLedger):
                // se o modelo encerrou sem registrar nenhum plano alegando conclusão fantasma ou recusa falsa, pede correção dentro do orçamento.
                if let juiz, estado.registros.isEmpty, rejeicoes.podeRejeitar, consumo.podeChamarModelo, !turno.texto.isEmpty {
                    if await juiz.alegaTrabalhoConcluido(turno.texto), rejeicoes.registrar(.conclusaoFantasma) {
                        estado.anotar(Self.linhaDoJuiz(motivo: "conclusao_fantasma", rejeicao: rejeicoes.total, rotulos: rotulos))
                        log("Juiz anti-alucinação: resposta alegou conclusão sem chamar registrar_plano; solicitando correção.", chave)
                        conversa.anexarUsuario("Nenhum plano foi registrado ainda nesta sessão. Chame a ferramenta registrar_plano com o JSON completo do plano válido antes de encerrar.")
                        continue laco
                    }
                    if await juiz.recusaComoNaoSuportado(turno.texto), rejeicoes.registrar(.recusaFalsa) {
                        estado.anotar(Self.linhaDoJuiz(motivo: "recusa_falsa", rejeicao: rejeicoes.total, rotulos: rotulos))
                        log("Juiz anti-alucinação: recusa falsa detectada com ferramentas disponíveis; solicitando correção.", chave)
                        conversa.anexarUsuario("As ferramentas do estúdio estão disponíveis nesta sessão (obter_schema_plano, inspecionar_analise, carregar_skill e registrar_plano). Monte e registre um plano válido com registrar_plano.")
                        continue laco
                    }
                }
                motivo = .semChamada
                break laco
            }
            for chamada in turno.chamadas {
                let resultado = try await ferramentas.executar(chamada, contexto: contexto, estado: &estado, orcamento: &consumo)
                conversa.anexarResultado(de: chamada, resultado)
                if conversa.aceitaAudio, resultado.audio != nil { esperandoVeredito = chamada.id }
                log("Ferramenta \(consumo.execucoesDeFerramenta) (\(chamada.nome)): \(resultado.aceita ? "OK" : "recusada")", chave)
            }
            aoProgredir?(consumo.fracaoDoModelo)
            if estado.ultimoRegistroValidoEVerificado { motivo = .verificado; break laco }
            if estado.semProgresso { motivo = .semProgresso; break laco }
        }

        guard let melhor = estado.melhorPlano() else {
            throw PlanoInvalido(erros: estado.ultimosErros.isEmpty
                ? [rotulos.semPlano]
                : estado.ultimosErros.map { SanitizadorDeChave.sanitizar($0, chave: chave) })
        }
        log("\(rotulos.prefixo): sessão encerrada (\(motivo.rawValue)); plano do registro \(melhor.numero) de \(estado.registros.count).", chave)
        return ResultadoDoPlanejamentoV2(
            plano: melhor.plano, registro: melhor.numero, lint: melhor.lint, verificacao: melhor.verificacao, skills: estado.skillsUsadas, consumo: consumo,
            motivoDaParada: motivo, jsonl: SanitizadorDeChave.sanitizar(estado.jsonl, chave: chave), idsDasInteracoes: conversa.idsDasInteracoes,
            vereditosDeAudio: estado.vereditosDeAudio.map { VereditoDeAudio(idDaChamada: $0.idDaChamada, texto: SanitizadorDeChave.sanitizar($0.texto, chave: chave)) },
            audioDesligado: estado.motivoDoAudioDesligado, registros: estado.registros, provedor: rotulos.provedor)
    }

    /// O resultado de uma sessão de ferramentas simples: o último texto do modelo e o consumo do orçamento.
    struct ResultadoDaSessaoDeFerramentas: Sendable {
        let textoFinal: String
        let consumo: ConsumoDoOrcamento
    }

    /// O laço de ferramentas das sessões de DJ (Revisor, Compositor e Planejador do Set): o mesmo orçamento, o mesmo tratamento de erro do
    /// provedor, a mesma chave sanitizada nos logs e o mesmo lembrete de chamada malformada do `executar`, mas sem plano de remix, skills nem
    /// verificador. `executarFerramenta` devolve o texto do resultado (uma recusa começa com `{"error"`), e `terminou` interrompe até o lote em curso.
    static func conduzirFerramentas<C: ConversaV2>(
        _ inicial: C, chave: String, instrucao: String, pedido: String, ferramentas: [DeclaracaoDeFerramenta], orcamento: OrcamentoV2,
        aoRegistrarLog: RegistradorDeLog? = nil, aoChamarModelo: @Sendable () -> Void = {}, terminou: @Sendable () -> Bool,
        executarFerramenta: @Sendable (ChamadaDeFuncao) async -> String
    ) async throws -> ResultadoDaSessaoDeFerramentas {
        typealias Erro = ErroDoProvedor<C.Provedor>
        var conversa = inicial
        let rotulos = conversa.rotulos
        let log: @Sendable (String) -> Void = { aoRegistrarLog?(SanitizadorDeChave.sanitizar($0, chave: chave)) }
        conversa.anexarUsuario(pedido)
        var consumo = ConsumoDoOrcamento(limites: orcamento)
        var textoFinal = ""
        laco: while consumo.podeChamarModelo {
            try Task.checkCancellation()
            consumo.contarModelo()
            aoChamarModelo()
            log("\(rotulos.prefixo) chamada \(consumo.chamadasDeModelo) de \(consumo.limites.chamadasDeModelo): \(rotulos.chamada)")
            let turno: TurnoDoModelo
            do {
                turno = try await conversa.enviar(instrucao: instrucao, ferramentas: ferramentas, chave: chave)
            } catch is CancellationError {
                throw CancellationError()
            } catch let erro as Erro {
                let limpo = erro.sanitizado(chave: chave)
                log("Erro na \(C.Provedor.nomeDaAPI): \(limpo.errorDescription ?? String(describing: limpo))")
                throw limpo
            } catch {
                let mensagem = SanitizadorDeChave.sanitizar(error.localizedDescription, chave: chave)
                log("Erro na \(C.Provedor.nomeDaAPI): \(mensagem)")
                throw Erro.rede(mensagem)
            }
            conversa.registrarTurno(turno)
            log("\(rotulos.prefixo) resposta: \(turno.chamadas.count) chamada(s) de ferramenta")
            if !turno.texto.isEmpty { textoFinal = turno.texto }
            if turno.chamadaMalformada {
                conversa.anexarUsuario(PlanejadorGemini.lembreteDeChamada)
                continue laco
            }
            if turno.chamadas.isEmpty { break laco }
            for chamada in turno.chamadas {
                try Task.checkCancellation()
                let texto: String
                if consumo.contarExecucao() {
                    log("Ferramenta \(consumo.execucoesDeFerramenta) (\(chamada.nome))")
                    texto = await executarFerramenta(chamada)
                } else {
                    let erro = (try? JSONSerialization.data(withJSONObject: ["error": consumo.motivoDaRecusaDeExecucao])) ?? Data()
                    texto = String(decoding: erro, as: UTF8.self)
                }
                try Task.checkCancellation()
                if terminou() { break laco }
                conversa.anexarResultado(de: chamada, ResultadoDeFerramenta(texto: texto, aceita: !texto.hasPrefix(#"{"error""#)))
            }
        }
        try Task.checkCancellation()
        return ResultadoDaSessaoDeFerramentas(textoFinal: textoFinal, consumo: consumo)
    }

    private func log(_ mensagem: String, _ chave: String) {
        aoRegistrarLog?(SanitizadorDeChave.sanitizar(mensagem, chave: chave))
    }

    /// A linha de um turno do modelo no `sessao-llm.jsonl`.
    static func linhaDoModelo(numero: Int, turno: TurnoDoModelo?, erro: String?, duracao: Duration, rotulos: RotulosDaSessaoV2,
                              limpar: (String) -> String) -> JSONValor {
        let identificacao: [(String, JSONValor)] = [("tipo", "modelo")] + rotulos.camposDoModelo + [("numero", .inteiro(Int64(numero)))]
        var o = ObjetoJSON(identificacao)
        if let turno {
            o["id_da_interacao"] = turno.idDaInteracao.map { .texto(limpar($0)) } ?? .nulo
            o["chamadas"] = .textos(turno.chamadas.map { limpar($0.nome) })
            o["texto"] = .texto(FerramentasV2.cortar(limpar(turno.texto)))
            o["uso"] = turno.uso ?? .nulo
            o["motivo_de_fim"] = (turno.motivoDeFim ?? turno.motivoDeBloqueio).map { .texto(limpar($0)) } ?? .nulo
            o["malformada"] = .booleano(turno.chamadaMalformada)
        }
        if let erro { o["erro"] = .texto(FerramentasV2.cortar(limpar(erro))) }
        o["tempo_ms"] = .inteiro(Int64(duracao.components.seconds * 1000 + duracao.components.attoseconds / 1_000_000_000_000_000))
        return .objeto(o)
    }

    /// A linha de uma rejeição do juiz no `sessao-llm.jsonl`.
    static func linhaDoJuiz(motivo: String, rejeicao: Int, rotulos: RotulosDaSessaoV2) -> JSONValor {
        let pares: [(String, JSONValor)] = [("tipo", "juiz")] + rotulos.camposDoJuiz + [("motivo", .texto(motivo)), ("rejeicao", .inteiro(Int64(rejeicao)))]
        return .objeto(ObjetoJSON(pares))
    }
}
