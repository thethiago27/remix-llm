import Foundation
import Observation
import RemixCore

/// O estado do editor de uma janela (design, "Quem guarda o quê"): o documento lido do texto do plano, a seção escolhida, o zoom, o Render de
/// Referência e o relógio do render que o transporte toca. A `AreaDoEditorView` o cria e o recria quando o projeto aberto muda. O texto do
/// plano continua no `EstudioStore`; o editor só o lê a cada mudança (Requisito 2.10).
@Observable
final class EditorDoRemix {
    /// Um render do projeto lido do disco, pela pasta que a ponte devolve: o `plano.json`, os marcos do `render.json`, as métricas v2 e os
    /// stems (`stems/<bus>.wav`).
    struct RenderLido {
        let render: RenderDoProjeto
        let plano: DocumentoDoPlano?
        let marcos: [MarcoDoRemix]
        let metricas: MetricasV2?
        let stems: [String]
        /// O BPM do `plano.json` deste render, que o motor usou (R1-M3); `nil` sem um número positivo.
        let bpm: Double?
        /// O relógio com o BPM e o total de compassos do `plano.json` e os marcos do `render.json` deste render (R1-M3, R4-M5).
        let relogio: RelogioDoArranjo?

        init(render: RenderDoProjeto, pasta: URL) {
            func texto(_ nome: String) -> String? { try? String(contentsOf: pasta.appendingPathComponent(nome), encoding: .utf8) }
            self.render = render
            plano = texto("plano.json").map { DocumentoDoPlano(texto: $0) }
            marcos = texto("render.json").flatMap { try? LeitorJSON.ler($0) }.map { MarcoDoRemix.lista(renderJSON: $0) } ?? []
            metricas = texto("metricas-v2.json").flatMap { try? MetricasV2(texto: $0) }
            let arquivos = (try? FileManager.default.contentsOfDirectory(atPath: pasta.appendingPathComponent("stems").path)) ?? []
            stems = arquivos.filter { $0.hasSuffix(".wav") }.map { String($0.dropLast(".wav".count)) }.sorted()
            if case .objeto(let objeto)? = plano?.json, let bpm = Self.numero(objeto["bpm"]), bpm.isFinite, bpm > 0 {
                self.bpm = bpm
                let compassos = plano?.secoes.last.map { $0.inicio + $0.compassos } ?? 0
                relogio = RelogioDoArranjo(bpmDoRender: bpm, marcos: marcos, compassosDoRender: compassos)
            } else {
                bpm = nil
                relogio = nil
            }
        }

        var completo: Bool { render.secoes.isEmpty }

        private static func numero(_ valor: JSONValor?) -> Double? {
            switch valor {
            case .inteiro(let inteiro)?: Double(inteiro)
            case .real(let real)?: real
            default: nil
            }
        }
    }

    private(set) var documento = DocumentoDoPlano(texto: "")
    /// `EditorDoPlano.verificar` do texto com a análise e os stems do estúdio; `nil` sem análise (Requisito 1.9).
    private(set) var verificacao: EditorDoPlano.Verificacao?
    /// O Render de Referência: o último render com `secoes` vazio cujo `remix.wav` existe (Requisito 3.1).
    private(set) var referencia: RenderLido?
    /// O render que o estúdio abriu, que o `PlayerDoEstudio` toca na faixa Remix (corte 1 do transporte, R1-M18).
    private(set) var tocado: RenderLido?
    private(set) var faixas: [FaixaDeBus] = []
    /// O `indice` no JSON da seção escolhida; a timeline, os loops e o inspector mostram essa seção.
    var secaoEscolhida: Int?
    /// Pontos por compasso; a `LayoutDaTimeline` limita a `4...80`.
    var zoom = 10.0
    private(set) var posicao: TimeInterval = 0
    private(set) var duracao: TimeInterval = 0
    private(set) var tocando = false
    /// O player tem o `remix.wav` do render que o estúdio abriu; sem ele, o transporte fica desligado.
    private(set) var temRemix = false
    /// A faixa do player é a Remix (a aba Player pode trocar para a Original).
    private(set) var tocandoRemix = false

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

    @ObservationIgnored weak var estudio: EstudioStore?
    @ObservationIgnored weak var undoManager: UndoManager?
    /// O último texto que o próprio editor pôs no estúdio: a mudança que chega com ele é do editor (`origem: .editor`), e as outras são de fora.
    @ObservationIgnored private var textoDoEditor: String?
    @ObservationIgnored private var tarefaDeAssentar: Task<Void, Never>?
    /// Quanto uma mudança de fora espera por outras antes de ir à guarda: o "Importar" troca o texto duas vezes, e o "Usar esta" e o fim de um
    /// job mudam a versão atual perto da troca do texto.
    static let esperaDeAssentar = Duration.milliseconds(400)

    /// As faixas vêm do `metricas-v2.json` do Render de Referência, e não da estimativa pelo plano.
    var faixasMedidas: Bool { faixas.first?.medida ?? false }

    /// O texto do plano difere do `plano.json` do Render de Referência, e as faixas medidas mostram o render, e não a edição (Requisito 3.6).
    var planoMudado: Bool {
        guard faixasMedidas, let doRender = referencia?.plano else { return false }
        return documento.formaCanonica == nil || documento.formaCanonica != doRender.formaCanonica
    }

    /// O estúdio abriu um preview: os marcos dele só têm as seções do preview, a partir de 0 s, e a cabeça não aparece no arranjo até o
    /// `MapaDoPreview` da task 6 (R4-I1).
    var estudioAbriuPreview: Bool { tocado.map { !$0.completo } ?? false }

    /// O compasso da cabeça de leitura no arranjo, com fração; `nil` com um preview no estúdio, sem relógio ou com a faixa Original.
    var cabeca: Double? {
        guard !estudioAbriuPreview, tocandoRemix, let relogio = tocado?.relogio else { return nil }
        return relogio.compasso(emSegundos: posicao)
    }

    var secao: DocumentoDoPlano.Secao? { documento.secoes.first { $0.indice == secaoEscolhida } }

    /// O texto do plano mudou (no editor de JSON, num job, em "Usar esta" ou "Importar"): lê o documento uma vez e refaz as faixas e a
    /// validação. A seção escolhida que sumiu vira a última que existe; com o JSON quebrado, ela fica como estava.
    func textoMudou(_ texto: String, analise: Analise?, stems: Set<String>) {
        documento = DocumentoDoPlano(texto: texto)
        verificar(analise: analise, stems: stems)
        if documento.json != nil, let escolhida = secaoEscolhida, !documento.secoes.contains(where: { $0.indice == escolhida }) {
            secaoEscolhida = documento.secoes.last?.indice
        }
        refazerFaixas()
    }

    func verificar(analise: Analise?, stems: Set<String>) {
        verificacao = analise.map { EditorDoPlano.verificar(documento.texto, analise: $0, stems: stems) }
    }

    /// A lista de renders ou o render aberto pelo estúdio mudaram: relê o Render de Referência e o render que toca.
    func rendersMudaram(_ renders: [RenderDoProjeto], renderAtual: RenderDoProjeto?, pasta: (RenderDoProjeto) -> URL?) {
        let escolhido = RenderDeReferencia.escolher(renders) { render in
            pasta(render).map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("remix.wav").path) } ?? false
        }
        if escolhido != referencia?.render {
            referencia = escolhido.flatMap { render in pasta(render).map { RenderLido(render: render, pasta: $0) } }
        }
        if renderAtual != tocado?.render {
            tocado = renderAtual == referencia?.render ? referencia
                : renderAtual.flatMap { render in pasta(render).map { RenderLido(render: render, pasta: $0) } }
        }
        refazerFaixas()
    }

    /// A cada 0,1 s, como o `PlayerView`: a posição e o estado do player do estúdio, que é o mesmo da aba Player.
    func lerPlayer(_ player: PlayerDoEstudio) {
        if player.posicao != posicao { posicao = player.posicao }
        if player.duracao != duracao { duracao = player.duracao }
        if player.tocando != tocando { tocando = player.tocando }
        if player.tem(.remix) != temRemix { temRemix = player.tem(.remix) }
        let remix = player.faixa == .remix && temRemix
        if remix != tocandoRemix { tocandoRemix = remix }
    }

    /// Tocar e parar na faixa Remix, que tem o render que o estúdio abriu.
    func tocarOuParar(_ player: PlayerDoEstudio) {
        if player.tocando {
            player.pausar()
        } else {
            player.alternar(para: .remix)
            player.tocar()
        }
        lerPlayer(player)
    }

    /// Voltar ao início do arranjo.
    func voltarAoInicio(_ player: PlayerDoEstudio) {
        player.alternar(para: .remix)
        player.posicao = tocado?.relogio?.segundos(doCompasso: 0) ?? 0
        lerPlayer(player)
    }

    /// O clique na régua leva a cabeça àquele compasso (Requisito 2.4), pelo relógio do render que toca. Com um preview no estúdio, a cabeça
    /// não está no arranjo, e o clique não faz nada.
    func irPara(compasso: Double, _ player: PlayerDoEstudio) {
        guard !estudioAbriuPreview, player.tem(.remix), let relogio = tocado?.relogio else { return }
        player.alternar(para: .remix)
        player.posicao = relogio.segundos(doCompasso: compasso)
        lerPlayer(player)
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

    /// Por que o painel de loops (e o inspector) não editam agora; `nil` quando editam (Requisitos 6.5 e 17.5).
    var motivoDeSoLeitura: String? {
        if estudio?.ocupado == true { return "O estúdio está rodando um job: o plano fica só para leitura até ele terminar." }
        if guarda.oferecendo { return "Há edições guardadas: escolha Restaurar edições ou Descartar antes de editar." }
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
        if !pronto { agendarAssentamento() }
    }

    /// A janela fechou ou trocou de projeto: os passos deste editor saem do menu Editar (Requisito 9.6).
    func desligar() {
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

    // MARK: Loops

    /// Os loops da seção, como estão no JSON; `nil` quando o valor não é uma lista de objetos (só no JSON avançado).
    func loops(em secao: DocumentoDoPlano.Secao) -> [ObjetoJSON]? {
        switch secao.objeto["loops"] {
        case nil: return []
        case .lista(let itens)?:
            let objetos = itens.compactMap { item -> ObjetoJSON? in if case .objeto(let o) = item { o } else { nil } }
            return objetos.count == itens.count ? objetos : nil
        default: return nil
        }
    }

    /// O volume de um loop da seção escolhida, em passos de 0,05 dentro dos limites do plano: só edita o texto, sem job e sem disco, além do
    /// rascunho.
    func mudarVolume(doLoop posicao: Int, para volume: Double) {
        let novo = min(1.5, max(0.2, (volume * 20).rounded() / 20))
        trocarLoops(nome: "volume do loop") { loops in
            guard loops.indices.contains(posicao) else { return }
            loops[posicao]["volume"] = .real(novo)
        }
    }

    func removerLoop(_ posicao: Int) {
        trocarLoops(nome: "remover loop") { loops in
            if loops.indices.contains(posicao) { loops.remove(at: posicao) }
        }
    }

    private func trocarLoops(nome: String, _ mudar: (inout [ObjetoJSON]) -> Void) {
        guard motivoDeSoLeitura == nil, let estudio, let secao, var loops = loops(em: secao) else { return }
        mudar(&loops)
        do {
            let texto = try EdicaoDoPlano.trocar(.loops, daSecao: secao.indice, por: .lista(loops.map { .objeto($0) }), em: estudio.textoDoPlano)
            aplicar(texto, nome: nome)
        } catch {
            mensagem = "O painel de loops não editou o plano: \(error)"
        }
    }

    /// Uma edição do editor: um passo na pilha e no `UndoManager`, o texto no estúdio e a guarda com `origem: .editor`.
    private func aplicar(_ novo: String, nome: String) {
        guard let estudio, novo != estudio.textoDoPlano else { return }
        historico.registrar(.init(nome: nome, antes: estudio.textoDoPlano, depois: novo))
        registrarDesfazer(nome)
        trocarTexto(novo)
    }

    private func trocarTexto(_ novo: String) {
        guard let estudio else { return }
        mensagem = nil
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

extension RenderDoProjeto {
    /// "completo" ou "preview, seções 4", para as linhas que dizem de que render é cada coisa (Requisito 1.11).
    var tipoNoEditor: String { secoes.isEmpty ? "completo" : "preview, seções \(secoes)" }
}
