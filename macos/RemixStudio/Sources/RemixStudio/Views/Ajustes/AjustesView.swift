import AppKit
import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Ajustes: Gemini (chave no Keychain, modelo e raciocínio padrão), Separação (pesos do htdemucs e threads), Armazenamento
/// (pastas, caches e importação do Python) e Qualidade (o perfil padrão do motor).
struct AjustesView: View {
    var body: some View {
        TabView {
            AjustesGeminiView().tabItem { Label("Gemini", systemImage: "sparkles") }
            AjustesSeparacaoView().tabItem { Label("Separação", systemImage: "waveform.path") }
            AjustesArmazenamentoView().tabItem { Label("Armazenamento", systemImage: "internaldrive") }
            AjustesQualidadeView().tabItem { Label("Qualidade", systemImage: "slider.horizontal.3") }
        }
        .frame(width: 560, height: 460)
    }
}

/// Ajustes ▸ Qualidade (tarefa 33.2): o perfil padrão dos projetos fica v1 até a Q5 testar as flags aprovadas juntas (Requisito 49.6).
/// O transporte, o `store`, o áudio experimental e o orçamento do v2 entram na Q4.
struct AjustesQualidadeView: View {
    var body: some View {
        Form {
            Section("Motor") {
                Picker("Perfil padrão", selection: .constant(PerfilDoMotor.v1.nome)) {
                    Text("v1 (paridade)").tag("v1")
                    Text("v2 (com flags)").tag("v2")
                }
                .disabled(true)
                Text("Fica v1 até a fase Q5. Para comparar uma flag, escolha o v2 na Saída do projeto.").font(Tema.legenda).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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
