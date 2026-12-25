import AppKit
import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Ajustes ▸ Sons: as fontes de loops do Catálogo de Sons, as pastas de loops do usuário, a reindexação com progresso e ignorados e a
/// biblioteca do Logic Pro, de onde saem os Apple Loops.
struct AjustesSonsView: View {
    @Environment(EstudioStore.self) private var estudio
    /// As pastas de Apple Loops que existem nesta máquina.
    @State private var pastasDeLoops: [URL] = []

    private static let formatadorData: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        @Bindable var estudio = estudio
        let customizada = estudio.ajustesDaQualidade.timbres.resolverPastaLogicCustomizada()

        Form {
            Section {
                Text("A bateria, o baixo e a harmonia novos dos remixes vêm destes loops. Sem nenhum, o remix usa só a voz e os stems da música.")
                    .font(Tema.legenda)
                    .foregroundStyle(.secondary)
            }

            Section("Fontes do Catálogo de Sons (somente leitura)") {
                ForEach(FonteDeSons.allCases) { fonte in
                    let ligada = Binding<Bool>(
                        get: { estudio.ajustesDaQualidade.timbres.fontesLigadas.contains(fonte) },
                        set: { ativo in
                            if ativo {
                                estudio.ajustesDaQualidade.timbres.fontesLigadas.insert(fonte)
                            } else {
                                estudio.ajustesDaQualidade.timbres.fontesLigadas.remove(fonte)
                            }
                        }
                    )
                    HStack {
                        Toggle(fonte.rotulo, isOn: ligada)
                        Spacer()
                        let total = estudio.contagemPorFonteCatalogo[fonte, default: 0]
                        let dataStr = estudio.ultimaIndexacaoCatalogo[fonte].map { Self.formatadorData.string(from: $0) } ?? "nunca"
                        Text("\(total) som(ns) · \(dataStr)")
                            .font(Tema.legenda)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("Reindexar") {
                        estudio.indexarCatalogoEmSegundoPlano()
                    }
                    .disabled(estudio.indexandoCatalogo)
                    if estudio.indexandoCatalogo {
                        ProgressView(value: estudio.progressoCatalogo)
                            .frame(maxWidth: 180)
                    }
                    if !estudio.etapaCatalogo.isEmpty {
                        Text(estudio.etapaCatalogo)
                            .font(Tema.legenda)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if !estudio.indexandoCatalogo && estudio.ignoradosCatalogo > 0 {
                    Text("Arquivos ignorados na última varredura: \(estudio.ignoradosCatalogo)")
                        .font(Tema.legenda)
                        .foregroundStyle(.orange)
                }
            }

            Section("Pastas do Usuário") {
                if estudio.ajustesDaQualidade.timbres.pastasDoUsuario.isEmpty {
                    Text("Nenhuma pasta adicionada. Adicione pastas com arquivos .wav, .aif, .aiff ou .caf.")
                        .font(Tema.legenda)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(estudio.ajustesDaQualidade.timbres.pastasDoUsuario, id: \.self) { caminho in
                        HStack {
                            Text(caminho)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button("Remover", role: .destructive) {
                                estudio.ajustesDaQualidade.timbres.pastasDoUsuario.removeAll { $0 == caminho }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                Button("Adicionar pasta…") { adicionarPastaDoUsuario() }
            }

            Section("Biblioteca do Logic Pro (somente leitura)") {
                LabeledContent("Situação") {
                    if pastasDeLoops.isEmpty {
                        Text("Apple Loops não encontrados. Baixe os loops no Logic Pro ou escolha a pasta da biblioteca.")
                            .foregroundStyle(.secondary)
                    } else {
                        Label("Apple Loops encontrados", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
                ForEach(pastasDeLoops, id: \.self) { pasta in
                    LabeledContent("Caminho") {
                        Text(pasta.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("Escolher pasta…") { escolherPastaLogic() }
                    if customizada != nil {
                        Button("Restaurar padrão") {
                            estudio.ajustesDaQualidade.timbres.caminhoLogicCustomizado = nil
                            estudio.ajustesDaQualidade.timbres.bookmarkLogic = nil
                            atualizarStatus()
                        }
                    }
                    Button("Atualizar") { atualizarStatus() }
                }
                Text("Nenhum arquivo da Apple é copiado ou redistribuído pelo RemixStudio. Apenas metadados vão ao LLM; o áudio permanece local.")
                    .font(Tema.legenda)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task {
            atualizarStatus()
            await estudio.atualizarStatusDoCatalogo()
        }
    }

    private func atualizarStatus() {
        let custom = estudio.ajustesDaQualidade.timbres.resolverPastaLogicCustomizada()
        pastasDeLoops = IndiceAppleLoops.raizesPadrao(customizada: custom).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func adicionarPastaDoUsuario() {
        let painel = NSOpenPanel()
        painel.title = "Adicionar pasta de loops"
        painel.prompt = "Adicionar"
        painel.canChooseDirectories = true
        painel.canChooseFiles = false
        painel.allowsMultipleSelection = false
        guard painel.runModal() == .OK, let url = painel.url else { return }
        let caminho = url.standardizedFileURL.path
        if !estudio.ajustesDaQualidade.timbres.pastasDoUsuario.contains(caminho) {
            estudio.ajustesDaQualidade.timbres.pastasDoUsuario.append(caminho)
            estudio.indexarCatalogoEmSegundoPlano()
        }
    }

    private func escolherPastaLogic() {
        let painel = NSOpenPanel()
        painel.title = "Escolher biblioteca do Logic Pro"
        painel.prompt = "Selecionar"
        painel.canChooseDirectories = true
        painel.canChooseFiles = false
        painel.allowsMultipleSelection = false
        painel.treatsFilePackagesAsDirectories = false
        guard painel.runModal() == .OK, let url = painel.url else { return }
        estudio.ajustesDaQualidade.timbres.caminhoLogicCustomizado = url.path
        estudio.ajustesDaQualidade.timbres.bookmarkLogic = try? url.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil
        )
        atualizarStatus()
        estudio.indexarCatalogoEmSegundoPlano()
    }
}
