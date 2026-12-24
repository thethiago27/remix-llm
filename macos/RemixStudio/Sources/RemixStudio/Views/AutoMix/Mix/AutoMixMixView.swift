import RemixCore
import SwiftUI

/// Set ▸ Mix: o set montado como uma sequência (faixa, transição, faixa…) à esquerda, com o auditor; o detalhe do que está selecionado à
/// direita (estilo e duração da transição com as curvas, ou o pitch e as faixas de instrumentos da faixa). A revisão pendente aparece em cima.
struct MixDoSetView: View {
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        VStack(spacing: 0) {
            if let pendente = autoMix.pendingReview {
                RevisaoPendenteView(pendente: pendente)
                Divider()
            }
            if let plano = autoMix.setAtivo?.plan {
                HSplitView {
                    SequenciaDoSetView(plano: plano)
                        .frame(minWidth: 300, idealWidth: 340, maxWidth: 440)
                    DetalheDoMixView(plano: plano)
                        .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView {
                    Label("O set ainda não foi montado", systemImage: "point.3.connected.trianglepath.dotted")
                } description: {
                    Text("Importe e analise as faixas, depois Montar set (⌘R) escolhe a ordem, as transições e os cues.")
                } actions: {
                    Button("Ir para Faixas") { autoMix.activeTab = .library }
                }
            }
        }
    }
}

/// A faixa de cima quando há uma revisão da IA esperando: o que ela propõe, a diferença de pontos e aplicar ou descartar.
private struct RevisaoPendenteView: View {
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao
    let pendente: PendingReview

    var body: some View {
        HStack(spacing: Tema.espaco) {
            Image(systemName: "sparkles").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text("Revisão de \(pendente.provider): \(String(format: "%+.1f", pendente.scoreDelta)) pontos").font(.callout.weight(.medium))
                Text(pendente.summary).font(Tema.legenda).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Conferir") { navegacao.mostrarNoInspetor(.revisor) }
            Button("Descartar") { autoMix.descartarRevisaoPendente() }
            Button("Aplicar") { Task { await autoMix.aplicarRevisaoPendente() } }
                .buttonStyle(.borderedProminent)
        }
        .controlSize(.small)
        .padding(.horizontal, Tema.medio)
        .padding(.vertical, Tema.espacoPequeno)
        .background(.tint.opacity(0.08))
    }
}

/// O nome da faixa como aparece na biblioteca: o arquivo, sem pasta nem extensão.
private func nomeDaFaixa(_ arquivo: String) -> String {
    (URL(fileURLWithPath: arquivo).lastPathComponent as NSString).deletingPathExtension
}

/// O que se escolhe na sequência: uma faixa ou a transição que sai dela.
private enum ItemDoPlano: Hashable {
    case faixa(Int)
    case transicao(Int)
}

private struct SequenciaDoSetView: View {
    @Environment(AutoMixStore.self) private var autoMix
    let plano: MixPlan

    var body: some View {
        List(selection: selecao) {
            Section {
                ForEach(Array(plano.tracks.enumerated()), id: \.offset) { i, faixa in
                    HStack(alignment: .firstTextBaseline, spacing: Tema.espacoPequeno) {
                        Text("\(i + 1)").font(Tema.numeroPequeno).foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(nomeDaFaixa(faixa.file)).lineLimit(1)
                            Text("\(Formato.bpm(faixa.bpm)) BPM · \(faixa.key) · cues \(faixa.cueIn)–\(faixa.cueOut)")
                                .font(Tema.numeroPequeno).foregroundStyle(.secondary)
                        }
                    }
                    .tag(ItemDoPlano.faixa(i))
                    if i < plano.transitions.count {
                        let t = plano.transitions[i]
                        Label {
                            Text("\(t.style.rotulo) · \(t.beats) batidas\(t.useStems ? " · stems" : "")")
                                .font(Tema.legenda).foregroundStyle(.secondary)
                        } icon: {
                            Image(systemName: "arrow.turn.down.right").foregroundStyle(.tertiary)
                        }
                        .padding(.leading, 26)
                        .tag(ItemDoPlano.transicao(i))
                    }
                }
            } header: {
                HStack {
                    Text("Sequência")
                    Spacer()
                    Button { Task { await autoMix.undo() } } label: { Image(systemName: "arrow.uturn.backward") }
                        .disabled(!autoMix.undoStack.canUndo).help("Desfazer a última edição do set")
                    Button { Task { await autoMix.redo() } } label: { Image(systemName: "arrow.uturn.forward") }
                        .disabled(!autoMix.undoStack.canRedo).help("Refazer")
                }
                .buttonStyle(.borderless)
            }
            if let audit = autoMix.audit {
                Section {
                    if audit.issues.isEmpty {
                        Estado(tipo: .ok, texto: "Nenhum achado")
                    }
                    ForEach(audit.issues) { AchadoView(issue: $0) }
                } header: {
                    HStack {
                        Text("Auditor")
                        Spacer()
                        Text(String(format: "%.0f/100", audit.score))
                            .font(Tema.numeroPequeno)
                            .foregroundStyle(audit.score >= 85 ? Tema.ok : (audit.score >= 65 ? Tema.atencao : Tema.erro))
                    }
                }
            }
            if let achados = autoMix.setAtivo?.lastRenderAudit {
                Section("Áudio do render") {
                    if achados.isEmpty {
                        Estado(tipo: .ok, texto: "Batida, emendas, volume e pico conferidos")
                    }
                    ForEach(achados) { AchadoView(issue: $0) }
                }
            }
        }
        .listStyle(.inset)
    }

    private var selecao: Binding<ItemDoPlano?> {
        Binding(get: {
            autoMix.selectedTransitionIndex >= 0 && mostrandoTransicao ? .transicao(autoMix.selectedTransitionIndex) : .faixa(autoMix.selectedTrackIndex)
        }, set: { novo in
            switch novo {
            case .faixa(let i)?: autoMix.selectedTrackIndex = i; mostrandoTransicao = false
            case .transicao(let i)?: autoMix.selectedTransitionIndex = i; mostrandoTransicao = true
            case nil: break
            }
        })
    }

    @AppStorage("mix.mostrandoTransicao") private var mostrandoTransicao = true
}

private struct DetalheDoMixView: View {
    @Environment(AutoMixStore.self) private var autoMix
    @AppStorage("mix.mostrandoTransicao") private var mostrandoTransicao = true
    let plano: MixPlan

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tema.grande) {
                if mostrandoTransicao, autoMix.selectedTransitionIndex < plano.transitions.count {
                    DetalheDaTransicao(plano: plano, indice: autoMix.selectedTransitionIndex)
                } else if autoMix.selectedTrackIndex < plano.tracks.count {
                    DetalheDaFaixa(plano: plano, indice: autoMix.selectedTrackIndex)
                }
            }
            .padding(Tema.margem)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct DetalheDaTransicao: View {
    @Environment(AutoMixStore.self) private var autoMix
    let plano: MixPlan
    let indice: Int

    var body: some View {
        let t = plano.transitions[indice]
        VStack(alignment: .leading, spacing: 2) {
            Text("Transição \(indice + 1)").font(Tema.titulo)
            Text("\(nome(t.fromID))  →  \(nome(t.toID))").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
        Form {
            Picker("Estilo", selection: Binding(get: { t.style }, set: { editar(DressRequest(style: $0)) })) {
                ForEach(TransitionStyle.allCases, id: \.self) { Text($0.rotulo).tag($0) }
            }
            Picker("Duração", selection: Binding(get: { t.beats }, set: { editar(DressRequest(beats: $0)) })) {
                ForEach([4, 8, 16, 32, 64], id: \.self) { Text("\($0) batidas").tag($0) }
            }
        }
        .formStyle(.columns)
        .frame(maxWidth: 360, alignment: .leading)
        let camadas = plano.layers.enumerated().filter { $0.element.transition == indice }
        if !camadas.isEmpty {
            SecaoDaArea("Loops do Catálogo") {
                EmptyView()
            } conteudo: {
                VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                    ForEach(camadas, id: \.offset) { i, camada in
                        HStack(spacing: Tema.espacoPequeno) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(camada.name.isEmpty ? camada.soundID : camada.name).lineLimit(1)
                                Text("\(camada.role.rotuloNoSet) · batidas \(camada.startBeat) a \(camada.endBeat) · \(Formato.numero(camada.gainDB, 1)) dB")
                                    .font(Tema.legenda).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Remover", systemImage: "trash") { remover(i) }
                                .labelStyle(.iconOnly)
                                .help("Tira este loop da transição")
                        }
                    }
                }
                .frame(maxWidth: 360)
            }
        }
        if let curvas = t.curves {
            SecaoDaArea("Curvas") {
                HStack(spacing: Tema.espaco) {
                    legenda("Ganho A", Tema.faixaA)
                    legenda("Ganho B", Tema.faixaB)
                    legenda("Graves A", Tema.faixaA.opacity(0.5))
                    legenda("Graves B", Tema.faixaB.opacity(0.5))
                }
            } conteudo: {
                CurvasDaTransicao(curvas: curvas).frame(height: 140)
            }
        }
    }

    private func nome(_ id: String) -> String {
        plano.tracks.first { $0.id == id }.map { nomeDaFaixa($0.file) } ?? id
    }

    private func legenda(_ texto: String, _ cor: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1).fill(cor).frame(width: 10, height: 3)
            Text(texto).font(Tema.legenda).foregroundStyle(.secondary)
        }
    }

    private func remover(_ i: Int) {
        guard plano.layers.indices.contains(i) else { return }
        var novo = plano
        novo.layers.remove(at: i)
        Task { await autoMix.atualizarPlano(novo) }
    }

    private func editar(_ pedido: DressRequest) {
        Task {
            if let novo = try? MixPlanEditor.editTransition(plano, index: indice, request: pedido, analyses: autoMix.analyses) {
                await autoMix.atualizarPlano(novo)
            }
        }
    }
}

private struct CurvasDaTransicao: View {
    let curvas: AutomationCurves

    var body: some View {
        Canvas { ctx, size in
            for y in stride(from: 0.0, through: 1.0, by: 0.25) {
                ctx.fill(Path(CGRect(x: 0, y: size.height * y, width: size.width, height: 0.5)), with: .color(.secondary.opacity(0.2)))
            }
            func desenhar(_ valores: [Double], _ cor: Color, tracejado: Bool = false) {
                guard valores.count > 1 else { return }
                var caminho = Path()
                for (i, v) in valores.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(valores.count - 1)
                    let y = size.height * (1.0 - CGFloat(min(1.2, max(0.0, v)) / 1.2))
                    if i == 0 { caminho.move(to: CGPoint(x: x, y: y)) } else { caminho.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(caminho, with: .color(cor), style: StrokeStyle(lineWidth: tracejado ? 1.25 : 2, dash: tracejado ? [4, 3] : []))
            }
            desenhar(curvas.eqALow, Tema.faixaA.opacity(0.6), tracejado: true)
            desenhar(curvas.eqBLow, Tema.faixaB.opacity(0.6), tracejado: true)
            desenhar(curvas.gainA, Tema.faixaA)
            desenhar(curvas.gainB, Tema.faixaB)
        }
        .padding(Tema.espacoPequeno)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Tema.raio))
        .accessibilityLabel("Curvas de ganho e de graves das faixas A e B")
    }
}

private struct DetalheDaFaixa: View {
    @Environment(AutoMixStore.self) private var autoMix
    let plano: MixPlan
    let indice: Int

    var body: some View {
        let f = plano.tracks[indice]
        VStack(alignment: .leading, spacing: 2) {
            Text(nomeDaFaixa(f.file)).font(Tema.titulo).lineLimit(2)
            Text("Faixa \(indice + 1) de \(plano.tracks.count)").font(.subheadline).foregroundStyle(.secondary)
        }
        HStack(alignment: .top, spacing: Tema.grande) {
            Metrica(rotulo: "BPM", valor: Formato.bpm(f.bpm), destaque: true)
            Metrica(rotulo: "Tom", valor: f.key, destaque: true)
            Metrica(rotulo: "Cues", valor: "\(f.cueIn)–\(f.cueOut)", destaque: true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Pitch").font(Tema.legenda).foregroundStyle(.secondary)
                Stepper(value: Binding(get: { f.pitchShiftSemitones }, set: { novo in
                    Task {
                        if let atualizado = try? MixPlanEditor.editTrack(plano, index: indice, pitchShiftSemitones: novo) {
                            await autoMix.atualizarPlano(atualizado)
                        }
                    }
                }), in: -2...2) {
                    Text(String(format: "%+d st", f.pitchShiftSemitones)).font(Tema.numeroDestaque)
                }
            }
        }
        if let analise = autoMix.analyses[f.id] ?? autoMix.analyses[f.file] {
            SecaoDaArea("Instrumentos ao longo da faixa") {
                FaixasDeInstrumentos(analise: analise)
            }
        }
    }
}

/// Voz, percussão, bateria e baixo ao longo da faixa, uma linha por instrumento, no mesmo tom neutro (a forma diz, não a cor).
private struct FaixasDeInstrumentos: View {
    let analise: AutoMixTrackAnalysis

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
            linha("Voz", analise.profile.vocalActivity.map(Double.init))
            linha("Percussão", analise.profile.percussiveRatio.map(Double.init))
            if !analise.drumActivity.isEmpty { linha("Bateria", analise.drumActivity) }
            if !analise.bassActivity.isEmpty { linha("Baixo", analise.bassActivity) }
        }
    }

    private func linha(_ titulo: String, _ valores: [Double]) -> some View {
        HStack(spacing: Tema.espacoPequeno) {
            Text(titulo).font(Tema.legenda).foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
            Canvas { ctx, size in
                guard !valores.isEmpty else { return }
                let w = size.width / CGFloat(valores.count)
                var caminho = Path()
                for (i, v) in valores.enumerated() {
                    let h = max(0.5, CGFloat(min(1, max(0, v))) * size.height)
                    caminho.addRect(CGRect(x: CGFloat(i) * w, y: size.height - h, width: max(0.75, w), height: h))
                }
                ctx.fill(caminho, with: .color(.accentColor.opacity(0.7)))
            }
            .frame(height: 18)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 3))
        }
    }
}

private extension PapelDoLoop {
    var rotuloNoSet: String {
        switch self {
        case .percussao: "Percussão"
        case .bateria: "Bateria"
        case .baixo: "Baixo"
        case .harmonico: "Harmônico"
        case .textura: "Textura"
        }
    }
}

/// Um achado do auditor, do plano ou do áudio do render, com o que fazer.
private struct AchadoView: View {
    let issue: AuditIssue

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Estado(tipo: issue.severity == .critical ? .erro : .atencao, texto: issue.message)
            Text(issue.suggestion).font(Tema.legenda).foregroundStyle(.secondary)
                .padding(.leading, 18)
        }
        .selectionDisabled()
    }
}
