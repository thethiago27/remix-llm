import Foundation
import Observation
import RemixCore

/// O estado do editor do projeto aberto (design, "Quem guarda o quê"): o documento lido do texto do plano, a seção escolhida, o zoom, o Render de
/// Referência, a escuta, a biblioteca de loops e o chat. A `NavegacaoDoEstudio` o cria na primeira entrada no modo Editor e o solta quando o
/// projeto muda. O texto do plano continua no `EstudioStore`; o editor só o lê a cada mudança (Requisito 2.10).
@Observable
final class EditorDoRemix {
    /// Um render do projeto lido do disco, pela pasta que a ponte devolve: o `plano.json`, os marcos do `render.json` e as métricas v2.
    struct RenderLido {
        let render: RenderDoProjeto
        let plano: DocumentoDoPlano?
        let marcos: [MarcoDoRemix]
        let metricas: MetricasV2?
        /// O BPM do `plano.json` deste render, que o motor usou (R1-M3); `nil` sem um número positivo.
        let bpm: Double?
        let pasta: URL

        init(render: RenderDoProjeto, pasta: URL) {
            func texto(_ nome: String) -> String? { try? String(contentsOf: pasta.appendingPathComponent(nome), encoding: .utf8) }
            self.render = render
            plano = texto("plano.json").map { DocumentoDoPlano(texto: $0) }
            marcos = texto("render.json").flatMap { try? LeitorJSON.ler($0) }.map { MarcoDoRemix.lista(renderJSON: $0) } ?? []
            metricas = texto("metricas-v2.json").flatMap { try? MetricasV2(texto: $0) }
            let objeto: ObjetoJSON? = if case .objeto(let objeto)? = plano?.json { objeto } else { nil }
            bpm = objeto?["bpm"]?.comoNumero.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            self.pasta = pasta
        }
    }

    private(set) var documento = DocumentoDoPlano(texto: "")
    /// `EditorDoPlano.verificar` do texto com a análise e os stems do estúdio; `nil` sem análise (Requisito 1.9).
    private(set) var verificacao: EditorDoPlano.Verificacao?
    /// O Render de Referência: o último render com `secoes` vazio cujo `remix.wav` existe (Requisito 3.1).
    private(set) var referencia: RenderLido?
    private(set) var faixas: [FaixaDeBus] = []
    /// Os loops de todas as seções, com a linha de cada um na timeline.
    private(set) var blocos: [BlocoDeLoop] = []
    /// O `indice` no JSON da seção escolhida; a timeline, os loops e o inspector mostram essa seção.
    var secaoEscolhida: Int?
    /// Pontos por compasso; a `LayoutDaTimeline` limita a `4...80`.
    var zoom = 10.0
    /// O loop escolhido na timeline, pela seção e pela posição na lista dela.
    var loopEscolhido: BlocoDeLoop.ID?
    /// O mixer mexe na música toda, e não só na seção escolhida.
    var mixerNaMusicaToda = false
    /// A impressão digital do plano da tela: uma proposta do chat só vale para o plano em que ela foi feita.
    private(set) var impressao = ""

    let escuta = EscutaDoEditor()
    let aoVivo = AoVivoDoEditor()
    let biblioteca = BibliotecaDoEditor()
    let chat = ChatDoEditor()

    // MARK: Mesa e prévia

    /// O que a mesa ou a prévia está fazendo; `nil` parada.
    private(set) var preparando: String?
    @ObservationIgnored private var mesa: Task<MesaDoEditor, any Error>?
    @ObservationIgnored private var previa: Task<Void, Never>?

    // MARK: Edições (task 4.6)

    /// O rascunho e a oferta (R1-B1, R2-I4); só vale depois de `pronto`.
    private(set) var guarda = GuardaDasEdicoes(rascunhoNoDisco: nil)
    /// A pilha pura do desfazer, ligada ao `UndoManager` da janela (Requisito 9).
    private(set) var historico = HistoricoDoEditor()
    /// A versão atual lida do disco e a Forma Canônica do plano dela, para "edições não salvas".
    private(set) var versaoAtual: Int?
    private(set) var formaDaVersaoAtual: String?
    /// O texto do projeto aberto já assentou e a guarda leu o rascunho do disco (`projetoAbriu`): antes disso, nada se edita.
    private(set) var pronto = false
    /// Uma mudança de fora espera o texto e a versão assentarem (`assentar`); enquanto isso, nada se edita.
    private(set) var assentando = false
    private(set) var salvando = false
    /// O erro do último "Salvar versão", de um clique ou do rascunho, para a barra de status.
    var mensagem: String?
    /// O que a última edição tirou do plano para ele continuar válido.
    private(set) var ajustes: [String] = []

    @ObservationIgnored weak var estudio: EstudioStore?
    @ObservationIgnored weak var undoManager: UndoManager?
    /// Um job do estúdio ou do set está com o motor.
    @ObservationIgnored var motorOcupado: () -> Bool = { false }
    /// O último texto que o próprio editor pôs no estúdio: a mudança que chega com ele é do editor (`origem: .editor`), e as outras são de fora.
    @ObservationIgnored private var textoDoEditor: String?
    @ObservationIgnored private var tarefaDeAssentar: Task<Void, Never>?
    /// Quanto uma mudança de fora espera por outras antes de ir à guarda: o "Importar" troca o texto duas vezes, e o "Usar esta" e o fim de um
    /// job mudam a versão atual perto da troca do texto.
    static let esperaDeAssentar = Duration.milliseconds(400)

    init() {
        aoVivo.editor = self
        escuta.aoMudarAoVivo = { [weak self] in self.map { $0.aoVivo.remontar($0.documento) } }
    }

    /// As faixas vêm do `metricas-v2.json` do Render de Referência, e não da estimativa pelo plano.
    var faixasMedidas: Bool { faixas.first?.medida ?? false }

    /// O texto do plano difere do `plano.json` do Render de Referência, e as faixas medidas mostram o render, e não a edição (Requisito 3.6).
    var planoMudado: Bool {
        guard faixasMedidas, let doRender = referencia?.plano else { return false }
        return documento.formaCanonica == nil || documento.formaCanonica != doRender.formaCanonica
    }

    /// O compasso da cabeça de leitura no arranjo, com fração; `nil` sem áudio, com uma proposta do chat tocando ou numa seção que saiu do plano.
    var cabeca: Double? {
        guard let material = escuta.material, !material.daProposta else { return nil }
        return material.mapa.compasso(em: escuta.posicao, no: documento.secoes)
    }

    var secao: DocumentoDoPlano.Secao? { documento.secoes.first { $0.indice == secaoEscolhida } }

    /// O texto do plano mudou (no editor de JSON, num job, em "Usar esta" ou "Importar"): lê o documento uma vez e refaz as faixas e a
    /// validação. A seção escolhida que sumiu vira a última que existe; com o JSON quebrado, ela fica como estava.
    func textoMudou(_ texto: String, analise: Analise?, stems: Set<String>) {
        documento = DocumentoDoPlano(texto: texto)
        blocos = GestosDaTimeline.blocos(documento.secoes)
        verificar(analise: analise, stems: stems)
        if documento.json != nil, let escolhida = secaoEscolhida, !documento.secoes.contains(where: { $0.indice == escolhida }) {
            secaoEscolhida = documento.secoes.last?.indice
        }
        if let loop = loopEscolhido, !blocos.contains(where: { $0.id == loop }) { loopEscolhido = nil }
        impressao = PropostaDoEditor.impressao(texto)
        escuta.comparar(com: documento)
        aoVivo.planoMudou()
        contextoDaBibliotecaMudou()
        refazerFaixas()
    }

    /// Com as flags do job e o catálogo de sons, como o render: um loop que não existe ou que esticaria demais aparece aqui.
    func verificar(analise: Analise?, stems: Set<String>) {
        verificacao = analise.map {
            EditorDoPlano.verificar(documento.texto, analise: $0, stems: stems, flags: estudio?.opcoes.flags ?? [], sons: estudio?.contextoDosSons)
        }
    }

    /// A combinação dos loops segue o BPM, o tom e a `fonte` da seção escolhida.
    func contextoDaBibliotecaMudou() {
        biblioteca.mudarContexto(ContextoDaBiblioteca(documento: documento, secao: secaoEscolhida, analise: estudio?.analise))
    }

    /// A lista de renders mudou: relê o Render de Referência e o põe na escuta.
    func rendersMudaram(_ renders: [RenderDoProjeto], pasta: (RenderDoProjeto) -> URL?) {
        let escolhido = RenderDeReferencia.escolher(renders) { render in
            pasta(render).map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("remix.wav").path) } ?? false
        }
        if escolhido?.job != referencia?.render.job {
            referencia = escolhido.flatMap { render in pasta(render).map { RenderLido(render: render, pasta: $0) } }
            ouvirAReferencia()
        }
        refazerFaixas()
    }

    /// Abre o áudio do Render de Referência fora da tela (mede o nível dos stems) e o deixa pronto para tocar.
    private func ouvirAReferencia() {
        escuta.carregar(nil, em: .remix)
        guard let lido = referencia, let plano = lido.plano, let bpm = lido.bpm else { return }
        let (pasta, marcos) = (lido.pasta, lido.marcos)
        Task {
            let material = await foraDaTela { MaterialDaEscuta.remix(pasta: pasta, documento: plano, marcos: marcos, bpm: bpm) }
            guard referencia?.render.job == lido.render.job else { return }
            escuta.carregar(material, em: .remix)
            escuta.comparar(com: documento)
        }
    }

    // MARK: Transporte

    /// O clique na régua leva a cabeça àquele compasso (Requisito 2.4). Fora das seções da prévia, a escuta passa para o remix.
    func irPara(compasso: Double) {
        guard let material = escuta.material else { return }
        if !material.daProposta, let segundos = material.mapa.segundos(doCompasso: compasso, no: documento.secoes) {
            escuta.buscar(segundos)
        } else if let segundos = escuta.materiais[.remix]?.mapa.segundos(doCompasso: compasso, no: documento.secoes) {
            trocarFonte(.remix, em: segundos)
        }
    }

    /// Passa para a escuta ao vivo, no compasso em que estava, se ela já tem o que tocar.
    func ouvirAoVivo() {
        if escuta.fonte != .aoVivo, aoVivo.pronta { escolherFonte(.aoVivo) }
    }

    /// Ao vivo, Remix ou Prévia, no mesmo compasso quando os dois o têm.
    func escolherFonte(_ fonte: EscutaDoEditor.Fonte) {
        let segundos = cabeca.flatMap { escuta.materiais[fonte]?.mapa.segundos(doCompasso: $0, no: documento.secoes) }
        trocarFonte(fonte, em: segundos ?? 0)
    }

    private func trocarFonte(_ fonte: EscutaDoEditor.Fonte, em segundos: TimeInterval) {
        escuta.escolher(fonte, em: segundos)
        escuta.comparar(com: documento)
    }

    /// ⇧← e ⇧→: a seção anterior ou a seguinte do que toca.
    func irParaSecao(proxima: Bool) -> Bool {
        guard let material = escuta.material,
              let inicio = AtalhosDoTransporte.inicioDaSecao(proxima: proxima, posicao: escuta.posicao, inicios: material.mapa.iniciosEmSegundos) else { return false }
        escuta.buscar(inicio)
        return true
    }

    private func refazerFaixas() {
        faixas = referencia?.metricas.flatMap { FaixasDosBuses.doRender($0, documento: documento) } ?? FaixasDosBuses.peloPlano(documento)
    }
}

// MARK: - Edições, desfazer, salvar e rascunho (task 4.6)

extension EditorDoRemix {
    /// Edições não salvas (Requisito 17.1): as Formas Canônicas do texto e da versão atual diferem; o texto que não abre conta.
    var naoSalvas: Bool {
        GuardaDasEdicoes.temEdicoesNaoSalvas(texto: documento.texto, formaDoTexto: documento.formaCanonica, formaDaVersaoAtual: formaDaVersaoAtual)
    }

    /// Por que nada edita agora; `nil` quando edita (Requisitos 6.5 e 17.5).
    var motivoDeSoLeitura: String? {
        if estudio?.ocupado == true { return "O estúdio está rodando um job: o plano fica só para leitura até ele terminar." }
        if guarda.oferecendo { return "Há edições guardadas: escolha Restaurar edições ou Descartar antes de editar." }
        if documento.texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "O projeto ainda não tem plano." }
        if let erro = documento.erro, documento.json == nil { return erro }
        if !pronto || assentando { return "Lendo o plano…" }
        return nil
    }

    /// "Salvar versão" só com edições não salvas e sem oferta aberta: salvar com a oferta aberta apagaria o rascunho das edições.
    var podeSalvar: Bool { pronto && !assentando && !salvando && naoSalvas && !guarda.oferecendo && estudio?.ocupado != true }

    /// Liga o editor ao estúdio e ao `UndoManager` da janela, e espera o texto do projeto assentar para ler o rascunho (`projetoAbriu`).
    func ligar(estudio: EstudioStore, undoManager: UndoManager?) {
        self.estudio = estudio
        self.undoManager = undoManager
        chat.abrir(pastaDoProjeto: estudio.pastaDoProjeto)
        textoMudou(estudio.textoDoPlano, analise: estudio.analise, stems: estudio.stemsDisponiveis)
        rendersDoEstudioMudaram()
        catalogoMudou()
        if !pronto { agendarAssentamento() }
    }

    func rendersDoEstudioMudaram() {
        guard let estudio else { return }
        rendersMudaram(estudio.projeto?.renders ?? []) { estudio.pasta(doRender: $0) }
    }

    /// Uma análise nova, ou os stems dela: a validação e a combinação dos loops mudam.
    func analiseMudou() {
        guard let estudio else { return }
        verificar(analise: estudio.analise, stems: estudio.stemsDisponiveis)
        contextoDaBibliotecaMudou()
        aoVivo.descartar()
        aoVivo.planoMudou()
    }

    /// O catálogo de sons foi lido (ou lido de novo): a biblioteca e a validação passam a usá-lo.
    func catalogoMudou() {
        guard let estudio, let sons = estudio.sonsDoCatalogo else { return }
        biblioteca.abrir(sons)
        verificar(analise: estudio.analise, stems: estudio.stemsDisponiveis)
        aoVivo.planoMudou()
    }

    /// Saiu do modo Editor: o som para e a memória dos stems é solta. O plano e o desfazer ficam.
    func sair() {
        chat.cancelar()
        fecharMesa()
        aoVivo.desligar()
        escuta.desligar()
    }

    /// A janela fechou ou trocou de projeto: os passos deste editor saem do menu Editar (Requisito 9.6).
    func desligar() {
        sair()
        tarefaDeAssentar?.cancel()
        undoManager?.removeAllActions(withTarget: self)
        historico.esvaziar()
    }

    /// O texto do estúdio mudou. Se foi o editor, a guarda já soube; se veio de fora (a digitação no JSON, um job, "Usar esta", "Importar"), a
    /// guarda só decide depois de o texto e a versão atual assentarem, com a versão relida do disco: assim o plano novo de um job nunca é
    /// gravado por cima do rascunho como se fosse uma edição (o `concluir` do estúdio troca a versão e o texto em momentos diferentes).
    func textoDoEstudioMudou(_ texto: String) {
        if documento.texto != texto, let estudio { textoMudou(texto, analise: estudio.analise, stems: estudio.stemsDisponiveis) }
        if texto == textoDoEditor {
            textoDoEditor = nil
            return
        }
        textoDoEditor = nil
        agendarAssentamento()
    }

    /// A versão atual mudou sem o texto mudar (o próprio "Salvar versão", um "Usar esta" da mesma versão).
    func versaoDoEstudioMudou() {
        if pronto { agendarAssentamento() }
    }

    // MARK: Operações

    /// Aplica um gesto da tela ao plano, como um passo do desfazer. O erro vai para a barra de status, e o plano fica como estava.
    @discardableResult
    func aplicar(_ operacoes: [OperacaoDoPlano], nome: String? = nil) -> Bool {
        guard let primeira = operacoes.first, let estudio else { return false }
        if let motivo = motivoDeSoLeitura {
            mensagem = motivo
            return false
        }
        do {
            let editado = try EdicaoDoPlano.aplicar(operacoes, em: estudio.textoDoPlano)
            aplicar(editado.texto, nome: nome ?? primeira.nome)
            ajustes = editado.ajustes
            if let ultima = operacoes.last { acompanhar(ultima) }
            return true
        } catch {
            mensagem = error.errorDescription
            return false
        }
    }

    @discardableResult
    func aplicar(_ operacao: OperacaoDoPlano) -> Bool { aplicar([operacao]) }

    /// A escolha da tela segue o que a operação mexeu: a cópia, a seção que mudou de lugar, o loop que entrou.
    private func acompanhar(_ operacao: OperacaoDoPlano) {
        func ultimoLoop(_ secao: Int) -> BlocoDeLoop.ID? { blocos.last { $0.secao == secao }?.id }
        switch operacao {
        case .duplicarSecao(let i): escolher(secao: i + 1)
        case .criarSecao(let i, _, _, _), .moverSecao(_, let i), .dividirSecao(let i, _): escolher(secao: i)
        case .apagarSecao(let i): escolher(secao: min(i, max(0, documento.secoes.count - 1)))
        case .adicionarLoop(let i, _, _, _, _, _): escolher(secao: i, loop: ultimoLoop(i))
        case .moverLoop(let de, _, let para, _, _) where de != para: escolher(secao: para, loop: ultimoLoop(para))
        case .tirarLoop: loopEscolhido = nil
        default: break
        }
    }

    func escolher(secao: Int?, loop: BlocoDeLoop.ID? = nil) {
        loopEscolhido = loop
        guard secao != secaoEscolhida else { return }
        secaoEscolhida = secao
        contextoDaBibliotecaMudou()
        if escuta.repetirSecao { aoVivo.remontar(documento) }
    }

    /// Tira o loop escolhido; sem loop escolhido, a seção.
    func apagarOEscolhido() {
        if let bloco = blocoEscolhido {
            aplicar(.tirarLoop(secao: bloco.secao, loop: bloco.loop))
        } else if let secao = secaoEscolhida {
            aplicar(.apagarSecao(secao))
        }
    }

    /// "Adicionar" da biblioteca e do chat: na seção escolhida ou, sem uma, na que toca. A batida entra no compasso da cabeça, se ela está na seção.
    func adicionar(_ item: ItemDaBiblioteca) {
        guard let secao = secao ?? cabeca.flatMap({ GestosDaTimeline.secao(em: $0, documento.secoes) }) else {
            mensagem = "Escolha uma seção na timeline para o loop entrar nela."
            return
        }
        if item.recurso.tipo == .batida {
            let dentro = cabeca.map { Int($0) - secao.inicio + 1 } ?? 1
            aplicar(.adicionarBatida(secao: secao.indice, id: item.id, compasso: (1...secao.compassos).contains(dentro) ? dentro : 1))
        } else {
            aplicar(.adicionarLoop(secao: secao.indice, id: item.id))
        }
    }

    var blocoEscolhido: BlocoDeLoop? { blocos.first { $0.id == loopEscolhido } }

    /// "Trocar pelo loop escolhido": o som da biblioteca no lugar do loop da timeline, no mesmo intervalo e volume.
    func trocarOEscolhido(por item: ItemDaBiblioteca) {
        guard let bloco = blocoEscolhido else { return }
        aplicar(.trocarLoop(secao: bloco.secao, loop: bloco.loop, id: item.id))
    }

    /// Por que um som da biblioteca não entra no plano agora; `nil` quando entra.
    func motivoDeNaoAdicionar(_ item: ItemDaBiblioteca?) -> String? {
        if let motivo = motivoDeSoLeitura ?? item?.motivoDeNaoCaber { return motivo }
        return secao == nil && cabeca == nil ? "Escolha uma seção na timeline." : nil
    }

    /// O play de uma linha: toca do jeito escolhido na biblioteca, ou para se já é ela que toca.
    func alternar(_ item: ItemDaBiblioteca) {
        if escuta.loopTocando == item.id { escuta.pararLoop() } else { ouvir(item, como: biblioteca.modoDeOuvir) }
    }

    func ouvir(_ item: ItemDaBiblioteca, como modo: BibliotecaDoEditor.ModoDeOuvir) {
        Task { await escuta.ouvir(item, noTomDoRemix: modo != .original, comORemix: modo == .porCima) }
    }

    /// Toca um loop do plano sozinho, no BPM e no tom do remix.
    func ouvir(loop id: String) {
        Task {
            guard let item = await biblioteca.itens(ids: [id]).first else {
                mensagem = "O loop “\(nomeDoSom(id))” não está no catálogo de sons."
                return
            }
            await escuta.ouvir(item, noTomDoRemix: true, comORemix: false)
        }
    }

    /// O fader em movimento: a escuta já soa com o volume novo, e o plano só muda quando ele é solto.
    func experimentar(_ operacao: OperacaoDoPlano) {
        guard let editado = try? EdicaoDoPlano.aplicar([operacao], em: documento.texto) else { return }
        escutar(DocumentoDoPlano(texto: editado.texto))
    }

    /// O fader voltou para onde estava: a escuta volta ao plano da tela.
    func desistirDoExperimento() { escutar(documento) }

    private func escutar(_ documento: DocumentoDoPlano) {
        escuta.comparar(com: documento)
        aoVivo.remontar(documento)
    }

    func compassosDaFonte(_ secao: DocumentoDoPlano.Secao) -> Int? { estudio?.analise?.secao(secao.objeto.texto("fonte"))?.compassos }

    func papeis(doLoop id: String) -> [PapelDoLoop] { biblioteca.som(id)?.papeisPermitidos ?? PapelDoLoop.allCases }

    /// O nome de um som no catálogo; fora dele, o da trava do render ou o fim do ID.
    func nomeDoSom(_ id: String) -> String {
        biblioteca.som(id)?.nome ?? referencia?.render.trava?.item(id: id)?.nome ?? id.split(separator: "/").last.map(String.init) ?? id
    }

    // MARK: Propostas do chat

    func aplicarProposta(_ mensagem: MensagemDaConversa) {
        guard let proposta = mensagem.proposta, motivoDeSoLeitura == nil else { return }
        guard proposta.base == impressao else {
            chat.marcar(mensagem.id, .vencida)
            return
        }
        aplicar(proposta.plano, nome: "proposta do chat")
        ajustes = []
        chat.marcar(mensagem.id, .aplicada)
        if let primeira = proposta.secoesTocadas.first { escolher(secao: primeira) }
    }

    /// Uma edição do editor: um passo na pilha e no `UndoManager`, o texto no estúdio e a guarda com `origem: .editor`.
    private func aplicar(_ novo: String, nome: String) {
        guard let estudio, novo != estudio.textoDoPlano else { return }
        ouvirAoVivo()  // quem edita quer ouvir a edição, e não o render de antes
        historico.registrar(.init(nome: nome, antes: estudio.textoDoPlano, depois: novo))
        registrarDesfazer(nome)
        trocarTexto(novo)
    }

    private func trocarTexto(_ novo: String) {
        guard let estudio else { return }
        mensagem = nil
        ajustes = []
        textoDoEditor = novo
        estudio.textoDoPlano = novo
        textoMudou(novo, analise: estudio.analise, stems: estudio.stemsDisponiveis)
        executar(guarda.textoMudou(novo, naoSalvas: naoSalvas, origem: .editor))
    }

    // MARK: Desfazer

    private func registrarDesfazer(_ nome: String) {
        undoManager?.registerUndo(withTarget: self) { $0.desfazerPasso() }
        undoManager?.setActionName(nome)
    }

    /// O alvo do desfazer: o texto de antes, ou nada, com a pilha vazia, se o texto mudou por fora (Requisito 9.4).
    private func desfazerPasso() {
        guard let estudio else { return }
        let nome = historico.paraDesfazer.last?.nome ?? ""
        guard let texto = historico.desfazer(textoAtual: estudio.textoDoPlano) else {
            esvaziarODesfazerDaJanela()
            return
        }
        undoManager?.registerUndo(withTarget: self) { $0.refazerPasso() }
        undoManager?.setActionName(nome)
        trocarTexto(texto)
    }

    private func refazerPasso() {
        guard let estudio else { return }
        let nome = historico.paraRefazer.last?.nome ?? ""
        guard let texto = historico.refazer(textoAtual: estudio.textoDoPlano) else {
            esvaziarODesfazerDaJanela()
            return
        }
        undoManager?.registerUndo(withTarget: self) { $0.desfazerPasso() }
        undoManager?.setActionName(nome)
        trocarTexto(texto)
    }

    /// Os passos velhos deste editor saem do menu Editar depois do desfazer em curso (o `UndoManager` não aceita bem mexer na pilha dentro dele).
    private func esvaziarODesfazerDaJanela() {
        DispatchQueue.main.async { [weak self, weak undoManager] in
            guard let self else { return }
            undoManager?.removeAllActions(withTarget: self)
        }
    }

    // MARK: Salvar, restaurar e descartar

    /// "Salvar versão" (⌘S, o menu Editor e a barra de status; Requisitos 17.2, 17.3 e 17.11).
    func salvarVersao() async {
        guard podeSalvar, let estudio else { return }
        salvando = true
        defer { salvando = false }
        switch await estudio.salvarVersaoDoEditor() {
        case .success:
            mensagem = nil
            let atual = await estudio.versaoAtualDoDisco()
            versaoAtual = atual?.numero
            formaDaVersaoAtual = atual?.forma
            executar(guarda.salvou())
        case .failure(let erro):
            mensagem = erro.localizedDescription
        }
    }

    /// "Restaurar edições" (Requisito 17.8): o rascunho volta a ser o texto como um passo do desfazer, então ⌘Z desfaz o restauro.
    func restaurarEdicoes() {
        guard estudio?.ocupado != true, let texto = guarda.restaurar() else { return }
        aplicar(texto, nome: "restaurar edições")
    }

    /// "Descartar edições guardadas": apaga o rascunho.
    func descartarEdicoes() {
        executar(guarda.descartar())
    }

    // MARK: Assentar e rascunho

    private func agendarAssentamento() {
        tarefaDeAssentar?.cancel()
        assentando = true
        tarefaDeAssentar = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.esperaDeAssentar)
            guard !Task.isCancelled else { return }
            await self?.assentar()
        }
    }

    /// O texto parou de mudar: relê a versão atual do disco e leva a mudança à guarda. A primeira vez é a abertura do projeto, com o rascunho
    /// lido do disco (Requisito 17.12).
    private func assentar() async {
        guard let estudio else { return }
        let atual = await estudio.versaoAtualDoDisco()
        guard !Task.isCancelled else { return }
        versaoAtual = atual?.numero
        formaDaVersaoAtual = atual?.forma
        let texto = estudio.textoDoPlano
        if documento.texto != texto { textoMudou(texto, analise: estudio.analise, stems: estudio.stemsDisponiveis) }
        if pronto {
            executar(guarda.textoMudou(texto, naoSalvas: naoSalvas, origem: .fora))
        } else {
            guarda = GuardaDasEdicoes(rascunhoNoDisco: estudio.rascunhoDoProjeto()?.texto)
            pronto = true
            executar(guarda.projetoAbriu(texto: texto))
        }
        assentando = false
    }

    private func executar(_ acoes: [GuardaDasEdicoes.Acao]) {
        guard let estudio else { return }
        for acao in acoes {
            switch acao {
            case .gravar(let texto):
                do { try estudio.gravarRascunho(RascunhoDoEditor(texto: texto, versaoAtual: versaoAtual, gravadoEm: Date())) } catch {
                    mensagem = "A cópia das edições não foi gravada: \(error.localizedDescription)"
                }
            case .apagar:
                estudio.apagarRascunho()
            case .oferecer:
                break  // a barra de status e o menu Editor leem `guarda.oferecendo`
            }
        }
    }
}

// MARK: - Mesa e prévia

extension EditorDoRemix {
    /// Por que não dá para ouvir uma prévia agora; `nil` quando dá.
    var motivoDeNaoOuvir: String? {
        if motorOcupado() { return "O motor está com outro job: espere ele terminar." }
        if estudio?.analise == nil { return "Analise a música antes (Etapas ▸ Só analisar)." }
        switch verificacao {
        case .aprovado?: return nil
        case .jsonInvalido?, .reprovado?: return "O plano tem erros: corrija antes de ouvir."
        case nil: return "O projeto ainda não tem plano."
        }
    }

    /// A mesa do projeto, aberta na primeira prévia ou no primeiro pedido ao chat e guardada até sair do editor.
    func mesaAberta() async throws -> MesaDoEditor {
        guard let estudio, let id = estudio.projeto?.id else { throw ErroDoEditor.semProjeto }
        guard !motorOcupado() else { throw ProvedorIndisponivel("O motor está com outro job: espere ele terminar.") }
        if let mesa { return try await mesa.value }
        let (pipeline, opcoes) = (estudio.pipeline, estudio.opcoesDaMesa())
        // a letra só entra se já está transcrita: abrir o editor não pode esperar uma transcrição
        let comLetra = estudio.letraLigada && estudio.letra != nil
        let nova = Task { try await pipeline.abrirMesaDoEditor(projeto: id, opcoes: opcoes, comLetra: comLetra) }
        mesa = nova
        do { return try await nova.value } catch {
            if mesa == nova { mesa = nil }
            throw error
        }
    }

    /// Solta os stems da memória: um job vai usar o motor, a música mudou ou o editor saiu da tela.
    func fecharMesa() {
        aoVivo.suspender()
        previa?.cancel()
        preparando = nil
        mesa?.cancel()
        mesa = nil
    }

    /// "Ouvir seção": renderiza as seções do plano da tela (ou de `texto`, uma proposta do chat) e toca.
    func ouvir(secoes: [Int], texto: String? = nil) {
        guard let estudio else { return }
        if let motivo = texto == nil ? motivoDeNaoOuvir : motivoDaProposta {
            mensagem = motivo
            return
        }
        let plano = texto ?? estudio.textoDoPlano
        let cabem = MesaDoEditor.queCabem(secoes, em: DocumentoDoPlano(texto: plano))
        previa?.cancel()
        mensagem = nil
        preparando = mesa == nil ? "Carregando a música…" : "Preparando a prévia…"
        previa = Task {
            do {
                let mesa = try await mesaAberta()
                try Task.checkCancellation()
                preparando = "Preparando a prévia…"
                let render = try await mesa.previa(plano, secoes: cabem)
                let material = await foraDaTela { MaterialDaEscuta.previa(render, daProposta: texto != nil) }
                try Task.checkCancellation()
                escuta.carregar(material, em: .previa)
                trocarFonte(.previa, em: 0)
                escuta.tocar()
                preparando = nil
            } catch {
                guard !(error is CancellationError), !Task.isCancelled else { return }
                preparando = nil
                mensagem = Pipeline.descrever(error)
            }
        }
    }

    /// Por que uma proposta do chat não se ouve agora: ela já chega validada, então o plano da tela não conta.
    var motivoDaProposta: String? {
        motorOcupado() ? "O motor está com outro job: espere ele terminar." : estudio?.analise == nil ? "Analise a música antes (Etapas ▸ Só analisar)." : nil
    }

    /// As seções que a proposta muda ou, quando ela muda o plano inteiro (o BPM, por exemplo), as primeiras que cabem numa prévia.
    func ouvirProposta(_ proposta: PropostaDoEditor) {
        let secoes = proposta.secoesTocadas.isEmpty ? DocumentoDoPlano(texto: proposta.plano).secoes.map(\.indice) : proposta.secoesTocadas
        ouvir(secoes: secoes, texto: proposta.plano)
    }

    /// "Ouvir seção": ao vivo, só leva a cabeça ao começo dela e repete, sem render; antes de a escuta ao vivo ficar pronta, renderiza uma prévia.
    func ouvirASecaoEscolhida() {
        guard let secao = secao ?? documento.secoes.first else { return }
        ouvir(secao: secao)
    }

    func ouvir(secao: DocumentoDoPlano.Secao) {
        guard aoVivo.pronta, let segundos = escuta.materiais[.aoVivo]?.mapa.segundos(doCompasso: Double(secao.inicio), no: documento.secoes) else {
            ouvir(secoes: [secao.indice])
            return
        }
        cancelarPrevia()
        if secao.indice != secaoEscolhida { escolher(secao: secao.indice) }
        trocarFonte(.aoVivo, em: segundos)
        escuta.repetirSecao = true
        if !escuta.tocando { escuta.tocar() }
    }

    func cancelarPrevia() {
        previa?.cancel()
        preparando = nil
    }

    /// O que toca não é mais o plano da tela.
    var escutaAtrasada: Bool {
        guard let material = escuta.material, !material.daProposta else { return false }
        return material.documento.formaCanonica != documento.formaCanonica
    }
}
