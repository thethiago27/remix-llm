import RemixCore
import SwiftUI

/// O job que está rodando, venha do remix ou do set. Um motor só no app inteiro: enquanto um dos dois roda, nenhum botão de execução dos dois
/// contextos fica ligado, e o Cancelar vai para o job certo.
struct AtividadeDoEstudio {
    enum Origem { case remix, set }

    let ocupado: Bool
    let origem: Origem?
    let titulo: String
    let progresso: Double?
    let falhou: Bool
    let cancelar: () -> Void

    @MainActor
    init(estudio: EstudioStore, autoMix: AutoMixStore) {
        if estudio.ocupado, let job = estudio.job {
            ocupado = true
            origem = .remix
            titulo = job.etapa.isEmpty ? Self.rotulo(job.estado) : job.etapa
            progresso = job.progresso
            falhou = false
            cancelar = { estudio.cancelar() }
        } else if autoMix.isBusy {
            ocupado = true
            origem = .set
            titulo = autoMix.statusText.isEmpty ? "Trabalhando no set…" : autoMix.statusText
            progresso = autoMix.progress > 0 ? autoMix.progress : nil
            falhou = false
            cancelar = { autoMix.cancelarTarefa() }
        } else if let job = estudio.job, job.estado == .erro || job.estado == .cancelado {
            ocupado = false
            origem = .remix
            titulo = job.estado == .erro ? "O último job do remix falhou. Veja o Registro no inspetor." : "Job do remix cancelado."
            progresso = nil
            falhou = job.estado == .erro
            cancelar = {}
        } else {
            ocupado = false
            origem = nil
            titulo = autoMix.statusText.isEmpty ? "Pronto" : autoMix.statusText
            progresso = nil
            falhou = false
            cancelar = {}
        }
    }

    static func rotulo(_ estado: EstadoDoJob) -> String {
        switch estado {
        case .naFila: "Na fila"
        case .executando: "Executando"
        case .concluido: "Concluído"
        case .erro: "Erro"
        case .cancelado: "Cancelado"
        }
    }
}

/// A faixa de baixo da janela: o transporte (um só, para o remix e para o set) e, à direita, a atividade do motor. O que ela toca segue o
/// contexto da janela; trocar de contexto pausa o outro player (`JanelaPrincipalView`).
struct TransporteView: View {
    @Environment(NavegacaoDoEstudio.self) private var navegacao
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix

    var body: some View {
        HStack(spacing: Tema.medio) {
            switch navegacao.contexto {
            case .remix where navegacao.noEditor:
                if let editor = navegacao.editor { TransporteDoEditor(editor: editor) } else { TransporteParado() }
            case .remix: TransporteDoRemix()
            case .set: TransporteDoSet()
            case .nenhum: TransporteParado()
            }
            Divider().frame(height: 28)
            AtividadeView()
                .frame(width: 260, alignment: .leading)
        }
        .padding(.horizontal, Tema.medio)
        .padding(.vertical, Tema.espacoPequeno)
        .frame(height: 52)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

private struct TransporteParado: View {
    var body: some View {
        HStack(spacing: Tema.espaco) {
            Image(systemName: "play.fill").foregroundStyle(.tertiary).frame(width: 28)
            Text("Nada carregado").font(Tema.legenda).foregroundStyle(.secondary)
            Spacer()
        }
    }
}

/// O remix ou a original, trocando na mesma posição. `AVAudioPlayer` não é observável: enquanto toca, um `TimelineView` lê a posição a cada
/// quadro (até 30 por segundo); parado, nada é redesenhado (item 1.7 do mapeamento de 22/12).
private struct TransporteDoRemix: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        let player = estudio.player
        // lida fora do `TimelineView`: com ele parado, é esta leitura que redesenha o transporte numa busca ou numa música nova
        let duracao = player.duracao
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !player.tocando)) { _ in
            let posicao = player.posicao
            HStack(spacing: Tema.espaco) {
                BotaoTocar(tocando: player.tocando, desligado: duracao == 0) { player.alternarTocar() }
                Picker("Faixa", selection: Binding(get: { player.faixa }, set: { player.alternar(para: $0) })) {
                    Text("Remix").tag(PlayerDoEstudio.Faixa.remix).disabled(!player.tem(.remix))
                    Text("Original").tag(PlayerDoEstudio.Faixa.original).disabled(!player.tem(.original))
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                .help("Alterna entre o remix e a original na mesma posição (⌘⇧O)")
                Text(Formato.tempo(posicao)).font(Tema.numeroPequeno).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                RegiaoDeOnda(picos: player.faixa == .remix ? estudio.formaDeOnda : [],
                             progresso: duracao > 0 ? posicao / duracao : nil) { fracao in
                    player.posicao = fracao * duracao
                }
                .frame(height: 26)
                Text(Formato.tempo(duracao)).font(Tema.numeroPequeno).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
            }
        }
    }
}

/// O set renderizado ou a prévia de efeito, no player do AutoMix (observável).
private struct TransporteDoSet: View {
    @Environment(AutoMixStore.self) private var autoMix

    var body: some View {
        let player = autoMix.player
        HStack(spacing: Tema.espaco) {
            BotaoTocar(tocando: player.isPlaying, desligado: player.currentURL == nil) { player.togglePlay() }
            Toggle(isOn: Binding(get: { player.isLooping }, set: { player.isLooping = $0 })) {
                Image(systemName: "repeat")
            }
            .toggleStyle(.button).buttonStyle(.borderless).controlSize(.small)
            .help("Repetir")
            Text(nomeDoQueToca).font(Tema.legenda).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 140, alignment: .leading)
            Text(Formato.tempo(player.playheadS)).font(Tema.numeroPequeno).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
            RegiaoDeOnda(picos: tocaORender ? (autoMix.lastWaveformRGB?.amp ?? []) : [],
                         progresso: player.durationS > 0 ? player.playheadS / player.durationS : nil) { fracao in
                player.seek(to: fracao * player.durationS)
            }
            .frame(height: 26)
            .disabled(player.durationS <= 0)
            Text(Formato.tempo(player.durationS)).font(Tema.numeroPequeno).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
            MedidorDeNivel(nivel: max(player.levelL, player.levelR)).frame(width: 4, height: 22)
        }
    }

    private var tocaORender: Bool { autoMix.player.currentURL?.lastPathComponent == "set_latest.wav" }

    private var nomeDoQueToca: String {
        guard let url = autoMix.player.currentURL else { return "Nada carregado" }
        if tocaORender { return "Set renderizado" }
        if url.path.contains("fx") || url.lastPathComponent.lowercased().contains("fx") { return "Prévia de efeito" }
        return url.deletingPathExtension().lastPathComponent
    }
}

struct BotaoTocar: View {
    let tocando: Bool
    let desligado: Bool
    let acao: () -> Void

    var body: some View {
        Button(action: acao) {
            Image(systemName: tocando ? "pause.fill" : "play.fill")
                .font(.title3)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(desligado)
        .help(tocando ? "Pausar (Espaço)" : "Tocar (Espaço)")
        .accessibilityLabel(tocando ? "Pausar" : "Tocar")
    }
}

/// A atividade do motor, à direita do transporte: a etapa, a barra de progresso e o Cancelar do job que está rodando.
struct AtividadeView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix

    var body: some View {
        let atividade = AtividadeDoEstudio(estudio: estudio, autoMix: autoMix)
        HStack(spacing: Tema.espacoPequeno) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Tema.micro) {
                    if atividade.falhou {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tema.atencao)
                    }
                    Text(atividade.titulo)
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(atividade.ocupado ? .primary : .secondary)
                }
                .font(Tema.legenda)
                if atividade.ocupado {
                    if let p = atividade.progresso {
                        ProgressView(value: p).progressViewStyle(.linear).controlSize(.small)
                    } else {
                        ProgressView().progressViewStyle(.linear).controlSize(.small)
                    }
                }
            }
            if atividade.ocupado {
                if let p = atividade.progresso {
                    Text("\(Int((p * 100).rounded()))%").font(Tema.numeroPequeno).foregroundStyle(.secondary)
                }
                Button(action: atividade.cancelar) {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Cancelar (⌘.)")
                .accessibilityLabel("Cancelar")
            }
        }
        .help(atividade.titulo)
    }
}

/// Picos por coluna, com a parte já tocada no acento e o resto em cinza; clicar ou arrastar leva o player ao ponto. Serve ao transporte e à
/// forma de onda grande do remix (com os marcos por cima). A onda é uma camada estática, redesenhada só quando os picos, os marcos ou o
/// tamanho mudam; o que anda com o cursor é a máscara da parte tocada e a linha do cursor (item 1.7 do mapeamento de 22/12).
struct RegiaoDeOnda: View {
    let picos: [Float]
    var marcos: [(nome: String, fracao: Double)] = []
    let progresso: Double?
    let aoBuscar: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let fracao = CGFloat(min(1, max(0, progresso ?? 0)))
            ZStack(alignment: .leading) {
                OndaEstatica(picos: picos, marcos: marcos.map { MarcoDaOnda(nome: $0.nome, fracao: $0.fracao) }, cor: .secondary.opacity(0.45),
                             comNomes: true)
                    .equatable()
                if progresso != nil {
                    OndaEstatica(picos: picos, marcos: [], cor: .accentColor, comNomes: false)
                        .equatable()
                        .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * fracao) }
                    Rectangle()
                        .fill(.primary)
                        .frame(width: 1.5)
                        .offset(x: geo.size.width * fracao - 0.75)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesto in
                        guard geo.size.width > 0 else { return }
                        aoBuscar(Double(min(1, max(0, gesto.location.x / geo.size.width))))
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Forma de onda")
        .accessibilityValue(progresso.map { "\(Int(($0 * 100).rounded())) por cento" } ?? "parado")
        .accessibilityAdjustableAction { direcao in
            let passo = 0.05
            let atual = progresso ?? 0
            aoBuscar(min(1, max(0, direcao == .increment ? atual + passo : atual - passo)))
        }
    }
}

struct MarcoDaOnda: Equatable {
    let nome: String
    let fracao: Double
}

/// O desenho da onda, sem o cursor. Mais picos que pixels são agrupados pelo maior de cada coluna, então a onda fica nítida em qualquer largura.
struct OndaEstatica: View, Equatable {
    let picos: [Float]
    let marcos: [MarcoDaOnda]
    let cor: Color
    let comNomes: Bool

    var body: some View {
        Canvas { contexto, tamanho in
            let meio = tamanho.height / 2
            if picos.isEmpty {
                contexto.fill(Path(CGRect(x: 0, y: meio - 0.5, width: tamanho.width, height: 1)), with: .color(cor))
            } else {
                let colunas = Self.agrupar(picos, em: max(1, Int(tamanho.width)))
                let largura = tamanho.width / CGFloat(colunas.count)
                var barras = Path()
                for (i, pico) in colunas.enumerated() {
                    let altura = max(0.75, CGFloat(min(1, max(0, pico))) * meio)
                    barras.addRect(CGRect(x: CGFloat(i) * largura, y: meio - altura, width: max(0.75, largura - 0.4), height: altura * 2))
                }
                contexto.fill(barras, with: .color(cor))
            }
            var fimDoUltimoNome = -CGFloat.infinity
            for (k, marco) in marcos.enumerated() {
                let x = tamanho.width * CGFloat(min(1, max(0, marco.fracao)))
                contexto.fill(Path(CGRect(x: x, y: 0, width: 1, height: tamanho.height)), with: .color(.primary.opacity(0.35)))
                guard comNomes else { continue }
                // o nome só entra se couber antes do próximo marco (seções curtas ficam só com a linha)
                let nome = contexto.resolve(Text(marco.nome).font(.caption2.weight(.medium)).foregroundColor(.secondary))
                let larguraDoNome = nome.measure(in: tamanho).width
                let proximo = marcos.dropFirst(k + 1).first { $0.fracao > marco.fracao }.map { tamanho.width * CGFloat($0.fracao) } ?? tamanho.width
                if x + 4 >= fimDoUltimoNome, x + 4 + larguraDoNome <= proximo - 2 {
                    contexto.draw(nome, at: CGPoint(x: x + 4, y: 2), anchor: .topLeading)
                    fimDoUltimoNome = x + 4 + larguraDoNome + 4
                }
            }
        }
    }

    /// O maior pico de cada grupo, para no máximo `colunas` barras.
    static func agrupar(_ picos: [Float], em colunas: Int) -> [Float] { PicosDoRender.agrupar(picos, em: colunas) }
}

/// Medidor de nível vertical, fino: verde até -6 dBFS, laranja até -1, vermelho acima (escala linear do player, 0 a 1).
struct MedidorDeNivel: View {
    let nivel: Float

    var body: some View {
        GeometryReader { geo in
            let n = CGFloat(min(1, max(0, nivel)))
            ZStack(alignment: .bottom) {
                Capsule().fill(.quaternary)
                Capsule().fill(n > 0.89 ? Tema.erro : (n > 0.5 ? Tema.atencao : Tema.ok))
                    .frame(height: geo.size.height * n)
            }
        }
        .accessibilityLabel("Nível")
    }
}
