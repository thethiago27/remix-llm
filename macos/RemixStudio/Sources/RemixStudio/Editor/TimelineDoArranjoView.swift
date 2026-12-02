import RemixCore
import SwiftUI

/// A timeline do arranjo, só de leitura (Requisitos 2 e 3): a régua, um bloco por seção do texto do plano e uma faixa por bus do Render de
/// Referência (ou pela estimativa do plano), com a cabeça de leitura do render que toca. Não arrasta, não redimensiona, não cria nem apaga
/// seção (Requisito 2.7). A conta mora na `LayoutDaTimeline`, no `RelogioDoArranjo` e no `FaixasDosBuses` (RemixCore, com teste).
struct TimelineDoArranjoView: View {
    @Environment(EstudioStore.self) private var estudio
    @AppStorage(TemaDoEditor.chave) private var tema = TemaDoEditor.sistema
    let editor: EditorDoRemix
    @State private var larguraVisivel: CGFloat = 0
    @State private var zoomNoComecoDaPinca: Double?

    static let alturaDaRegua: CGFloat = 22
    static let alturaDosBlocos: CGFloat = 46
    static let alturaDaFaixa: CGFloat = 22
    static let larguraDosNomes: CGFloat = 86
    /// Aproximar e afastar multiplicam ou dividem o zoom por isto.
    static let passoDoZoom = 1.5

    var body: some View {
        let layout = LayoutDaTimeline(secoes: editor.documento.secoes, pontosPorCompasso: editor.zoom)
        VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
            cabecalho(layout)
            if editor.documento.texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // R4-M7: projeto sem plano
                aviso("sem plano", sistema: "doc", cor: .secondary)
            } else if let erro = editor.documento.erro {
                // Requisito 2.9 e R4-M7: o erro, com linha e coluna quando houver, no lugar dos blocos
                aviso(erro, sistema: "xmark.octagon.fill", cor: .red)
            } else {
                arranjo(layout)
                legenda(layout)
            }
            Spacer(minLength: 0)
        }
        .padding(Tema.espaco)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(tema.fundo ?? .clear)
    }

    // MARK: Cabeçalho

    private func cabecalho(_ layout: LayoutDaTimeline) -> some View {
        HStack(spacing: Tema.espaco) {
            Text("Arranjo").font(Tema.secao)
            Text(descricaoDaReferencia).font(Tema.legenda).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            Spacer(minLength: Tema.espaco)
            HStack(spacing: 2) {
                Button { editor.zoom = max(LayoutDaTimeline.zoom.lowerBound, layout.pontosPorCompasso / Self.passoDoZoom) } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .help("Afastar").accessibilityLabel("Afastar")
                Button("Ajustar") {
                    editor.zoom = LayoutDaTimeline.ajustar(larguraVisivel: Double(max(0, larguraVisivel - 12)), compassos: totalDeCompassos)
                }
                .help("Ajustar o arranjo à largura")
                Button { editor.zoom = min(LayoutDaTimeline.zoom.upperBound, layout.pontosPorCompasso * Self.passoDoZoom) } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .help("Aproximar").accessibilityLabel("Aproximar")
            }
            .controlSize(.small)
            .disabled(editor.documento.secoes.isEmpty)
        }
    }

    /// Qual é o Render de Referência e, quando o transporte toca outro, qual ele toca (Requisito 1.11, R1-M12).
    private var descricaoDaReferencia: String {
        var partes: [String] = []
        if let referencia = editor.referencia {
            let stems = referencia.stems.isEmpty ? "" : ", com stems"
            partes.append("Render de referência: \(referencia.render.job) (completo\(stems))")
        } else if editor.documento.secoes.isEmpty {
            partes.append("Sem render de referência")  // sem seções não há faixa estimada (R5-M7)
        } else {
            partes.append("Sem render de referência: as faixas são estimadas pelo plano")
        }
        if let tocado = editor.tocado, tocado.render != editor.referencia?.render {
            partes.append("o transporte toca o render do estúdio \(tocado.render.job) (\(tocado.render.tipoNoEditor))")
        }
        return partes.joined(separator: " · ")
    }

    private var totalDeCompassos: Int {
        editor.documento.secoes.last.map { $0.inicio + $0.compassos } ?? 0
    }

    private func aviso(_ texto: String, sistema: String, cor: Color) -> some View {
        Label(texto, systemImage: sistema)
            .foregroundStyle(cor)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, minHeight: Self.alturaDosBlocos, alignment: .leading)
    }

    // MARK: Arranjo

    private func arranjo(_ layout: LayoutDaTimeline) -> some View {
        let alturaTotal = Self.alturaDaRegua + Self.alturaDosBlocos + Self.alturaDaFaixa * CGFloat(editor.faixas.count)
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                nome("Compassos", altura: Self.alturaDaRegua)
                nome("Seções", altura: Self.alturaDosBlocos)
                ForEach(editor.faixas, id: \.bus) { faixa in nome(faixa.bus, altura: Self.alturaDaFaixa) }
            }
            .frame(width: Self.larguraDosNomes, alignment: .leading)
            ScrollView(.horizontal) {
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        ReguaDoArranjo(layout: layout)
                            .frame(width: layout.largura, height: Self.alturaDaRegua)
                            .contentShape(Rectangle())
                            .onTapGesture { ponto in editor.irPara(compasso: layout.compasso(emX: Double(ponto.x)), estudio.player) }
                            .help("Clique para levar a cabeça de leitura a este compasso")
                        blocos(layout)
                        ForEach(editor.faixas, id: \.bus) { faixa in
                            FaixaDoArranjo(faixa: faixa, layout: layout, cor: tema.acento)
                                .frame(width: layout.largura, height: Self.alturaDaFaixa)
                        }
                    }
                    CabecaDeLeitura(editor: editor, layout: layout, altura: alturaTotal)
                }
                .frame(width: layout.largura, height: alturaTotal, alignment: .topLeading)
                .padding(.trailing, Tema.espaco)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { larguraVisivel = $0 }
            .gesture(
                MagnifyGesture()
                    .onChanged { valor in
                        let base = zoomNoComecoDaPinca ?? layout.pontosPorCompasso
                        zoomNoComecoDaPinca = base
                        editor.zoom = min(max(base * Double(valor.magnification), LayoutDaTimeline.zoom.lowerBound), LayoutDaTimeline.zoom.upperBound)
                    }
                    .onEnded { _ in zoomNoComecoDaPinca = nil }
            )
        }
    }

    private func nome(_ texto: String, altura: CGFloat) -> some View {
        Text(texto).font(Tema.legenda).foregroundStyle(.secondary).lineLimit(1)
            .frame(height: altura, alignment: .center)
            .accessibilityHidden(true)
    }

    private func blocos(_ layout: LayoutDaTimeline) -> some View {
        ZStack(alignment: .topLeading) {
            // a LayoutDaTimeline tem um bloco por seção do documento, na mesma ordem
            ForEach(editor.documento.secoes.indices, id: \.self) { posicao in
                let secao = editor.documento.secoes[posicao]
                let bloco = layout.blocos[posicao]
                BlocoDeSecao(secao: secao, bloco: bloco, escolhida: secao.indice == editor.secaoEscolhida, tema: tema) {
                    editor.secaoEscolhida = secao.indice
                }
                .frame(width: max(2, bloco.largura - 2), height: Self.alturaDosBlocos - 4)
                .offset(x: bloco.x + 1, y: 2)
            }
        }
        .frame(width: layout.largura, height: Self.alturaDosBlocos, alignment: .topLeading)
    }

    // MARK: Legenda e avisos

    @ViewBuilder private func legenda(_ layout: LayoutDaTimeline) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if editor.faixasMedidas {
                Label("Faixas medidas no render de referência: o LUFS de cada bus por seção; abaixo de -45 LUFS é silêncio.", systemImage: "chart.bar.fill")
            } else if !editor.faixas.isEmpty {
                Label(editor.referencia?.metricas == nil
                      ? "Faixas estimadas pelo plano (tracejadas): o render de referência não tem métricas v2."
                      : "Faixas estimadas pelo plano (tracejadas): as seções do texto não batem com as do render de referência.",
                      systemImage: "square.dashed")
            }
            if editor.planoMudado {
                Label("O texto do plano mudou desde o render de referência: as faixas mostram o render, e não a edição.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if layout.blocos.contains(where: \.temFiltro) {
                Label("As seções com filtro (ícone no bloco) têm uma varredura que a escuta dos buses não terá.", systemImage: "line.3.horizontal.decrease.circle")
            }
        }
        .font(Tema.legenda)
        .foregroundStyle(.secondary)
    }
}

/// Um bloco de seção: um botão que escolhe a seção, com nome, compassos e fonte, e o rótulo de acessibilidade do Requisito 11.3.
private struct BlocoDeSecao: View {
    let secao: DocumentoDoPlano.Secao
    let bloco: LayoutDaTimeline.Bloco
    let escolhida: Bool
    let tema: TemaDoEditor
    let aoEscolher: () -> Void

    var body: some View {
        Button(action: aoEscolher) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 2) {
                    if bloco.temFiltro { Image(systemName: "line.3.horizontal.decrease.circle") }
                    Text(secao.nome).font(.caption.bold())
                }
                Text("\(secao.compassos)c · \(fonte.isEmpty ? "sem fonte" : fonte)").font(.caption2)
            }
            .lineLimit(1)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .foregroundStyle(escolhida ? Color.white : Color.primary)
            .background(escolhida ? tema.acento : Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: tema.raio))
            .overlay(RoundedRectangle(cornerRadius: tema.raio).strokeBorder(Color.secondary.opacity(0.35)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(rotulo + (bloco.temFiltro ? ". A escuta dos buses não tem a varredura do filtro." : ""))
        .accessibilityLabel(rotulo)
        .accessibilityAddTraits(escolhida ? .isSelected : [])
    }

    private var fonte: String { texto("fonte") }

    /// "Seção 3: breque, 4 compassos, do 25 ao 28, fonte S8, vocal stutter".
    private var rotulo: String {
        let vocal = texto("vocal")
        return "Seção \(secao.indice + 1): \(secao.nome), \(secao.compassos) compassos, do \(secao.inicio + 1) ao \(secao.inicio + secao.compassos), "
            + "fonte \(fonte.isEmpty ? "nenhuma" : fonte), vocal \(vocal.isEmpty ? "nenhum" : vocal)"
    }

    private func texto(_ chave: String) -> String {
        if case .texto(let valor)? = secao.objeto[chave] { valor } else { "" }
    }
}

/// A régua: uma marca por compasso e o número nas marcas do passo dos rótulos (Requisito 2.2).
private struct ReguaDoArranjo: View {
    let layout: LayoutDaTimeline

    var body: some View {
        Canvas { contexto, tamanho in
            for marca in layout.marcas {
                let alta = marca.rotulo != nil
                let traco = Path(CGRect(x: marca.x, y: alta ? 0 : tamanho.height * 0.6, width: 1, height: alta ? tamanho.height : tamanho.height * 0.4))
                contexto.fill(traco, with: .color(.secondary.opacity(alta ? 0.8 : 0.4)))
                if let rotulo = marca.rotulo {
                    contexto.draw(Text(rotulo).font(.caption2.monospacedDigit()).foregroundStyle(.secondary),
                                  at: CGPoint(x: marca.x + 3, y: 1), anchor: .topLeading)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Régua de compassos")
        .accessibilityHint("Clique para levar a cabeça de leitura ao compasso")
    }
}

/// Uma faixa de bus: as medidas cheias, com a opacidade pelo LUFS, e a estimativa pelo plano tracejada (Requisitos 3.3 e 3.4).
private struct FaixaDoArranjo: View {
    let faixa: FaixaDeBus
    let layout: LayoutDaTimeline
    let cor: Color

    /// O LUFS que vira o traço mais fraco e o mais forte.
    private static let lufsFraco = FaixasDosBuses.limiarDeSilencio
    private static let lufsForte = -6.0

    var body: some View {
        Canvas { contexto, tamanho in
            for (bloco, presenca) in zip(layout.blocos, faixa.secoes) {
                let caixa = CGRect(x: bloco.x + 1, y: 3, width: max(1, bloco.largura - 2), height: tamanho.height - 6)
                switch presenca {
                case .lufs(let lufs):
                    let forca = min(max((lufs - Self.lufsFraco) / (Self.lufsForte - Self.lufsFraco), 0.15), 1)
                    contexto.fill(Path(roundedRect: caixa, cornerRadius: 2), with: .color(cor.opacity(forca)))
                case .silencio:
                    contexto.fill(Path(CGRect(x: caixa.minX, y: caixa.midY, width: caixa.width, height: 1)), with: .color(.secondary.opacity(0.35)))
                case .peloPlano(true):
                    let caminho = Path(roundedRect: caixa.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 2)
                    contexto.fill(caminho, with: .color(cor.opacity(0.12)))
                    contexto.stroke(caminho, with: .color(cor.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                case .peloPlano(false):
                    break
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Faixa \(faixa.bus): soa em \(soando) de \(faixa.secoes.count) seções\(faixa.medida ? ", medida no render" : ", estimada pelo plano")")
    }

    private var soando: Int {
        faixa.secoes.filter { presenca in
            switch presenca {
            case .lufs, .peloPlano(true): true
            case .silencio, .peloPlano(false): false
            }
        }.count
    }
}

/// A cabeça de leitura, num desenho à parte: só ela muda a cada 0,1 s, e o resto da timeline não é redesenhado.
private struct CabecaDeLeitura: View {
    let editor: EditorDoRemix
    let layout: LayoutDaTimeline
    let altura: CGFloat

    var body: some View {
        if let compasso = editor.cabeca {
            Rectangle()
                .fill(Color.red)
                .frame(width: 2, height: altura)
                .offset(x: layout.x(doCompasso: compasso) - 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
