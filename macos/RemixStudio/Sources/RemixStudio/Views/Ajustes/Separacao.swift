import AppKit
import RemixCore
import SwiftUI

/// Ajustes ▸ Separação (tarefa 25.5): situação dos pesos do htdemucs, baixar (com confirmação), verificar, apagar, apontar um arquivo
/// local (com o hash fixado ou um registrado no VENDOR.md) e o número de partes da separação (segmentos em paralelo).
struct AjustesSeparacaoView: View {
    @Environment(ControladorDeModelos.self) private var modelos
    @AppStorage(PadroesDaSeparacao.segmentos) private var segmentos = OpcoesDaSeparacao.segmentosPadrao
    @State private var situacao: SituacaoDoPeso?
    @State private var aviso: String?
    @State private var ocupado = false
    @State private var progresso: Double?
    @State private var confirmandoDownload = false
    @State private var confirmandoRemocao = false

    var body: some View {
        Form {
            Section("Pesos do htdemucs (\(GerenciadorDePesos.htdemucs.arquivo))") {
                LabeledContent("Situação") { rotulo }
                LabeledContent("Pasta") {
                    HStack {
                        Text(modelos.pesos.pasta.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Button("Revelar") {
                            try? FileManager.default.createDirectory(at: modelos.pesos.pasta, withIntermediateDirectories: true)
                            NSWorkspace.shared.activateFileViewerSelecting([modelos.pesos.pasta])
                        }
                    }
                }
                HStack {
                    Button("Baixar…") { confirmandoDownload = true }.disabled(ocupado || situacao == .verificado)
                    Button("Verificar") { Task { await atualizar() } }.disabled(ocupado)
                    Button("Usar um arquivo local…") { escolherArquivoLocal() }.disabled(ocupado)
                    Button("Apagar…", role: .destructive) { confirmandoRemocao = true }.disabled(ocupado || situacao == .ausente)
                    if ocupado { ProgressView().controlSize(.small) }
                }
                if let progresso { ProgressView("Baixando…", value: progresso) }
                if let aviso { Text(aviso).font(Tema.legenda).foregroundStyle(.secondary) }
                Text("Tamanho e SHA-256 fixados: \(ByteCountFormatter.string(fromByteCount: GerenciadorDePesos.htdemucs.tamanho, countStyle: .file)), \(GerenciadorDePesos.htdemucs.sha256.prefix(8))…\(GerenciadorDePesos.htdemucs.sha256.suffix(7)). Sem os pesos, use stems prontos.")
                    .font(Tema.legenda).foregroundStyle(.secondary)
            }
            Section("Desempenho") {
                Picker("Partes da separação", selection: $segmentos) {
                    ForEach(OpcoesDaSeparacao.segmentosOferecidos, id: \.self) { Text("\($0)").tag($0) }
                }
                Text("A música é dividida em partes separadas em paralelo. Medido num M4 de 16 GB: 1 parte leva cerca de 2 s por segundo de música com 4 GB de memória; 2 partes, 2 s com 6 GB; 4 partes, 1,6 s com 10 GB; 8 partes, 1,6 s com 13,6 GB. Valores diferentes dão stems um pouco diferentes; o mesmo valor dá sempre os mesmos.")
                    .font(Tema.legenda).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await atualizar() }
        .confirmationDialog(GerenciadorDePesos.perguntaDoDownload, isPresented: $confirmandoDownload) {
            Button("Baixar") { baixar() }
        }
        .confirmationDialog("Apagar os pesos do htdemucs?", isPresented: $confirmandoRemocao) {
            Button("Apagar", role: .destructive) { Task { aviso = await modelos.apagarPesos(); await atualizar() } }
        } message: {
            Text("A separação nativa vai pedir para baixar de novo. Os stems já separados continuam nos caches.")
        }
    }

    @ViewBuilder private var rotulo: some View {
        switch situacao {
        case .verificado?: Label("Verificados", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        case .corrompido?: Label("Corrompidos (tamanho ou SHA-256 não confere)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .ausente?: Text("Ausentes").foregroundStyle(.orange)
        case nil: Text("—").foregroundStyle(.secondary)
        }
    }

    private func atualizar() async {
        ocupado = true
        situacao = await modelos.situacaoDosPesos()
        ocupado = false
    }

    private func baixar() {
        ocupado = true
        aviso = nil
        progresso = 0
        Task {
            let erro = await modelos.baixarPesos { fracao in Task { @MainActor in progresso = fracao } }
            aviso = erro ?? "Pesos baixados e verificados."
            progresso = nil
            await atualizar()
        }
    }

    private func escolherArquivoLocal() {
        let painel = NSOpenPanel()
        painel.allowsMultipleSelection = false
        painel.canChooseDirectories = false
        painel.message = "Escolha um \(GerenciadorDePesos.htdemucs.arquivo): ele só é aceito com o SHA-256 fixado ou um registrado no VENDOR.md."
        guard painel.runModal() == .OK, let url = painel.url else { return }
        ocupado = true
        Task {
            let erro = await modelos.usarPesosLocais(url)
            aviso = erro ?? "Arquivo conferido e copiado para a pasta dos pesos."
            await atualizar()
        }
    }
}
