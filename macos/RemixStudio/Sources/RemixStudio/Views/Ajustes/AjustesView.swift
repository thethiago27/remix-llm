import AppKit
import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Ajustes: Gemini (chave no Keychain, modelo e raciocínio padrão), Separação (pesos do htdemucs e threads), Modelos (os opcionais em
/// CoreML e BNNS: HTDemucs, Mel-Band RoFormer, DrumSep, Beat This!, SwiftF0 e saturação neural), Armazenamento
/// (pastas, caches e importação do Python) e Qualidade (o motor de perfil único, o store, o orçamento do v2 e o áudio experimental).
struct AjustesView: View {
    var body: some View {
        TabView {
            AjustesGeminiView().tabItem { Label("Gemini", systemImage: "sparkles") }
            AjustesMetaView().tabItem { Label("Meta", systemImage: "wand.and.stars") }
            AjustesSeparacaoView().tabItem { Label("Separação", systemImage: "waveform.path") }
            AjustesModelosView().tabItem { Label("Modelos", systemImage: "cpu") }
            AjustesArmazenamentoView().tabItem { Label("Armazenamento", systemImage: "internaldrive") }
            AjustesQualidadeView().tabItem { Label("Qualidade", systemImage: "slider.horizontal.3") }
        }
        .frame(width: 600, height: 480)
    }
}

/// Ajustes ▸ Qualidade (tarefas 33.2, 40.6 e 45.7; a seção Claude Code lê o `claude` sem gastar a cota). O motor tem um perfil só desde a R9 (decisão do usuário em 01/12/2026): as flags ficam na Saída de
/// cada projeto. Aqui ficam o transporte e o `store` do Gemini (o prazo de retenção explicado antes de ligar), as interações guardadas para
/// apagar, o orçamento do v2 e o áudio experimental, desligado por padrão e ligado só depois do aviso de privacidade. As regras estão em
/// `AjustesDaQualidade` (com teste); a tela não foi conferida por clique.
struct AjustesQualidadeView: View {
    @Environment(EstudioStore.self) private var estudio
    @State private var confirmandoStore = false
    @State private var confirmandoAudio = false
    @State private var paraApagar: [String] = []
    @State private var outroId = ""
    @State private var apagando = false
    @State private var aviso: String?

    var body: some View {
        @Bindable var estudio = estudio
        let orcamento = estudio.ajustesDaQualidade.orcamentoV2
        Form {
            Section("Motor") {
                Text("O motor tem um perfil só. As correções são as flags, ligadas na Saída de cada projeto; sem flags, o render é a linha de base do A/B.")
                    .font(Tema.legenda).foregroundStyle(.secondary)
            }
            Section("Gemini") {
                LabeledContent("Transporte", value: transporte)
                Toggle("Guardar as interações no servidor (store)", isOn: Binding(
                    get: { estudio.ajustesDaQualidade.guardarNoServidor },
                    set: { ligar in
                        if ligar { confirmandoStore = true } else { estudio.ajustesDaQualidade.guardarNoServidor = false }
                    }))
                Text(AjustesDaQualidade.retencao).font(Tema.legenda).foregroundStyle(.secondary)
            }
            Section("Interações guardadas no servidor") {
                if estudio.ajustesDaQualidade.interacoesGuardadas.isEmpty {
                    Text("Nenhuma anotada. Os jobs do v2 com o store ligado anotam aqui os ids das interações.").font(Tema.legenda).foregroundStyle(.secondary)
                }
                ForEach(estudio.ajustesDaQualidade.interacoesGuardadas, id: \.self) { id in
                    HStack {
                        Text(id).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Spacer()
                        Button("Apagar…") { paraApagar = [id] }.disabled(apagando)
                    }
                }
                HStack {
                    TextField("Outro id (do log de um job)", text: $outroId)
                    Button("Apagar…") { paraApagar = [outroId.trimmingCharacters(in: .whitespacesAndNewlines)] }
                        .disabled(outroId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || apagando)
                }
                if estudio.ajustesDaQualidade.interacoesGuardadas.count > 1 {
                    Button("Apagar todas…", role: .destructive) { paraApagar = estudio.ajustesDaQualidade.interacoesGuardadas }.disabled(apagando)
                }
                if apagando { ProgressView().controlSize(.small) }
                if let aviso { Text(aviso).font(Tema.legenda).foregroundStyle(.secondary) }
            }
            Section("Claude Code") {
                LabeledContent("Caminho do claude", value: estudio.situacaoDoClaude?.caminho ?? "não encontrado")
                TextField("Caminho do claude (vazio detecta)", text: $estudio.ajustesDaQualidade.caminhoDoClaude)
                LabeledContent("Versão", value: estudio.situacaoDoClaude?.versao ?? "—")
                Text(estudio.situacaoDoClaude?.linhaDoLogin ?? "Ainda não verificado.").font(Tema.legenda).foregroundStyle(.secondary)
                if let aviso = estudio.situacaoDoClaude?.avisoDeCobranca {
                    Label(aviso, systemImage: "exclamationmark.triangle").font(Tema.legenda).foregroundStyle(.orange)
                }
                if let procurados = estudio.situacaoDoClaude?.procurados, !procurados.isEmpty {
                    Text("Procurado em: " + procurados.joined(separator: ", ")).font(Tema.legenda).foregroundStyle(.secondary)
                }
                Picker("Modelo", selection: $estudio.ajustesDaQualidade.modeloClaude) {
                    ForEach(ModeloDoClaudeCode.allCases, id: \.self) { Text($0.rotulo).tag($0) }
                }
                Picker("Esforço", selection: $estudio.ajustesDaQualidade.esforcoClaude) {
                    Text("Padrão do modelo").tag(EsforcoDoClaudeCode?.none)
                    ForEach(EsforcoDoClaudeCode.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                HStack {
                    Button("Verificar") { Task { await estudio.verificarOClaude() } }.disabled(estudio.verificandoOClaude)
                    if estudio.verificandoOClaude { ProgressView().controlSize(.small) }
                }
                Text(AjustesDaQualidade.avisoDoClaude).font(Tema.legenda).foregroundStyle(.secondary)
            }
            Section("Orçamento do planejador v2, por sessão") {
                Stepper("Chamadas do modelo: \(orcamento.chamadasDeModelo)", value: $estudio.ajustesDaQualidade.orcamentoV2.chamadasDeModelo, in: 1...64)
                Stepper("Execuções de ferramenta: \(orcamento.execucoesDeFerramenta)", value: $estudio.ajustesDaQualidade.orcamentoV2.execucoesDeFerramenta,
                        in: 0...160)
                Stepper("Skills carregadas: \(orcamento.skills)", value: $estudio.ajustesDaQualidade.orcamentoV2.skills, in: 0...32)
                Stepper("Prévias: \(orcamento.previas)", value: $estudio.ajustesDaQualidade.orcamentoV2.previas, in: 0...16)
                Stepper("Compassos por prévia: \(orcamento.compassosPorPrevia)", value: $estudio.ajustesDaQualidade.orcamentoV2.compassosPorPrevia,
                        in: 1...OrcamentoV2.compassosPorPreviaMaximo)
                Stepper("Verificações: \(orcamento.verificacoes)", value: $estudio.ajustesDaQualidade.orcamentoV2.verificacoes, in: 0...8)
                Stepper("Trechos de áudio: \(orcamento.trechosDeAudio)", value: $estudio.ajustesDaQualidade.orcamentoV2.trechosDeAudio, in: 0...8)
                Stepper("Segundos por trecho: \(Int(orcamento.segundosPorTrecho))", value: $estudio.ajustesDaQualidade.orcamentoV2.segundosPorTrecho,
                        in: 1...OrcamentoV2.segundosPorTrechoMaximo, step: 1)
                Button("Restaurar o padrão") { estudio.ajustesDaQualidade.orcamentoV2 = .padrao }.disabled(orcamento == .padrao)
            }
            Section("Áudio experimental para o LLM") {
                Toggle("Mandar trechos das prévias ao Gemini (ouvir_previa)", isOn: Binding(
                    get: { estudio.ajustesDaQualidade.audioLigado },
                    set: { ligar in if estudio.ajustesDaQualidade.pedirAudio(ligar) { confirmandoAudio = true } }))
                Text(AjustesDaQualidade.avisoDoAudio).font(Tema.legenda).foregroundStyle(.secondary)
                if estudio.opcoes.planejador == .claudeCode {
                    Label(AjustesDaQualidade.audioNaoSeAplicaAoClaude, systemImage: "ear.trianglebadge.exclamationmark")
                        .font(Tema.legenda).foregroundStyle(.orange)
                } else if estudio.opcoes.planejador == .meta {
                    Label(AjustesDaQualidade.audioNaoSeAplicaAoMeta, systemImage: "ear.trianglebadge.exclamationmark")
                        .font(Tema.legenda).foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .task { if estudio.situacaoDoClaude == nil { await estudio.verificarOClaude() } }
        .confirmationDialog("Ligar o store do Gemini?", isPresented: $confirmandoStore) {
            Button("Ligar o store") { estudio.ajustesDaQualidade.guardarNoServidor = true }
        } message: {
            Text(AjustesDaQualidade.retencao)
        }
        .confirmationDialog("Mandar trechos da música ao Google?", isPresented: $confirmandoAudio) {
            Button("Ligar o áudio experimental") { estudio.ajustesDaQualidade.confirmarAudio() }
        } message: {
            Text(AjustesDaQualidade.avisoDoAudio)
        }
        .confirmationDialog(paraApagar.count == 1 ? "Apagar a interação \(paraApagar[0]) no servidor?" : "Apagar \(paraApagar.count) interações no servidor?",
                            isPresented: Binding(get: { !paraApagar.isEmpty }, set: { if !$0 { paraApagar = [] } })) {
            Button("Apagar", role: .destructive) { apagar(paraApagar) }
        } message: {
            Text("A exclusão no servidor não volta. Os planos e os renders do projeto não mudam.")
        }
    }

    private var transporte: String {
        CatalogoGemini.modelos.allSatisfy { $0.transporte == .interactions }
            ? "Interactions API (v1beta/interactions), em todos os modelos do catálogo"
            : "Interactions API; GenerateContent só nos modelos que não respondem por ela"
    }

    private func apagar(_ ids: [String]) {
        apagando = true
        Task {
            aviso = await estudio.apagarInteracoes(ids)
            apagando = false
            if ids.contains(outroId.trimmingCharacters(in: .whitespacesAndNewlines)) { outroId = "" }
        }
    }
}

enum PadroesDoGemini {
    static let modelo = "gemini.modeloPadrao"
    static let nivel = "gemini.nivelPadrao"
}

struct AjustesGeminiView: View {
    @Environment(EstudioStore.self) private var estudio
    @AppStorage(PadroesDoGemini.modelo) private var modeloPadrao = CatalogoGemini.idPadrao
    @AppStorage(PadroesDoGemini.nivel) private var nivelPadrao = ""
    @State private var temChave: Bool?
    @State private var novaChave = ""
    @State private var aviso: String?
    @State private var testando = false
    @State private var confirmandoRemocao = false

    var body: some View {
        Form {
            Section("Chave do Gemini") {
                LabeledContent("Situação") {
                    switch temChave {
                    case true?: Label("Guardada no Keychain (ou no ambiente)", systemImage: "key.fill").foregroundStyle(.green)
                    case false?: Text(ErroGemini.mensagemSemChave).foregroundStyle(.orange)
                    case nil: Text("—").foregroundStyle(.secondary)
                    }
                }
                SecureField(temChave == true ? "Nova chave (substitui a atual)" : "Chave da API", text: $novaChave)
                HStack {
                    Button(temChave == true ? "Substituir" : "Definir") {
                        aviso = estudio.salvarChaveGemini(novaChave)
                        novaChave = ""
                        atualizar()
                    }
                    .disabled(novaChave.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Remover…", role: .destructive) { confirmandoRemocao = true }.disabled(temChave != true)
                    Button("Importar de .env…") { importarEnv() }
                    Button("Testar") {
                        testando = true
                        Task { aviso = await estudio.testarChaveGemini(); testando = false }
                    }
                    .disabled(temChave != true || testando)
                    if testando { ProgressView().controlSize(.small) }
                }
                if let aviso { Text(aviso).font(Tema.legenda).foregroundStyle(.secondary) }
            }
            Section("Padrões dos projetos novos") {
                Picker("Modelo", selection: $modeloPadrao) {
                    ForEach(CatalogoGemini.modelos) { Text($0.nome).tag($0.id) }
                }
                Picker("Raciocínio", selection: $nivelPadrao) {
                    Text("Padrão do modelo").tag("")
                    ForEach(CatalogoGemini.buscar(modeloPadrao)?.niveisOferecidos ?? [], id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { atualizar() }
        .confirmationDialog("Remover a chave do Gemini do Keychain?", isPresented: $confirmandoRemocao) {
            Button("Remover", role: .destructive) { aviso = estudio.removerChaveGemini(); atualizar() }
        }
    }

    private func atualizar() { temChave = estudio.temChaveGemini() }

    private func importarEnv() {
        let painel = NSOpenPanel()
        painel.showsHiddenFiles = true
        painel.allowsMultipleSelection = false
        painel.message = "Escolha o .env: só GEMINI_API_KEY e GOOGLE_API_KEY são lidos, e o valor não aparece."
        guard painel.runModal() == .OK, let url = painel.url else { return }
        aviso = estudio.importarChaveDoEnv(url)
        atualizar()
    }
}

struct AjustesMetaView: View {
    @Environment(EstudioStore.self) private var estudio
    @State private var temChave: Bool?
    @State private var novaChave = ""
    @State private var aviso: String?
    @State private var testando = false
    @State private var confirmandoRemocao = false
    @State private var outroPrincipal = ""
    @State private var outroRevisao = ""

    var body: some View {
        @Bindable var estudio = estudio
        Form {
            Section("Chave da Meta Model API") {
                LabeledContent("Situação") {
                    switch temChave {
                    case true?: Label("Guardada no Keychain (ou MODEL_API_KEY)", systemImage: "key.fill").foregroundStyle(.green)
                    case false?: Text(ErroMeta.mensagemSemChave).foregroundStyle(.orange)
                    case nil: Text("—").foregroundStyle(.secondary)
                    }
                }
                SecureField(temChave == true ? "Nova chave LLM_… (substitui a atual)" : "Chave MODEL_API_KEY (LLM_…)", text: $novaChave)
                HStack {
                    Button(temChave == true ? "Substituir" : "Definir") {
                        aviso = estudio.salvarChaveMeta(novaChave)
                        novaChave = ""
                        atualizar()
                    }
                    .disabled(novaChave.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Remover…", role: .destructive) { confirmandoRemocao = true }.disabled(temChave != true)
                    Button("Importar de .env…") { importarEnv() }
                    Button("Testar") {
                        testando = true
                        Task { aviso = await estudio.testarChaveMeta(); testando = false }
                    }
                    .disabled(temChave != true || testando)
                    if testando { ProgressView().controlSize(.small) }
                }
                if let aviso { Text(aviso).font(Tema.legenda).foregroundStyle(.secondary) }
            }
            Section("Planejamento principal (padrão: Muse Wonder 1.0)") {
                let principalCatalogado = CatalogoMeta.buscar(estudio.ajustesDaQualidade.modeloMeta)
                Picker("Modelo", selection: Binding(
                    get: { principalCatalogado == nil ? "outro" : estudio.ajustesDaQualidade.modeloMeta },
                    set: { novo in
                        estudio.ajustesDaQualidade.modeloMeta = novo == "outro" ? (outroPrincipal.isEmpty ? "muse-" : outroPrincipal) : novo
                    }
                )) {
                    ForEach(CatalogoMeta.modelos) { Text($0.nome).tag($0.id) }
                    Text("Outro ID muse-…").tag("outro")
                }
                if principalCatalogado == nil {
                    TextField("ID do modelo (muse-…)", text: Binding(
                        get: { estudio.ajustesDaQualidade.modeloMeta },
                        set: { outroPrincipal = $0; estudio.ajustesDaQualidade.modeloMeta = $0 }
                    ))
                } else if let descricao = principalCatalogado?.descricao {
                    Text(descricao).font(Tema.legenda).foregroundStyle(.secondary)
                }
                Picker("Esforço", selection: $estudio.ajustesDaQualidade.esforcoMeta) {
                    Text("Padrão do modelo (max)").tag(EsforcoMeta?.none)
                    ForEach(EsforcoMeta.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
            }
            Section("Revisão pós-verificador (padrão: Muse Ember 1.1)") {
                let revisaoCatalogado = CatalogoMeta.buscar(estudio.ajustesDaQualidade.modeloRevisaoMeta)
                Picker("Modelo", selection: Binding(
                    get: { revisaoCatalogado == nil ? "outro" : estudio.ajustesDaQualidade.modeloRevisaoMeta },
                    set: { novo in
                        estudio.ajustesDaQualidade.modeloRevisaoMeta = novo == "outro" ? (outroRevisao.isEmpty ? "muse-" : outroRevisao) : novo
                    }
                )) {
                    ForEach(CatalogoMeta.modelos) { Text($0.nome).tag($0.id) }
                    Text("Outro ID muse-…").tag("outro")
                }
                if revisaoCatalogado == nil {
                    TextField("ID do modelo (muse-…)", text: Binding(
                        get: { estudio.ajustesDaQualidade.modeloRevisaoMeta },
                        set: { outroRevisao = $0; estudio.ajustesDaQualidade.modeloRevisaoMeta = $0 }
                    ))
                } else if let descricao = revisaoCatalogado?.descricao {
                    Text(descricao).font(Tema.legenda).foregroundStyle(.secondary)
                }
                Picker("Esforço", selection: $estudio.ajustesDaQualidade.esforcoRevisaoMeta) {
                    Text("Padrão do modelo (max)").tag(EsforcoMeta?.none)
                    ForEach(EsforcoMeta.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
            }
            Section("Transporte e privacidade") {
                Text("Responses API (`POST https://api.meta.ai/v1/responses`) em modo stateless (`store=false`) com replay criptografado de raciocínio (`reasoning.encrypted_content`). Nenhuma conversa é armazenada no servidor.")
                    .font(Tema.legenda).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { atualizar() }
        .confirmationDialog("Remover a chave da Meta do Keychain?", isPresented: $confirmandoRemocao) {
            Button("Remover", role: .destructive) { aviso = estudio.removerChaveMeta(); atualizar() }
        }
    }

    private func atualizar() { temChave = estudio.temChaveMeta() }

    private func importarEnv() {
        let painel = NSOpenPanel()
        painel.showsHiddenFiles = true
        painel.allowsMultipleSelection = false
        painel.message = "Escolha o .env: só MODEL_API_KEY e META_API_KEY são lidos, e o valor não aparece."
        guard painel.runModal() == .OK, let url = painel.url else { return }
        aviso = estudio.importarChaveMetaDoEnv(url)
        atualizar()
    }
}

struct AjustesArmazenamentoView: View {
    @Environment(EstudioStore.self) private var estudio
    @State private var tamanhos: [(CategoriaDeCache, UInt64)] = []
    @State private var confirmandoLimpeza = false
    @State private var pastaDoPython: URL?
    @State private var importando = false
    @State private var resultado: ResultadoDaImportacao?

    var body: some View {
        Form {
            Section("Pastas") {
                pasta("Projetos", estudio.repositorio.raiz)
                pasta("Caches", estudio.caches.raiz)
            }
            Section("Caches") {
                ForEach(tamanhos, id: \.0) { categoria, bytes in
                    LabeledContent(categoria.rawValue, value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                }
                LabeledContent("Total", value: ByteCountFormatter.string(fromByteCount: Int64(tamanhos.reduce(0) { $0 + $1.1 }), countStyle: .file))
                Button("Limpar caches…", role: .destructive) { confirmandoLimpeza = true }
            }
            Section("remix-llm em Python") {
                Button("Importar os dados do remix-llm em Python…") { escolherPastaDoPython() }.disabled(importando)
                if importando { ProgressView("Importando: stems, sessões e jobs (as análises nativas podem levar alguns minutos)…") }
                if let resultado { resumo(resultado) }
            }
        }
        .formStyle(.grouped)
        .onAppear { tamanhos = estudio.tamanhosDosCaches() }
        .confirmationDialog("Limpar os caches de stems e análises?", isPresented: $confirmandoLimpeza) {
            Button("Limpar caches", role: .destructive) { estudio.limparCaches(); tamanhos = estudio.tamanhosDosCaches() }
        } message: {
            Text("Os stems e as análises serão refeitos quando forem precisos. Os projetos não mudam.")
        }
        .confirmationDialog("Importar os dados do Python?", isPresented: Binding(get: { pastaDoPython != nil }, set: { if !$0 { pastaDoPython = nil } })) {
            Button("Importar") { if let pasta = pastaDoPython { importar(pasta) } }
        } message: {
            Text("Copia .stems/htdemucs para os caches, cria um projeto por música das sessões e traz os planos e os remix.wav dos jobs como linha de base. Nada é apagado na pasta do Python.")
        }
    }

    private func pasta(_ nome: String, _ url: URL) -> some View {
        LabeledContent(nome) {
            HStack {
                Text(url.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Button("Revelar") {
                    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
    }

    private func escolherPastaDoPython() {
        let painel = NSOpenPanel()
        painel.canChooseDirectories = true
        painel.canChooseFiles = false
        painel.showsHiddenFiles = true
        painel.message = "Escolha a pasta .stems do remix-llm em Python."
        guard painel.runModal() == .OK, let url = painel.url else { return }
        pastaDoPython = url
    }

    private func importar(_ pasta: URL, confirmados: [String: Projeto.ID] = [:]) {
        importando = true
        Task {
            if let r = await estudio.importarDadosDoPython(pasta, confirmados: confirmados) { resultado = r }
            importando = false
            tamanhos = estudio.tamanhosDosCaches()
            pastaDoPython = nil
            ultimaPasta = pasta
        }
    }

    @State private var ultimaPasta: URL?

    @ViewBuilder private func resumo(_ r: ResultadoDaImportacao) -> some View {
        Text("Stems copiados: \(r.stemsCopiados.count) · projetos novos: \(r.projetosCriados.count) · jobs trazidos: \(r.jobsImportados.count)")
        ForEach(r.pendentes, id: \.job) { pendente in
            let nome = estudio.projetos.first { $0.id == pendente.candidata }?.nome ?? "nenhuma"
            HStack {
                Text("Job \(pendente.job): parece “\(nome)” (semelhança \(String(format: "%.2f", pendente.semelhanca)))")
                Spacer()
                if let candidata = pendente.candidata, let pasta = ultimaPasta {
                    Button("Confirmar") { importar(pasta, confirmados: [pendente.job: candidata]) }
                }
            }
        }
        if !r.pulados.isEmpty {
            DisclosureGroup("Pulados (\(r.pulados.count))") {
                ForEach(r.pulados, id: \.self) { Text("\($0.item): \($0.motivo)").font(.callout) }
            }
        }
    }
}
