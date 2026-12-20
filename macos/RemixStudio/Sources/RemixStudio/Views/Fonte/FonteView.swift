import AppKit
import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Preparo ▸ Música: a música (arrastar ou ⌘O, copiada para o projeto), stems prontos, kit de bateria, separação e "Recalcular análise".
struct SecaoDaMusica: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(ControladorDeModelos.self) private var modelos
    /// Os modelos que o separador escolhido exige e que não estão instalados (Ajustes ▸ Modelos).
    @State private var faltando: [ModeloOpcional] = []

    var body: some View {
        @Bindable var estudio = estudio
        let projeto = estudio.projeto
        Section {
            LabeledContent("Música") {
                HStack(spacing: Tema.espacoPequeno) {
                    Text(projeto?.musica.map { URL(fileURLWithPath: $0.arquivo).lastPathComponent } ?? "Nenhuma")
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(projeto?.musica == nil ? .secondary : .primary)
                    Button(projeto?.musica == nil ? "Abrir…" : "Trocar…") {
                        escolher(tipos: [.audio], pastas: false) { await estudio.abrirMusica($0[0]) }
                    }
                    .controlSize(.small)
                }
            }
            Picker("Separação", selection: $estudio.opcoes.separador) {
                ForEach(TipoDeSeparador.ordemNaTela, id: \.self) { Text($0.rotulo).tag($0) }
            }
            if !faltando.isEmpty {
                HStack {
                    Aviso(texto: "Falta instalar: \(faltando.map(\.nome).joined(separator: " e ")).")
                    Spacer()
                    SettingsLink { Text("Ajustes…") }.controlSize(.small)
                }
            }
            if estudio.opcoes.separador != .stemsProntos {
                LabeledContent {
                    Button("Separar de novo") { estudio.executar(.separar, separarDeNovo: true) }
                        .controlSize(.small)
                        .disabled(projeto?.musica == nil || estudio.ocupado || autoMix.isBusy)
                } label: {
                    Text("Stems em cache")
                    Text("Reusa os stems já separados desta música.")
                }
            }
            LabeledContent {
                HStack(spacing: Tema.micro) {
                    Button("Escolher…") { escolher(tipos: [.wav], pastas: true, varios: true) { await estudio.definirStemsProntos($0) } }
                    Button("Limpar") { Task { await estudio.limparStemsProntos() } }.disabled(projeto?.stemsProntos.isEmpty ?? true)
                }
                .controlSize(.small)
            } label: {
                Text("Stems prontos")
                Text(projeto.map { $0.stemsProntos.isEmpty ? "vocals.wav obrigatório; drums, bass, other, instrumental e harmonia opcionais"
                                                          : $0.stemsProntos.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ") } ?? "")
            }
            LabeledContent {
                HStack(spacing: Tema.micro) {
                    Button("Escolher…") { escolher(tipos: [.wav], pastas: false, varios: true) { await estudio.definirSamples($0) } }
                    Button("Limpar") { Task { await estudio.limparSamples() } }.disabled(projeto?.samples.isEmpty ?? true)
                }
                .controlSize(.small)
            } label: {
                Text("Kit de bateria")
                Text(projeto.map { $0.samples.isEmpty ? "kick, clap, hat e perc em WAV; sem eles, o kit sintetizado"
                                                     : $0.samples.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ") } ?? "")
            }
            Toggle("Recalcular a análise", isOn: $estudio.opcoes.recalcularAnalise)
        } header: {
            Text("Música")
        }
        .task(id: ChaveDosModelos(separador: estudio.opcoes.separador, versao: modelos.versao)) {
            faltando = await modelos.faltando(para: estudio.opcoes.separador)
        }
    }

    /// Relê o que falta quando muda o separador ou quando Ajustes ▸ Modelos baixa ou apaga algum.
    private struct ChaveDosModelos: Equatable {
        let separador: TipoDeSeparador
        let versao: Int
    }

    private func escolher(tipos: [UTType], pastas: Bool, varios: Bool = false, _ acao: @escaping ([URL]) async -> Void) {
        let painel = NSOpenPanel()
        painel.allowedContentTypes = tipos
        painel.canChooseDirectories = pastas
        painel.allowsMultipleSelection = varios
        guard painel.runModal() == .OK, !painel.urls.isEmpty else { return }
        let urls = painel.urls
        Task { await acao(urls) }
    }
}
