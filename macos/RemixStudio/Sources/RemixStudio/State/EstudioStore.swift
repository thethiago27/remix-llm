import AppKit
import Foundation
import Observation
import RemixCore
import UniformTypeIdentifiers

/// O estado do estúdio. É o único caminho entre as views e o `Pipeline`, a `FilaDeJobs`, o player e a persistência: nenhuma view
/// chama o motor, o repositório ou a fila direto.
@Observable
final class EstudioStore {
    let repositorio: RepositorioDeProjetosEmDisco
    let caches: GerenciadorDeCaches
    let cofre: any CofreDeChaves
    let cofreMeta: any CofreDeChavesMeta
    let fila: FilaDeJobs
    /// Os pesos do htdemucs (Ajustes ▸ Separação e a separação nativa).
    let pesos: GerenciadorDePesos
    /// O transporte do Gemini de Ajustes ("Testar chave" e a exclusão das interações guardadas), um só para todas as ações.
    private let transporteGemini = TransporteInteractions()
    /// O transporte da Meta de Ajustes ("Testar chave" em `GET /v1/models`).
    private let transporteMeta = TransporteMetaResponses()
    let player = PlayerDoEstudio()
    let motor: MotorNativo
    private let pipeline: Pipeline
    /// O transcritor de voz para a UI do modelo em Ajustes ▸ Modelos (feature da Letra); barato de criar, o modelo pesado fica em cache no Pool.
    private var transcritorDeFala: any TranscritorDeVoz { TranscritorWhisper(pastaBase: caches.pastaDoWhisper) }

    private(set) var projetos: [Projeto] = []
    private(set) var projeto: Projeto?
    /// As opções do projeto aberto; gravadas no `projeto.json` antes de cada job.
    var opcoes = OpcoesDoJob()
    private(set) var analise: Analise?
    private(set) var stemsDisponiveis: Set<String> = []
    /// A Letra Alinhada da Tela de Análise (feature da Letra), montada do cache + Letra Colada; `nil` quando não há.
    private(set) var letra: LetraAlinhada?
    private(set) var relatorio: RelatorioCritica?
    /// As métricas v2 do render aberto (`metricas-v2.json`), para o painel Diagnóstico; `nil` em renders sem o arquivo (os importados do Python).
    private(set) var diagnostico: DiagnosticoDoRender?
    /// O relatório do verificador do render aberto (`verificador.json`, tarefa 33.7); `nil` quando o job não pediu a verificação.
    private(set) var relatorioDoVerificador: RelatorioDoVerificador?
    /// O planejador v2 do render aberto (`lint.json` e os resumos de `sessao-llm.jsonl`) ou do último "Só planejar" com ele (tarefa 40.6).
    private(set) var lint: [AchadoDoLint] = []
    private(set) var sessoesV2: [ResumoDaSessaoV2] = []
    /// As skills que ficaram fora do catálogo no último job do v2.
    private(set) var skillsForaDoCatalogo: [SkillForaDoCatalogo] = []
    /// A skill e o título que o visualizador abre (o link de um achado do lint no Diagnóstico).
    var skillEmFoco: FocoDaSkill?
    /// Ajustes ▸ Qualidade, gravado no UserDefaults a cada mudança e copiado nas opções de cada job.
    var ajustesDaQualidade = AjustesDaQualidade.ler() {
        didSet { ajustesDaQualidade.gravar() }
    }
    private(set) var marcos: [MarcoDoRemix] = []
    private(set) var formaDeOnda: [Float] = []
    private(set) var duracaoDoRemix = 0.0
    private(set) var renderAtual: RenderDoProjeto?
    /// O plano da versão atual, como texto do editor.
    var textoDoPlano = ""
    private(set) var verificacao: EditorDoPlano.Verificacao?
    private(set) var avisos: [String] = []
    private(set) var jobAtual: Job.ID?
    var mensagem: String?
    /// Um job que precisa da separação nativa e espera a resposta a "Baixar os pesos do htdemucs, 84 MB, do Hugging Face?".
    var pedidoDosPesos: PedidoDeJob?
    /// Um job com o planejador Claude espera o aviso da primeira sessão (a análise e o plano vão à Anthropic pela conta do Claude Code).
    var pedidoDoAvisoDoClaude: PedidoDeJob?
    /// O `claude` instalado, lido em Ajustes ▸ Qualidade ▸ Claude Code; `nil` até a primeira leitura.
    private(set) var situacaoDoClaude: SituacaoDoClaudeCode?
    private(set) var verificandoOClaude = false
    /// Muda a cada download, arquivo local ou remoção em Ajustes ▸ Modelos, para a Fonte reler o que falta ao separador escolhido.
    private(set) var versaoDosModelos = 0

    struct PedidoDeJob: Equatable {
        let acao: AcaoDoJob
        let planoManual: JSONValor?
        let separarDeNovo: Bool
    }

    init(motor: MotorNativo) {
        self.motor = motor
        // REMIX_ESTUDIO_RAIZ aponta projetos e caches para outra pasta (testes manuais), sem tocar nos dados de verdade
        let raiz = ProcessInfo.processInfo.environment["REMIX_ESTUDIO_RAIZ"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let repositorio = raiz.map { RepositorioDeProjetosEmDisco(raiz: $0.appendingPathComponent("Projetos", isDirectory: true)) }
            ?? RepositorioDeProjetosEmDisco()
        let caches = raiz.map { GerenciadorDeCaches(raiz: $0.appendingPathComponent("Caches", isDirectory: true)) } ?? GerenciadorDeCaches()
        let cofre = CofreDeChavesKeychain()
        let cofreMeta = CofreDeChavesMetaKeychain()
        let pesos = raiz.map { GerenciadorDePesos(pasta: $0.appendingPathComponent("Modelos", isDirectory: true)) } ?? GerenciadorDePesos()
        let pipeline = Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: cofre, cofreMeta: cofreMeta, pesos: pesos)
        self.repositorio = repositorio
        self.caches = caches
        self.cofre = cofre
        self.cofreMeta = cofreMeta
        self.pesos = pesos
        self.pipeline = pipeline
        self.fila = FilaDeJobs { job, eventos in
            try await pipeline.executar(job.acao, projeto: job.projeto, opcoes: job.opcoes, eventos: eventos)
        }
    }

    var job: Job? { jobAtual.flatMap { fila.job($0) } }
    var ocupado: Bool { job.map { !$0.estado.terminal } ?? false }
    var pastaDoProjeto: URL? { projeto.map { repositorio.pasta(de: $0.id) } }

    // MARK: Projetos

    func recarregar() async {
        do { projetos = try await repositorio.listar() } catch { mostrar(error) }
        if let aberto = projeto, let atualizado = projetos.first(where: { $0.id == aberto.id }) { projeto = atualizado }
    }

    func abrir(_ id: Projeto.ID?) async {
        guard let id else { fechar(); return }
        guard projeto?.id != id else { return }
        do {
            let aberto = try await repositorio.carregar(id)
            fechar()
            projeto = aberto
            opcoes = OpcoesDoJob(aberto.opcoes)
            await carregarEstadoSalvo(aberto)
        } catch { mostrar(error) }
    }

    private func fechar() {
        projeto = nil
        analise = nil
        stemsDisponiveis = []
        letra = nil
        relatorio = nil
        diagnostico = nil
        relatorioDoVerificador = nil
        lint = []
        sessoesV2 = []
        skillsForaDoCatalogo = []
        marcos = []
        formaDeOnda = []
        duracaoDoRemix = 0
        renderAtual = nil
        textoDoPlano = ""
        verificacao = nil
        avisos = []
        try? player.carregar(remix: nil, original: nil)
    }

    func novoProjeto() async {
        do {
            let criado = try await comPadroes(try await repositorio.criar(nome: "Projeto \(projetos.count + 1)"))
            await recarregar()
            await abrir(criado.id)
        } catch { mostrar(error) }
    }

    /// "Música de teste": um projeto novo com o mix e os 4 stems.
    func criarMusicaDeTeste() async {
        do {
            let criado = try await comPadroes(try await repositorio.criar(nome: "Música de teste"))
            await recarregar()
            await abrir(criado.id)
            executar(.musicaDeTeste)
        } catch { mostrar(error) }
    }

    /// O modelo e o raciocínio padrão de Ajustes ▸ Gemini entram nas opções de cada projeto novo.
    private func comPadroes(_ criado: Projeto) async throws -> Projeto {
        let padroes = UserDefaults.standard
        let modelo = padroes.string(forKey: PadroesDoGemini.modelo) ?? CatalogoGemini.idPadrao
        let nivel = padroes.string(forKey: PadroesDoGemini.nivel) ?? ""
        return try await repositorio.atualizar(criado.id) {
            $0.opcoes.modelo = modelo
            $0.opcoes.nivel = nivel.isEmpty ? nil : nivel
        }
    }

    func renomear(_ id: Projeto.ID, para nome: String) async {
        let limpo = nome.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpo.isEmpty else { return }
        do {
            try await repositorio.atualizar(id) { $0.nome = limpo }
            await recarregar()
        } catch { mostrar(error) }
    }

    func revelarNoFinder(_ id: Projeto.ID) {
        NSWorkspace.shared.activateFileViewerSelecting([repositorio.pasta(de: id)])
    }

    /// Só depois da confirmação na view.
    func apagar(_ id: Projeto.ID) async {
        do {
            if projeto?.id == id { fechar() }
            try await repositorio.apagar(id)
            await recarregar()
        } catch { mostrar(error) }
    }

    // MARK: Fonte

    func abrirMusica(_ url: URL) async {
        guard let id = projeto?.id else { return }
        do {
            projeto = try await repositorio.importarMusica(url, em: id)
            analise = nil
            await recarregar()
        } catch { mostrar(error) }
    }

    /// Stems prontos: uma pasta ou arquivos com os nomes do Demucs (`vocals.wav` obrigatório), copiados para `stems/` do projeto.
    func definirStemsProntos(_ urls: [URL]) async {
        guard let atual = projeto, let pasta = pastaDoProjeto?.appendingPathComponent("stems", isDirectory: true) else { return }
        var arquivos = urls
        if urls.count == 1, (try? urls[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            arquivos = GerenciadorDeCaches.todosOsStems.map { urls[0].appendingPathComponent("\($0).wav") }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        let temporaria = pasta.deletingLastPathComponent().appendingPathComponent(".stems.\(UUID().uuidString).tmp", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: temporaria, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temporaria) }
            for arquivo in arquivos where GerenciadorDeCaches.todosOsStems.contains(arquivo.deletingPathExtension().lastPathComponent) {
                try FileManager.default.copyItem(at: arquivo, to: temporaria.appendingPathComponent(arquivo.lastPathComponent.lowercased()))
            }
            let presentes = try StemsProntos.verificar(temporaria)
            if FileManager.default.fileExists(atPath: pasta.path) { try FileManager.default.removeItem(at: pasta) }
            try FileManager.default.moveItem(at: temporaria, to: pasta)
            let lista = presentes.sorted().map { "stems/\($0).wav" }
            projeto = try await repositorio.atualizar(atual.id) { $0.stemsProntos = lista }
            opcoes.separador = .stemsProntos
            analise = nil
        } catch is ErroDeStemsProntos {
            // a mensagem aponta a pasta que o usuário escolheu, não a temporária
            let escolhida = arquivos.count == urls.count ? (urls.first?.deletingLastPathComponent() ?? pasta) : urls[0]
            mensagem = ErroDeStemsProntos(pasta: escolhida).localizedDescription
        } catch { mostrar(error) }
    }

    func limparStemsProntos() async {
        guard let atual = projeto, let pasta = pastaDoProjeto?.appendingPathComponent("stems", isDirectory: true) else { return }
        do {
            if FileManager.default.fileExists(atPath: pasta.path) { try FileManager.default.removeItem(at: pasta) }
            projeto = try await repositorio.atualizar(atual.id) { $0.stemsProntos = [] }
            opcoes.separador = .demucsNativo
            analise = nil
        } catch { mostrar(error) }
    }

    /// Kit de bateria: `kick`, `clap`, `hat` e `perc` em WAV, copiados para `samples/`.
    func definirSamples(_ urls: [URL]) async {
        guard let atual = projeto, let pasta = pastaDoProjeto?.appendingPathComponent("samples", isDirectory: true) else { return }
        do {
            try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
            for url in urls {
                let nome = url.deletingPathExtension().lastPathComponent.lowercased()
                guard ["kick", "clap", "hat", "perc"].contains(nome) else { continue }
                let destino = pasta.appendingPathComponent("\(nome).wav")
                if FileManager.default.fileExists(atPath: destino.path) { try FileManager.default.removeItem(at: destino) }
                try FileManager.default.copyItem(at: url, to: destino)
            }
            let lista = ["kick", "clap", "hat", "perc"].filter { FileManager.default.fileExists(atPath: pasta.appendingPathComponent("\($0).wav").path) }
                .map { "samples/\($0).wav" }
            projeto = try await repositorio.atualizar(atual.id) { $0.samples = lista }
        } catch { mostrar(error) }
    }

    func limparSamples() async {
        guard let atual = projeto, let pasta = pastaDoProjeto?.appendingPathComponent("samples", isDirectory: true) else { return }
        do {
            if FileManager.default.fileExists(atPath: pasta.path) { try FileManager.default.removeItem(at: pasta) }
            projeto = try await repositorio.atualizar(atual.id) { $0.samples = [] }
        } catch { mostrar(error) }
    }

    // MARK: Letra (feature da Letra)

    /// O limite da Letra Colada, em caracteres (R5.4).
    static let limiteDaLetraColada = 20_000

    /// Se a Chave da Letra está ligada em Ajustes ▸ Qualidade.
    var letraLigada: Bool { ajustesDaQualidade.letraParaOPlanejador }
    /// A Letra Colada salva no projeto, para o editor (vazia quando não há).
    var letraColadaAtual: String { projeto.flatMap { repositorio.lerLetraColada($0.id) } ?? "" }
    /// O idioma fixado da letra, ou `nil` = automático.
    var idiomaDaLetra: String? { projeto?.opcoes.idiomaDaLetra }

    /// Cola (ou, vazia, remove) a Letra Colada do projeto e recalcula a Letra Alinhada da tela. Recusa acima do limite (R5.4), sem truncar.
    func colarLetra(_ texto: String) async {
        guard let atual = projeto else { return }
        guard texto.count <= Self.limiteDaLetraColada else {
            mensagem = "A letra colada passa de \(Self.limiteDaLetraColada) caracteres; encurte antes de salvar."
            return
        }
        do {
            if texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try await repositorio.removerLetraColada(atual.id)
            } else {
                try await repositorio.salvarLetraColada(texto, em: atual.id)
            }
            letra = pipeline.letraEmCache(de: atual)
        } catch { mostrar(error) }
    }

    func removerLetra() async {
        guard let atual = projeto else { return }
        do {
            try await repositorio.removerLetraColada(atual.id)
            letra = pipeline.letraEmCache(de: atual)
        } catch { mostrar(error) }
    }

    /// Fixa o idioma da letra (`nil` = automático) no projeto e recalcula a Letra Alinhada da tela.
    func definirIdiomaDaLetra(_ idioma: String?) async {
        guard let atual = projeto else { return }
        do {
            projeto = try await repositorio.atualizar(atual.id) { $0.opcoes.idiomaDaLetra = idioma }
            if let p = projeto { letra = pipeline.letraEmCache(de: p) }
        } catch { mostrar(error) }
    }

    // MARK: Idiomas de fala (Ajustes ▸ Modelos)

    /// Se o transcritor de voz funciona neste Mac.
    func transcritorDeFalaDisponivel() async -> Bool { await transcritorDeFala.disponivel() }
    /// Os idiomas de fala aceitos e os já instalados (BCP-47).
    func idiomasDeFala() async -> IdiomasDeFala { await transcritorDeFala.idiomas() }
    /// Baixa e instala o Modelo de Fala do idioma; o chamador confirma antes. Propaga o erro para a UI manter a situação.
    func instalarIdiomaDeFala(_ idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws {
        try await transcritorDeFala.instalarIdioma(idioma, progresso: progresso)
    }

    // MARK: Jobs

    /// Enfileira o job. Se ele vai precisar da separação nativa e os pesos ainda não estão verificados, primeiro pergunta
    /// "Baixar os pesos do htdemucs, 84 MB, do Hugging Face?" (`pedidoDosPesos`); o download só acontece com o sim.
    func executar(_ acao: AcaoDoJob, planoManual: JSONValor? = nil, separarDeNovo: Bool = false) {
        guard projeto != nil else { return }
        let pedido = PedidoDeJob(acao: acao, planoManual: planoManual, separarDeNovo: separarDeNovo)
        var opcoesDoPedido = opcoes
        opcoesDoPedido.planoManual = planoManual
        if ajustesDaQualidade.precisaDoAvisoDoClaude(acao, opcoesDoPedido) {
            pedidoDoAvisoDoClaude = pedido
            return
        }
        seguir(pedido)
    }

    private func seguir(_ pedido: PedidoDeJob) {
        Task {
            if await precisaDosPesos(pedido) {
                pedidoDosPesos = pedido
            } else {
                enfileirar(pedido, permitirDownload: false)
            }
        }
    }

    /// O "sim" ao aviso da primeira sessão do Claude: fica guardado e o job segue (com a pergunta dos pesos, se for o caso).
    func confirmarAvisoDoClaude() {
        guard let pedido = pedidoDoAvisoDoClaude else { return }
        pedidoDoAvisoDoClaude = nil
        ajustesDaQualidade.confirmarClaude()
        seguir(pedido)
    }

    /// Lê o `claude` (caminho, versão e login sem o e-mail) para Ajustes ▸ Qualidade ▸ Claude Code. Não gasta a cota da assinatura.
    func verificarOClaude() async {
        guard !verificandoOClaude else { return }
        verificandoOClaude = true
        let caminho = ajustesDaQualidade.caminhoDoClaude.trimmingCharacters(in: .whitespacesAndNewlines)
        situacaoDoClaude = await SituacaoDoClaudeCode.verificar(caminho: caminho.isEmpty ? nil : caminho)
        verificandoOClaude = false
    }

    /// A resposta "Baixar" à pergunta dos pesos: o job segue e o pipeline baixa antes de separar.
    func confirmarDownloadDosPesos() {
        guard let pedido = pedidoDosPesos else { return }
        pedidoDosPesos = nil
        enfileirar(pedido, permitirDownload: true)
    }

    private func precisaDosPesos(_ pedido: PedidoDeJob) async -> Bool {
        guard pedido.acao != .musicaDeTeste, opcoes.separador == .demucsNativo, let atual = projeto, let musica = atual.musica else { return false }
        if !pedido.separarDeNovo, caches.buscarStems(chave: musica.chave, pastaDoProjeto: repositorio.pasta(de: atual.id)) != nil { return false }
        return await pesos.situacao() != .verificado
    }

    private func enfileirar(_ pedido: PedidoDeJob, permitirDownload: Bool) {
        guard let atual = projeto else { return }
        var opcoesDoJob = opcoes
        opcoesDoJob.planoManual = pedido.planoManual
        opcoesDoJob.separarDeNovo = pedido.separarDeNovo
        opcoesDoJob.permitirDownloadDosPesos = permitirDownload
        opcoesDoJob.separacao = PadroesDaSeparacao.opcoes()
        ajustesDaQualidade.aplicar(em: &opcoesDoJob)
        let acao = pedido.acao
        mensagem = nil
        Task {
            await salvarOpcoes()  // antes do job: o pipeline e esta gravação nunca mexem no projeto.json ao mesmo tempo
            let id = fila.enfileirar(acao, projeto: atual.id, opcoes: opcoesDoJob)
            jobAtual = id
            let fim = await fila.aguardar(id)
            await concluir(fim)
        }
    }

    func cancelar() {
        if let jobAtual { fila.cancelar(jobAtual) }
    }

    private func salvarOpcoes() async {
        guard let id = projeto?.id else { return }
        let novas = opcoes.paraProjeto
        // o idioma da letra não é editado aqui (é a parte, em definirIdiomaDaLetra); `paraProjeto` não o carrega, então preservo o salvo
        do {
            try await repositorio.atualizar(id) { p in
                var o = novas
                o.idiomaDaLetra = p.opcoes.idiomaDaLetra
                p.opcoes = o
            }
        } catch { mostrar(error) }
    }

    private func concluir(_ job: Job) async {
        // os ids das interações guardadas com o store ficam para apagar, mesmo que o usuário tenha trocado de projeto
        if let r = job.resultado { ajustesDaQualidade.guardarInteracoes(de: r) }
        await recarregar()
        guard job.projeto == projeto?.id else { return }
        switch job.estado {
        case .concluido:
            guard let r = job.resultado else { return }
            if let a = r.analise { analise = a }
            if let s = r.stems { stemsDisponiveis = s }
            if r.letra != nil { letra = r.letra } else if let p = projeto { letra = pipeline.letraEmCache(de: p) }
            if let p = r.plano { textoDoPlano = EscritorJSON.escrever(p, indentacao: 2) }
            avisos = r.avisos
            verificacao = nil
            if let relatorio = r.relatorio { self.relatorio = relatorio }
            if let metricas = r.metricasV2 { diagnostico = DiagnosticoDoRender(metricas: metricas, masterEstudio: r.masterEstudio) }
            if r.render != nil { relatorioDoVerificador = r.relatorioDoVerificador }
            if r.sessaoV2 != nil || r.render != nil {
                // num render, carregarRender lê o mesmo de lint.json e de sessao-llm.jsonl; um render sem o v2 limpa a área
                lint = r.lint
                sessoesV2 = ResumoDaSessaoV2.de(r)
                skillsForaDoCatalogo = r.skillsForaDoCatalogo
            }
            if !r.marcos.isEmpty { marcos = r.marcos }
            if let render = r.render { await carregarRender(render) }
            if job.acao == .musicaDeTeste, let p = projeto { await carregarEstadoSalvo(p) }
        case .erro where job.erro == GerenciadorDePesos.perguntaDoDownload:
            // os pesos sumiram entre a conferência e o job: a mesma pergunta, antes de qualquer download
            pedidoDosPesos = PedidoDeJob(acao: job.acao, planoManual: job.opcoes.planoManual, separarDeNovo: job.opcoes.separarDeNovo)
        case .erro:
            mensagem = job.erro
        default:
            break
        }
    }

    /// O que o projeto já tem em disco: a versão atual do plano e o último render (crítica, marcos, forma de onda e player).
    private func carregarEstadoSalvo(_ aberto: Projeto) async {
        if let versao = aberto.versaoAtual, let plano = try? await repositorio.carregarPlano(versao: versao, em: aberto.id) {
            textoDoPlano = EscritorJSON.escrever(plano, indentacao: 2)
        }
        if let guardada = pipeline.analiseEmCache(de: aberto) {
            analise = guardada.analise
            stemsDisponiveis = guardada.stems
        }
        letra = pipeline.letraEmCache(de: aberto)
        if let render = aberto.renders.last { await carregarRender(render) }
        else { try? player.carregar(remix: nil, original: musicaURL(aberto)) }
    }

    private func musicaURL(_ p: Projeto) -> URL? {
        p.musica.flatMap { try? repositorio.resolverCaminho($0.arquivo, campo: "musica.arquivo", em: p.id) }
    }

    private func carregarRender(_ render: RenderDoProjeto) async {
        guard let atual = projeto, let pasta = try? repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: atual.id) else { return }
        renderAtual = render
        let remix = pasta.appendingPathComponent("remix.wav")
        if let texto = try? String(contentsOf: pasta.appendingPathComponent("relatorio.json"), encoding: .utf8),
           let json = try? LeitorJSON.ler(texto), let lido = try? RelatorioCritica(json: json) {
            relatorio = lido
        }
        var masterEstudio: RelatorioMasterEstudio?
        if let texto = try? String(contentsOf: pasta.appendingPathComponent("render.json"), encoding: .utf8),
           let json = try? LeitorJSON.ler(texto) {
            marcos = MarcoDoRemix.lista(renderJSON: json)
            masterEstudio = RelatorioMasterEstudio(renderJSON: json)
        }
        diagnostico = (try? String(contentsOf: pasta.appendingPathComponent("metricas-v2.json"), encoding: .utf8))
            .flatMap { try? MetricasV2(texto: $0) }.map { DiagnosticoDoRender(metricas: $0, masterEstudio: masterEstudio) }
        relatorioDoVerificador = (try? String(contentsOf: pasta.appendingPathComponent("verificador.json"), encoding: .utf8))
            .flatMap { try? LeitorJSON.ler($0) }.flatMap { try? RelatorioDoVerificador(json: $0) }
        lint = (try? String(contentsOf: pasta.appendingPathComponent("lint.json"), encoding: .utf8)).flatMap { try? LeitorJSON.ler($0) }.map(lerLint) ?? []
        sessoesV2 = (try? String(contentsOf: pasta.appendingPathComponent("sessao-llm.jsonl"), encoding: .utf8)).map { ResumoDaSessaoV2.ler(jsonl: $0) } ?? []
        do {
            try player.carregar(remix: FileManager.default.fileExists(atPath: remix.path) ? remix : nil, original: musicaURL(atual))
            let audio = try await motor.decodificar(remix)
            duracaoDoRemix = audio.duracao
            formaDeOnda = FormaDeOnda.picos(audio, colunas: 1200)
        } catch {
            formaDeOnda = []
        }
    }

    // MARK: Plano

    func formatarPlano() {
        do { textoDoPlano = try EditorDoPlano.formatar(textoDoPlano) } catch { verificacao = EditorDoPlano.verificar(textoDoPlano, analise: analiseOuVazia, stems: nil, flags: opcoes.flags) }
    }

    @discardableResult
    func validarPlano() -> EditorDoPlano.Verificacao? {
        guard let analise else {
            mensagem = "Analise a música antes de validar o plano (Só analisar)."
            return nil
        }
        let resultado = EditorDoPlano.verificar(textoDoPlano, analise: analise, stems: stemsDisponiveis, flags: opcoes.flags)
        verificacao = resultado
        if case .aprovado(_, let avisos) = resultado { self.avisos = avisos }
        return resultado
    }

    /// "Aplicar e renderizar": só chega ao motor se o editor aprovar o plano.
    func aplicarERenderizar() {
        guard case .aprovado(let plano, _)? = validarPlano() else { return }
        executar(.renderizar, planoManual: plano)
    }

    /// Importar plano JSON…: validado contra a análise atual e salvo como versão "importado".
    func importarPlano(_ url: URL) async {
        guard let id = projeto?.id else { return }
        do {
            textoDoPlano = try String(contentsOf: url, encoding: .utf8)
            guard case .aprovado(let plano, _)? = validarPlano() else { return }
            _ = try await repositorio.salvarVersaoDoPlano(plano, origem: .importado, em: id)
            textoDoPlano = EscritorJSON.escrever(plano, indentacao: 2)
            await recarregar()
        } catch { mostrar(error) }
    }

    /// Histórico: abrir uma versão no editor e torná-la a atual.
    func usarVersao(_ numero: Int) async {
        guard let atual = projeto else { return }
        do {
            textoDoPlano = EscritorJSON.escrever(try await repositorio.carregarPlano(versao: numero, em: atual.id), indentacao: 2)
            projeto = try await repositorio.atualizar(atual.id) { $0.versaoAtual = numero }
            verificacao = nil
        } catch { mostrar(error) }
    }

    /// As seções do plano do editor, para a timeline clicável (vazio se o texto não abre).
    var secoesDoPlano: [SecaoDoPlano] {
        guard let json = try? LeitorJSON.ler(textoDoPlano), let plano = try? Plano(json: json) else { return [] }
        return plano.secoes
    }

    /// Clique na timeline: liga ou desliga a seção (índice a partir de 1) no preview parcial.
    func alternarSecaoDoPreview(_ indice: Int) {
        var escolhidas = Set(opcoes.secoes.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
        if escolhidas.contains(indice) { escolhidas.remove(indice) } else { escolhidas.insert(indice) }
        opcoes.secoes = escolhidas.sorted().map(String.init).joined(separator: ",")
    }

    var justificativa: String {
        guard case .objeto(let o)? = try? LeitorJSON.ler(textoDoPlano), case .texto(let t)? = o["justificativa"] else { return "" }
        return t
    }

    private var analiseOuVazia: Analise {
        analise ?? Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .maior), iniciosCompasso: [0, 2], secoes: [], duracao: 2)
    }

    // MARK: Exportar

    func exportarRemix() { exportar("remix.wav", tipo: .wav, nome: "remix.wav") }
    func exportarMIDI() { exportar("arranjo.mid", tipo: UTType(filenameExtension: "mid") ?? .data, nome: "arranjo.mid") }
    func exportarPlano() {
        guard !textoDoPlano.isEmpty, let destino = escolherDestino(nome: "plano.json", tipo: .json) else { return }
        do { try Data(textoDoPlano.utf8).write(to: destino, options: .atomic) } catch { mostrar(ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent, motivo: error.localizedDescription)) }
    }

    func exportarAtmos() {
        guard let origem = pastaDoRender?.appendingPathComponent(MasterAtmos.nomeDoWAV), FileManager.default.fileExists(atPath: origem.path) else {
            mensagem = "Este render não tem o master Dolby Atmos: ligue “Exportar Dolby Atmos (ADM BWF)” na Saída e renderize de novo."
            return
        }
        guard let destino = escolherDestino(nome: MasterAtmos.nomeDoWAV, tipo: .wav) else { return }
        do {
            if FileManager.default.fileExists(atPath: destino.path) { try FileManager.default.removeItem(at: destino) }
            try FileManager.default.copyItem(at: origem, to: destino)
        } catch { mostrar(ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent, motivo: error.localizedDescription)) }
    }

    func exportarStemsDoRemix() {
        guard let pasta = pastaDoRender?.appendingPathComponent("stems", isDirectory: true), FileManager.default.fileExists(atPath: pasta.path) else {
            mensagem = "Este render não tem stems: ligue “Exportar stems” na Saída e renderize de novo."
            return
        }
        // uma pasta nova com um WAV por bus, com o nome escolhido no NSSavePanel
        guard let destino = escolherDestino(nome: "stems do remix", tipo: .folder) else { return }
        do {
            try FileManager.default.createDirectory(at: destino, withIntermediateDirectories: true)
            for arquivo in try FileManager.default.contentsOfDirectory(at: pasta, includingPropertiesForKeys: nil) where arquivo.pathExtension == "wav" {
                let alvo = destino.appendingPathComponent(arquivo.lastPathComponent)
                if FileManager.default.fileExists(atPath: alvo.path) { try FileManager.default.removeItem(at: alvo) }
                try FileManager.default.copyItem(at: arquivo, to: alvo)
            }
        } catch { mostrar(error) }
    }

    private var pastaDoRender: URL? {
        guard let atual = projeto, let render = renderAtual else { return nil }
        return try? repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: atual.id)
    }

    private func exportar(_ arquivo: String, tipo: UTType, nome: String) {
        guard let origem = pastaDoRender?.appendingPathComponent(arquivo), FileManager.default.fileExists(atPath: origem.path) else {
            mensagem = "Ainda não há \(arquivo) neste projeto: gere o remix primeiro."
            return
        }
        guard let destino = escolherDestino(nome: nome, tipo: tipo) else { return }
        do {
            if FileManager.default.fileExists(atPath: destino.path) { try FileManager.default.removeItem(at: destino) }
            try FileManager.default.copyItem(at: origem, to: destino)
        } catch { mostrar(ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent, motivo: error.localizedDescription)) }
    }

    private func escolherDestino(nome: String, tipo: UTType) -> URL? {
        let painel = NSSavePanel()
        painel.nameFieldStringValue = nome
        painel.allowedContentTypes = [tipo]
        painel.canCreateDirectories = true
        return painel.runModal() == .OK ? painel.url : nil
    }

    // MARK: Ajustes ▸ Gemini (o valor da chave nunca volta para a interface)

    func temChaveGemini() -> Bool { cofre.temChaveGemini() }

    func salvarChaveGemini(_ chave: String) -> String {
        do {
            try cofre.salvarChaveGemini(chave)
            return "Chave guardada no Keychain."
        } catch { return Pipeline.descrever(error) }
    }

    func removerChaveGemini() -> String {
        do {
            try cofre.removerChaveGemini()
            return "Chave removida do Keychain."
        } catch { return Pipeline.descrever(error) }
    }

    func importarChaveDoEnv(_ url: URL) -> String {
        do {
            return try cofre.importarDeArquivoEnv(url)
                ? "Chave importada para o Keychain. O app não precisa mais do .env: você pode apagá-lo."
                : "O arquivo não tem GEMINI_API_KEY nem GOOGLE_API_KEY."
        } catch { return Pipeline.descrever(error) }
    }

    func testarChaveGemini() async -> String {
        do {
            try await transporteGemini.testarChave(try cofre.chaveGemini())
            return "Chave válida: GET /v1beta/models respondeu."
        } catch { return Pipeline.descrever(error) }
    }

    // MARK: Ajustes ▸ Meta

    func temChaveMeta() -> Bool { cofreMeta.temChaveMeta() }

    func salvarChaveMeta(_ chave: String) -> String {
        do {
            try cofreMeta.salvarChaveMeta(chave)
            return "Chave da Meta guardada no Keychain."
        } catch { return Pipeline.descrever(error) }
    }

    func removerChaveMeta() -> String {
        do {
            try cofreMeta.removerChaveMeta()
            return "Chave da Meta removida do Keychain."
        } catch { return Pipeline.descrever(error) }
    }

    func importarChaveMetaDoEnv(_ url: URL) -> String {
        do {
            return try cofreMeta.importarDeArquivoEnv(url)
                ? "Chave da Meta importada para o Keychain. O app não precisa mais do .env: você pode apagá-lo."
                : "O arquivo não tem MODEL_API_KEY nem META_API_KEY."
        } catch { return Pipeline.descrever(error) }
    }

    func testarChaveMeta() async -> String {
        do {
            try await transporteMeta.testarChave(try cofreMeta.chaveMeta())
            return "Chave válida: GET /v1/models respondeu."
        } catch { return Pipeline.descrever(error) }
    }

    // MARK: Ajustes ▸ Qualidade

    /// Apaga no servidor as interações guardadas com o store (`DELETE /v1beta/interactions/{id}`), depois da confirmação na view. O id sai
    /// da lista quando a interação foi apagada ou o servidor já não a tem. Devolve as mensagens para a tela.
    func apagarInteracoes(_ ids: [String]) async -> String {
        let chave: String
        do { chave = try cofre.chaveGemini() } catch { return Pipeline.descrever(error) }
        var mensagens: [String] = []
        for id in ids {
            var erro: (any Error)?
            do { try await transporteGemini.apagarInteracao(id: id, chave: chave) } catch { erro = error }
            let resultado = AjustesDaQualidade.resultadoDaExclusao(id, erro: erro)
            if resultado.sai { ajustesDaQualidade.esquecer(interacao: id) }
            mensagens.append(resultado.mensagem)
        }
        return mensagens.joined(separator: "\n")
    }

    // MARK: Ajustes ▸ Armazenamento

    func tamanhosDosCaches() -> [(CategoriaDeCache, UInt64)] {
        caches.tamanhoPorCategoria().sorted { $0.key.rawValue < $1.key.rawValue }.map { ($0.key, $0.value) }
    }

    func limparCaches() {
        do { try caches.limparTudo() } catch { mostrar(error) }
    }

    /// Importa os dados do remix-llm em Python (a pasta `.stems`), só depois da confirmação na view.
    func importarDadosDoPython(_ pasta: URL, confirmados: [String: Projeto.ID] = [:]) async -> ResultadoDaImportacao? {
        let importacao = ImportacaoPython(stemsDoPython: pasta, repositorio: repositorio, caches: caches, motor: motor)
        do {
            let resultado = try await importacao.importar(confirmados: confirmados)
            await recarregar()
            return resultado
        } catch {
            mostrar(error)
            return nil
        }
    }

    func mostrar(_ erro: any Error) {
        mensagem = (erro as? LocalizedError)?.errorDescription ?? String(describing: erro)
    }
}

/// A skill e o título que o visualizador de skills abre.
struct FocoDaSkill: Equatable {
    let nome: String
    let ancora: String?
}

/// Ajustes ▸ Separação, guardado no `UserDefaults`.
enum PadroesDaSeparacao {
    static let segmentos = "separacao.segmentos"

    static func opcoes(_ padroes: UserDefaults = .standard) -> OpcoesDaSeparacao {
        let salvo = padroes.integer(forKey: segmentos)
        return OpcoesDaSeparacao(segmentos: OpcoesDaSeparacao.segmentosOferecidos.contains(salvo) ? salvo : OpcoesDaSeparacao.segmentosPadrao)
    }
}

extension EstudioStore {
    // MARK: Pesos (Ajustes ▸ Separação)

    func situacaoDosPesos() async -> SituacaoDoPeso { await pesos.situacao() }

    /// Baixa e confere os pesos; devolve a mensagem de erro do Error Scenario 4, ou nil.
    func baixarPesos(progresso: @escaping @Sendable (Double) -> Void) async -> String? {
        do { _ = try await pesos.baixar(progresso: progresso); return nil } catch { return Pipeline.descrever(error) }
    }

    func usarPesosLocais(_ url: URL) async -> String? {
        do { _ = try await pesos.usarArquivoLocal(url); return nil } catch { return Pipeline.descrever(error) }
    }

    func apagarPesos() async -> String? {
        do { try await pesos.apagar(); return nil } catch { return Pipeline.descrever(error) }
    }

    // MARK: Modelos opcionais (Ajustes ▸ Modelos)

    /// A situação do modelo na pasta dos pesos do estúdio, a mesma em que o `Pipeline` o procura; nula sem descritor publicado.
    func situacao(de modelo: ModeloOpcional) async -> SituacaoDoPeso? {
        guard let gerenciador = modelo.pesos(pasta: pesos.pasta) else { return nil }
        return await gerenciador.situacao()
    }

    /// Os modelos que o separador exige e que não estão verificados (ausentes, corrompidos ou não publicados).
    func modelosFaltando(para separador: TipoDeSeparador) async -> [ModeloOpcional] {
        var faltando: [ModeloOpcional] = []
        for modelo in ModelosOpcionais.necessarios(para: separador) {
            if await situacao(de: modelo) != .verificado { faltando.append(modelo) }
        }
        return faltando
    }

    /// Baixa do GitHub Releases, confere (tamanho e SHA-256) e extrai o `.mlmodelc`; devolve a mensagem de erro, ou nil.
    func baixar(_ modelo: ModeloOpcional, progresso: @escaping @Sendable (Double) -> Void) async -> String? {
        guard let gerenciador = modelo.pesos(pasta: pesos.pasta) else { return "O \(modelo.nome) ainda não foi publicado." }
        let erro: String?
        do { _ = try await gerenciador.baixar(progresso: progresso); erro = nil } catch { erro = Pipeline.descrever(error) }
        versaoDosModelos += 1
        return erro
    }

    /// Um `.mlmodelc.zip` já baixado ou convertido (`tools/conversao-coreml/saida`): só com o tamanho e o SHA-256 do descritor.
    func usarArquivoLocal(_ url: URL, para modelo: ModeloOpcional) async -> String? {
        guard let gerenciador = modelo.pesos(pasta: pesos.pasta) else { return "O \(modelo.nome) ainda não foi publicado." }
        let erro: String?
        do { _ = try await gerenciador.usarArquivoLocal(url); erro = nil } catch { erro = Pipeline.descrever(error) }
        versaoDosModelos += 1
        return erro
    }

    func apagar(_ modelo: ModeloOpcional) async -> String? {
        guard let gerenciador = modelo.pesos(pasta: pesos.pasta) else { return nil }
        let erro: String?
        do { try await gerenciador.apagar(); erro = nil } catch { erro = Pipeline.descrever(error) }
        versaoDosModelos += 1
        return erro
    }
}
