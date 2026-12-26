import AppKit
import RemixCore
import SwiftUI

/// Ajustes ▸ Modelos: os modelos opcionais em CoreML e BNNS (`ModelosOpcionais.catalogo`), cada um com a situação, o que ele liga (um
/// separador da Fonte ou uma flag do motor) e baixar (com confirmação), verificar, usar um arquivo local e apagar. Sem o modelo, o separador
/// que o exige recusa o job e a flag fica de fora com o aviso do motor.
struct AjustesModelosView: View {
    @Environment(ControladorDeModelos.self) private var modelos

    var body: some View {
        Form {
            ForEach(ModelosOpcionais.catalogo) { modelo in
                LinhaDoModeloOpcional(modelo: modelo)
            }
            SecaoDoModeloDaLetra()
            Section("Pasta") {
                HStack {
                    Text(modelos.pesos.pasta.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Spacer()
                    Button("Revelar") {
                        try? FileManager.default.createDirectory(at: modelos.pesos.pasta, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([modelos.pesos.pasta])
                    }
                }
                Text("Cada modelo é um .mlmodelc.zip conferido por tamanho e SHA-256 antes de ser usado; nada é baixado sem a sua confirmação.")
                    .font(Tema.legenda).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Ajustes ▸ Modelos (feature da Letra, 11.2): o modelo de transcrição da letra (Whisper, on-device via CoreML). Um único modelo
/// multilíngue, baixado sob demanda com confirmação e progresso; o erro mantém a situação. Muito melhor que o ditado da Apple em voz cantada.
private struct SecaoDoModeloDaLetra: View {
    @Environment(ControladorDeModelos.self) private var modelos
    @State private var instalado = false
    @State private var baixando = false
    @State private var progresso: Double?
    @State private var aviso: String?
    @State private var confirmando = false

    var body: some View {
        Section("Transcrição da letra (Whisper)") {
            LabeledContent("\(TranscritorWhisper.nomeDoPadrao) · \(TranscritorWhisper.tamanhoDoPadrao)") {
                if baixando {
                    ProgressView(value: progresso ?? 0).frame(width: 120)
                } else if instalado {
                    Label("Instalado", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Baixar…") { confirmando = true }
                }
            }
            if let aviso { Text(aviso).font(Tema.legenda).foregroundStyle(.secondary) }
            Text("Whisper roda on-device (CoreML) e detecta o idioma sozinho; nada é baixado sem a sua confirmação. Sem o modelo, a letra fica só pela colagem.")
                .font(Tema.legenda).foregroundStyle(.secondary)
        }
        .task { instalado = await modelos.transcritorDeFalaDisponivel() }
        .confirmationDialog("Baixar o modelo \(TranscritorWhisper.nomeDoPadrao) (\(TranscritorWhisper.tamanhoDoPadrao))?", isPresented: $confirmando) {
            Button("Baixar") { baixar() }
        }
    }

    private func baixar() {
        baixando = true
        progresso = 0
        aviso = nil
        Task {
            do {
                try await modelos.instalarIdiomaDeFala("") { fracao in Task { @MainActor in progresso = fracao } }
                instalado = await modelos.transcritorDeFalaDisponivel()
            } catch {
                aviso = "Não deu para baixar o modelo: \(error.localizedDescription)"
            }
            baixando = false
            progresso = nil
        }
    }
}

private struct LinhaDoModeloOpcional: View {
    @Environment(ControladorDeModelos.self) private var modelos
    let modelo: ModeloOpcional
    @State private var situacao: SituacaoDoPeso?
    @State private var aviso: String?
    @State private var ocupado = false
    @State private var progresso: Double?
    @State private var confirmandoDownload = false
    @State private var confirmandoRemocao = false

    var body: some View {
        Section(modelo.nome) {
            // a leitura e os diálogos ficam numa linha só: na Section, o Form os repetiria em cada linha
            LabeledContent("Situação") { rotulo }
                .task { await atualizar() }
                .confirmationDialog(modelo.perguntaDoDownload ?? "", isPresented: $confirmandoDownload) {
                    Button("Baixar") { baixar() }
                }
                .confirmationDialog("Apagar o \(modelo.nome)?", isPresented: $confirmandoRemocao) {
                    Button("Apagar", role: .destructive) {
                        Task {
                            ocupado = true
                            aviso = await modelos.apagar(modelo)
                            await atualizar()
                        }
                    }
                } message: {
                    Text("O que o usa vai pedir para baixar de novo. Os stems e as análises já feitos continuam nos caches.")
                }
            LabeledContent("Usado por") { Text(modelo.usadoPor).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
            if let descritor = modelo.descritor {
                HStack {
                    Button("Baixar…") { confirmandoDownload = true }.disabled(ocupado || situacao == .verificado)
                    Button("Verificar") { Task { await atualizar() } }.disabled(ocupado)
                    Button("Usar um arquivo local…") { escolherArquivoLocal(descritor) }.disabled(ocupado)
                    Button("Apagar…", role: .destructive) { confirmandoRemocao = true }.disabled(ocupado || situacao == .ausente)
                    if ocupado { ProgressView().controlSize(.small) }
                }
                if let progresso { ProgressView("Baixando…", value: progresso) }
                if let aviso { Text(aviso).font(Tema.legenda).foregroundStyle(.secondary) }
                Text("\(descritor.arquivo): \(ByteCountFormatter.string(fromByteCount: descritor.tamanho, countStyle: .file)), SHA-256 \(descritor.sha256.prefix(8))…\(descritor.sha256.suffix(7)).")
                    .font(Tema.legenda).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var rotulo: some View {
        switch situacao {
        case .verificado?: Label("Instalado e verificado", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        case .corrompido?: Label("Corrompido (tamanho ou SHA-256 não confere)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .ausente?: Text("Não instalado").foregroundStyle(.orange)
        case nil: Text(modelo.descritor == nil ? "Ainda não publicado" : "—").foregroundStyle(.secondary)
        }
    }

    private func atualizar() async {
        ocupado = true
        situacao = await modelos.situacao(de: modelo)
        ocupado = false
    }

    private func baixar() {
        ocupado = true
        aviso = nil
        progresso = 0
        Task {
            let erro = await modelos.baixar(modelo) { fracao in Task { @MainActor in progresso = fracao } }
            aviso = erro ?? "Baixado, verificado e extraído."
            progresso = nil
            await atualizar()
        }
    }

    private func escolherArquivoLocal(_ descritor: PesoDoModelo) {
        let painel = NSOpenPanel()
        painel.allowsMultipleSelection = false
        painel.canChooseDirectories = false
        painel.message = "Escolha o \(descritor.arquivo): ele só é aceito com o tamanho e o SHA-256 fixados."
        guard painel.runModal() == .OK, let url = painel.url else { return }
        ocupado = true
        Task {
            let erro = await modelos.usarArquivoLocal(url, para: modelo)
            aviso = erro ?? "Arquivo conferido, copiado e extraído na pasta dos modelos."
            await atualizar()
        }
    }
}
