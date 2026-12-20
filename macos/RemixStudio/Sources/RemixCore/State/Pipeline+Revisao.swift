import Foundation

// Depois do render inicial: a revisão pela crítica (Gemini clássico), o verificador com reparo (Algoritmo 10) e a revisão do v2 a partir dele
// (Error Scenario 17). Cada uma recebe o render que o job vai entregar e o troca pelo dela quando é aceita.

/// Os portões do verificador para um plano e o render dele.
typealias VerificacaoDoRender = (JSONValor, RenderCriticado) throws -> RelatorioDoVerificador

extension Pipeline {
    /// A revisão pela crítica: opcional, só com o Gemini clássico do job e com a crítica reprovando. Se a revisão não passa na validação ou o
    /// re-render falha, fica o render inicial, com o motivo no log; o cancelamento passa adiante.
    func revisarPelaCritica(_ estado: inout EstadoDoRender, planejado: PlanoDoJob, contexto: ContextoDoJob, analise: Analise, stems: Set<String>,
                            filtro: String, renderizador: RenderizadorDoJob, sessaoDeSons: SessaoDeSonsDoJob? = nil) async throws {
        guard contexto.opcoes.revisar, !estado.relatorio.ok, let llm = planejado.llm else { return }
        let eventos = contexto.eventos
        let flagSons = contexto.opcoes.flags.contains(LimitesDoPlano.flagDosSons)
        let ctxSons: ContextoDeValidacaoDeSons? = (flagSons && sessaoDeSons != nil)
            ? ContextoDeValidacaoDeSons(retrato: sessaoDeSons!.retrato, trava: sessaoDeSons!.trava)
            : nil
        eventos.yield(.etapa("Revisando plano com \(llm.rotulo) a partir da crítica...", faixa: .revisao))
        do {
            let revisado = try await llm.planejador.revisar(analise, pedido: contexto.pedidoFinal, planoAtual: estado.dados,
                                                            relatorio: estado.relatorio.paraDict(), stems: stems)
            let validacao = validarPlano(revisado, analise: analise, stems: stems, flags: contexto.opcoes.flags, sons: ctxSons)
            guard validacao.ok else { throw PlanoInvalido(erros: validacao.erros) }
            estado.plano = try Self.planosDoRender(revisado, filtro: filtro).render
            eventos.yield(.etapa("Re-renderizando plano revisado...", fracao: 0.92))
            let (renderNovo, relNovo, travaNova) = try await renderizador.renderizar(estado.plano, faixa: .revisao)
            estado.render = renderNovo
            estado.relatorio = relNovo
            if flagSons { estado.travaEfetiva = travaNova }
            estado.dados = revisado
            var proc = Procedencia(origem: .revisao, planejador: "gemini",
                                   transporte: TipoDeTransporte.interactions.rawValue, modelo: llm.modelo)
            if flagSons { proc.trava = travaNova }
            estado.numeroDaVersao = try await gravarVersao(revisado, proc, contexto)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Revisão automática ignorada (\(Self.descrever(error))); mantido render inicial."))
        }
    }

    /// O verificador com reparo (Algoritmo 10, tarefa 33.7), só no render inteiro, porque os portões conferem o remix todo. Com o v2 ele roda
    /// sempre, e a revisão do v2 parte do relatório dele. Com ou sem o v2, ele lê os detalhes que o render recebeu (os mesmos do MIDI): sem eles
    /// (sem flags e sem o v2), o portão do atraso da grade não roda. Um portão duro que os reparos não resolvem derruba o job, com o plano e as
    /// opções no log (Error Scenarios 12 e 18).
    func verificarComReparo(_ estado: inout EstadoDoRender, resultado: inout ResultadoDoJob, planejado: PlanoDoJob, contexto: ContextoDoJob,
                            analise: Analise, stems: Set<String>, filtro: String, renderizador: RenderizadorDoJob,
                            sessaoDeSons: SessaoDeSonsDoJob? = nil) async throws {
        let opcoes = contexto.opcoes, eventos = contexto.eventos, v2 = planejado.v2
        let flagSons = opcoes.flags.contains(LimitesDoPlano.flagDosSons)
        let deveVerificar = opcoes.verificar || v2 != nil
        if deveVerificar && !filtro.isEmpty {
            eventos.yield(.log("Verificador desligado no preview parcial: ele confere o render inteiro."))
            return
        }
        guard deveVerificar else { return }
        eventos.yield(.etapa("Conferindo o render nos portões do verificador...", faixa: .critica))
        let limiares = try self.limiares ?? Limiares.doBundle()
        let verificador = Verificador()
        let detalhes = renderizador.opcoes.detalhes
        func verificarRender(_ planoJSON: JSONValor, _ feito: (render: ResultadoDoRender, relatorio: RelatorioCritica, trava: TravaDeSons)) throws -> RelatorioDoVerificador {
            guard let metricas = feito.render.metricasV2 else { throw ErroDoMotor.interno("O render não trouxe as métricas v2 para o verificador.") }
            return try verificador.verificar(metricas, master: SinalDoMaster(feito.render.master), plano: try Plano(json: planoJSON), analise: analise,
                                             detalhes: detalhes, limiares: limiares)
        }
        let travaInicial = estado.travaEfetiva ?? TravaDeSons(assinaturaCatalogo: "", itens: [])
        do {
            let laco = try await LacoDeVerificacao.executar(
                plano: estado.dados,
                render: (render: estado.render, relatorio: estado.relatorio, trava: travaInicial),
                relatorio: try verificarRender(estado.dados, (estado.render, estado.relatorio, travaInicial)),
                analise: analise, stems: stems, flags: opcoes.flags,
                retrato: flagSons ? sessaoDeSons?.retrato : nil,
                indiceDeCatalogo: flagSons ? sessaoDeSons?.indiceDeCatalogo : nil,
                detalhes: detalhes,
                trava: sessaoDeSons?.trava,
                renderizar: { novo in
                    eventos.yield(.etapa("Reparando o plano e renderizando de novo...", faixa: .revisao))
                    return try await renderizador.renderizar(try Plano(json: novo), faixa: .revisao)
                },
                verificar: verificarRender)
            for rodada in laco.aceitas {
                var proc = Procedencia(origem: .reparo, planejador: "verificador", letra: v2?.letra?.resumoParaVersao)
                if flagSons { proc.trava = rodada.render.trava }
                estado.numeroDaVersao = try await gravarVersao(rodada.plano, proc, contexto, reparos: rodada.reparos)
                for reparo in rodada.reparos { eventos.yield(.log("Reparo (\(reparo.portao)): \(reparo.edicao)")) }
            }
            estado.dados = laco.plano
            estado.plano = try Plano(json: estado.dados)
            estado.render = laco.render.render
            estado.relatorio = laco.render.relatorio
            if flagSons { estado.travaEfetiva = laco.render.trava }
            for portao in laco.relatorio.portoes {
                eventos.yield(.log("Verificador: \(portao.id) \(portao.reprova ? "reprovou" : "avisou") (seções \(portao.secoes.map(String.init).joined(separator: ", ")))."))
            }
            estado.relatorioDoVerificador = laco.relatorio
            if let job = v2, let sessao = resultado.sessaoV2, !laco.relatorio.aprovado {
                try await revisarPeloVerificador(&estado, resultado: &resultado, job: job, sessao: sessao, relatorio: laco.relatorio, contexto: contexto,
                                                 analise: analise, stems: stems, renderizador: renderizador,
                                                 sessaoDeSons: sessaoDeSons, verificar: verificarRender)
            }
        } catch let erro as ErroDoVerificador {
            // Error Scenarios 12 e 18: o log guarda o plano e as opções (nunca o áudio) para reproduzir o caso num teste
            if case .portaoDuro(_, _, let planoReprovado, let relatorioReprovado) = erro {
                eventos.yield(.log("Plano do render reprovado: \(EscritorJSON.escrever(planoReprovado, indentacao: nil))"))
                eventos.yield(.log("Opções do render reprovado: buses \(renderizador.opcoes.buses), métricas v2, flags \(renderizador.opcoes.flags.sorted())"))
                eventos.yield(.log("Relatório do verificador: \(EscritorJSON.escrever(relatorioReprovado.paraDict(), indentacao: nil))"))
            }
            throw erro
        }
    }

    /// Error Scenario 17: com o v2 e orçamento restante, a revisão parte do relatório do verificador e só fica se reduz a dívida sem portão duro
    /// reprovado. Qualquer erro dela (inclusive do verificador) deixa o render verificado, com o motivo no log; o cancelamento passa adiante.
    func revisarPeloVerificador(_ estado: inout EstadoDoRender, resultado: inout ResultadoDoJob, job: JobDoV2, sessao: ResultadoDoPlanejamentoV2,
                                relatorio: RelatorioDoVerificador, contexto: ContextoDoJob, analise: Analise, stems: Set<String>,
                                renderizador: RenderizadorDoJob, sessaoDeSons: SessaoDeSonsDoJob? = nil,
                                verificar: (JSONValor, (render: ResultadoDoRender, relatorio: RelatorioCritica, trava: TravaDeSons)) throws -> RelatorioDoVerificador) async throws {
        let opcoes = contexto.opcoes, eventos = contexto.eventos
        let flagSons = opcoes.flags.contains(LimitesDoPlano.flagDosSons)
        let ctxSons: ContextoDeValidacaoDeSons? = (flagSons && sessaoDeSons != nil)
            ? ContextoDeValidacaoDeSons(retrato: sessaoDeSons!.retrato, trava: sessaoDeSons!.trava)
            : nil
        let restante = opcoes.orcamentoV2.limitado.restante(depois: sessao.consumo)
        guard restante.chamadasDeModelo > 0 else {
            eventos.yield(.log("Revisão do v2 sem orçamento de modelo; mantido o render verificado."))
            return
        }
        eventos.yield(.etapa("Revisando o plano com o \(job.planejador.nomeParaOUsuario) a partir do verificador...", faixa: .revisao))
        do {
            let revisao = try await job.planejador.revisarV2(analise, detalhes: job.detalhes, pedido: contexto.pedidoFinal, planoAtual: estado.dados,
                                                             relatorio: relatorio, stems: stems, flags: opcoes.flags, limiares: job.limiares,
                                                             restante: restante)
            resultado.revisaoV2 = revisao
            let validacao = validarPlano(revisao.plano, analise: analise, stems: stems, flags: opcoes.flags, sons: ctxSons)
            guard validacao.ok else { throw PlanoInvalido(erros: validacao.erros) }
            let planoRevisado = try Plano(json: revisao.plano)
            let feito = try await renderizador.renderizar(planoRevisado, faixa: .revisao)
            let relatorioRevisado = try verificar(revisao.plano, feito)
            if !relatorioRevisado.temPortaoDuroReprovado, relatorioRevisado.divida < relatorio.divida {
                estado.dados = revisao.plano
                estado.plano = planoRevisado
                estado.render = feito.render
                estado.relatorio = feito.relatorio
                if flagSons { estado.travaEfetiva = feito.trava }
                estado.relatorioDoVerificador = relatorioRevisado
                var procedencia = Procedencia(origem: .revisao, planejador: job.planejador.origemDoPlano.rawValue, transporte: job.planejador.transporteGravado,
                                              modelo: job.planejador.idDoModeloDaRevisao, skills: revisao.skills, letra: job.letra?.resumoParaVersao)
                if flagSons { procedencia.trava = feito.trava }
                estado.numeroDaVersao = try await gravarVersao(revisao.plano, procedencia, contexto)
            } else {
                eventos.yield(.log("Revisão do v2 ignorada (não reduziu a dívida do verificador sem portão duro); mantido o render anterior."))
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Revisão automática ignorada (\(Self.descrever(error))); mantido render inicial."))
        }
    }
}
