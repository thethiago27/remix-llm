import AppKit
import RemixCore
import SwiftUI

/// O inspetor técnico à direita (⌥⌘I): o que serve para depurar e conferir, fora do caminho do DJ. Abas por contexto.
struct InspetorView: View {
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        switch navegacao.contexto {
        case .remix where navegacao.noEditor:
            if let editor = navegacao.editor { InspetorDoEditor(editor: editor) }
        case .remix: InspetorDoRemix()
        case .set: InspetorDoSet()
        case .nenhum:
            ContentUnavailableView("Nada selecionado", systemImage: "sidebar.right",
                                   description: Text("Abra um remix ou um set para ver o plano, a qualidade e o motor."))
        }
    }
}

/// A moldura comum: o seletor de abas em cima e o conteúdo embaixo, rolando quando a aba não traz a própria rolagem.
private struct MolduraDoInspetor<Conteudo: View>: View {
    let abas: [AbaDoInspetor]
    @Binding var aba: AbaDoInspetor
    var rola = true
    /// Sem margem em volta: a aba traz a própria (um `Form`, a conversa do chat).
    var cheia = false
    @ViewBuilder var conteudo: () -> Conteudo

    var body: some View {
        VStack(spacing: 0) {
            Picker("Aba do inspetor", selection: $aba) {
                ForEach(abas) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, Tema.espaco)
            .padding(.vertical, Tema.espacoPequeno)
            Divider()
            if cheia {
                // com o mínimo em zero, a aba nunca pede mais altura do que tem: um texto medido na coluna estreita esticava a janela inteira
                conteudo().frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            } else if rola {
                ScrollView {
                    VStack(alignment: .leading, spacing: Tema.grande) { conteudo() }
                        .padding(Tema.medio)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: Tema.espaco) { conteudo() }
                    .padding(Tema.medio)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

// MARK: - Remix

private struct InspetorDoRemix: View {
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        @Bindable var navegacao = navegacao
        MolduraDoInspetor(abas: AbaDoInspetor.doRemix, aba: $navegacao.abaDoInspetorRemix,
                          rola: navegacao.abaDoInspetorRemix != .plano && navegacao.abaDoInspetorRemix != .registro) {
            switch navegacao.abaDoInspetorRemix {
            case .plano:
                EditorDoPlanoView()
            case .qualidade:
                QualidadeDoRemix()
            case .registro:
                RegistroDoJob()
            default:
                EmptyView()
            }
        }
    }
}

/// O inspetor do modo Editor: o chat, os campos da seção escolhida e do plano, e as abas técnicas do remix.
private struct InspetorDoEditor: View {
    @Environment(NavegacaoDoEstudio.self) private var navegacao
    let editor: EditorDoRemix

    var body: some View {
        @Bindable var navegacao = navegacao
        let aba = navegacao.abaDoInspetorEditor
        MolduraDoInspetor(abas: AbaDoInspetor.doEditor, aba: $navegacao.abaDoInspetorEditor, rola: aba != .registro,
                          cheia: aba == .chat || aba == .secao || aba == .plano) {
            switch aba {
            case .chat: ChatDoEditorView(editor: editor)
            case .secao: SecaoDoEditorView(editor: editor)
            case .plano: PlanoDoEditorView(editor: editor)
            case .qualidade: QualidadeDoRemix()
            case .registro: RegistroDoJob()
            default: EmptyView()
            }
        }
    }
}

/// A crítica, o diagnóstico e o verificador do render aberto.
private struct QualidadeDoRemix: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        if estudio.relatorio == nil && estudio.diagnostico == nil && estudio.sessoesV2.isEmpty {
            Vazio(texto: "A crítica, o diagnóstico e o verificador aparecem depois do primeiro render.")
        }
        CriticaView()
        DiagnosticoView()
    }
}

/// O registro do job do remix: a etapa e as linhas do log, com Copiar.
struct RegistroDoJob: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        if let job = estudio.job {
            HStack {
                Text(job.etapa.isEmpty ? AtividadeDoEstudio.rotulo(job.estado) : job.etapa).font(Tema.secao).lineLimit(1)
                Spacer()
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(job.logs.joined(separator: "\n"), forType: .string)
                }
                .controlSize(.small)
            }
            Text("\(Int((job.progresso * 100).rounded()))% · \(AtividadeDoEstudio.rotulo(job.estado))").font(Tema.numeroPequeno).foregroundStyle(.secondary)
            ScrollViewReader { rolagem in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(job.logs.enumerated()), id: \.offset) { i, linha in
                            Text(linha).font(Tema.codigo).textSelection(.enabled).id(i)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Tema.espacoPequeno)
                }
                .background(.background, in: RoundedRectangle(cornerRadius: Tema.raio))
                .overlay(RoundedRectangle(cornerRadius: Tema.raio).strokeBorder(.separator))
                .onChange(of: job.logs.count) { _, n in rolagem.scrollTo(n - 1, anchor: .bottom) }
            }
        } else {
            Vazio(texto: "Nenhum job rodou neste projeto desde que o app abriu.")
        }
    }
}

// MARK: - Set

private struct InspetorDoSet: View {
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        @Bindable var navegacao = navegacao
        MolduraDoInspetor(abas: AbaDoInspetor.doSet, aba: $navegacao.abaDoInspetorSet, rola: navegacao.abaDoInspetorSet != .roteiro) {
            switch navegacao.abaDoInspetorSet {
            case .revisor: RevisorDoSetView()
            case .master: MasterDoSetView()
            case .roteiro: RoteiroDoSetView()
            default: EmptyView()
            }
        }
    }
}

/// Inspetor ▸ Revisor: pedir uma revisão ou uma composição ao provedor do set, conferir a proposta pendente e aplicar ou descartar.
struct RevisorDoSetView: View {
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(EstudioStore.self) private var estudio
    @State private var direcao = ""

    var body: some View {
        let parado = autoMix.isBusy || estudio.ocupado || autoMix.setAtivo?.plan == nil
        SecaoDaArea("Pedir ao \(autoMix.planejador.rotulo)") {
            TextField("Direção para o compositor", text: $direcao, prompt: Text("Ex.: energia crescente com filter_sweep"), axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Revisar o set") { autoMix.revisarComIA() }
                    .disabled(parado)
                    .help("O revisor procura problemas no set e propõe correções")
                Spacer()
                Button("Compor") { autoMix.revisarComIA(direcao: direcao) }
                    .buttonStyle(.borderedProminent)
                    .disabled(parado || direcao.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("O compositor refaz o set seguindo a direção")
            }
            if autoMix.setAtivo?.plan == nil { Ajuda("Monte o set primeiro (⌘R).") }
        }
        if let pendente = autoMix.pendingReview {
            SecaoDaArea("Proposta de \(pendente.provider)") {
                HStack(spacing: Tema.grande) {
                    Metrica(rotulo: "Antes", valor: String(format: "%.1f", pendente.auditBefore.score))
                    Metrica(rotulo: "Depois", valor: String(format: "%.1f", pendente.auditAfter.score))
                    Metrica(rotulo: "Diferença", valor: String(format: "%+.1f", pendente.scoreDelta))
                        .foregroundStyle(pendente.scoreDelta >= 0 ? Tema.ok : Tema.erro)
                }
                Text(autoMix.pendingMarkdown)
                    .font(Tema.codigo).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Tema.espacoPequeno)
                    .background(.background, in: RoundedRectangle(cornerRadius: Tema.raio))
                    .overlay(RoundedRectangle(cornerRadius: Tema.raio).strokeBorder(.separator))
                HStack {
                    Button("Descartar", role: .destructive) { autoMix.descartarRevisaoPendente() }
                    Spacer()
                    Button("Aplicar") { Task { await autoMix.aplicarRevisaoPendente() } }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        if !autoMix.reviewHistory.isEmpty {
            SecaoDaArea("Histórico") {
                ForEach(autoMix.reviewHistory.reversed()) { entrada in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Estado(tipo: entrada.accepted ? .ok : .neutro, texto: entrada.accepted ? "Aplicada" : "Descartada")
                            Spacer()
                            Text(String(format: "%.1f → %.1f", entrada.scoreBefore, entrada.scoreAfter)).font(Tema.numeroPequeno)
                        }
                        Text(entrada.summary).font(Tema.legenda).foregroundStyle(.secondary).lineLimit(3)
                        Text("\(entrada.provider) · \(entrada.timestamp.formatted(date: .abbreviated, time: .shortened))")
                            .font(Tema.legenda).foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }
}

/// Inspetor ▸ Master: loudness, true peak e taxa do último render do set, a forma de onda por bandas e a tracklist.
struct MasterDoSetView: View {
    @Environment(AutoMixStore.self) private var autoMix

    var body: some View {
        if let set = autoMix.setAtivo, let lufs = set.lastRenderLUFS, let tp = set.lastRenderTruePeakDB {
            SecaoDaArea("Último render") {
                HStack(spacing: Tema.grande) {
                    Metrica(rotulo: "LUFS", valor: String(format: "%.1f", lufs), destaque: true)
                    Metrica(rotulo: "True peak", valor: String(format: "%.2f dBTP", tp), destaque: true)
                        .foregroundStyle(tp <= -0.8 ? Color.primary : Tema.atencao)
                    Metrica(rotulo: "Taxa", valor: "\(set.plan?.master.sampleRate ?? 44100) Hz")
                }
                OndaPorBandas(waveform: autoMix.lastWaveformRGB)
                    .frame(height: 72)
                Ajuda("Graves em vermelho, médios em verde, agudos em azul.")
            }
        } else {
            Vazio(texto: "Renderize o set (⇧⌘R) para ver a loudness, o true peak e a forma de onda do master.")
        }
        if let texto = autoMix.setAtivo?.textoDaTracklist {
            SecaoDaArea("Tracklist") {
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(texto, forType: .string)
                }
                .controlSize(.small)
            } conteudo: {
                Text(texto).font(Tema.codigo).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Inspetor ▸ Roteiro: o `MixPlan` em JSON, para ler, copiar ou editar à mão e aplicar (vale como uma edição, com desfazer).
struct RoteiroDoSetView: View {
    @Environment(AutoMixStore.self) private var autoMix

    var body: some View {
        TextEditor(text: Binding(get: { autoMix.roteiroJSON }, set: { autoMix.roteiroJSON = $0 }))
            .font(Tema.codigo)
            .scrollContentBackground(.hidden)
            .padding(Tema.micro)
            .background(.background, in: RoundedRectangle(cornerRadius: Tema.raio))
            .overlay(RoundedRectangle(cornerRadius: Tema.raio).strokeBorder(.separator))
            .overlay {
                if autoMix.roteiroJSON.isEmpty {
                    Text("O roteiro aparece depois de montar o set.").font(Tema.legenda).foregroundStyle(.secondary)
                }
            }
        HStack {
            Button("Copiar") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(autoMix.roteiroJSON, forType: .string)
                autoMix.statusText = "Roteiro copiado."
            }
            .disabled(autoMix.roteiroJSON.isEmpty)
            Spacer()
            Button("Aplicar o roteiro") { Task { await autoMix.aplicarRoteiro(autoMix.roteiroJSON) } }
                .buttonStyle(.borderedProminent)
                .disabled(autoMix.roteiroJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

private struct Vazio: View {
    let texto: String

    var body: some View {
        Text(texto).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A forma de onda do master por bandas (graves, médios e agudos misturados em cor), como nos softwares de DJ.
struct OndaPorBandas: View {
    let waveform: WaveformRGB?

    var body: some View {
        Canvas { ctx, size in
            guard let wf = waveform, !wf.amp.isEmpty else { return }
            let mid = size.height / 2
            let w = size.width / CGFloat(wf.amp.count)
            for i in wf.amp.indices {
                let a = CGFloat(min(1.0, max(0.0, wf.amp[i])))
                let low = i < wf.low.count ? Double(wf.low[i]) : 0.3
                let midB = i < wf.mid.count ? Double(wf.mid[i]) : 0.3
                let high = i < wf.high.count ? Double(wf.high[i]) : 0.3
                let sum = max(1e-5, low + midB + high)
                let col = Color(red: min(1, 0.25 + 0.75 * low / sum), green: min(1, 0.2 + 0.8 * midB / sum), blue: min(1, 0.25 + 0.75 * high / sum))
                let h = max(0.75, a * mid)
                ctx.fill(Path(CGRect(x: CGFloat(i) * w, y: mid - h, width: max(0.75, w - 0.4), height: h * 2)), with: .color(col.opacity(0.9)))
            }
        }
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Tema.raio))
    }
}
