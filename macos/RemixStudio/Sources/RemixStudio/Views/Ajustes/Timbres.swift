import AppKit
import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Ajustes ▸ Timbres: controle das Fontes de Sons do Catálogo de Sons (`F-SONS-DO-CATALOGO`),
/// pastas de loops do usuário, reindexação com progresso/ignorados e status do Logic Pro / Banco Livre.
struct AjustesTimbresView: View {
    @Environment(EstudioStore.self) private var estudio
    @State private var resumoLogic = ResumoBibliotecaLogic(raiz: nil, totalKitsBateria: 0, totalEXS: 0)
    @State private var bancoAtivo = "—"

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
                Label("O Catálogo de Sons (loops, timbres explícitos e Trava de Sons) só vale nos jobs com a flag F-SONS-DO-CATALOGO ligada.", systemImage: "info.circle")
                    .font(Tema.legenda)
                    .foregroundStyle(.secondary)
            }

            Section("Modo de timbres") {
                Picker("Modo", selection: $estudio.ajustesDaQualidade.timbres.modo) {
                    ForEach(ModoDeTimbres.allCases) { modo in
                        Text(modo.rotulo).tag(modo)
                    }
                }
                Text(estudio.ajustesDaQualidade.timbres.modo.descricao)
                    .font(Tema.legenda)
                    .foregroundStyle(.secondary)
                Text("Arquivos explícitos em <projeto>/samples/{kick,clap,hat,perc}.wav mantêm prioridade máxima por slot em todos os modos.")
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
                    if resumoLogic.encontrada {
                        Label(resumoLogic.descricao, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Text(resumoLogic.descricao)
                            .foregroundStyle(.secondary)
                    }
                }
                if let raiz = resumoLogic.raiz {
                    LabeledContent("Caminho") {
                        Text(raiz.path)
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

            Section("Banco Livre (fallback distribuível)") {
                LabeledContent("SoundBank ativo", value: bancoAtivo)
                HStack {
                    Text(BancoLivre.pastaPadrao.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Revelar") {
                        try? FileManager.default.createDirectory(at: BancoLivre.pastaPadrao, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([BancoLivre.pastaPadrao])
                    }
                }
                Text("Opcionalmente coloque arquivos .sf2 livres nesta pasta (ou kits em kits/<house|funk|rock>/{kick,clap,hat,perc}.wav). Sem eles, o app usa o General MIDI nativo do macOS (gs_instruments.dls).")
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
        resumoLogic = IndiceLogicPro.resumo(customizada: custom)
        bancoAtivo = BancoLivre().soundBankAtivo()?.nome ?? "Nenhum (apenas síntese)"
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
