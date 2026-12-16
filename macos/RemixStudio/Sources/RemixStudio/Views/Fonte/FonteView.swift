import AppKit
import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Fonte: a música (arrastar ou ⌘O, copiada para o projeto), stems prontos, kit de bateria, separação e "Recalcular análise".
struct FonteView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(ControladorDeModelos.self) private var modelos
    /// Os modelos que o separador escolhido exige e que não estão instalados (Ajustes ▸ Modelos).
    @State private var faltando: [ModeloOpcional] = []

    var body: some View {
        @Bindable var estudio = estudio
        Cartao(titulo: "Fonte") {
            HStack {
                Image(systemName: "music.note")
                Text(estudio.projeto?.musica.map { URL(fileURLWithPath: $0.arquivo).lastPathComponent } ?? "Arraste a música para a janela")
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(estudio.projeto?.musica == nil ? .secondary : .primary)
                Spacer()
                Button("Abrir música…") { escolher(tipos: [.audio], pastas: false) { await estudio.abrirMusica($0[0]) } }
            }
            Divider()
            LabeledContent("Stems prontos") {
                HStack {
                    Button("Escolher…") { escolher(tipos: [.wav], pastas: true, varios: true) { await estudio.definirStemsProntos($0) } }
                    Button("Limpar") { Task { await estudio.limparStemsProntos() } }.disabled(estudio.projeto?.stemsProntos.isEmpty ?? true)
                }
            }
            Text(estudio.projeto.map { $0.stemsProntos.isEmpty ? "vocals.wav obrigatório; drums, bass, other, instrumental e harmonia opcionais"
                                                               : $0.stemsProntos.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ") } ?? "")
                .font(Tema.legenda).foregroundStyle(.secondary)
            LabeledContent("Kit de bateria") {
                HStack {
                    Button("Escolher…") { escolher(tipos: [.wav], pastas: false, varios: true) { await estudio.definirSamples($0) } }
                    Button("Limpar") { Task { await estudio.limparSamples() } }.disabled(estudio.projeto?.samples.isEmpty ?? true)
                }
            }
            Text(estudio.projeto.map { $0.samples.isEmpty ? "kick, clap, hat e perc em WAV; sem eles, o kit sintetizado"
                                                          : $0.samples.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ") } ?? "")
                .font(Tema.legenda).foregroundStyle(.secondary)
            Picker("Separação", selection: $estudio.opcoes.separador) {
                ForEach(TipoDeSeparador.ordemNaTela, id: \.self) { Text($0.rotulo).tag($0) }
            }
            if !faltando.isEmpty {
                HStack {
                    Label("Falta instalar: \(faltando.map(\.nome).joined(separator: " e ")).", systemImage: "exclamationmark.triangle.fill")
                        .font(Tema.legenda).foregroundStyle(.orange)
                    Spacer()
                    SettingsLink { Text("Ajustes ▸ Modelos…") }
                }
            }
            if estudio.opcoes.separador != .stemsProntos {
                HStack {
                    Text("Usa os stems do cache quando já existem (separados antes).")
                        .font(Tema.legenda).foregroundStyle(.secondary)
                    Spacer()
                    Button("Separar de novo") { estudio.executar(.separar, separarDeNovo: true) }
                        .disabled(estudio.projeto?.musica == nil || estudio.ocupado)
                }
            }
            Toggle("Recalcular análise", isOn: $estudio.opcoes.recalcularAnalise)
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
