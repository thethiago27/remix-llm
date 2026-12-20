import RemixCore
import SwiftUI

struct AutoMixMixView: View {
    @Environment(AutoMixStore.self) private var store
    @State private var showReviewSheet = false
    @State private var showCreateSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            HStack {
                Text("Mix & Transições (v2)").font(Tema.titulo)
                Spacer()
                if let audit = store.audit {
                    BadgePill(
                        text: String(format: "Auditor %.0f/100 · %d issues", audit.score, audit.issues.count),
                        color: audit.score >= 85 ? .green : (audit.score >= 65 ? .orange : .red)
                    )
                }
                Button { Task { await store.undo() } } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!store.undoStack.canUndo)
                    .help("Desfazer")
                Button { Task { await store.redo() } } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!store.undoStack.canRedo)
                    .help("Refazer")
                Button("Opções…") { showCreateSheet = true }
                Button("Revisor IA") { store.revisarComIA(); showReviewSheet = true }
                    .disabled(store.isBusy || store.setAtivo?.plan == nil)
                Button("Renderizar Set") { store.renderizarSet() }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isBusy || store.setAtivo?.plan == nil)
            }

            if let pending = store.pendingReview {
                HStack {
                    Image(systemName: "sparkles").foregroundStyle(.purple)
                    Text("Revisão IA pendente (\(String(format: "%+.1f", pending.scoreDelta)) pts): \(pending.summary)").lineLimit(1)
                    Spacer()
                    Button("Conferir") { showReviewSheet = true }
                    Button("Aplicar") { Task { await store.aplicarRevisaoPendente() } }.buttonStyle(.borderedProminent)
                    Button("Descartar", role: .destructive) { store.descartarRevisaoPendente() }
                }
                .padding(10)
                .background(Color.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: Tema.raio))
            }

            if let plan = store.setAtivo?.plan {
                HSplitView {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Tema.espaco) {
                            Cartao(titulo: "Faixas do Set (\(plan.tracks.count))") {
                                ForEach(Array(plan.tracks.enumerated()), id: \.offset) { idx, tk in
                                    Button {
                                        store.selectedTrackIndex = idx
                                    } label: {
                                        HStack {
                                            Text("\(idx + 1). \(tk.id)").font(.body.weight(.medium))
                                            Spacer()
                                            BadgePill(text: String(format: "%.1f BPM", tk.bpm), color: .blue)
                                            BadgePill(text: tk.key, color: .purple)
                                            Text("Cues \(tk.cueIn)–\(tk.cueOut)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                        .padding(6)
                                        .background(store.selectedTrackIndex == idx ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Cartao(titulo: "Transições (\(plan.transitions.count))") {
                                ForEach(Array(plan.transitions.enumerated()), id: \.offset) { idx, tr in
                                    Button {
                                        store.selectedTransitionIndex = idx
                                    } label: {
                                        HStack {
                                            Text("#\(idx + 1) \(tr.fromID) → \(tr.toID)").font(.body.weight(.medium))
                                            Spacer()
                                            BadgePill(text: tr.style.rawValue, color: .cyan)
                                            Text("\(tr.beats) batidas").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                        .padding(6)
                                        .background(store.selectedTransitionIndex == idx ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            if let audit = store.audit, !audit.issues.isEmpty {
                                Cartao(titulo: "Achados do Auditor") {
                                    ForEach(audit.issues) { issue in
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: issue.severity == .critical ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                                .foregroundStyle(issue.severity == .critical ? .red : .orange)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text("[\(issue.code)] \(issue.message)").font(.caption.weight(.medium))
                                                Text(issue.suggestion).font(.caption2).foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(Tema.margem)
                    }
                    .frame(minWidth: 340)

                    ScrollView {
                        VStack(alignment: .leading, spacing: Tema.espaco) {
                            if store.selectedTransitionIndex < plan.transitions.count {
                                TransitionDetailView(plan: plan, index: store.selectedTransitionIndex)
                                AbTestPanelView(plan: plan, index: store.selectedTransitionIndex)
                            }
                            if store.selectedTrackIndex < plan.tracks.count {
                                TrackDetailView(plan: plan, index: store.selectedTrackIndex)
                            }
                        }
                        .padding(Tema.margem)
                    }
                    .frame(minWidth: 380)
                }
            } else {
                ContentUnavailableView {
                    Label("Nenhum plano montado", systemImage: "slider.horizontal.3")
                } description: {
                    Text("Importe e analise suas faixas na aba Biblioteca e clique em Montar Set v2.")
                } actions: {
                    Button("Ir para Biblioteca") { store.activeTab = .library }
                }
            }
        }
        .padding(Tema.margem)
        .sheet(isPresented: $showReviewSheet) { AutoMixReviewSheet() }
        .sheet(isPresented: $showCreateSheet) { CreateMixSheet() }
    }
}

struct TransitionDetailView: View {
    @Environment(AutoMixStore.self) private var store
    let plan: MixPlan
    let index: Int

    var body: some View {
        let tr = plan.transitions[index]
        Cartao(titulo: "Transição #\(index + 1): \(tr.fromID) → \(tr.toID)") {
            HStack {
                Picker("Estilo", selection: Binding(
                    get: { tr.style },
                    set: { newStyle in
                        Task {
                            if let updated = try? MixPlanEditor.editTransition(plan, index: index, request: DressRequest(style: newStyle), analyses: store.analyses) {
                                await store.atualizarPlano(updated, aprenderEdicao: true)
                            }
                        }
                    }
                )) {
                    ForEach(TransitionStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Duração", selection: Binding(
                    get: { tr.beats },
                    set: { newBeats in
                        Task {
                            if let updated = try? MixPlanEditor.editTransition(plan, index: index, request: DressRequest(beats: newBeats), analyses: store.analyses) {
                                await store.atualizarPlano(updated)
                            }
                        }
                    }
                )) {
                    ForEach([4, 8, 16, 32, 64], id: \.self) { Text("\($0) batidas").tag($0) }
                }
            }

            if let curves = tr.curves {
                CurveEditorView(curves: curves)
                    .frame(height: 120)
            }
        }
    }
}

struct CurveEditorView: View {
    let curves: AutomationCurves

    var body: some View {
        Canvas { ctx, size in
            func draw(_ vals: [Double], color: Color) {
                guard vals.count > 1 else { return }
                var path = Path()
                for (i, v) in vals.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(vals.count - 1)
                    let y = size.height * (1.0 - CGFloat(min(1.2, max(0.0, v)) / 1.2))
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(path, with: .color(color), lineWidth: 2)
            }
            draw(curves.gainA, color: .cyan)
            draw(curves.gainB, color: .orange)
            draw(curves.eqALow, color: .blue.opacity(0.65))
            draw(curves.eqBLow, color: .red.opacity(0.65))
        }
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                BadgePill(text: "A", color: .cyan)
                BadgePill(text: "B", color: .orange)
                BadgePill(text: "Low A/B", color: .blue)
            }.padding(6)
        }
    }
}

struct AbTestPanelView: View {
    @Environment(AutoMixStore.self) private var store
    let plan: MixPlan
    let index: Int
    @State private var challenger: TransitionStyle = .filterSweep

    var body: some View {
        let current = plan.transitions[index].style
        let stats = store.styleLearner.currentStats()
        Cartao(titulo: "Preferência A/B (StyleLearner Bradley-Terry)") {
            HStack {
                Text("Treino: \(stats.votes) votos · \(stats.edits) edições · \(stats.reviews) revisões")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Picker("Desafiante", selection: $challenger) {
                    ForEach(TransitionStyle.allCases.filter { $0 != current }, id: \.self) {
                        Text($0.rawValue).tag($0)
                    }
                }
                .frame(maxWidth: 180)
            }
            HStack {
                Button("Prefiro \(current.rawValue)") {
                    store.registrarVotoAB(vencedor: current, perdedor: challenger, transitionIndex: index)
                }
                Button("Prefiro \(challenger.rawValue)") {
                    store.registrarVotoAB(vencedor: challenger, perdedor: current, transitionIndex: index)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

struct TrackDetailView: View {
    @Environment(AutoMixStore.self) private var store
    let plan: MixPlan
    let index: Int

    var body: some View {
        let tk = plan.tracks[index]
        Cartao(titulo: "Faixa: \(tk.id) (\(URL(fileURLWithPath: tk.file).lastPathComponent))") {
            HStack {
                BadgePill(text: String(format: "%.1f BPM", tk.bpm), color: .blue)
                BadgePill(text: "Tom \(tk.key)", color: .purple)
                BadgePill(text: String(format: "Pitch %+d st", tk.pitchShiftSemitones), color: .orange)
                Spacer()
                Stepper("Pitch", value: Binding(
                    get: { tk.pitchShiftSemitones },
                    set: { newPitch in
                        Task {
                            if let updated = try? MixPlanEditor.editTrack(plan, index: index, pitchShiftSemitones: newPitch) {
                                await store.atualizarPlano(updated)
                            }
                        }
                    }
                ), in: -2...2).labelsHidden()
            }
            if let ana = store.analyses[tk.id] ?? store.analyses[tk.file] {
                InstrumentLanesView(analysis: ana)
            }
        }
    }
}
