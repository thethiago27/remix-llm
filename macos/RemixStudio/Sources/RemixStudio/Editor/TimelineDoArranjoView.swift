import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// A timeline do arranjo: a régua, um bloco por seção, as linhas de loops e uma faixa por bus do Render de Referência (ou pela estimativa do
/// plano), com a cabeça de leitura do que a escuta toca. As seções se arrastam para mudar de ordem e pela borda para mudar de tamanho; os loops,
/// para mudar de compasso ou de seção, e pelas bordas para mudar a entrada e a saída. A conta dos gestos mora na `GestosDaTimeline` e na
/// `LayoutDaTimeline` (RemixCore, com teste): aqui só se desenha, e o plano muda uma vez, quando o arrasto termina.
struct TimelineDoArranjoView: View {
    let editor: EditorDoRemix
    @State private var larguraVisivel: CGFloat = 0
    @State private var rolagem = ScrollPosition(edge: .leading)
    @State private var trechoVisivel: ClosedRange<Double> = 0...0
    @State private var zoomNoComecoDaPinca: Double?
    @State private var arrasto: ArrastoDaTimeline?
    /// O compasso sob o loop que vem da biblioteca.
    @State private var solto: Double?
    @State private var renomeando: Int?
    @State private var nomeNovo = ""
    @FocusState private var focada: Bool

    static let alturaDaRegua: CGFloat = 22
    static let alturaDosBlocos: CGFloat = 46
    static let alturaDoLoop: CGFloat = 26
    static let alturaDaFaixa: CGFloat = 20
    static let larguraDosNomes: CGFloat = 78
    /// Aproximar e afastar multiplicam ou dividem o zoom por isto.
    static let passoDoZoom = 1.5
    private static let espaco = "arranjo"

    private var secoes: [DocumentoDoPlano.Secao] { editor.documento.secoes }
    private var podeEditar: Bool { editor.motivoDeSoLeitura == nil }
    private var linhasDeLoops: Int { max(1, (editor.blocos.map(\.linha).max() ?? 0) + 1) }
    private var temBatidas: Bool { secoes.contains { !$0.objeto.objetos("batidas").isEmpty } }

    var body: some View {
        let layout = LayoutDaTimeline(secoes: secoes, pontosPorCompasso: editor.zoom)
        VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
            cabecalho(layout)
            if let erro = editor.documento.erro {
                // Requisito 2.9 e R4-M7: o erro, com linha e coluna quando houver, no lugar dos blocos
                Label(erro, systemImage: "xmark.octagon.fill").foregroundStyle(Tema.erro).textSelection(.enabled)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                        arranjo(layout)
                        legenda(layout)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Tema.espaco)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .focusable()
        .focused($focada)
        .focusEffectDisabled()
        .onDeleteCommand { if podeEditar { editor.apagarOEscolhido() } }
        .alert("Renomear a seção", isPresented: Binding(get: { renomeando != nil }, set: { if !$0 { renomeando = nil } })) {
            TextField("Nome", text: $nomeNovo)
            Button("Renomear") {
                let nome = nomeNovo.trimmingCharacters(in: .whitespaces)
                if let indice = renomeando, !nome.isEmpty { editor.aplicar(.campoDaSecao(indice, .nome, .texto(nome))) }
            }
            Button("Cancelar", role: .cancel) {}
        }
    }

    // MARK: Cabeçalho

    private func cabecalho(_ layout: LayoutDaTimeline) -> some View {
        HStack(spacing: Tema.espaco) {
            Text("Arranjo").font(Tema.secao).lineLimit(1).fixedSize()
            Text("\(secoes.count) seções · \(totalDeCompassos) compassos").font(Tema.numeroPequeno).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: Tema.espacoPequeno)
            Button { novaSecao(depoisDe: editor.secaoEscolhida) } label: { Label("Seção", systemImage: "plus") }
                .fixedSize()
                .help("Cria uma seção vazia depois da escolhida")
                .disabled(!podeEditar || GestosDaTimeline.compassosLivres(secoes) < LimitesDoPlano.passoDaSecao)
            Button { editor.ouvirASecaoEscolhida() } label: { Label("Ouvir seção", systemImage: "play.circle") }
                .fixedSize()
                .help(editor.motivoDeNaoOuvir ?? "Renderiza só a seção escolhida, com as edições, e toca (⌥⌘P)")
                .disabled(editor.motivoDeNaoOuvir != nil || editor.secao == nil)
            HStack(spacing: 2) {
                Button { editor.zoom = max(LayoutDaTimeline.zoom.lowerBound, layout.pontosPorCompasso / Self.passoDoZoom) } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .help("Afastar").accessibilityLabel("Afastar")
                Button {
                    editor.zoom = LayoutDaTimeline.ajustar(larguraVisivel: Double(max(0, larguraVisivel - 12)), compassos: totalDeCompassos)
                } label: {
                    Image(systemName: "arrow.left.and.right")
                }
                .help("Ajustar o arranjo à largura").accessibilityLabel("Ajustar à largura")
                Button { editor.zoom = min(LayoutDaTimeline.zoom.upperBound, layout.pontosPorCompasso * Self.passoDoZoom) } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .help("Aproximar").accessibilityLabel("Aproximar")
            }
            .fixedSize()
            .disabled(secoes.isEmpty)
        }
        .controlSize(.small)
    }

    private var totalDeCompassos: Int { secoes.last.map { $0.inicio + $0.compassos } ?? 0 }

    private func novaSecao(depoisDe indice: Int?) {
        let compassos = min(8, GestosDaTimeline.compassosLivres(secoes) / LimitesDoPlano.passoDaSecao * LimitesDoPlano.passoDaSecao)
        editor.aplicar(.criarSecao(em: indice.map { $0 + 1 } ?? secoes.count, nome: "seção nova", compassos: compassos))
    }

    // MARK: Arranjo

    private func arranjo(_ layout: LayoutDaTimeline) -> some View {
        let alturaDosLoops = Self.alturaDoLoop * CGFloat(linhasDeLoops)
        let alturaDasBatidas = temBatidas ? Self.alturaDaFaixa : 0
        let alturaTotal = Self.alturaDaRegua + Self.alturaDosBlocos + alturaDosLoops + alturaDasBatidas + Self.alturaDaFaixa * CGFloat(editor.faixas.count)
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                nome("Compassos", altura: Self.alturaDaRegua)
                nome("Seções", altura: Self.alturaDosBlocos)
                nome("Loops", altura: alturaDosLoops)
                if temBatidas { nome("Batidas", altura: Self.alturaDaFaixa) }
                ForEach(editor.faixas, id: \.bus) { faixa in nome(faixa.nome, altura: Self.alturaDaFaixa) }
            }
            .frame(width: Self.larguraDosNomes, alignment: .leading)
            ScrollView(.horizontal) {
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        ReguaDoArranjo(layout: layout)
                            .frame(width: layout.largura, height: Self.alturaDaRegua)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { editor.irPara(compasso: layout.compasso(emX: Double($0.location.x))) })
                            .help("Clique ou arraste para levar a cabeça de leitura a este compasso")
                        blocos(layout)
                        loops(layout, altura: alturaDosLoops)
                        if temBatidas {
                            BatidasDoArranjo(secoes: secoes, layout: layout).frame(width: layout.largura, height: Self.alturaDaFaixa)
                        }
                        ForEach(editor.faixas, id: \.bus) { faixa in
                            FaixaDoArranjo(faixa: faixa, layout: layout)
                                .frame(width: layout.largura, height: Self.alturaDaFaixa)
                        }
                    }
                    fantasma(layout, alturaDosLoops: alturaDosLoops)
                    CabecaDeLeitura(editor: editor, layout: layout, altura: alturaTotal, visivel: trechoVisivel) { x in
                        withAnimation(.snappy) { rolagem.scrollTo(x: x) }
                    }
                }
                .frame(width: layout.largura, height: alturaTotal, alignment: .topLeading)
                .coordinateSpace(.named(Self.espaco))
                .contentShape(Rectangle())
                .onDrop(of: [.utf8PlainText], delegate: SoltarNaTimeline(editor: editor, compasso: { Double($0.x) / layout.pontosPorCompasso }, solto: $solto) {
                    soltar($0, em: $1, layout)
                })
                .padding(.trailing, Tema.medio)
            }
            .scrollPosition($rolagem)
            .onScrollGeometryChange(for: ClosedRange<Double>.self) { geo in
                Double(geo.visibleRect.minX)...Double(max(geo.visibleRect.minX, geo.visibleRect.maxX))
            } action: { _, novo in trechoVisivel = novo }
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

    // MARK: Seções

    private func blocos(_ layout: LayoutDaTimeline) -> some View {
        ZStack(alignment: .topLeading) {
            // a LayoutDaTimeline tem um bloco por seção do documento, na mesma ordem. Os valores vão dentro do `ForEach`: com uma seção a menos, o
            // SwiftUI ainda desenha a posição antiga antes de tirá-la, e ler `secoes[posicao]` nessa hora derrubava o app
            ForEach(Array(zip(secoes, layout.blocos).enumerated()), id: \.offset) { posicao, par in
                let (secao, bloco) = par
                BlocoDeSecao(secao: secao, bloco: bloco, escolhida: secao.indice == editor.secaoEscolhida, podeEditar: podeEditar)
                    .frame(width: max(2, bloco.largura - 2), height: Self.alturaDosBlocos - 4)
                    .onTapGesture { escolher(secao: secao.indice) }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { editor.ouvir(secoes: [secao.indice]) })
                    .gesture(arrastarSecao(secao, bloco, layout), isEnabled: podeEditar)
                    .contextMenu { menu(da: secao, posicao: posicao) }
                    .accessibilityAction { escolher(secao: secao.indice) }
                    .accessibilityAction(named: "Ouvir") { editor.ouvir(secoes: [secao.indice]) }
                    .accessibilityAction(named: "Mover para antes") { mover(posicao, para: posicao - 1) }
                    .accessibilityAction(named: "Mover para depois") { mover(posicao, para: posicao + 1) }
                    .accessibilityAction(named: "Duplicar") { duplicar(secao) }
                    .offset(x: bloco.x + 1, y: 2)
            }
        }
        .frame(width: layout.largura, height: Self.alturaDosBlocos, alignment: .topLeading)
    }

    private func escolher(secao: Int, loop: BlocoDeLoop.ID? = nil) {
        focada = true
        editor.escolher(secao: secao, loop: loop)
    }

    private func arrastarSecao(_ secao: DocumentoDoPlano.Secao, _ bloco: LayoutDaTimeline.Bloco, _ layout: LayoutDaTimeline) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.espaco))
            .onChanged { gesto in
                let inicio = Double(gesto.startLocation.x), ate = Double(gesto.location.x) / layout.pontosPorCompasso
                let naBorda = inicio > bloco.x + bloco.largura - Double(BlocoDeSecao.borda) && bloco.largura > 3 * Double(BlocoDeSecao.borda)
                arrasto = naBorda ? .borda(secao.indice, de: inicio / layout.pontosPorCompasso, ate: ate) : .secao(secao.indice, ate: ate)
            }
            .onEnded { _ in terminarArrasto() }
    }

    private func terminarArrasto() {
        let operacao = arrasto.flatMap(operacao)
        arrasto = nil
        if let operacao { editor.aplicar(operacao) }
    }

    private func operacao(_ arrasto: ArrastoDaTimeline) -> OperacaoDoPlano? {
        switch arrasto {
        case .loop(let bloco, let parte, let de, let ate): GestosDaTimeline.arrastar(bloco, parte: parte, de: de, ate: ate, secoes: secoes)
        case .secao(let indice, let ate): GestosDaTimeline.moverSecao(indice, ate: ate, secoes: secoes)
        case .borda(let indice, let de, let ate):
            secoes.first { $0.indice == indice }.flatMap { GestosDaTimeline.redimensionar($0, de: de, ate: ate, secoes: secoes) }
        }
    }

    private func mover(_ posicao: Int, para destino: Int) {
        guard podeEditar, secoes.indices.contains(posicao), secoes.indices.contains(destino) else { return }
        editor.aplicar(.moverSecao(secoes[posicao].indice, para: secoes[destino].indice))
    }

    private func duplicar(_ secao: DocumentoDoPlano.Secao) {
        guard podeEditar, cabeACopia(secao) else { return }
        editor.aplicar(.duplicarSecao(secao.indice))
    }

    private func cabeACopia(_ secao: DocumentoDoPlano.Secao) -> Bool { secao.compassos <= GestosDaTimeline.compassosLivres(secoes) }

    @ViewBuilder private func menu(da secao: DocumentoDoPlano.Secao, posicao: Int) -> some View {
        Button("Ouvir seção") { editor.ouvir(secoes: [secao.indice]) }.disabled(editor.motivoDeNaoOuvir != nil)
        Divider()
        Group {
            Button("Renomear…") {
                nomeNovo = secao.nome
                renomeando = secao.indice
            }
            Button("Duplicar") { duplicar(secao) }.disabled(!cabeACopia(secao))
            let cortes = GestosDaTimeline.cortes(secao)
            Menu("Dividir") {
                ForEach(cortes, id: \.self) { compasso in
                    // dividir recomeça a `fonte`: só alguns cortes continuam a música de onde ela estava
                    let continua = EdicaoDoPlano.corteContinua(secao.objeto, depoisDoCompasso: compasso, compassosDaFonte: editor.compassosDaFonte(secao))
                    Button("Depois do compasso \(compasso)" + (continua ? "" : " (a original recomeça)")) {
                        editor.aplicar(.dividirSecao(secao.indice, depoisDoCompasso: compasso))
                    }
                }
            }
            .disabled(cortes.isEmpty)
            Button("Mover para antes") { mover(posicao, para: posicao - 1) }.disabled(posicao == 0)
            Button("Mover para depois") { mover(posicao, para: posicao + 1) }.disabled(posicao == secoes.count - 1)
            Divider()
            Button("Nova seção depois desta") { novaSecao(depoisDe: secao.indice) }
                .disabled(GestosDaTimeline.compassosLivres(secoes) < LimitesDoPlano.passoDaSecao)
            Button("Apagar", role: .destructive) { editor.aplicar(.apagarSecao(secao.indice)) }.disabled(secoes.count < 2)
        }
        .disabled(!podeEditar)
    }

    // MARK: Loops

    private func loops(_ layout: LayoutDaTimeline, altura: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if editor.blocos.isEmpty {
                Text("Arraste loops da biblioteca para cá")
                    .font(Tema.legenda).foregroundStyle(.tertiary)
                    .padding(.horizontal, Tema.espacoPequeno)
                    .frame(height: altura)
            }
            ForEach(editor.blocos) { bloco in
                let largura = Double(bloco.compassos) * layout.pontosPorCompasso
                BlocoDoLoop(bloco: bloco, nome: editor.nomeDoSom(bloco.recurso), secao: nomeDaSecao(bloco.secao), escolhido: bloco.id == editor.loopEscolhido,
                            podeEditar: podeEditar)
                    .frame(width: max(2, largura - 2), height: Self.alturaDoLoop - 4)
                    .onTapGesture { escolher(secao: bloco.secao, loop: bloco.id) }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { editor.ouvir(loop: bloco.recurso) })
                    .gesture(arrastarLoop(bloco, largura: largura, layout), isEnabled: podeEditar)
                    .contextMenu { menu(do: bloco) }
                    .accessibilityAction { escolher(secao: bloco.secao, loop: bloco.id) }
                    .accessibilityAction(named: "Ouvir") { editor.ouvir(loop: bloco.recurso) }
                    .accessibilityAction(named: "Entrar um compasso antes") { mudar(bloco, entra: -1, sai: 0) }
                    .accessibilityAction(named: "Entrar um compasso depois") { mudar(bloco, entra: 1, sai: 0) }
                    .accessibilityAction(named: "Sair um compasso antes") { mudar(bloco, entra: 0, sai: -1) }
                    .accessibilityAction(named: "Sair um compasso depois") { mudar(bloco, entra: 0, sai: 1) }
                    .accessibilityAction(named: "Tirar") { if podeEditar { editor.aplicar(.tirarLoop(secao: bloco.secao, loop: bloco.loop)) } }
                    .offset(x: Double(bloco.inicio) * layout.pontosPorCompasso + 1, y: Self.alturaDoLoop * CGFloat(bloco.linha) + 2)
            }
        }
        .frame(width: layout.largura, height: altura, alignment: .topLeading)
        .background(.quaternary.opacity(0.25))
    }

    private func nomeDaSecao(_ indice: Int) -> String { secoes.first { $0.indice == indice }?.nome ?? "" }

    private func arrastarLoop(_ bloco: BlocoDeLoop, largura: Double, _ layout: LayoutDaTimeline) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.espaco))
            .onChanged { gesto in
                let inicio = Double(gesto.startLocation.x), dentro = inicio - Double(bloco.inicio) * layout.pontosPorCompasso
                let borda = Double(BlocoDoLoop.borda), temBordas = largura > 3 * borda
                let parte: GestosDaTimeline.ParteDoLoop = temBordas && dentro < borda ? .comeco : temBordas && dentro > largura - borda ? .fim : .corpo
                arrasto = .loop(bloco, parte, de: inicio / layout.pontosPorCompasso, ate: Double(gesto.location.x) / layout.pontosPorCompasso)
            }
            .onEnded { _ in terminarArrasto() }
    }

    private func mudar(_ bloco: BlocoDeLoop, entra: Int, sai: Int) {
        guard podeEditar else { return }
        let parte: GestosDaTimeline.ParteDoLoop = entra != 0 ? .comeco : .fim
        guard let operacao = GestosDaTimeline.arrastar(bloco, parte: parte, de: 0, ate: Double(entra + sai), secoes: secoes) else { return }
        editor.aplicar(operacao)
    }

    @ViewBuilder private func menu(do bloco: BlocoDeLoop) -> some View {
        Button("Ouvir o loop") { editor.ouvir(loop: bloco.recurso) }
        Divider()
        Group {
            Button("Tocar a seção inteira") {
                editor.aplicar(.moverLoop(secao: bloco.secao, loop: bloco.loop, paraSecao: bloco.secao, entra: nil, sai: nil))
            }
            .disabled(bloco.inteiro)
            Picker("Papel", selection: Binding(get: { bloco.papel }, set: { editor.aplicar(.papelDoLoop(secao: bloco.secao, loop: bloco.loop, $0)) })) {
                Text("O padrão do loop").tag(PapelDoLoop?.none)
                ForEach(editor.papeis(doLoop: bloco.recurso), id: \.self) { Text($0.rotulo).tag(PapelDoLoop?.some($0)) }
            }
            Divider()
            Button("Tirar o loop", role: .destructive) { editor.aplicar(.tirarLoop(secao: bloco.secao, loop: bloco.loop)) }
        }
        .disabled(!podeEditar)
    }

    /// O loop ou a batida que veio da biblioteca, solto num compasso.
    private func soltar(_ id: String, em compasso: Double, _ layout: LayoutDaTimeline) {
        guard let recurso = editor.biblioteca.som(id) else { return }
        focada = true
        if recurso.tipo == .batida {
            guard let secao = GestosDaTimeline.secao(em: compasso, secoes) else { return }
            let dentro = min(secao.compassos, max(1, Int(compasso.rounded(.down)) - secao.inicio + 1))
            editor.aplicar(.adicionarBatida(secao: secao.indice, id: id, compasso: dentro))
        } else if let operacao = GestosDaTimeline.soltar(id, papel: nil, em: compasso, passo: passoDoEncaixe(layout), secoes: secoes) {
            editor.aplicar(operacao)
        }
    }

    private func passoDoEncaixe(_ layout: LayoutDaTimeline) -> Int { GestosDaTimeline.passoDoEncaixe(pontosPorCompasso: layout.pontosPorCompasso) }

    // MARK: Fantasma

    /// Onde o que está sendo arrastado vai ficar, já preso ao compasso e aos limites do plano.
    @ViewBuilder private func fantasma(_ layout: LayoutDaTimeline, alturaDosLoops: CGFloat) -> some View {
        let ppc = layout.pontosPorCompasso
        let topoDosLoops = Self.alturaDaRegua + Self.alturaDosBlocos
        if let arrasto, let operacao = operacao(arrasto) {
            switch operacao {
            case .moverLoop(_, _, let para, let entra, let sai):
                if let secao = secoes.first(where: { $0.indice == para }), case .loop(let bloco, _, _, _) = arrasto {
                    let (entra, sai) = (entra ?? 1, sai ?? secao.compassos)
                    Contorno(texto: "\(entra) a \(sai)")
                        .frame(width: Double(sai - entra + 1) * ppc, height: Self.alturaDoLoop)
                        .offset(x: Double(secao.inicio + entra - 1) * ppc, y: topoDosLoops + Self.alturaDoLoop * CGFloat(bloco.linha))
                }
            case .redimensionarSecao(let indice, let compassos):
                if let secao = secoes.first(where: { $0.indice == indice }) {
                    Contorno(texto: "\(compassos) compassos")
                        .frame(width: Double(compassos) * ppc, height: Self.alturaDosBlocos)
                        .offset(x: Double(secao.inicio) * ppc, y: Self.alturaDaRegua)
                }
            case .moverSecao(let indice, let para):
                let outras = secoes.filter { $0.indice != indice }
                let compasso = outras.indices.contains(para) ? outras[para].inicio : outras.last.map { $0.inicio + $0.compassos } ?? 0
                Capsule().fill(Color.accentColor)
                    .frame(width: 3, height: Self.alturaDosBlocos)
                    .offset(x: Double(compasso) * ppc - 1.5, y: Self.alturaDaRegua)
                    .allowsHitTesting(false)
            default: EmptyView()
            }
        }
        if let solto, let secao = GestosDaTimeline.secao(em: solto, secoes) {
            if editor.biblioteca.filtro.tipo == .batida {
                Capsule().fill(Color.accentColor)
                    .frame(width: 3, height: alturaDosLoops)
                    .offset(x: solto.rounded(.down) * ppc, y: topoDosLoops)
                    .allowsHitTesting(false)
            } else if case .adicionarLoop(_, _, _, _, let entra, _)? = GestosDaTimeline.soltar("", papel: nil, em: solto, passo: passoDoEncaixe(layout), secoes: secoes) {
                let entra = entra ?? 1
                Contorno(texto: "\(secao.nome), \(entra) a \(secao.compassos)")
                    .frame(width: Double(secao.compassos - entra + 1) * ppc, height: alturaDosLoops)
                    .offset(x: Double(secao.inicio + entra - 1) * ppc, y: topoDosLoops)
            }
        }
    }

    // MARK: Legenda e avisos

    @ViewBuilder private func legenda(_ layout: LayoutDaTimeline) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if editor.planoMudado {
                Label("O plano mudou desde o último render: as faixas de baixo mostram o render.", systemImage: "info.circle")
            } else if editor.faixasMedidas {
                Label("As faixas de baixo são o volume de cada parte no último render.", systemImage: "chart.bar.fill")
            } else if !editor.faixas.isEmpty {
                Label("As faixas tracejadas são a estimativa pelo plano, porque ainda não há um render medido dele.", systemImage: "square.dashed")
            }
        }
        .font(Tema.legenda)
        .foregroundStyle(.secondary)
    }
}

/// O que o ponteiro está arrastando, em compassos do arranjo.
private enum ArrastoDaTimeline {
    case loop(BlocoDeLoop, GestosDaTimeline.ParteDoLoop, de: Double, ate: Double)
    case secao(Int, ate: Double)
    case borda(Int, de: Double, ate: Double)
}

/// Recebe os sons arrastados da biblioteca, que vêm como o ID em texto, e mostra o compasso sob o ponteiro.
private struct SoltarNaTimeline: DropDelegate {
    let editor: EditorDoRemix
    let compasso: (CGPoint) -> Double
    @Binding var solto: Double?
    let soltar: @MainActor @Sendable (String, Double) -> Void

    func validateDrop(info: DropInfo) -> Bool { editor.motivoDeSoLeitura == nil && info.hasItemsConforming(to: [.utf8PlainText]) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        solto = compasso(info.location)
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) { solto = nil }

    func performDrop(info: DropInfo) -> Bool {
        let alvo = compasso(info.location)
        solto = nil
        guard let provedor = info.itemProviders(for: [.utf8PlainText]).first else { return false }
        _ = provedor.loadObject(ofClass: String.self) { [soltar] texto, _ in
            guard let texto else { return }
            Task { @MainActor in soltar(texto, alvo) }
        }
        return true
    }
}

/// O contorno tracejado do lugar novo, com o que vai mudar escrito dentro.
private struct Contorno: View {
    let texto: String

    var body: some View {
        RoundedRectangle(cornerRadius: Tema.raio)
            .fill(Color.accentColor.opacity(0.18))
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            .overlay { Text(texto).font(.caption2.monospacedDigit().bold()).lineLimit(1).padding(.horizontal, 2) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Um bloco de seção, com nome, compassos e fonte, a borda que muda o tamanho e o rótulo de acessibilidade do Requisito 11.3.
private struct BlocoDeSecao: View {
    static let borda: CGFloat = 8
    let secao: DocumentoDoPlano.Secao
    let bloco: LayoutDaTimeline.Bloco
    let escolhida: Bool
    let podeEditar: Bool

    var body: some View {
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
        .background(escolhida ? Color.accentColor : Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: Tema.raio))
        .overlay(RoundedRectangle(cornerRadius: Tema.raio).strokeBorder(Color.secondary.opacity(0.35)))
        .overlay(alignment: .trailing) {
            if podeEditar { Color.clear.frame(width: Self.borda).contentShape(Rectangle()).pointerStyle(.columnResize) }
        }
        .contentShape(Rectangle())
        .help(rotulo)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rotulo)
        .accessibilityAddTraits(escolhida ? [.isButton, .isSelected] : .isButton)
    }

    private var fonte: String { secao.objeto.texto("fonte") }

    /// "Seção 3: breque, 4 compassos, do 25 ao 28, fonte S8, vocal stutter".
    private var rotulo: String {
        let vocal = secao.objeto.texto("vocal")
        return "Seção \(secao.indice + 1): \(secao.nome), \(secao.compassos) compassos, do \(secao.inicio + 1) ao \(secao.inicio + secao.compassos), "
            + "fonte \(fonte.isEmpty ? "nenhuma" : fonte), vocal \(vocal.isEmpty ? "nenhum" : vocal)"
    }
}

/// Um loop na timeline, com as bordas que mudam a entrada e a saída.
private struct BlocoDoLoop: View {
    static let borda: CGFloat = 7
    let bloco: BlocoDeLoop
    let nome: String
    let secao: String
    let escolhido: Bool
    let podeEditar: Bool

    var body: some View {
        HStack(spacing: 3) {
            if let papel = bloco.papel { Image(systemName: papel.simbolo).font(.caption2) }
            Text(nome).font(.caption2)
        }
        .lineLimit(1)
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(escolhido ? Color.white : Color.primary)
        .background(escolhido ? Color.accentColor : Color.accentColor.opacity(0.22), in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor.opacity(0.6)))
        .overlay {
            if podeEditar {
                HStack(spacing: 0) {
                    Color.clear.frame(width: Self.borda).contentShape(Rectangle()).pointerStyle(.columnResize)
                    Spacer(minLength: 0)
                    Color.clear.frame(width: Self.borda).contentShape(Rectangle()).pointerStyle(.columnResize)
                }
            }
        }
        .contentShape(Rectangle())
        .help("\(nome), do compasso \(bloco.intervalo.lowerBound) ao \(bloco.intervalo.upperBound) de \(secao), \(TextoDoVolume.decibeis(bloco.volume))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loop \(nome), seção \(secao), do compasso \(bloco.intervalo.lowerBound) ao \(bloco.intervalo.upperBound), "
                            + "volume \(TextoDoVolume.decibeis(bloco.volume))")
        .accessibilityAddTraits(escolhido ? [.isButton, .isSelected] : .isButton)
    }
}

/// As batidas avulsas, um traço em cada tempo em que uma toca.
private struct BatidasDoArranjo: View {
    let secoes: [DocumentoDoPlano.Secao]
    let layout: LayoutDaTimeline

    private var compassos: [Double] {
        secoes.flatMap { secao -> [Double] in
            secao.objeto.objetos("batidas").compactMap { batida -> Double? in
                guard let compasso = batida.inteiro("compasso") else { return nil }
                let tempo: Double = batida["tempo"]?.comoNumero ?? 1
                return Double(secao.inicio + compasso - 1) + (tempo - 1) / 4
            }
        }
    }

    var body: some View {
        let compassos = compassos
        Canvas { contexto, tamanho in
            for compasso in compassos {
                let x = compasso * layout.pontosPorCompasso
                contexto.fill(Path(roundedRect: CGRect(x: x, y: 4, width: 3, height: tamanho.height - 8), cornerRadius: 1.5), with: .color(.accentColor))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Batidas avulsas: \(compassos.count)")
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
                    contexto.fill(Path(roundedRect: caixa, cornerRadius: 2), with: .color(.secondary.opacity(forca)))
                case .silencio:
                    contexto.fill(Path(CGRect(x: caixa.minX, y: caixa.midY, width: caixa.width, height: 1)), with: .color(.secondary.opacity(0.35)))
                case .peloPlano(true):
                    let caminho = Path(roundedRect: caixa.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 2)
                    contexto.fill(caminho, with: .color(.secondary.opacity(0.12)))
                    contexto.stroke(caminho, with: .color(.secondary.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                case .peloPlano(false):
                    break
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Faixa \(faixa.nome): soa em \(soando) de \(faixa.secoes.count) seções\(faixa.medida ? ", medida no render" : ", estimada pelo plano")")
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

/// A cabeça de leitura, num desenho à parte: só ela muda com o tempo, e o resto da timeline não é redesenhado. Tocando, ela leva a rolagem junto
/// quando sai do trecho visível.
private struct CabecaDeLeitura: View {
    let editor: EditorDoRemix
    let layout: LayoutDaTimeline
    let altura: CGFloat
    let visivel: ClosedRange<Double>
    let rolar: (Double) -> Void

    var body: some View {
        let x = editor.cabeca.map { layout.x(doCompasso: $0) }
        Rectangle()
            .fill(Color.red)
            .frame(width: 2, height: altura)
            .offset(x: (x ?? 0) - 1)
            .opacity(x == nil ? 0 : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: x) { _, novo in
                guard editor.escuta.tocando, let novo, visivel.upperBound > visivel.lowerBound, !visivel.contains(novo) else { return }
                rolar(max(0, novo - 40))
            }
    }
}

private extension FaixaDeBus {
    /// O nome da faixa na tela; `sintes` é o bus dos loops com notas, e os de ritmo soam junto com a bateria.
    var nome: String {
        switch bus {
        case "vocal": "Voz"
        case "bateria": "Bateria"
        case "baixo": "Baixo"
        case "harmonia": "Harmonia"
        case "chops": "Chops"
        case "sintes": "Melodia"
        case "fx": "Efeitos"
        default: bus
        }
    }
}

/// Leitura dos campos do plano para a tela: um campo ausente ou de outro tipo vale o padrão.
extension ObjetoJSON {
    func texto(_ chave: String) -> String { if case .texto(let valor)? = self[chave] { valor } else { "" } }
    func ligado(_ chave: String) -> Bool { self[chave] == .booleano(true) }
    func inteiro(_ chave: String) -> Int? { if case .inteiro(let n)? = self[chave] { Int(clamping: n) } else { nil } }
    func objeto(_ chave: String) -> ObjetoJSON? { if case .objeto(let objeto)? = self[chave] { objeto } else { nil } }
    func textos(_ chave: String) -> [String] {
        guard case .lista(let itens)? = self[chave] else { return [] }
        return itens.compactMap { if case .texto(let texto) = $0 { texto } else { nil } }
    }
    func objetos(_ chave: String) -> [ObjetoJSON] {
        guard case .lista(let itens)? = self[chave] else { return [] }
        return itens.compactMap { if case .objeto(let objeto) = $0 { objeto } else { nil } }
    }
}
