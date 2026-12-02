import Foundation
import Observation
import RemixCore

/// O estado do editor de uma janela (design, "Quem guarda o quê"): o documento lido do texto do plano, a seção escolhida, o zoom, o Render de
/// Referência e o relógio do render que o transporte toca. A `AreaDeTrabalhoView` o cria e o recria quando o projeto aberto muda. O texto do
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
    /// O `indice` no JSON da seção escolhida; a timeline, a grade e o inspector mostram essa seção.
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

extension RenderDoProjeto {
    /// "completo" ou "preview, seções 4", para as linhas que dizem de que render é cada coisa (Requisito 1.11).
    var tipoNoEditor: String { secoes.isEmpty ? "completo" : "preview, seções \(secoes)" }
}
