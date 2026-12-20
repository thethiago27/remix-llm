import RemixCore
import SwiftUI

struct CreateMixSheet: View {
    @Environment(AutoMixStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var energyArc: EnergyArc = .warmupPeakCooldown
    @State private var mixMode: MixMode = .club
    @State private var creativity: CreativityLevel = .club
    @State private var useStems = false
    @State private var allowLoops = true
    @State private var allowCuts = true
    @State private var allowMashups = true
    @State private var ddspSteps: Double = 120

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            Text("Opções do Planejador v2").font(Tema.titulo)
            Form {
                Picker("Arco de energia", selection: $energyArc) {
                    ForEach(EnergyArc.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Modo", selection: $mixMode) {
                    ForEach(MixMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Criatividade", selection: $creativity) {
                    ForEach(CreativityLevel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Usar stems (quando disponíveis)", isOn: $useStems)
                Toggle("Permitir loops", isOn: $allowLoops)
                Toggle("Permitir cortes internos", isOn: $allowCuts)
                Toggle("Permitir mashups vocais", isOn: $allowMashups)
                Slider(value: $ddspSteps, in: 0...240, step: 20) {
                    Text("Passos DDSP: \(Int(ddspSteps))")
                }
            }
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                Button("Montar Set v2") {
                    let opts = PlanOptions(
                        energyArc: energyArc, mixMode: mixMode, creativity: creativity,
                        useStems: useStems, allowLoops: allowLoops, allowCuts: allowCuts,
                        allowMashups: allowMashups, ddspSteps: Int(ddspSteps)
                    )
                    store.planejarSet(options: opts)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(Tema.margem)
        .frame(width: 440)
    }
}

struct AutoMixReviewSheet: View {
    @Environment(AutoMixStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var direction = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            Text("Revisor & Compositor IA").font(Tema.titulo)
            HStack {
                TextField("Direção opcional do Compositor (ex.: energia crescente com filter_sweep)", text: $direction)
                Button("Revisar") { store.revisarComIA() }
                    .disabled(store.isBusy)
                Button("Compor") { store.revisarComIA(direcao: direction) }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isBusy || direction.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if let pending = store.pendingReview {
                Cartao(titulo: "Proposta Pendente (\(pending.provider))") {
                    HStack {
                        BadgePill(text: String(format: "Antes %.1f", pending.auditBefore.score), color: .secondary)
                        Image(systemName: "arrow.right")
                        BadgePill(text: String(format: "Depois %.1f", pending.auditAfter.score), color: pending.scoreDelta >= 0 ? .green : .orange)
                        BadgePill(text: String(format: "%+.1f", pending.scoreDelta), color: pending.scoreDelta >= 0 ? .green : .red)
                    }
                    ScrollView {
                        Text(store.pendingMarkdown)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 200)
                    HStack {
                        Spacer()
                        Button("Descartar", role: .destructive) { store.descartarRevisaoPendente() }
                        Button("Aplicar Proposta") {
                            Task { await store.aplicarRevisaoPendente(); dismiss() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else if store.isBusy {
                HStack { ProgressView(); Text(store.statusText).foregroundStyle(.secondary) }
            }

            if !store.reviewHistory.isEmpty {
                Cartao(titulo: "Histórico") {
                    ForEach(store.reviewHistory.prefix(5)) { h in
                        HStack {
                            BadgePill(text: h.accepted ? "Aceita" : "Descartada", color: h.accepted ? .green : .secondary)
                            Text(h.summary).font(.caption).lineLimit(1)
                            Spacer()
                            Text(String(format: "%.0f→%.0f", h.scoreBefore, h.scoreAfter)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("Fechar") { dismiss() }
            }
        }
        .padding(Tema.margem)
        .frame(width: 620)
    }
}

struct EnviarRemixParaSetSheet: View {
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(\.dismiss) private var dismiss

    let remixWAV: URL
    let titulo: String
    let bpm: Double?
    let key: String?
    var onEnviado: ((UUID) -> Void)? = nil

    @State private var selectedSetID: UUID?
    @State private var novoNome = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            Text("Enviar remix para um Set…").font(Tema.titulo)
            Text("Arquivo: \(remixWAV.lastPathComponent)").font(.caption).foregroundStyle(.secondary)

            if !autoMix.sets.isEmpty {
                Picker("Set existente", selection: $selectedSetID) {
                    Text("Criar novo set…").tag(UUID?.none)
                    ForEach(autoMix.sets) { set in
                        Text("\(set.nome) (\(set.library.count) faixas)").tag(UUID?.some(set.id))
                    }
                }
            }

            if selectedSetID == nil {
                TextField("Nome do novo set", text: $novoNome)
            }

            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                Button("Enviar") {
                    Task {
                        var targetID = selectedSetID
                        if targetID == nil {
                            let nome = novoNome.trimmingCharacters(in: .whitespacesAndNewlines)
                            await autoMix.novoSet(nome: nome.isEmpty ? "Set com \(titulo)" : nome)
                            targetID = autoMix.setAtivo?.id
                        }
                        if let id = targetID {
                            await autoMix.importarRemixNoSet(remixWAV: remixWAV, titulo: titulo, bpm: bpm, key: key, setID: id)
                            onEnviado?(id)
                        }
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(Tema.margem)
        .frame(width: 440)
        .task {
            await autoMix.recarregarSets()
            selectedSetID = autoMix.sets.first?.id
        }
    }
}
