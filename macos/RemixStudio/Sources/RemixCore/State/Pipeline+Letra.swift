import Foundation

// A Etapa da Letra (feature da Letra, Componente 8): no "Só analisar" e no preparo do v2, e a Letra Alinhada guardada para reabrir o projeto.

extension Pipeline {
    /// Alguma seção da análise tem voz suficiente para valer a pena transcrever (R: `Secao.vocal >= 0,1`).
    static func precisaTranscrever(_ analise: Analise) -> Bool { analise.secoes.contains { $0.vocal >= 0.1 } }

    /// A Etapa da Letra (Componente 8): respeita a Chave da Letra, transcreve (ou reaproveita o cache) e alinha. `nil` quando a Chave está desligada,
    /// não há voz nem Letra Colada, o transcritor está indisponível ou o idioma não foi decidido — o job segue sem letra, com log, nunca erro (R1.6).
    /// Só o cancelamento sobe como `CancellationError`, e nele nada é gravado no cache.
    func etapaDaLetra(analise: Analise, voz: URL, projetoID: Projeto.ID, idiomaDaLetra: String?, opcoes: OpcoesDoJob,
                      faixa faixaDaLetra: FaixaDeProgresso, _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> LetraAlinhada? {
        guard opcoes.letraParaOPlanejador else { return nil }                        // R9.4: Chave desligada
        let colada = repositorio.lerLetraColada(projetoID)
        let coladaLinhas = colada.map(LetraColada.ler) ?? []
        guard Self.precisaTranscrever(analise) || !coladaLinhas.isEmpty else { return nil }   // R1.9: sem voz nem colada
        let transcritor = fabricaDoTranscritor()
        let id = transcritor.identificador
        let cache = CacheDaLetra(caches: caches)

        func alinharSoColada() -> LetraAlinhada? {
            guard !coladaLinhas.isEmpty else { return nil }
            return AlinhadorDaLetra.alinhar(transcricao: nil, analise: analise, colada: coladaLinhas, idioma: "", como: .unico, transcritor: id)
        }

        guard await transcritor.disponivel() else {                                  // R1.4 / R5.13
            eventos.yield(.log("Letra: transcritor de voz indisponível; seguindo \(coladaLinhas.isEmpty ? "sem letra" : "só com a letra colada")."))
            return alinharSoColada()
        }
        let preferencia: PreferenciaDeIdioma = idiomaDaLetra.map { .fixo($0) } ?? .automatico
        let decisao: EscolhaDoIdioma.Resultado
        do {
            decisao = try await EscolhaDoIdioma.decidir(preferencia: preferencia, colada: colada, transcritor: transcritor,
                                                        voz: voz, analise: analise, cache: cache)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            eventos.yield(.log("Letra: escolha do idioma falhou (\(Self.descrever(error))); seguindo \(coladaLinhas.isEmpty ? "sem letra" : "só com a letra colada")."))   // R1.6
            return alinharSoColada()
        }
        guard let idioma = decisao.idioma else {                                     // R3.9 / R1.5
            eventos.yield(.log("Letra: idioma não decidido; seguindo \(coladaLinhas.isEmpty ? "sem letra" : "só com a letra colada")."))
            return alinharSoColada()
        }

        var transcricao: TranscricaoDaVoz?
        if Self.precisaTranscrever(analise) {
            eventos.yield(.etapa("Transcrevendo a voz para a letra...", faixa: faixaDaLetra))
            let progresso: @Sendable (Double) -> Void = { f in eventos.yield(.progresso(faixaDaLetra.fracaoGlobal(f))) }
            do {
                if let doCache = try cache.lerTranscricao(voz: voz, transcritor: id, idioma: idioma) {
                    transcricao = doCache
                } else if let nova = try await transcritor.transcrever(voz, idioma: idioma, progresso: progresso) {
                    try Task.checkCancellation()                                      // R2.3: um cancelamento no fim não grava cache nem usa o parcial
                    _ = try? cache.gravarTranscricao(nova, voz: voz, transcritor: id)
                    transcricao = nova
                }
            } catch is CancellationError {
                throw CancellationError()                                             // R2.3: cancelamento sobe; nada gravado
            } catch {
                if Task.isCancelled { throw CancellationError() }
                eventos.yield(.log("Letra: transcrição falhou (\(Self.descrever(error))); seguindo \(coladaLinhas.isEmpty ? "sem letra" : "só com a letra colada")."))   // R1.6
            }
        }
        guard transcricao != nil || !coladaLinhas.isEmpty else { return nil }

        let letra = AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: analise, colada: coladaLinhas,
                                             idioma: idioma, como: decisao.como, transcritor: id)
        eventos.yield(.log("Letra: \(letra.origem.rawValue), idioma \(letra.idioma), como \(letra.comoEscolhido.rawValue); "
                           + "\(letra.numeroDePalavras) palavras, \(letra.linhas.count) linhas, \(letra.ganchos.count) ganchos."))
        return letra
    }

    /// A Letra Alinhada montada sem job, para a Tela de Análise (R11.6): a Transcrição do cache (se houver) + a Letra Colada, pelo Alinhador —
    /// espelha `analiseEmCache`. Nunca transcreve. `nil` sem análise em cache, ou sem transcrição nem colada.
    public func letraEmCache(de projeto: Projeto) -> LetraAlinhada? {
        estadoEmCache(de: projeto)?.letra
    }

    /// A abertura usa a mesma leitura da análise e a mesma pasta de stems para alinhar a letra.
    public func estadoEmCache(de projeto: Projeto) -> (analise: Analise, stems: Set<String>, letra: LetraAlinhada?)? {
        guard let (analise, stems) = lerAnaliseEStems(de: projeto) else { return nil }
        let voz = stems.pasta.appendingPathComponent("vocals.wav")
        return (analise, stems.disponiveis, letraEmCache(de: projeto, analise: analise, voz: voz))
    }

    private func letraEmCache(de projeto: Projeto, analise: Analise, voz: URL) -> LetraAlinhada? {
        let colada = repositorio.lerLetraColada(projeto.id)
        let coladaLinhas = colada.map(LetraColada.ler) ?? []
        let id = fabricaDoTranscritor().identificador
        let cache = CacheDaLetra(caches: caches)
        let decisao = try? cache.lerDecisaoDeIdioma(voz: voz, transcritor: id)
        let idioma = projeto.opcoes.idiomaDaLetra ?? decisao?.idioma
        let transcricao: TranscricaoDaVoz? = idioma.flatMap { try? cache.lerTranscricao(voz: voz, transcritor: id, idioma: $0) }
        guard transcricao != nil || !coladaLinhas.isEmpty else { return nil }
        let como: ComoEscolhido = projeto.opcoes.idiomaDaLetra != nil ? .fixado : (decisao?.como ?? .unico)
        return AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: analise, colada: coladaLinhas,
                                        idioma: idioma ?? "", como: como, transcritor: id)
    }
}
