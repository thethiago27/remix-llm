import RemixCore
import SwiftUI
import UniformTypeIdentifiers

struct AutoMixLibraryView: View {
    @Environment(AutoMixStore.self) private var store
    @State private var showImporter = false
    @State private var showOpcoes = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            HStack {
                Text("Biblioteca do Set").font(Tema.titulo)
                Spacer()
                Button { showImporter = true } label: {
                    Label("Importar Áudios…", systemImage: "plus")
                }
                Button { store.analisarBiblioteca() } label: {
                    Label("Analisar Tudo", systemImage: "waveform.path.ecg")
                }
                .disabled(store.isBusy || (store.setAtivo?.library.isEmpty ?? true))
                Button("Opções…") { showOpcoes = true }
                    .disabled(store.isBusy)
                Button { store.planejarSet() } label: {
                    Label("Montar Set", systemImage: "sparkles")
                }
                .help("Monta o set com \(store.planejador.rotulo); troque em Opções…")
                .buttonStyle(.borderedProminent)
                .disabled(store.isBusy || store.analyses.isEmpty)
            }
            HStack {
                @Bindable var store = store
                Toggle("Separar stems na análise", isOn: $store.separarStems)
                    .help("Sem isso, só os stems que já estão no cache (de um remix da mesma música). Com eles, vocal, baixo e bateria entram na análise e nas transições com stems.")
                Picker("Separador", selection: $store.separador) {
                    Text("HTDemucs nativo").tag(TipoDeSeparador.demucsNativo)
                    Text("HTDemucs CoreML").tag(TipoDeSeparador.demucsCoreML)
                    Text("HTDemucs + RoFormer").tag(TipoDeSeparador.demucsCoreMLPro)
                }
                .frame(maxWidth: 260)
                .disabled(!store.separarStems)
                Spacer()
            }
            .font(.callout)

            let items = store.setAtivo?.library ?? []
            if items.isEmpty {
                ContentUnavailableView {
                    Label("Sem faixas no set", systemImage: "music.note.list")
                } description: {
                    Text("Arraste arquivos WAV/AIFF/M4A/MP3 aqui ou envie um remix pronto a partir de um projeto Remix.")
                } actions: {
                    Button("Importar Áudios…") { showImporter = true }
                }
            } else {
                List {
                    ForEach(items) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.filename).font(.body.weight(.medium))
                                if let src = item.sourceRemixID {
                                    Text("Origem: Remix “\(src)”").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let bpm = item.bpm {
                                BadgePill(text: String(format: "%.1f BPM", bpm), color: .blue)
                            }
                            if let key = item.key {
                                BadgePill(text: key, color: .purple)
                            }
                            if let lufs = item.lufs {
                                BadgePill(text: String(format: "%.1f LUFS", lufs), color: .green)
                            }
                            if item.analysisRelativePath == nil {
                                BadgePill(text: "Pendente", color: .orange)
                            }
                            Button("Deck A") {
                                if let set = store.setAtivo {
                                    let url = store.repositorio.pasta(de: set.id).appending(path: item.relativePath)
                                    store.console.load(url: url, onto: true, bpm: item.bpm ?? 120, key: item.key ?? "8A")
                                    store.activeTab = .console
                                }
                            }.buttonStyle(.borderless).font(.caption)
                            Button("Deck B") {
                                if let set = store.setAtivo {
                                    let url = store.repositorio.pasta(de: set.id).appending(path: item.relativePath)
                                    store.console.load(url: url, onto: false, bpm: item.bpm ?? 120, key: item.key ?? "8A")
                                    store.activeTab = .console
                                }
                            }.buttonStyle(.borderless).font(.caption)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.inset)
            }
        }
        .padding(Tema.margem)
        .dropDestination(for: URL.self) { urls, _ in
            let fileURLs = urls.filter(\.isFileURL)
            guard !fileURLs.isEmpty else { return false }
            Task { await store.importarAudios(fileURLs) }
            return true
        }
        .sheet(isPresented: $showOpcoes) { CreateMixSheet() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            if case let .success(urls) = result {
                Task { await store.importarAudios(urls) }
            }
        }
    }
}
