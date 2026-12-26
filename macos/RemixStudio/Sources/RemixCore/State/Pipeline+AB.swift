import Foundation

// O preparo do A/B (tarefa 31.2; as flags de cada lado desde o A/B das flags, 34.3 a 36.16).

extension Pipeline {
    /// Renderiza, um por vez, cada lado de cada música (a versão do plano com as flags do lado) e prepara a sessão (recorte, medição, igualação
    /// e sorteio). As flags são conferidas no catálogo do motor antes de qualquer render. Com flags diferentes nos dois lados, um trecho que sai
    /// igual, amostra por amostra, recusa a sessão e diz em que músicas: um ensaio assim gasta a escuta à toa.
    func prepararAB(_ pedido: PedidoDeVersoesAB?, _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> ResultadoDoJob {
        guard let pedido, !pedido.musicas.isEmpty else { throw ErroDePreparoAB.pedidoInvalido("O pedido da sessão A/B não tem nenhuma música.") }
        let catalogo = try MotorNativo.catalogoDeFlags()
        let flagsDaBase = try FlagDoMotor.efetivas(pedido.flagsDaLinhaDeBase, catalogo: catalogo)
        let flagsDaCandidata = try FlagDoMotor.efetivas(pedido.flagsDaCandidata, catalogo: catalogo)
        let origemDaBase = OrigemAB(flags: flagsDaBase, plano: pedido.rotuloDaLinhaDeBase)
        let origemDaCandidata = OrigemAB(flags: flagsDaCandidata, plano: pedido.rotuloDaCandidata)
        guard origemDaBase != origemDaCandidata else { throw ErroDePreparoAB.pedidoInvalido("A linha de base e a candidata não podem ter a mesma origem.") }
        if flagsDaBase == flagsDaCandidata, let mesma = pedido.musicas.first(where: { $0.linhaDeBase == $0.candidata }) {
            throw ErroDePreparoAB.pedidoInvalido("Em \(mesma.rotulo), os dois lados têm a mesma versão do plano e as mesmas flags.")
        }
        var pares: [ParAB] = []
        var iguais: [String] = []
        for (n, musica) in pedido.musicas.enumerated() {
            eventos.yield(.etapa("Preparando \(musica.rotulo) (\(n + 1) de \(pedido.musicas.count))...", fracao: 0.9 * Double(n) / Double(pedido.musicas.count)))
            let planos = try await [musica.linhaDeBase, musica.candidata].asyncMap {
                try Plano(json: try await repositorio.carregarPlano(versao: $0, em: musica.projeto))
            }
            let trechos = try TrechosDeVersoesAB.calcular(linhaDeBase: planos[0], candidata: planos[1], compassosDoBuild: pedido.compassosDoBuild,
                                                          compassosDoDrop: pedido.compassosDoDrop)
            let base = try await renderDaVersao(musica.linhaDeBase, flags: pedido.flagsDaLinhaDeBase, efetivas: flagsDaBase, musica: musica, eventos)
            let candidata = try await renderDaVersao(musica.candidata, flags: pedido.flagsDaCandidata, efetivas: flagsDaCandidata, musica: musica, eventos)
            if flagsDaBase != flagsDaCandidata, try await trechosIguais(base, trechos.linhaDeBase, candidata, trechos.candidata) {
                iguais.append(musica.rotulo)
            }
            pares.append(ParAB(
                musica: musica.rotulo,
                linhaDeBase: ComponenteAB(origem: origemDaBase, versaoDoPlano: musica.linhaDeBase, arquivo: base, trecho: trechos.linhaDeBase),
                candidata: ComponenteAB(origem: origemDaCandidata, versaoDoPlano: musica.candidata, arquivo: candidata, trecho: trechos.candidata)))
        }
        guard iguais.isEmpty else { throw ErroDePreparoAB.trechosIguais(musicas: iguais) }
        eventos.yield(.etapa("Medindo e igualando os trechos...", fracao: 0.9))
        let id = UUID()
        let sessao = try await PreparoAB.preparar(PedidoDeSessaoAB(tipo: pedido.tipo, semente: pedido.semente, pares: pares, repeticoes: pedido.repeticoes,
                                                                   controles: pedido.controles),
                                                  motor: motor, pasta: armazemAB.pasta(de: id), id: id)
        try await armazemAB.salvar(sessao)
        eventos.yield(.etapa("Sessão A/B pronta!", fracao: 1.0))
        var resultado = ResultadoDoJob()
        resultado.sessaoAB = id
        return resultado
    }

    /// O `remix.wav` do render completo da versão do plano com as flags do lado. Sem flags, o render sem flags que o projeto já tem (a
    /// Propriedade 27 o prende), ou um novo. Com flags, sempre um render novo: as constantes das flags mudam de um build para outro ("cada valor
    /// pede um build"), e um render antigo com a flag pode ser de outro valor. As flags pedidas precisam ficar efetivas; uma que o motor deixou de
    /// fora recusa a sessão, com os avisos dele.
    private func renderDaVersao(_ versao: Int, flags: Set<FlagDoMotor.ID>, efetivas: [FlagDoMotor.ID], musica: MusicaDeVersoesAB,
                                _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> URL {
        let id = musica.projeto
        // Requisito 13.10: recusa preparo A/B quando uma versão travada tem arquivo ausente ou SHA-256 diferente.
        let projetoCarregado = try await repositorio.carregar(id)
        if let versaoObj = projetoCarregado.versoesDoPlano.first(where: { $0.numero == versao }), let trava = versaoObj.trava {
            let pref = PreferenciaDeSons.padrao
            let retrato = (try? IndiceDoCatalogo(url: caches.arquivoIndiceCatalogo))
                .flatMap { try? CatalogoDeSons(indice: $0).retrato(fontesLigadas: pref.fontesLigadas) } ?? .vazio
            let sessao = fabricaDeSons(pref, retrato, trava, nil, true)
            try sessao.validarConsistenciaParaAB(trava)
        }
        func arquivo(_ render: RenderDoProjeto) throws -> URL? {
            guard render.arquivos.contains("remix.wav") else { return nil }
            let url = try repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: id).appendingPathComponent("remix.wav")
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        if flags.isEmpty {
            for render in try await repositorio.carregar(id).renders.reversed() where render.versaoDoPlano == versao
                && render.perfil == RenderDoProjeto.perfilNativo && render.flagsEfetivas.isEmpty && render.secoes.isEmpty {
                if let url = try arquivo(render) { return url }
            }
        }
        var opcoes = OpcoesDoJob()
        // os dois lados com a separação do projeto: outra traria outros stems e outra análise, e a sessão mediria isso junto com a flag
        opcoes.separador = TipoDeSeparador(salvo: projetoCarregado.opcoes.separador)
        opcoes.versaoDoPlano = versao
        opcoes.flags = flags
        let resultado = try await executar(.renderizar, projeto: id, opcoes: opcoes, eventos: eventos)
        guard let render = resultado.render, let url = try arquivo(render) else { throw ErroDoMotor.interno("O render da versão \(versao) não deixou o remix.wav.") }
        guard render.flagsEfetivas == efetivas else {
            throw ErroDePreparoAB.flagsIgnoradas(musica: musica.rotulo, avisos: resultado.avisos.filter { $0.hasPrefix("Flag ") })
        }
        guard !resultado.avisos.contains(ResolucaoDeSaturacao.pesosMudaram) else { throw ErroDePreparoAB.pesosMudaram(musica: musica.rotulo) }
        return url
    }

    /// Se os dois trechos saem iguais, amostra por amostra. Um trecho que não cabe no arquivo não é igual a nada: o preparo o recusa depois,
    /// com o erro dele.
    private func trechosIguais(_ a: URL, _ trechoA: TrechoAB, _ b: URL, _ trechoB: TrechoAB) async throws -> Bool {
        guard let x = try? await motor.decodificar(a).recorte(inicio: trechoA.inicioS, fim: trechoA.fimS),
              let y = try? await motor.decodificar(b).recorte(inicio: trechoB.inicioS, fim: trechoB.fimS),
              x.canais == y.canais, x.amostras == y.amostras else { return false }
        for canal in 0..<x.canais where !x.comCanal(canal, { pa in y.comCanal(canal) { pb in pa.elementsEqual(pb) } }) { return false }
        return true
    }
}
