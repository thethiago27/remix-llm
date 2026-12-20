import Combine
import RemixCore
import SwiftUI

/// Progresso: etapa, porcentagem (nas faixas de cada etapa), log e Cancelar.
struct ProgressoView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        if let job = estudio.job {
            Cartao(titulo: "Progresso") {
                HStack {
                    ProgressView(value: job.progresso) {
                        Text(job.etapa.isEmpty ? rotulo(job.estado) : job.etapa).lineLimit(1)
                    } currentValueLabel: {
                        Text("\(Int((job.progresso * 100).rounded()))% · \(rotulo(job.estado))").font(Tema.numero)
                    }
                    if !job.estado.terminal {
                        Button("Cancelar", role: .cancel) { estudio.cancelar() }
                    }
                }
                ScrollViewReader { rolagem in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(job.logs.enumerated()), id: \.offset) { i, linha in
                                Text(linha).font(.caption.monospaced()).textSelection(.enabled).id(i)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 96)
                    .onChange(of: job.logs.count) { _, n in rolagem.scrollTo(n - 1, anchor: .bottom) }
                }
            }
        }
    }

    private func rotulo(_ estado: EstadoDoJob) -> String {
        switch estado {
        case .naFila: "na fila"
        case .executando: "executando"
        case .concluido: "concluído"
        case .erro: "erro"
        case .cancelado: "cancelado"
        }
    }
}

/// Player: remix ou original (trocando na mesma posição), forma de onda com os marcos do render e a justificativa do plano.
struct PlayerView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @State private var posicao = 0.0
    @State private var tocando = false
    @State private var mostrarEnviarParaSet = false
    private let relogio = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    var body: some View {
        let player = estudio.player
        Cartao(titulo: "Player") {
            HStack {
                Picker("Faixa", selection: Binding(get: { player.faixa }, set: { player.alternar(para: $0) })) {
                    Text("Remix").tag(PlayerDoEstudio.Faixa.remix).disabled(!player.tem(.remix))
                    Text("Original").tag(PlayerDoEstudio.Faixa.original).disabled(!player.tem(.original))
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 220)
                Button { tocando ? player.pausar() : player.tocar(); tocando = player.tocando } label: {
                    Image(systemName: tocando ? "pause.fill" : "play.fill")
                }
                .disabled(player.duracao == 0)
                Text("\(tempo(posicao)) / \(tempo(player.duracao))").font(Tema.numero).foregroundStyle(.secondary)
                Spacer()
                Button {
                    mostrarEnviarParaSet = true
                } label: {
                    Label("Enviar remix para um Set…", systemImage: "hifispeaker.2")
                }
                .disabled(estudio.arquivoDoRemixRenderizado == nil)
            }
            FormaDeOndaView(picos: estudio.formaDeOnda, marcos: estudio.marcos, duracao: estudio.duracaoDoRemix,
                            progresso: player.faixa == .remix && player.duracao > 0 ? posicao / player.duracao : nil) { fracao in
                player.posicao = fracao * player.duracao
                posicao = player.posicao
            }
            .frame(height: 90)
            if !estudio.justificativa.isEmpty {
                Text(estudio.justificativa).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .onReceive(relogio) { _ in
            posicao = player.posicao
            tocando = player.tocando
        }
        .sheet(isPresented: $mostrarEnviarParaSet) {
            if let wav = estudio.arquivoDoRemixRenderizado {
                EnviarRemixParaSetSheet(
                    remixWAV: wav,
                    titulo: estudio.projeto?.nome ?? "Remix",
                    bpm: estudio.analise?.bpm,
                    key: nil
                ) { setID in
                    Task { await autoMix.abrirSet(setID) }
                }
            }
        }
    }

    private func tempo(_ s: Double) -> String {
        let total = Int(s.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// A forma de onda (picos por coluna, calculados com vDSP) com os marcos do render por cima; clicar leva o player ao ponto.
struct FormaDeOndaView: View {
    let picos: [Float]
    let marcos: [MarcoDoRemix]
    let duracao: Double
    let progresso: Double?
    let aoClicar: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Canvas { contexto, tamanho in
                    guard !picos.isEmpty else { return }
                    let meio = tamanho.height / 2
                    let largura = tamanho.width / CGFloat(picos.count)
                    var caminho = Path()
                    for (i, pico) in picos.enumerated() {
                        let x = CGFloat(i) * largura
                        let altura = max(1, CGFloat(min(1, pico)) * meio)
                        caminho.addRect(CGRect(x: x, y: meio - altura, width: max(1, largura - 0.5), height: altura * 2))
                    }
                    contexto.fill(caminho, with: .color(.accentColor.opacity(0.7)))
                    if let progresso {
                        contexto.fill(Path(CGRect(x: tamanho.width * progresso, y: 0, width: 1.5, height: tamanho.height)), with: .color(.primary))
                    }
                }
                if duracao > 0 {
                    ForEach(Array(marcos.enumerated()), id: \.offset) { _, marco in
                        let x = geo.size.width * marco.inicioS / duracao
                        Rectangle().fill(.secondary).frame(width: 1, height: geo.size.height).offset(x: x)
                        Text(marco.nome).font(.caption2).padding(.horizontal, 2)
                            .background(.background.opacity(0.7)).offset(x: x + 2, y: 0)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { ponto in if geo.size.width > 0 { aoClicar(min(1, max(0, ponto.x / geo.size.width))) } }
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            if picos.isEmpty { Text("Sem remix ainda").font(Tema.legenda).foregroundStyle(.secondary) }
        }
    }
}
