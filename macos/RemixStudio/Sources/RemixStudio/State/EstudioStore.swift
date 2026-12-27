import AppKit
import Foundation
import Observation
import RemixCore

/// O estado da janela do estúdio: o projeto aberto, os jobs dele e o que eles produziram. É o único caminho entre as views do projeto e o
/// `Pipeline`, a `FilaDeJobs`, o player e a persistência: nenhuma view chama o motor, o repositório ou a fila direto. O que é de Ajustes
/// (as chaves, os modelos e o armazenamento) fica nos controladores de cada tela; a gravação dos arquivos exportados, no `ExportadorDoRender`;
/// e o trabalho de disco roda fora da thread principal (`foraDaTela`), conferindo na volta se o projeto ainda é o aberto.
@Observable
final class EstudioStore {
    let repositorio: RepositorioDeProjetosEmDisco
    let fila: FilaDeJobs
    let player = PlayerDoEstudio()
    let motor: MotorNativo
    private let caches: GerenciadorDeCaches
    /// Os pesos do htdemucs, para perguntar pelo download antes de um job que separa.
    private let pesos: GerenciadorDePesos
    /// O pipeline do estúdio; o AutoMix usa os mesmos stems, análise e grade neural (com os mesmos caches).
    let pipeline: Pipeline
    private let exportador: ExportadorDoRender
    private let cofreGemini: any CofreDeChaves
    private let cofreMeta: any CofreDeChavesMeta

    private(set) var projetos: [Projeto] = []
    private(set) var projeto: Projeto?
    /// As opções do projeto aberto; gravadas no `projeto.json` antes de cada job. As flags são sempre as fixas do motor.
    var opcoes = OpcoesDoJob()
    /// As flags fixas do catálogo do motor (22/12/2026): todo job do app sai com elas, e as gravadas num projeto antigo (que podem ter saído do
    /// catálogo) não valem mais. Um catálogo que não abre deixa o conjunto vazio, e o render sai na linha de base.
    private static let flagsFixas: Set<FlagDoMotor.ID> = (try? FlagDoMotor.fixas(catalogo: MotorNativo.catalogoDeFlags())) ?? []
    private(set) var analise: Analise?
    private(set) var stemsDisponiveis: Set<String> = []
    /// A Letra Alinhada da Tela de Análise (feature da Letra), montada do cache + Letra Colada; `nil` quando não há.
    private(set) var letra: LetraAlinhada?
    /// A Letra Colada salva no projeto, para o editor (vazia quando não há). Lida ao abrir o projeto e mantida a cada colagem ou remoção.
    private(set) var letraColadaAtual = ""
    private(set) var relatorio: RelatorioCritica?
    /// As métricas v2 do render aberto (`metricas-v2.json`), para o painel Diagnóstico; `nil` em renders sem o arquivo.
    private(set) var diagnostico: DiagnosticoDoRender?
    /// O relatório do verificador do render aberto (`verificador.json`, tarefa 33.7); `nil` quando o job não pediu a verificação.
    private(set) var relatorioDoVerificador: RelatorioDoVerificador?
    /// Estado do Índice do Catálogo de Sons (Ajustes ▸ Timbres e indexação em 2º plano, Tarefas 18.1 e 18.2).
    private(set) var contagemPorFonteCatalogo: [FonteDeSons: Int] = [:]
    private(set) var ultimaIndexacaoCatalogo: [FonteDeSons: Date] = [:]
    private(set) var indexandoCatalogo = false
    private(set) var progressoCatalogo = 0.0
    private(set) var etapaCatalogo = ""
    private(set) var ignoradosCatalogo = 0
    /// Os sons do catálogo das fontes ligadas, para a biblioteca do editor e para a validação do plano; `nil` até a primeira leitura.
    private(set) var sonsDoCatalogo: SonsDoCatalogoAberto?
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
    @ObservationIgnored private var secoesLidas: (texto: String, nomes: [String])?

    /// Os nomes das seções do plano do editor, na ordem, para o preview parcial por clique (item 4.2); vazio sem plano válido. Lido uma vez
    /// por texto do plano.
    var nomesDasSecoesDoPlano: [String] {
        if let lidas = secoesLidas, lidas.texto == textoDoPlano { return lidas.nomes }
        let nomes = (try? Plano(json: LeitorJSON.ler(textoDoPlano)))?.secoes.map(\.nome) ?? []
        secoesLidas = (textoDoPlano, nomes)
        return nomes
    }
    /// O que o plano aberto cita e o remix não toca mais (planos de antes de 24/12/2026); vazio num plano atual. O projeto abre e o áudio já
    /// renderizado fica; só um render novo pede outro plano.
    var partesRemovidasDoPlano: [String] {
        if let lidas = partesLidas, lidas.texto == textoDoPlano { return lidas.partes }
        let partes = (try? LeitorJSON.ler(textoDoPlano)).map { PartesRemovidas.citadas(em: $0) } ?? []
        partesLidas = (textoDoPlano, partes)
        return partes
    }
    @ObservationIgnored private var partesLidas: (texto: String, partes: [String])?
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
    /// O mesmo para o planejador GPT, pelo Codex: o aviso da primeira sessão (à OpenAI, pela conta do ChatGPT) e o `codex` instalado.
    var pedidoDoAvisoDoCodex: PedidoDeJob?
    private(set) var situacaoDoCodex: SituacaoDoCodex?
    private(set) var verificandoOCodex = false

    struct PedidoDeJob: Equatable {
        let acao: AcaoDoJob
        let planoManual: JSONValor?
        let separarDeNovo: Bool
    }

    init(motor: MotorNativo, ambiente: AmbienteDoEstudio, exportador: ExportadorDoRender = ExportadorDoRender(destino: PainelDeSalvar())) {
        self.motor = motor
        let pipeline = Pipeline(motor: motor, repositorio: ambiente.repositorio, caches: ambiente.caches, cofre: ambiente.cofre,
                                cofreMeta: ambiente.cofreMeta, pesos: ambiente.pesos)
        self.repositorio = ambiente.repositorio
        self.caches = ambiente.caches
        self.pesos = ambiente.pesos
        self.pipeline = pipeline
        self.exportador = exportador
        cofreGemini = ambiente.cofre
        cofreMeta = ambiente.cofreMeta
        self.fila = FilaDeJobs { job, eventos in
            try await pipeline.executar(job.acao, projeto: job.projeto, opcoes: job.opcoes, eventos: eventos)
        }
        opcoes.flags = Self.flagsFixas
    }

    var job: Job? { jobAtual.flatMap { fila.job($0) } }
    /// Entre o clique e a entrada na fila há esperas (a conferência dos pesos e a gravação das opções): sem isto, dois cliques seguidos enfileiravam
    /// dois jobs, com o dobro das chamadas ao LLM, e "Cancelar" só alcançava o último.
    private(set) var pedidoEmCurso = false
    var ocupado: Bool { pedidoEmCurso || (job.map { !$0.estado.terminal } ?? false) }
    @ObservationIgnored private var ilegiveisAvisados: Set<Projeto.ID> = []

    /// Recusa mexer nos arquivos do projeto enquanto um job dele espera na fila ou os lê e grava, e diz por quê. Vale para qualquer job da fila:
    /// os do lote e os do set não passam por `jobAtual`.
    private func recusarDuranteOJob(_ id: Projeto.ID) -> Bool {
        guard pedidoEmCurso || fila.ocupa(id) else { return false }
        mensagem = "Este projeto tem um job na fila ou em andamento. Espere terminar ou cancele antes de mudar os arquivos dele."
        return true
    }
    var pastaDoProjeto: URL? { projeto.map { repositorio.pasta(de: $0.id) } }

    // MARK: Projetos

    func recarregar() async {
        do {
            projetos = try await repositorio.listar()
            let ilegiveis = Set(try await repositorio.ilegiveis())
            if !ilegiveis.isSubset(of: ilegiveisAvisados) {
                mensagem = "\(ilegiveis.count == 1 ? "Um projeto não abre" : "\(ilegiveis.count) projetos não abrem") (projeto.json corrompido ou de outra versão) "
                    + "e não aparece\(ilegiveis.count == 1 ? "" : "m") na lista. Os arquivos continuam em \(ilegiveis.map(\.uuidString).sorted().joined(separator: ", "))."
            }
            ilegiveisAvisados = ilegiveis
        } catch { mostrar(error) }
        if let aberto = projeto, let atualizado = projetos.first(where: { $0.id == aberto.id }) { projeto = atualizado }
    }

    func abrir(_ id: Projeto.ID?) async {
        guard let id else { fechar(); return }
        guard projeto?.id != id else { return }
        do {
            let aberto = try await repositorio.carregar(id)
            let repositorio = repositorio
            let letraColada = await foraDaTela { repositorio.lerLetraColada(aberto.id) ?? "" }
            fechar()
            projeto = aberto
            letraColadaAtual = letraColada
            opcoes = OpcoesDoJob(aberto.opcoes)
            opcoes.flags = Self.flagsFixas
            await carregarEstadoSalvo(aberto)
        } catch { mostrar(error) }
    }

    private func fechar() {
        projeto = nil
        analise = nil
        stemsDisponiveis = []
        letra = nil
        letraColadaAtual = ""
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
        guard !ocupado else {
            mensagem = "Espere o job em andamento terminar antes de criar a música de teste."
            return
        }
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

    /// Só depois da confirmação na view. A pasta vai para o Lixo do Finder; devolve onde ela foi parar, para o Desfazer (item 4.6 do
    /// mapeamento de 22/12).
    @discardableResult
    func apagar(_ id: Projeto.ID) async -> URL? {
        guard !recusarDuranteOJob(id) else { return nil }
        do {
            if projeto?.id == id { fechar() }
            let noLixo = try await repositorio.moverParaOLixo(id)
            await recarregar()
            return noLixo
        } catch {
            mostrar(error)
            return nil
        }
    }

    /// O Desfazer de `apagar`: a pasta volta do Lixo e o remix reaparece na lista.
    func restaurar(_ id: Projeto.ID, de noLixo: URL) async {
        do {
            try await repositorio.restaurarDoLixo(noLixo, id: id)
            await recarregar()
        } catch { mostrar(error) }
    }

    /// O modelo do set desistiu de um remix vazio e a pasta dele já saiu do disco: ele também sai da lista e, se estava aberto, da tela.
    func esquecerProjetoRemovido(_ id: Projeto.ID) async {
        if projeto?.id == id { fechar() }
        await recarregar()
    }

    // MARK: Fonte

    func abrirMusica(_ url: URL) async {
        guard let anterior = projeto, !recusarDuranteOJob(anterior.id) else { return }
        do {
            let atualizado = try await repositorio.importarMusica(url, em: anterior.id)
            if projeto?.id == anterior.id {
                projeto = atualizado
                if !anterior.stemsProntos.isEmpty, atualizado.stemsProntos.isEmpty {
                    if opcoes.separador == .stemsProntos { opcoes.separador = .demucsNativo }
                    mensagem = "Os stems prontos eram da música anterior e saíram do projeto. Uma cópia ficou na pasta stems-anteriores."
                }
                analise = nil
                stemsDisponiveis = []
                letra = nil
                // o remix aberto continua no player; o original passa a ser a música nova
                try? player.carregar(remix: remixAberto(em: atualizado), original: musicaURL(atualizado))
                await carregarAnaliseSalva(atualizado)
            }
            await recarregar()
        } catch { mostrar(error) }
    }

    /// O `remix.wav` do render que a tela mostra, se ele está no disco.
    private func remixAberto(em p: Projeto) -> URL? {
        guard let render = renderAtual, let pasta = try? repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: p.id) else { return nil }
        let remix = pasta.appendingPathComponent("remix.wav")
        return FileManager.default.fileExists(atPath: remix.path) ? remix : nil
    }

    /// Stems prontos: uma pasta ou arquivos com os nomes do Demucs (`vocals.wav` obrigatório), copiados para `stems/` do projeto.
    func definirStemsProntos(_ urls: [URL]) async {
        guard let atual = projeto, !recusarDuranteOJob(atual.id) else { return }
        let arquivos = ArquivosDoProjeto(pasta: repositorio.pasta(de: atual.id))
        do {
            let lista = try await foraDaTela { try arquivos.importarStems(urls) }
            let atualizado = try await repositorio.atualizar(atual.id) { $0.stemsProntos = lista }
            guard projeto?.id == atual.id else { return }
            projeto = atualizado
            opcoes.separador = .stemsProntos
            analise = nil
        } catch let erro as ErroDeStemsProntos {
            mensagem = erro.localizedDescription
        } catch { mostrar(error) }
    }

    func limparStemsProntos() async {
        guard let atual = projeto, !recusarDuranteOJob(atual.id) else { return }
        let arquivos = ArquivosDoProjeto(pasta: repositorio.pasta(de: atual.id))
        do {
            try await foraDaTela { try arquivos.apagarStems() }
            let atualizado = try await repositorio.atualizar(atual.id) { $0.stemsProntos = [] }
            guard projeto?.id == atual.id else { return }
            projeto = atualizado
            opcoes.separador = .demucsNativo
            analise = nil
        } catch { mostrar(error) }
    }

    // MARK: Letra (feature da Letra)

    /// O limite da Letra Colada, em caracteres (R5.4).
    static let limiteDaLetraColada = 20_000

    /// Se a Chave da Letra está ligada em Ajustes ▸ Qualidade.
    var letraLigada: Bool { ajustesDaQualidade.letraParaOPlanejador }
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
            let vazia = texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if vazia {
                try await repositorio.removerLetraColada(atual.id)
            } else {
                try await repositorio.salvarLetraColada(texto, em: atual.id)
            }
            guard projeto?.id == atual.id else { return }
            letraColadaAtual = vazia ? "" : texto
            await recalcularLetra(atual)
        } catch { mostrar(error) }
    }

    func removerLetra() async {
        guard let atual = projeto else { return }
        do {
            try await repositorio.removerLetraColada(atual.id)
            guard projeto?.id == atual.id else { return }
            letraColadaAtual = ""
            await recalcularLetra(atual)
        } catch { mostrar(error) }
    }

    /// Fixa o idioma da letra (`nil` = automático) no projeto e recalcula a Letra Alinhada da tela.
    func definirIdiomaDaLetra(_ idioma: String?) async {
        guard let atual = projeto else { return }
        do {
            let atualizado = try await repositorio.atualizar(atual.id) { $0.opcoes.idiomaDaLetra = idioma }
            guard projeto?.id == atual.id else { return }
            projeto = atualizado
            await recalcularLetra(atualizado)
        } catch { mostrar(error) }
    }

    /// A Letra Alinhada do cache e da Letra Colada, lida fora da tela; só entra se o projeto ainda é o aberto.
    private func recalcularLetra(_ p: Projeto) async {
        let pipeline = pipeline
        let recalculada = await foraDaTela { pipeline.letraEmCache(de: p) }
        guard projeto?.id == p.id else { return }
        letra = recalculada
    }

    // MARK: Jobs

    /// Enfileira o job. Se ele vai precisar da separação nativa e os pesos ainda não estão verificados, primeiro pergunta
    /// "Baixar os pesos do htdemucs, 84 MB, do Hugging Face?" (`pedidoDosPesos`); o download só acontece com o sim.
    func executar(_ acao: AcaoDoJob, planoManual: JSONValor? = nil, separarDeNovo: Bool = false) {
        guard let projeto, !ocupado else { return }
        let pedido = PedidoDeJob(acao: acao, planoManual: planoManual, separarDeNovo: separarDeNovo)
        var opcoesDoPedido = opcoes
        opcoesDoPedido.planoManual = planoManual
        if ajustesDaQualidade.precisaDoAvisoDoClaude(acao, opcoesDoPedido, versaoAtual: projeto.versaoAtual) {
            pedidoDoAvisoDoClaude = pedido
            return
        }
        if ajustesDaQualidade.precisaDoAvisoDoCodex(acao, opcoesDoPedido, versaoAtual: projeto.versaoAtual) {
            pedidoDoAvisoDoCodex = pedido
            return
        }
        seguir(pedido)
    }

    private func seguir(_ pedido: PedidoDeJob) {
        let id = projeto?.id
        pedidoEmCurso = true
        Task {
            let precisa = await precisaDosPesos(pedido)
            pedidoEmCurso = false  // `enfileirar` marca de novo, na mesma volta da thread principal
            // a conferência lê o disco: se nesse meio-tempo o usuário trocou de projeto, o pedido era do anterior e não segue
            guard projeto?.id == id else { return }
            if precisa {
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

    /// O "sim" ao aviso da primeira sessão do Codex.
    func confirmarAvisoDoCodex() {
        guard let pedido = pedidoDoAvisoDoCodex else { return }
        pedidoDoAvisoDoCodex = nil
        ajustesDaQualidade.confirmarCodex()
        seguir(pedido)
    }

    /// Lê o `codex` (caminho, versão e método do login) para Ajustes ▸ Qualidade ▸ Codex. Não gasta a cota da assinatura.
    func verificarOCodex() async {
        guard !verificandoOCodex else { return }
        verificandoOCodex = true
        let caminho = ajustesDaQualidade.caminhoDoCodex.trimmingCharacters(in: .whitespacesAndNewlines)
        situacaoDoCodex = await SituacaoDoCodex.verificar(caminho: caminho.isEmpty ? nil : caminho)
        verificandoOCodex = false
    }

    /// A resposta "Baixar" à pergunta dos pesos: o job segue e o pipeline baixa antes de separar.
    func confirmarDownloadDosPesos() {
        guard let pedido = pedidoDosPesos else { return }
        pedidoDosPesos = nil
        enfileirar(pedido, permitirDownload: true)
    }

    private func precisaDosPesos(_ pedido: PedidoDeJob) async -> Bool {
        guard pedido.acao != .musicaDeTeste, opcoes.separador == .demucsNativo, let atual = projeto, let musica = atual.musica else { return false }
        if !pedido.separarDeNovo {
            let caches = caches, pasta = repositorio.pasta(de: atual.id)
            if await foraDaTela({ caches.buscarStems(chave: musica.chave, pastaDoProjeto: pasta) != nil }) { return false }
        }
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
        pedidoEmCurso = true
        Task {
            await salvarOpcoes()  // antes do job: o pipeline e esta gravação nunca mexem no projeto.json ao mesmo tempo
            let id = fila.enfileirar(acao, projeto: atual.id, opcoes: opcoesDoJob)
            jobAtual = id
            pedidoEmCurso = false
            let fim = await fila.aguardar(id)
            await concluir(fim)
        }
    }

    // MARK: Remix em lote (item 3.2 do mapeamento de 22/12)

    /// Quantos remixes do lote já terminaram, de quantos; `nil` sem lote.
    private(set) var lote: (feitos: Int, total: Int)?

    /// Cada música vira um remix novo, com a direção e as opções da tela (o pedido, o estilo, o BPM, o planejador e a saída), e entra na fila
    /// com a ação completa. Os jobs rodam um de cada vez, na ordem das músicas; o projeto aberto não muda.
    func remixarEmLote(_ musicas: [URL]) async {
        guard !musicas.isEmpty else { return }
        guard lote == nil else {
            mensagem = "Já há um lote na fila: espere ele terminar."
            return
        }
        var opcoesDoJob = opcoes
        if opcoesDoJob.separador == .stemsProntos { opcoesDoJob.separador = OpcoesDoJob().separador }  // as músicas novas não têm stems prontos
        guard !ajustesDaQualidade.precisaDoAvisoDoClaude(.completo, opcoesDoJob, versaoAtual: nil) else {
            mensagem = "Gere um remix com o Claude primeiro e confirme o aviso dele; depois o lote pode usá-lo."
            return
        }
        guard !ajustesDaQualidade.precisaDoAvisoDoCodex(.completo, opcoesDoJob, versaoAtual: nil) else {
            mensagem = "Gere um remix com o GPT primeiro e confirme o aviso dele; depois o lote pode usá-lo."
            return
        }
        if opcoesDoJob.separador == .demucsNativo, await pesos.situacao() != .verificado {
            mensagem = "Os pesos da separação ainda não estão no Mac: gere um remix sozinho primeiro (ele pede para baixá-los) ou escolha a separação CoreML."
            return
        }
        opcoesDoJob.planoManual = nil
        opcoesDoJob.separarDeNovo = false
        opcoesDoJob.permitirDownloadDosPesos = false
        opcoesDoJob.separacao = PadroesDaSeparacao.opcoes()
        ajustesDaQualidade.aplicar(em: &opcoesDoJob)
        let opcoesDoProjeto = opcoesDoJob.paraProjeto

        var jobs: [Job.ID] = []
        for musica in musicas {
            do {
                let nome = musica.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ")
                let criado = try await comPadroes(try await repositorio.criar(nome: nome))
                _ = try await repositorio.atualizar(criado.id) { p in
                    var o = opcoesDoProjeto
                    o.idiomaDaLetra = p.opcoes.idiomaDaLetra
                    p.opcoes = o
                }
                _ = try await repositorio.importarMusica(musica, em: criado.id)
                jobs.append(fila.enfileirar(.completo, projeto: criado.id, opcoes: opcoesDoJob))
            } catch { mostrar(error) }
        }
        await recarregar()
        guard !jobs.isEmpty else { return }
        lote = (0, jobs.count)
        for id in jobs {
            let fim = await fila.aguardar(id)
            await concluir(fim)
            lote = lote.map { ($0.feitos + 1, $0.total) }
        }
        lote = nil
    }

    // MARK: Remixes do set

    /// Um job que o modelo do set pediu: entra na mesma fila, com o andamento em `aoInformar`. Cancelar a tarefa cancela o job.
    func executarParaOSet(_ acao: AcaoDoJob, projeto id: Projeto.ID, opcoes: OpcoesDoJob,
                          aoInformar: @escaping @Sendable (String) -> Void) async throws -> ResultadoDoJob {
        try Task.checkCancellation()
        let job = fila.enfileirar(acao, projeto: id, opcoes: opcoes)
        let andamento = Task {
            var ultima = ""
            while !Task.isCancelled, let atual = fila.job(job), !atual.estado.terminal {
                let etapa = atual.estado == .naFila ? "na fila" : atual.etapa
                if etapa != ultima, !etapa.isEmpty {
                    ultima = etapa
                    aoInformar(etapa)
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        let fim = await withTaskCancellationHandler { await fila.aguardar(job) } onCancel: { Task { @MainActor in self.fila.cancelar(job) } }
        andamento.cancel()
        await concluir(fim, avisar: false)
        switch fim.estado {
        case .concluido:
            guard let resultado = fim.resultado else { throw ErroDoJobDoSet(errorDescription: "O remix terminou sem resultado.") }
            return resultado
        case .cancelado: throw CancellationError()
        default: throw ErroDoJobDoSet(errorDescription: fim.erro ?? "O remix falhou.")
        }
    }

    private struct ErroDoJobDoSet: LocalizedError { let errorDescription: String? }

    /// As opções de partida de um remix criado pelo set: os Ajustes e as correções do motor, sem nada do projeto aberto.
    func opcoesParaOSet(separador: TipoDeSeparador) -> OpcoesDoJob {
        var o = OpcoesDoJob()
        o.separador = separador
        o.flags = Self.flagsFixas
        o.separacao = PadroesDaSeparacao.opcoes()
        ajustesDaQualidade.aplicar(em: &o)
        return o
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

    private func concluir(_ job: Job, avisar: Bool = true) async {
        if avisar { avisarDoFim(job) }
        if job.estado == .concluido, job.resultado?.render != nil, PreferenciasDeRetencao.compactarSozinho {
            // itens 2.1 e 2.2 do mapeamento de 22/12: com a opção ligada, os renders antigos deste remix perdem os stems e o Atmos
            _ = try? await repositorio.compactarRenders(job.projeto, manterCompletos: PreferenciasDeRetencao.manterCompletos)
        }
        // os ids das interações guardadas com o store ficam para apagar, mesmo que o usuário tenha trocado de projeto
        if let r = job.resultado { ajustesDaQualidade.guardarInteracoes(de: r) }
        await recarregar()
        guard job.projeto == projeto?.id else { return }
        switch job.estado {
        case .concluido:
            guard let r = job.resultado else { return }
            if let a = r.analise { analise = a; await guardarResumo(a, em: job.projeto) }
            if let s = r.stems { stemsDisponiveis = s }
            if r.letra != nil { letra = r.letra }
            if let p = r.plano { textoDoPlano = EscritorJSON.escrever(p, indentacao: 2) }
            avisos = r.avisos
            verificacao = nil
            if let relatorio = r.relatorio { self.relatorio = relatorio }
            if let metricas = r.metricasV2 { diagnostico = DiagnosticoDoRender(metricas: metricas, masterEstudio: r.masterEstudio) }
            if r.render != nil {
                relatorioDoVerificador = r.relatorioDoVerificador
            }
            if r.sessaoV2 != nil || r.render != nil {
                // num render, carregarRender lê o mesmo de lint.json e de sessao-llm.jsonl; um render sem o v2 limpa a área
                lint = r.lint
                sessoesV2 = ResumoDaSessaoV2.de(r)
                skillsForaDoCatalogo = r.skillsForaDoCatalogo
            }
            if !r.marcos.isEmpty { marcos = r.marcos }
            // daqui em diante há esperas (a letra do cache, os arquivos do render): antes de cada passo, o projeto do job ainda é o aberto
            if r.letra == nil, let p = projeto { await recalcularLetra(p) }
            guard job.projeto == projeto?.id else { return }
            if let render = r.render { await carregarRender(render) }
            guard job.projeto == projeto?.id else { return }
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

    /// O fim de um job com o app em segundo plano vira aviso no Dock (item 3.5 do mapeamento de 22/12); o cancelamento é do próprio usuário.
    private func avisarDoFim(_ job: Job) {
        let nome = projetos.first { $0.id == job.projeto }?.nome ?? "Remix"
        switch job.estado {
        case .concluido:
            let titulo = switch job.acao {
            case .completo, .renderizar: "Remix pronto"
            case .analisar: "Análise pronta"
            case .planejar: "Plano pronto"
            case .separar: "Stems prontos"
            case .musicaDeTeste: "Música de teste pronta"
            case .prepararAB: "Sessão A/B pronta"
            }
            AvisoDeFimDeJob.avisar(titulo: titulo, corpo: nome)
        case .erro:
            AvisoDeFimDeJob.avisar(titulo: "O job falhou", corpo: "\(nome): \(job.erro ?? "veja o Registro no inspetor.")")
        default:
            break
        }
    }

    /// O que o projeto já tem em disco: a versão atual do plano e o último render (crítica, marcos, forma de onda e player). Cada leitura
    /// roda fora da tela e só entra se o projeto ainda é o aberto.
    private func carregarEstadoSalvo(_ aberto: Projeto) async {
        func aindaAberto() -> Bool { projeto?.id == aberto.id }
        if let versao = aberto.versaoAtual, let plano = try? await repositorio.carregarPlano(versao: versao, em: aberto.id) {
            guard aindaAberto() else { return }
            textoDoPlano = EscritorJSON.escrever(plano, indentacao: 2)
        }
        await carregarAnaliseSalva(aberto)
        guard aindaAberto() else { return }
        if let render = aberto.renders.last { await carregarRender(render) }
        else { try? player.carregar(remix: nil, original: musicaURL(aberto)) }
    }

    /// A análise, os stems e a letra que os caches já têm da música do projeto, se ela ainda é a da tela.
    private func carregarAnaliseSalva(_ aberto: Projeto) async {
        let pipeline = pipeline
        let guardada = await foraDaTela { pipeline.estadoEmCache(de: aberto) }
        guard projeto?.id == aberto.id, projeto?.musica == aberto.musica else { return }
        letra = guardada?.letra
        guard let guardada else { return }
        analise = guardada.analise
        stemsDisponiveis = guardada.stems
        await guardarResumo(guardada.analise, em: aberto.id)
    }

    private func musicaURL(_ p: Projeto) -> URL? {
        p.musica.flatMap { try? repositorio.resolverCaminho($0.arquivo, campo: "musica.arquivo", em: p.id) }
    }

    /// Grava no projeto o BPM e o tom da análise, para a lista lateral (item 4.5 do mapeamento de 22/12). Só escreve quando mudou.
    private func guardarResumo(_ analise: Analise, em id: Projeto.ID) async {
        let resumo = ResumoDaMusica(analise)
        guard projetos.first(where: { $0.id == id })?.resumo != resumo else { return }
        guard (try? await repositorio.atualizar(id, { $0.resumo = resumo })) != nil else { return }
        if let i = projetos.firstIndex(where: { $0.id == id }) { projetos[i].resumo = resumo }
        if projeto?.id == id { projeto?.resumo = resumo }
    }

    /// O projeto tem um job na fila ou rodando.
    func ocupado(_ id: Projeto.ID) -> Bool { fila.ocupa(id) }

    // MARK: Histórico de renders (item 3.3 do mapeamento de 22/12)

    /// Mostra e toca um render anterior do projeto: a onda, os marcos, a crítica e o player passam a ser os dele.
    func abrirRender(_ render: RenderDoProjeto) async {
        guard projeto?.renders.contains(where: { $0.job == render.job }) == true else { return }
        player.pausar()
        await carregarRender(render)
    }

    /// Marca (ou desmarca) um render para ficar completo: a compactação não tira os stems nem o Atmos dele.
    func marcarParaManter(_ render: RenderDoProjeto, _ manter: Bool) async {
        guard let id = projeto?.id else { return }
        do {
            let atualizado = try await repositorio.marcarParaManter(id, job: render.job, manter)
            guard projeto?.id == id else { return }
            projeto = atualizado
            if renderAtual?.job == render.job { renderAtual = atualizado.renders.first { $0.job == render.job } }
        } catch { mostrar(error) }
    }

    /// O render ainda tem os stems no disco (não foi compactado nem gerado sem eles).
    func temStems(_ render: RenderDoProjeto) -> Bool {
        guard let id = projeto?.id, let pasta = try? repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: id) else { return false }
        return FileManager.default.fileExists(atPath: pasta.appendingPathComponent(RetencaoDeRenders.pastaDosStems).path)
    }

    func revelarRender(_ render: RenderDoProjeto) {
        guard let id = projeto?.id, let pasta = try? repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: id) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([pasta])
    }

    private func carregarRender(_ render: RenderDoProjeto) async {
        guard let atual = projeto, let pasta = try? repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: atual.id) else { return }
        renderAtual = render
        // os arquivos do render são lidos fora da tela: se nesse meio-tempo o usuário trocou de projeto ou outro render tomou o lugar deste, o
        // resultado não é mais da tela e não grava nada
        func aindaEhOAberto() -> Bool { projeto?.id == atual.id && renderAtual == render }
        let salvo = await foraDaTela { RenderSalvo.ler(pasta: pasta) }
        guard aindaEhOAberto() else { return }
        if let lido = salvo.relatorio { relatorio = lido }
        if let lidos = salvo.marcos { marcos = lidos }
        diagnostico = salvo.diagnostico
        relatorioDoVerificador = salvo.relatorioDoVerificador
        lint = salvo.lint
        sessoesV2 = salvo.sessoesV2
        let remix = pasta.appendingPathComponent("remix.wav")
        do {
            try player.carregar(remix: FileManager.default.fileExists(atPath: remix.path) ? remix : nil, original: musicaURL(atual))
            // os picos gravados com o render (item 1.6); sem eles (renders antigos), o WAV é decodificado uma vez, fora da fila do motor, e os
            // picos ficam guardados para a próxima abertura
            let picos: PicosDoRender
            if let guardados = await foraDaTela({ PicosDoRender.ler(pasta: pasta) }) {
                picos = guardados
            } else {
                let audio = try await motor.decodificar(remix)
                picos = await foraDaTela { PicosDoRender.calcular(audio, wav: remix) }
                picos.gravar(em: pasta)
            }
            guard aindaEhOAberto() else { return }
            duracaoDoRemix = picos.duracao
            formaDeOnda = picos.picos
        } catch {
            guard aindaEhOAberto() else { return }
            formaDeOnda = []
        }
    }

    // MARK: Plano

    func formatarPlano() {
        do { textoDoPlano = try EditorDoPlano.formatar(textoDoPlano) } catch { verificacao = EditorDoPlano.verificar(textoDoPlano, analise: analiseOuVazia, stems: nil, flags: opcoes.flags, sons: contextoDosSons) }
    }

    @discardableResult
    func validarPlano() -> EditorDoPlano.Verificacao? {
        guard let analise else {
            mensagem = "Analise a música antes de validar o plano (Só analisar)."
            return nil
        }
        let resultado = EditorDoPlano.verificar(textoDoPlano, analise: analise, stems: stemsDisponiveis, flags: opcoes.flags, sons: contextoDosSons)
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

    /// Arquivo ▸ Exportar: o destino é perguntado aqui, e a cópia roda fora da tela.
    func exportar(_ item: ItemDeExportacao) {
        do {
            guard let exportacao = try exportador.preparar(item, pastaDoRender: pastaDoRender, textoDoPlano: textoDoPlano) else { return }
            Task {
                do { try await foraDaTela { try exportacao.gravar() } } catch { mostrar(error) }
            }
        } catch { mostrar(error) }
    }

    /// Arquivo ▸ Exportar ▸ Remix para DJ (item 3.1 do mapeamento de 22/12).
    func exportarParaDJ() {
        do {
            let titulo = projeto?.nome ?? "Remix"
            guard let exportacao = try exportador.prepararParaDJ(pastaDoRender: pastaDoRender, titulo: titulo,
                                                                 tonalidadeOriginal: analise?.tonalidade, marcos: marcos,
                                                                 duracao: duracaoDoRemix) else { return }
            Task {
                do { try await foraDaTela { try exportacao.gravar() } } catch { mostrar(error) }
            }
        } catch { mostrar(error) }
    }

    private var pastaDoRender: URL? {
        guard let atual = projeto, let render = renderAtual else { return nil }
        return try? repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: atual.id)
    }

    /// URL do `remix.wav` renderizado atualmente, usado pela ponte "Enviar remix para um Set…".
    var arquivoDoRemixRenderizado: URL? {
        guard let pasta = pastaDoRender else { return nil }
        let wav = pasta.appendingPathComponent("remix.wav")
        return FileManager.default.fileExists(atPath: wav.path) ? wav : nil
    }

    // MARK: Catálogo de Sons (Requisito 3.8, 18.1–18.4)

    func atualizarStatusDoCatalogo() async {
        let urlIndice = caches.arquivoIndiceCatalogo
        let snapshot = await foraDaTela { () -> ([FonteDeSons: Int], [FonteDeSons: Date]) in
            guard let indice = try? IndiceDoCatalogo(url: urlIndice) else { return ([:], [:]) }
            let todos = (try? indice.todosRecursos()) ?? []
            var contagens: [FonteDeSons: Int] = [:]
            for r in todos { contagens[r.fonte, default: 0] += 1 }
            var datas: [FonteDeSons: Date] = [:]
            for f in FonteDeSons.allCases {
                if let d = indice.ultimaIndexacao(fonte: f) { datas[f] = d }
            }
            return (contagens, datas)
        }
        contagemPorFonteCatalogo = snapshot.0
        ultimaIndexacaoCatalogo = snapshot.1
    }

    func indexarCatalogoEmSegundoPlano() {
        guard !indexandoCatalogo else { return }
        indexandoCatalogo = true
        progressoCatalogo = 0
        etapaCatalogo = "Preparando indexação…"
        ignoradosCatalogo = 0
        let pref = ajustesDaQualidade.timbres
        let urlIndice = caches.arquivoIndiceCatalogo
        let aoProgresso: @Sendable (ProgressoDaIndexacao) -> Void = { [weak self] p in
            Task { @MainActor in
                self?.progressoCatalogo = p.fracao
                self?.etapaCatalogo = p.etapa
                self?.ignoradosCatalogo = p.ignorados
            }
        }
        Task.detached(priority: .utility) { [weak self] in
            do {
                let indice = try IndiceDoCatalogo(url: urlIndice)
                let resumo = try indice.atualizar(
                    fontes: pref.configuracaoDeFontes(),
                    progresso: aoProgresso
                )
                var datas: [FonteDeSons: Date] = [:]
                for f in FonteDeSons.allCases {
                    if let d = indice.ultimaIndexacao(fonte: f) { datas[f] = d }
                }
                let datasFinais = datas
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.contagemPorFonteCatalogo = resumo.contagemPorFonte
                    self.ultimaIndexacaoCatalogo = datasFinais
                    self.ignoradosCatalogo = resumo.arquivosIgnorados
                    self.progressoCatalogo = 1.0
                    self.etapaCatalogo = "Catálogo atualizado (\(resumo.totalRecursos) sons, \(resumo.arquivosIgnorados) ignorados)."
                    self.indexandoCatalogo = false
                }
            } catch {
                let msg = error.localizedDescription
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.etapaCatalogo = "Erro ao indexar: \(msg)"
                    self.indexandoCatalogo = false
                }
            }
        }
    }

    /// O catálogo em memória, para a validação saber que um loop não existe ou não cabe no BPM.
    var contextoDosSons: ContextoDeValidacaoDeSons? {
        sonsDoCatalogo.flatMap { $0.retrato.recursos.isEmpty ? nil : ContextoDeValidacaoDeSons(retrato: $0.retrato) }
    }

    /// Lê o índice do catálogo com as fontes ligadas em Ajustes ▸ Timbres. Sem índice ainda, o catálogo fica vazio.
    func carregarSonsDoCatalogo() async {
        let url = caches.arquivoIndiceCatalogo, fontes = ajustesDaQualidade.timbres.fontesLigadas
        sonsDoCatalogo = await foraDaTela {
            let indice = try? IndiceDoCatalogo(url: url)
            let retrato = (try? CatalogoDeSons(indice: indice).retrato(fontesLigadas: fontes)) ?? .vazio
            return SonsDoCatalogoAberto(retrato: retrato, indice: indice)
        }
    }

    /// As opções da mesa do editor: as do projeto, com os Ajustes, como num job.
    func opcoesDaMesa() -> OpcoesDoJob {
        var o = opcoes
        o.separacao = PadroesDaSeparacao.opcoes()
        ajustesDaQualidade.aplicar(em: &o)
        return o
    }

    /// O provedor de uma sessão de ferramentas (o set e o chat do editor), com o Automático resolvido pelas chaves no Keychain; `nil` é nenhum
    /// provedor configurado. A Meta, o Claude e o GPT usam o modelo e o esforço dos Ajustes. `uso` completa a frase do que falta ("montar o set").
    func provedor(_ planejador: PlanejadorDoSet, uso: String, modeloGemini: String?, nivelGemini: NivelDeRaciocinio?) throws -> ProvedorDJ? {
        // o Keychain só é lido para o provedor escolhido (no Automático, a Meta só sem chave do Gemini)
        let temGemini = { !((try? self.cofreGemini.chave()) ?? "").isEmpty }
        let temMeta = { !((try? self.cofreMeta.chave()) ?? "").isEmpty }
        let escolhido: PlanejadorDoSet
        // no Automático, a chave do resolvido já foi conferida
        var conferida = false
        if planejador == .automatico {
            let gemini = temGemini()
            guard let resolvido = planejador.resolvido(temChaveGemini: gemini, temChaveMeta: !gemini && temMeta()) else { return nil }
            escolhido = resolvido
            conferida = true
        } else {
            escolhido = planejador
        }
        let ajustes = ajustesDaQualidade
        switch escolhido {
        case .geminiV2:
            guard conferida || temGemini() else { throw ProvedorIndisponivel("Configure a chave do Gemini em Ajustes ▸ Gemini para \(uso) com o Gemini v2.") }
            return try .gemini(modelo: modeloGemini, nivel: nivelGemini, cofre: cofreGemini)
        case .meta:
            guard conferida || temMeta() else { throw ProvedorIndisponivel("Configure a chave da Meta em Ajustes ▸ Meta para \(uso) com a Meta.") }
            return try .meta(modelo: ajustes.modeloMeta, esforco: ajustes.esforcoMeta, cofre: cofreMeta)
        case .claudeCode:
            let caminho = ajustes.caminhoDoClaude.trimmingCharacters(in: .whitespacesAndNewlines)
            let localizador = LocalizadorDoClaudeCode(configurado: caminho.isEmpty ? nil : caminho)
            let executavel = try localizador.localizarOuFalhar()
            return .claudeCode(modelo: ajustes.modeloClaude, esforco: ajustes.esforcoClaude, executavel: executavel,
                               conferirAntes: { _ = try await localizador.conferir(executavel) })
        case .codex:
            let caminho = ajustes.caminhoDoCodex.trimmingCharacters(in: .whitespacesAndNewlines)
            let localizador = LocalizadorDoCodex(configurado: caminho.isEmpty ? nil : caminho)
            let executavel = try localizador.localizarOuFalhar()
            return .codex(modelo: ajustes.modeloCodex, esforco: ajustes.esforcoCodex, executavel: executavel,
                          conferirAntes: { try await localizador.conferir(executavel) })
        case .automatico:
            return nil
        }
    }

    func mostrar(_ erro: any Error) {
        mensagem = (erro as? LocalizedError)?.errorDescription ?? String(describing: erro)
    }
}

/// O catálogo de sons lido para a tela: os sons e o índice, que guarda a combinação de cada loop com os acordes.
nonisolated struct SonsDoCatalogoAberto: Sendable {
    let retrato: RetratoDoCatalogo
    let indice: IndiceDoCatalogo?
}

/// Por que o provedor escolhido não pode rodar.
struct ProvedorIndisponivel: LocalizedError {
    let errorDescription: String?
    init(_ motivo: String) { errorDescription = motivo }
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
