import RemixCore
import SwiftUI

/// A folha de criação do set: quem monta (como o Planejador da Direção do remix), a Direção e as opções das regras. Tudo fica guardado no set.
struct CreateMixSheet: View {
    @Environment(AutoMixStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: Tema.espaco) {
            Text("Montar Set").font(Tema.titulo)
            Form {
                Section("Planejador") {
                    PlanejadorDoSetView()
                    TextField("Direção (ex.: começar calmo e terminar no pico)", text: $store.direcao, axis: .vertical)
                        .lineLimit(2...4)
                }
                Section("Regras do set base") {
                    Picker("Arco de energia", selection: $store.opcoesDoSet.energyArc) {
                        ForEach(EnergyArc.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Modo", selection: $store.opcoesDoSet.mixMode) {
                        ForEach(MixMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Criatividade", selection: $store.opcoesDoSet.creativity) {
                        ForEach(CreativityLevel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Usar stems (quando disponíveis)", isOn: $store.opcoesDoSet.useStems)
                    Toggle("Permitir loops", isOn: $store.opcoesDoSet.allowLoops)
                    Toggle("Permitir cortes internos", isOn: $store.opcoesDoSet.allowCuts)
                    Toggle("Permitir mashups vocais", isOn: $store.opcoesDoSet.allowMashups)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Fechar", role: .cancel) { dismiss() }
                Button("Montar Set") {
                    store.planejarSet()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isBusy || store.analyses.isEmpty)
            }
        }
        .padding(Tema.margem)
        .frame(width: 520)
    }
}

/// O seletor de quem monta o set: Automático, Gemini v2 (com modelo e raciocínio), Meta e Claude Code (com o modelo dos Ajustes).
struct PlanejadorDoSetView: View {
    @Environment(AutoMixStore.self) private var store
    @Environment(ChavesDosProvedores.self) private var chaves
    @State private var temChave = true
    @State private var temChaveMeta = true
    @State private var outroModelo = ""

    var body: some View {
        @Bindable var store = store
        let ajustes = store.estudio.ajustesDaQualidade
        Picker("Planejador", selection: $store.planejador) {
            ForEach(PlanejadorDoSet.allCases, id: \.self) { Text($0.rotulo).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden()
        .task(id: store.planejador) {
            // o Keychain só é lido quando o usuário escolhe o provedor correspondente
            if store.planejador == .geminiV2 { temChave = chaves.gemini.temChave() }
            if store.planejador == .meta { temChaveMeta = chaves.meta.temChave() }
            // o `claude` só é consultado (versão e login, sem gastar a cota) quando o usuário escolhe o Claude
            if store.planejador == .claudeCode, store.estudio.situacaoDoClaude == nil { await store.estudio.verificarOClaude() }
        }
        Group {
            switch store.planejador {
            case .automatico:
                Text("Usa o Gemini v2 quando há chave em Ajustes ▸ Gemini, senão a Meta quando há chave dela; sem nenhuma, fica o set das regras.")
            case .geminiV2:
                Text("Gemini v2: parte do set das regras e refaz ordem, transições, cues, efeitos e loops com as ferramentas de DJ, dentro do "
                     + "orçamento de Ajustes ▸ Qualidade.")
            case .meta:
                Text("Meta Model API (stateless): \(CatalogoMeta.buscar(ajustes.modeloMeta)?.nome ?? ajustes.modeloMeta) "
                     + "(\(ajustes.esforcoMeta?.rawValue ?? "padrão")). Troque em Ajustes ▸ Meta.")
            case .claudeCode:
                Text("Claude pelo seu Claude Code (assinatura), sem áudio. Modelo \(ajustes.modeloClaude.rotulo), esforço "
                     + "\(ajustes.esforcoClaude?.rawValue ?? "padrão do modelo"); troque em Ajustes ▸ Qualidade ▸ Claude Code.")
            }
        }
        .font(Tema.legenda).foregroundStyle(.secondary)
        if store.planejador == .geminiV2 {
            if !temChave { Label(ErroGemini.mensagemSemChave, systemImage: "key.slash").font(Tema.legenda).foregroundStyle(.orange) }
            modelo
            nivel
        }
        if store.planejador == .meta, !temChaveMeta {
            Label(ErroMeta.mensagemSemChave, systemImage: "key.slash").font(Tema.legenda).foregroundStyle(.orange)
        }
        if store.planejador == .claudeCode {
            if let situacao = store.estudio.situacaoDoClaude, !situacao.pronto {
                Label(situacao.avisoDeCobranca ?? situacao.linhaDoLogin, systemImage: "exclamationmark.triangle")
                    .font(Tema.legenda).foregroundStyle(.orange)
            }
            if !ajustes.claudeConfirmado {
                Text(AutoMixStore.avisoDoClaude).font(Tema.legenda)
                Button("Usar o Claude") { store.confirmarAvisoDoClaude() }
            }
        }
    }

    private var modeloEscolhido: ModeloGemini? { CatalogoGemini.buscar(store.modeloGemini ?? CatalogoGemini.idPadrao) }

    @ViewBuilder private var modelo: some View {
        Picker("Modelo", selection: Binding(
            get: { modeloEscolhido == nil ? "outro" : (store.modeloGemini ?? CatalogoGemini.idPadrao) },
            set: { novo in
                store.modeloGemini = novo == "outro" ? (outroModelo.isEmpty ? "gemini-" : outroModelo) : novo
                if let m = CatalogoGemini.buscar(novo), let n = store.nivelGemini, !m.aceita(n) { store.nivelGemini = nil }
            })) {
            ForEach(CatalogoGemini.modelos) { Text($0.nome).tag($0.id) }
            Text("Outro ID gemini-…").tag("outro")
        }
        if modeloEscolhido == nil {
            TextField("ID do modelo (gemini-…)", text: Binding(get: { store.modeloGemini ?? "" },
                                                            set: { outroModelo = $0; store.modeloGemini = $0 }))
        } else if let descricao = modeloEscolhido?.descricao {
            Text(descricao).font(Tema.legenda).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var nivel: some View {
        @Bindable var store = store
        Picker("Raciocínio", selection: $store.nivelGemini) {
            Text("Padrão do modelo").tag(NivelDeRaciocinio?.none)
            ForEach(modeloEscolhido?.niveisOferecidos ?? NivelDeRaciocinio.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }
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
