import Foundation

/// De onde vem o plano de um job que chega ao planejamento.
enum FonteDoPlano: Equatable {
    /// "Aplicar e renderizar": o plano editado à mão, validado antes do render.
    case edicao(JSONValor)
    /// "Renderizar" com uma versão já gravada: a pedida, ou a atual do projeto.
    case versao(Int)
    case regras
    /// O Gemini clássico, que pode revisar a partir da crítica.
    case classico
    /// O laço agêntico do v2 (o Gemini v2, o Claude pelo Claude Code ou a Meta), que pode revisar a partir do verificador.
    case agentico(TipoDePlanejador)

    /// "Renderizar" sem plano editado e sem versão cai no planejador escolhido, como "Gerar remix completo". O Automático usa o Gemini clássico
    /// com a chave dele e as regras sem ela; a chave só é consultada no Automático.
    static func para(_ acao: AcaoDoJob, opcoes: OpcoesDoJob, versaoAtual: Int?, temChaveGemini: () -> Bool) -> FonteDoPlano {
        if acao == .renderizar, let manual = opcoes.planoManual { return .edicao(manual) }
        if acao == .renderizar, let versao = opcoes.versaoDoPlano ?? versaoAtual { return .versao(versao) }
        var tipo = opcoes.planejador
        if tipo == .automatico { tipo = temChaveGemini() ? .gemini : .regras }
        switch tipo {
        case .regras: return .regras
        case .geminiV2, .claudeCode, .meta: return .agentico(tipo)
        default: return .classico
        }
    }
}

extension OpcoesDoJob {
    /// Se o job chama o planejador escolhido, e não um plano que já existe.
    func planeja(_ acao: AcaoDoJob, versaoAtual: Int?) -> Bool {
        switch acao {
        case .completo, .planejar: planoManual == nil
        case .renderizar: planoManual == nil && versaoDoPlano == nil && versaoAtual == nil
        default: false
        }
    }
}

/// Como uma versão do plano entra no projeto: a origem, quem planejou, por qual transporte e com que modelo, as skills e o resumo da letra.
struct Procedencia {
    let origem: OrigemDoPlano
    var planejador: String?
    var transporte: String?
    var modelo: String?
    var skills: [SkillRegistrada] = []
    var letra: ResumoDaLetraNaVersao?
    var trava: TravaDeSons?
}

/// O que o planejamento entrega ao resto do job.
struct PlanoDoJob {
    let dados: JSONValor
    /// Como gravar a versão do plano; `nil` quando o job usa uma versão que o projeto já tem (`versaoExistente`).
    let procedencia: Procedencia?
    let versaoExistente: Int?
    /// O Gemini clássico do job, para a revisão a partir da crítica.
    var llm: PlanejadorLLM?
    /// O planejador v2 do job, para a revisão a partir do verificador.
    var v2: Pipeline.JobDoV2?
    var sessaoV2: ResultadoDoPlanejamentoV2?
    var foraDoCatalogo: [SkillForaDoCatalogo] = []

    var ehEdicao: Bool { procedencia?.origem == .edicao }
}

extension Pipeline {
    /// O plano do job: o editado à mão, uma versão gravada ou o do planejador da fonte.
    func planejar(_ contexto: ContextoDoJob, analise: Analise, stems: StemsEncontrados,
                  sessaoDeSons: SessaoDeSonsDoJob? = nil) async throws -> PlanoDoJob {
        let opcoes = contexto.opcoes, eventos = contexto.eventos, disponiveis = stems.disponiveis
        let flagSons = opcoes.flags.contains(LimitesDoPlano.flagDosSons)
        switch FonteDoPlano.para(contexto.acao, opcoes: opcoes, versaoAtual: contexto.projeto.versaoAtual, temChaveGemini: { cofre.temChaveGemini() }) {
        case .edicao(let manual):
            let origem = opcoes.origemDoPlanoManual ?? .edicao
            eventos.yield(.etapa(origem == .edicao ? "Validando plano editado..." : "Validando o plano escrito na sessão do set...", faixa: .planejamento))
            return PlanoDoJob(dados: manual, procedencia: Procedencia(origem: origem, planejador: origem.rawValue, skills: opcoes.skillsDoPlanoManual),
                              versaoExistente: nil)
        case .versao(let numero):
            eventos.yield(.etapa("Usando plano atual do projeto...", faixa: .planejamento))
            return PlanoDoJob(dados: try await repositorio.carregarPlano(versao: numero, em: contexto.id), procedencia: nil, versaoExistente: numero)
        case .regras:
            let regras = try PlanejadorPorRegras(bpmAlvo: opcoes.bpmAlvo, estilo: opcoes.estilo)
            eventos.yield(.etapa("Montando plano determinístico (preset '\(opcoes.estilo)', \(String(format: "%g", opcoes.bpmAlvo)) BPM)...",
                                 faixa: .planejamento))
            let dados = regras.planejar(analise, stems: disponiveis, flags: opcoes.flags,
                                        retrato: flagSons ? sessaoDeSons?.retrato : nil,
                                        indiceDeCatalogo: flagSons ? sessaoDeSons?.indiceDeCatalogo : nil)
            return PlanoDoJob(dados: dados,
                              procedencia: Procedencia(origem: .regras, planejador: OrigemDoPlano.regras.rawValue), versaoExistente: nil)
        case .agentico(let tipo):
            // tarefa 40.5 (e 45.6): os detalhes da análise (em cache), as ferramentas com o motor e os stems do job, e a sessão do v2, do Gemini,
            // do Claude pelo Claude Code ou da Meta: o mesmo caminho daqui em diante
            let preparado = try await prepararV2(analise: analise, musica: contexto.musica, stems: stems, pastaDoProjeto: contexto.pastaDoProjeto,
                                                 opcoes: opcoes, tipo: tipo, projetoID: contexto.id, idiomaDaLetra: contexto.projeto.opcoes.idiomaDaLetra,
                                                 sessaoDeSons: sessaoDeSons, leitor: contexto.leitor, eventos)
            let planejadorV2 = preparado.job.planejador
            eventos.yield(.etapa("Pedindo arranjo ao \(planejadorV2.nomeParaOUsuario) (\(planejadorV2.rotuloDoModelo))...", faixa: .planejamento))
            let sessao = try await planejadorV2.planejarV2(analise, detalhes: preparado.job.detalhes, pedido: contexto.pedidoFinal, stems: disponiveis,
                                                           flags: opcoes.flags, limiares: preparado.job.limiares)
            eventos.yield(.log("\(planejadorV2.nomeParaOUsuario): sessão encerrada (\(sessao.motivoDaParada.rawValue)); "
                               + "\(sessao.consumo.chamadasDeModelo) chamadas do modelo e "
                               + "\(sessao.consumo.execucoesDeFerramenta) de ferramenta; plano do registro \(sessao.registro)."))
            let origem = planejadorV2.origemDoPlano
            let procedencia = Procedencia(origem: origem, planejador: origem.rawValue, transporte: planejadorV2.transporteGravado,
                                          modelo: planejadorV2.idDoModelo, skills: sessao.skills, letra: preparado.job.letra?.resumoParaVersao)
            return PlanoDoJob(dados: sessao.plano, procedencia: procedencia, versaoExistente: nil, v2: preparado.job, sessaoV2: sessao,
                              foraDoCatalogo: preparado.foraDoCatalogo)
        case .classico:
            let escolhido = try fabricaDoGemini(opcoes) { eventos.yield(.log($0)) }
            eventos.yield(.etapa("Pedindo arranjo ao Gemini (\(escolhido.rotulo))...", faixa: .planejamento))
            let dados = try await escolhido.planejador.planejar(analise, pedido: contexto.pedidoFinal, stems: disponiveis)
            let procedencia = Procedencia(origem: .gemini, planejador: "gemini", transporte: TipoDeTransporte.interactions.rawValue,
                                          modelo: escolhido.modelo)
            return PlanoDoJob(dados: dados, procedencia: procedencia, versaoExistente: nil, llm: escolhido)
        }
    }

    /// O plano aprovado pela validação e gravado como versão do projeto (a não ser que já seja uma). Um plano editado que não passa é
    /// `planoEditadoInvalido`; um planejado, `PlanoInvalido`. Devolve os avisos da validação e o número da versão.
    func validarEGravar(_ planejado: PlanoDoJob, contexto: ContextoDoJob, analise: Analise,
                        stems: Set<String>, sessaoDeSons: SessaoDeSonsDoJob? = nil) async throws -> (avisos: [String], versao: Int?) {
        let ctxSons: ContextoDeValidacaoDeSons? = (contexto.opcoes.flags.contains(LimitesDoPlano.flagDosSons) && sessaoDeSons != nil)
            ? ContextoDeValidacaoDeSons(retrato: sessaoDeSons!.retrato, trava: sessaoDeSons!.trava)
            : nil
        let validacao = validarPlano(planejado.dados, analise: analise, stems: stems, flags: contexto.opcoes.flags, sons: ctxSons)
        guard validacao.ok else {
            if planejado.ehEdicao { throw ErroDoPipeline.planoEditadoInvalido(validacao.erros) }
            throw PlanoInvalido(erros: validacao.erros)
        }
        for aviso in validacao.avisos { contexto.eventos.yield(.log("Aviso: \(aviso)")) }
        guard var procedencia = planejado.procedencia else { return (validacao.avisos, planejado.versaoExistente) }
        if contexto.opcoes.flags.contains(LimitesDoPlano.flagDosSons), let sessaoDeSons, let dec = try? Plano(json: planejado.dados) {
            procedencia.trava = montarTravaDaVersao(plano: dec, analise: analise, sessao: sessaoDeSons)
        }
        return (validacao.avisos, try await gravarVersao(planejado.dados, procedencia, contexto))
    }

    /// Monta a Trava de Sons da versão gravada sem exigir decodificação completa dos arquivos (Requisito 13.1, 13.2).
    func montarTravaDaVersao(plano: Plano, analise: Analise, sessao: SessaoDeSonsDoJob) -> TravaDeSons {
        let retrato = sessao.retrato
        var itens: [ItemDaTravaDeSons] = []
        var loopsPorSecao: [String: [String]] = [:]
        var timbresResolvidos: [String: String] = [:]
        let acordes = PerfilHarmonico.acordesPorSecao(analise: analise, detalhes: nil, flags: [], transporSemitons: plano.transporSemitons)
        let tomEfetivo = PerfilHarmonico.tomEfetivo(tomDoPlano: plano.tom, analise: analise, transporSemitons: plano.transporSemitons)
        var instrumentos = Set<String>()
        var baixos = Set<String>()

        for secao in plano.secoes {
            for s in secao.sintes { instrumentos.insert(s.instrumento.rawValue) }
            if !secao.baixo.padrao.isEmpty { baixos.insert(secao.baixo.timbre.rawValue) }
            guard !secao.loops.isEmpty else { continue }
            loopsPorSecao[secao.nome] = secao.loops.map(\.id)
            for l in secao.loops {
                guard let r = retrato.porID[l.id] else { continue }
                let papel = l.papel ?? r.papelPadrao ?? .textura
                var shift = 0
                if papel.ehTonal, let perfil = PerfilHarmonico.obterOuCalcular(recurso: r, indice: sessao.indiceDeCatalogo), !perfil.isEmpty {
                    let acs = analise.secao(secao.fonte).flatMap { acordes[$0.id] } ?? []
                    shift = PerfilHarmonico.melhorTransposicao(perfil: perfil, acordesPorSecao: [acs], tomEfetivo: tomEfetivo, papel: papel).shift
                }
                itens.append(TravaDeSons.item(de: r, bpmPlano: plano.bpm, transposicao: shift, papel: papel))
            }
        }
        for inst in instrumentos.sorted() {
            let id = plano.timbres?.sintes?[inst] ?? RanqueadorDeSons.candidatosDeTimbre(instrumento: inst, kit: plano.kit, no: retrato).first?.id ?? "sintese"
            timbresResolvidos["sintes.\(inst)"] = id
            if let r = retrato.porID[id] { itens.append(TravaDeSons.item(de: r, bpmPlano: nil)) }
        }
        for bx in baixos.sorted() {
            let id = plano.timbres?.baixo?[bx] ?? RanqueadorDeSons.candidatosDeTimbre(instrumento: bx, kit: plano.kit, no: retrato).first?.id ?? "sintese"
            timbresResolvidos["baixo.\(bx)"] = id
            if let r = retrato.porID[id] { itens.append(TravaDeSons.item(de: r, bpmPlano: nil)) }
        }
        let kitID = plano.timbres?.bateria ?? RanqueadorDeSons.candidatosDeKit(kit: plano.kit, no: retrato).first?.id ?? "sintese"
        timbresResolvidos["bateria"] = kitID
        if let r = retrato.porID[kitID] { itens.append(TravaDeSons.item(de: r, bpmPlano: nil, sha256: "")) }
        var vistos = Set<String>()
        let unicos = itens.filter { vistos.insert("\($0.id)|\($0.papel?.rawValue ?? "")").inserted }
        return TravaDeSons(
            assinaturaCatalogo: retrato.assinatura,
            itens: unicos,
            loopsPorSecao: loopsPorSecao.isEmpty ? nil : loopsPorSecao,
            timbresResolvidos: timbresResolvidos.isEmpty ? nil : timbresResolvidos
        )
    }

    /// Grava o plano como versão nova do projeto, com as flags conferidas do job; devolve o número dela.
    func gravarVersao(_ dados: JSONValor, _ procedencia: Procedencia, _ contexto: ContextoDoJob, reparos: [ReparoAplicado] = []) async throws -> Int {
        try await repositorio.salvarVersaoDoPlano(dados, origem: procedencia.origem, planejador: procedencia.planejador, transporte: procedencia.transporte,
                                                  modelo: procedencia.modelo, skills: procedencia.skills, flagsEfetivas: contexto.flagsDaVersao,
                                                  reparos: reparos, letra: procedencia.letra, trava: procedencia.trava, em: contexto.id).numero
    }
}

extension Pipeline {
    // MARK: O preparo do v2

    /// O preparo do planejador v2 (tarefa 40.5): os detalhes da análise, uma vez por análise e em cache, com a grade neural e o pitch vocal das
    /// flags (os mesmos que o render final recebe, para as prévias e a verificação do agente medirem o que vai ser exportado); os stems do render
    /// para as prévias e a verificação; o catálogo de skills (as de fora vão para o log); e o planejador da fábrica. Sem os detalhes (o motor
    /// recusou), o v2 segue sem eles: o lint e o verificador não rodam as regras que os leem.
    func prepararV2(analise: Analise, musica: URL, stems: StemsEncontrados, pastaDoProjeto: URL, opcoes: OpcoesDoJob, tipo: TipoDePlanejador,
                    projetoID: Projeto.ID, idiomaDaLetra: String?, sessaoDeSons: SessaoDeSonsDoJob? = nil, leitor: LeitorDeAudio,
                    _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> (job: JobDoV2, foraDoCatalogo: [SkillForaDoCatalogo]) {
        let preparo = try await prepararFerramentasV2(analise: analise, musica: musica, stems: stems, pastaDoProjeto: pastaDoProjeto, opcoes: opcoes,
                                                      audioExperimental: tipo == .geminiV2 && opcoes.audioExperimental, projetoID: projetoID,
                                                      idiomaDaLetra: idiomaDaLetra, sessaoDeSons: sessaoDeSons, leitor: leitor, eventos)
        let faixa = FaixaDeProgresso.planejamento
        let log: @Sendable (String) -> Void = { eventos.yield(.log($0)) }
        let progresso: @Sendable (Double) -> Void = { eventos.yield(.progresso(faixa.fracaoGlobal($0))) }
        let planejador: any PlanejadorAgentico = switch tipo {
        case .claudeCode: try fabricaDoClaudeCode(opcoes, preparo.ferramentas, log, progresso)
        case .meta: try fabricaDoMeta(opcoes, preparo.ferramentas, log, progresso)
        default: try fabricaDoGeminiV2(opcoes, preparo.ferramentas, log, progresso)
        }
        return (JobDoV2(planejador: planejador, detalhes: preparo.detalhes, limiares: preparo.limiares, letra: preparo.ferramentas.letra,
                        stems: preparo.stems), preparo.ferramentas.skills.foraDoCatalogo)
    }

    /// As ferramentas do v2 com o que elas leem, sem o planejador: o preparo comum ao job do v2 e ao remix escrito dentro da sessão do set.
    struct PreparoDasFerramentasV2 {
        let ferramentas: FerramentasV2
        let detalhes: DetalhesDaAnalise?
        let limiares: Limiares
        let stems: StemsDoRender
    }

    func prepararFerramentasV2(analise: Analise, musica: URL, stems: StemsEncontrados, pastaDoProjeto: URL, opcoes: OpcoesDoJob,
                               audioExperimental: Bool, projetoID: Projeto.ID, idiomaDaLetra: String?, sessaoDeSons: SessaoDeSonsDoJob?,
                               leitor: LeitorDeAudio, _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> PreparoDasFerramentasV2 {
        eventos.yield(.etapa("Calculando os detalhes da análise para o planejador v2...", faixa: .planejamento))
        let vocal = stems.pasta.appendingPathComponent("vocals.wav")
        // a letra (Whisper, no Neural Engine e na GPU), o catálogo de skills e o RAG (SQLite) não disputam a fila do motor: rodam enquanto ele
        // calcula os detalhes, a grade e o pitch (item 1.3 do mapeamento de 22/12). A ordem dos logs de cada um continua a mesma.
        async let letraDoJob = etapaDaLetra(analise: analise, voz: vocal, projetoID: projetoID, idiomaDaLetra: idiomaDaLetra, opcoes: opcoes,
                                            faixa: .planejamento, eventos)
        async let conhecimento = prepararConhecimentoDoV2(eventos)
        var detalhes = try await detalhesDoJob(analise: analise, musica: musica, stems: stems, semEles: "o planejador v2 segue sem eles",
                                               leitor: leitor, eventos)
        // a mesma ordem do render sem o v2: a grade e depois o pitch vocal
        if opcoes.flags.contains("F-GRADE-NEURAL"), let lidos = detalhes {
            detalhes = try await comGradeNeural(lidos, analise: analise, musica: musica, stems: stems, faixa: .planejamento, leitor: leitor, eventos)
        }
        if opcoes.flags.contains("F-CHOPS-PITCH-NEURAL"), let lidos = detalhes {
            detalhes = try await comPitchVocal(lidos, vocal: vocal, faixa: .planejamento, leitor: leitor, eventos)
        }
        // a harmonia vai sempre: as revisões do v2 podem pedir `harmonia_original`, e o render do job usa estes mesmos stems
        let stemsDoRender = try await carregarStemsDoRender(stems, comHarmonia: true, flags: opcoes.flags, pastaDoProjeto: pastaDoProjeto,
                                                            leitor: leitor)
        await leitor.esvaziar()
        let (catalogo, limiares, rag) = try await conhecimento
        let letra = try await letraDoJob
        let retratoSons: RetratoDoCatalogo? = (opcoes.flags.contains(LimitesDoPlano.flagDosSons) && (sessaoDeSons?.retrato.recursos.isEmpty == false))
            ? sessaoDeSons?.retrato
            : nil
        let ferramentas = FerramentasV2(
            motor: MotorDasFerramentasNativo(motor: motor, analise: analise, stems: stemsDoRender, flags: opcoes.flags, detalhes: detalhes,
                                             limiteDeMemoriaMB: limiteDeMemoriaMB,
                                             pesosDeSaturacao: try await pesosDeSaturacaoDoJob(opcoes.flags, log: nil),
                                             sessaoDeSons: sessaoDeSons),
            skills: catalogo, audioExperimental: audioExperimental, rag: rag, letra: letra,
            retratoDeSons: retratoSons)
        return PreparoDasFerramentasV2(ferramentas: ferramentas, detalhes: detalhes, limiares: limiares, stems: stemsDoRender)
    }
}

extension Pipeline {
    /// O catálogo de skills (as de fora vão para o log), os limiares e o RAG local do v2. Sem o RAG, o v2 segue sem a busca local.
    func prepararConhecimentoDoV2(_ eventos: AsyncStream<EventoDoJob>.Continuation) async throws
        -> (catalogo: CatalogoDeSkills, limiares: Limiares, rag: ServicoRAGLocal?) {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        for fora in catalogo.foraDoCatalogo { eventos.yield(.log(fora.mensagem)) }
        let limiares = try self.limiares ?? Limiares.doBundle()
        let rag: ServicoRAGLocal?
        do {
            let servico = try ServicoRAGLocal(bancoURL: caches.arquivoBancoRAG)
            let flagsDoCatalogo = (try? MotorNativo.catalogoDeFlags()) ?? []
            let stats = try await servico.inicializar(catalogo: catalogo, limiares: limiares, flags: flagsDoCatalogo)
            eventos.yield(.log("RAG local pronto: \(stats.totalTrechos) trechos (\(stats.carregadoDoCache ? "cache SQLite" : "indexados agora"))."))
            rag = servico
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Aviso: RAG local indisponível (\(Self.descrever(error))); seguindo sem busca local."))
            rag = nil
        }
        return (catalogo, limiares, rag)
    }
}
