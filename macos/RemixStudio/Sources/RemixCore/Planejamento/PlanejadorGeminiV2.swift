import Foundation

// Tarefa 40.2 (Componente 11, Algoritmo 8, Função 13, Requisitos 40.1 a 40.6 e 43.4): o planejador Gemini v2, com as skills e as ferramentas do
// v2, um orçamento por sessão e o critério de parada na ordem do Componente 11. Usa o mesmo transporte do clássico (Interactions API por padrão,
// `store=false` por padrão) e o mesmo `HistoricoDaSessao`. O clássico não muda: é a linha de base do A/B.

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
        let contexto = ContextoDaSessaoV2(analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares)
        return try await executarSessaoV2(contexto, prompt: Prompts.planejarV2(analise: analise, pedido: pedido, stems: stems, flags: flags,
                                                                                resumoDaLetra: resumoDaLetra(analise)),
                                          pedido: pedido, portoes: [], orcamento: orcamento)
    }

    /// A revisão com o relatório do verificador, numa sessão nova com o orçamento que sobrou (`restante`).
    public func revisarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, planoAtual: JSONValor, relatorio: RelatorioDoVerificador,
                          stems: Set<String>?, flags: Set<FlagDoMotor.ID>, limiares: Limiares, restante: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2 {
        let contexto = ContextoDaSessaoV2(analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares)
        let prompt = Prompts.revisarV2(analise: analise, pedido: pedido, planoAtual: planoAtual, relatorio: relatorio.paraDict(), stems: stems, flags: flags,
                                       resumoDaLetra: resumoDaLetra(analise))
        return try await executarSessaoV2(contexto, prompt: prompt, pedido: pedido, portoes: relatorio.portoes.map(\.id), orcamento: restante)
    }

    /// O Resumo da Letra para o pedido, quando há Letra Alinhada no job (feature da Letra, 8.2); `nil` sem letra deixa o pedido byte a byte como hoje.
    private func resumoDaLetra(_ analise: Analise) -> String? {
        ferramentas.letra.map { Prompts.resumoDaLetra($0, analise: analise) }
    }

    /// Algoritmo 8. O critério de parada, na ordem: cancelamento (sai como `CancellationError`), plano registrado e verificado, sem progresso, fim
    /// sem chamada de ferramenta e orçamento de modelo. O resultado é o melhor plano da sessão.
    func executarSessaoV2(_ contexto: ContextoDaSessaoV2, prompt: String, pedido: String, portoes: [String], orcamento: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2 {
        let chave = try cofre.chaveGemini()
        let catalogo = ferramentas.skills
        var historico = HistoricoDaSessao(guardarNoServidor: guardarNoServidor)
        historico.anexarEntrada(.entradaDoUsuario(texto: prompt))
        var consumo = ConsumoDoOrcamento(limites: orcamento)
        var estado = EstadoDaSessaoV2()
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

        laco: while consumo.podeChamarModelo {
            try Task.checkCancellation()
            let audio = ferramentas.audioLigado(estado)
            let planoDeInstrucoes = construtorDeInstrucoes.planejar(
                orcamento: consumo.limites, audio: audio, catalogo: catalogo,
                comBuscaRAG: ferramentas.rag != nil, comLetra: ferramentas.letra != nil, contextoRAG: contextoRAG
            )
            let requisicao = RequisicaoAoModelo(
                modelo: modelo.id, instrucaoDeSistema: planoDeInstrucoes.textoFinal,
                ferramentas: ferramentas.declaracoes(flags: contexto.flags, analise: contexto.analise, estado: estado), nivel: nivel,
                entradas: historico.entradasParaEnviar(), guardarNoServidor: historico.guardarNoServidor,
                interacaoAnterior: historico.interacaoAnteriorParaEnviar)
            consumo.contarModelo()
            let numero = consumo.chamadasDeModelo
            log("Gemini v2 chamada \(numero): \(modelo.id)\(nivel.map { " [thinking=\($0.rawValue)]" } ?? "") (\(guardarNoServidor ? "store=true" : "store=false"))", chave)
            let inicio = ContinuousClock.now
            let turno: TurnoDoModelo
            do {
                turno = try await transporte.enviar(requisicao, chave: chave)
            } catch is CancellationError {
                throw CancellationError()
            } catch let erro as ErroGemini {
                let limpo = erro.sanitizado(chave: chave)
                // Error Scenario 19: um 400 que cita o áudio desliga ouvir_previa na sessão, e o resultado volta só em texto
                if case .http(400, let mensagem) = limpo, audio, requisicao.entradas.contains(where: \.temAudio), Self.citaAudio(mensagem) {
                    estado.desligarAudio(motivo: mensagem)
                    historico.removerAudio()
                    esperandoVeredito = nil
                    estado.anotar(Self.linhaDoModelo(numero: numero, turno: nil, erro: mensagem, duracao: inicio.duration(to: .now), limpar: limpar))
                    log("Áudio recusado pelo Gemini (\(mensagem)); ouvir_previa desligada nesta sessão, resultado reenviado só em texto.", chave)
                    continue laco
                }
                log("Erro na API do Gemini: \(limpo.errorDescription ?? String(describing: limpo))", chave)
                throw limpo
            } catch {
                let mensagem = SanitizadorDeChave.sanitizar(error.localizedDescription, chave: chave)
                log("Erro na API do Gemini: \(mensagem)", chave)
                throw ErroGemini.rede(mensagem)
            }
            historico.registrarTurno(turno)
            estado.anotar(Self.linhaDoModelo(numero: numero, turno: turno, erro: nil, duracao: inicio.duration(to: .now), limpar: limpar))
            log("Gemini v2 resposta \(numero): \(turno.chamadas.count) chamada(s) de ferramenta\(turno.idDaInteracao.map { ", id=\($0)" } ?? "")", chave)
            if let id = esperandoVeredito, !turno.texto.isEmpty {
                estado.anotarVeredito(VereditoDeAudio(idDaChamada: id, texto: turno.texto))
                esperandoVeredito = nil
            }
            if turno.chamadaMalformada {
                historico.anexarEntrada(.entradaDoUsuario(texto: PlanejadorGemini.lembreteDeChamada))
                continue laco
            }
            if turno.chamadas.isEmpty {
                // um turno vazio ou bloqueado sem plano registrado é o erro do clássico; com plano, a sessão para como fim sem chamada
                if turno.texto.isEmpty, turno.passosBrutos.isEmpty || turno.motivoDeBloqueio != nil, estado.melhorPlano() == nil {
                    throw ErroGemini.semCandidato(motivo: (turno.motivoDeBloqueio ?? turno.motivoDeFim).map { SanitizadorDeChave.sanitizar($0, chave: chave) })
                }
                // Juiz anti-alucinação (inspirado em OnDeviceResponseJudge + BounceLedger):
                // se o modelo encerrou sem registrar nenhum plano alegando conclusão fantasma ou recusa falsa, pede correção dentro do orçamento.
                if let juiz, estado.registros.isEmpty, rejeicoes.podeRejeitar, consumo.podeChamarModelo, !turno.texto.isEmpty {
                    if await juiz.alegaTrabalhoConcluido(turno.texto), rejeicoes.registrar(.conclusaoFantasma) {
                        estado.anotar(.objeto(ObjetoJSON([("tipo", "juiz"), ("motivo", "conclusao_fantasma"), ("rejeicao", .inteiro(Int64(rejeicoes.total)))])))
                        log("Juiz anti-alucinação: resposta alegou conclusão sem chamar registrar_plano; solicitando correção.", chave)
                        historico.anexarEntrada(.entradaDoUsuario(texto: "Nenhum plano foi registrado ainda nesta sessão. Chame a ferramenta registrar_plano com o JSON completo do plano válido antes de encerrar."))
                        continue laco
                    }
                    if await juiz.recusaComoNaoSuportado(turno.texto), rejeicoes.registrar(.recusaFalsa) {
                        estado.anotar(.objeto(ObjetoJSON([("tipo", "juiz"), ("motivo", "recusa_falsa"), ("rejeicao", .inteiro(Int64(rejeicoes.total)))])))
                        log("Juiz anti-alucinação: recusa falsa detectada com ferramentas disponíveis; solicitando correção.", chave)
                        historico.anexarEntrada(.entradaDoUsuario(texto: "As ferramentas do estúdio estão disponíveis nesta sessão (obter_schema_plano, inspecionar_analise, carregar_skill e registrar_plano). Monte e registre um plano válido com registrar_plano."))
                        continue laco
                    }
                }
                motivo = .semChamada
                break laco
            }
            for chamada in turno.chamadas {
                let resultado = try await ferramentas.executar(chamada, contexto: contexto, estado: &estado, orcamento: &consumo)
                historico.anexarEntrada(.resultadoDeFuncao(id: chamada.id, nome: chamada.nome, texto: resultado.texto, audio: resultado.audio))
                if resultado.audio != nil { esperandoVeredito = chamada.id }
                log("Ferramenta \(consumo.execucoesDeFerramenta) (\(chamada.nome)): \(resultado.aceita ? "OK" : "recusada")", chave)
            }
            aoProgredir?(consumo.fracaoDoModelo)
            if estado.ultimoRegistroValidoEVerificado { motivo = .verificado; break laco }
            if estado.semProgresso { motivo = .semProgresso; break laco }
        }

        guard let melhor = estado.melhorPlano() else {
            throw PlanoInvalido(erros: estado.ultimosErros.isEmpty
                ? ["O Gemini encerrou sem registrar um plano válido via registrar_plano."]
                : estado.ultimosErros.map { SanitizadorDeChave.sanitizar($0, chave: chave) })
        }
        log("Gemini v2: sessão encerrada (\(motivo.rawValue)); plano do registro \(melhor.numero) de \(estado.registros.count).", chave)
        return ResultadoDoPlanejamentoV2(
            plano: melhor.plano, registro: melhor.numero, lint: melhor.lint, verificacao: melhor.verificacao, skills: estado.skillsUsadas, consumo: consumo,
            motivoDaParada: motivo, jsonl: SanitizadorDeChave.sanitizar(estado.jsonl, chave: chave), idsDasInteracoes: historico.idsDasInteracoes,
            vereditosDeAudio: estado.vereditosDeAudio.map { VereditoDeAudio(idDaChamada: $0.idDaChamada, texto: SanitizadorDeChave.sanitizar($0.texto, chave: chave)) },
            audioDesligado: estado.motivoDoAudioDesligado, registros: estado.registros)
    }

    /// O 400 fala do bloco de áudio (Error Scenario 19).
    static func citaAudio(_ mensagem: String) -> Bool {
        let m = mensagem.lowercased()
        return m.contains("audio") || m.contains("áudio") || m.contains("inline_data") || m.contains("mime")
    }

    private func log(_ mensagem: String, _ chave: String) {
        aoRegistrarLog?(SanitizadorDeChave.sanitizar(mensagem, chave: chave))
    }

    /// A linha de um turno do modelo no `sessao-llm.jsonl`.
    static func linhaDoModelo(numero: Int, turno: TurnoDoModelo?, erro: String?, duracao: Duration, limpar: (String) -> String) -> JSONValor {
        var o = ObjetoJSON([("tipo", "modelo"), ("numero", .inteiro(Int64(numero)))])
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
        return r
    }
}
