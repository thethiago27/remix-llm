import RemixCore
import SwiftUI

/// O painel de baixo, na largura toda (Requisito 1.3): Loops (os da seção escolhida) e Mixer (vazio até a task 7), JSON (avançado) com o `EditorDoPlanoView`,
/// Log com o `RegistroDoJob`, e depois Player (a onda do remix), Análise, Crítica e Diagnóstico, os painéis da casca unificada sem edição.
struct PainelDeBaixoView: View {
    enum Aba: String, CaseIterable, Identifiable {
        case loops = "Loops"
        case mixer = "Mixer"
        case json = "JSON (avançado)"
        case log = "Log"
        case player = "Player"
        case analise = "Análise"
        case critica = "Crítica"
        case diagnostico = "Diagnóstico"

        var id: String { rawValue }
    }

    @Environment(EstudioStore.self) private var estudio
    @AppStorage(TemaDoEditor.chave) private var tema = TemaDoEditor.sistema
    let editor: EditorDoRemix
    @State private var aba = Aba.json

    var body: some View {
        VStack(spacing: 0) {
            Picker("Painel de baixo", selection: $aba) {
                ForEach(Aba.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(Tema.espacoPequeno)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: Tema.espaco) { conteudo }
                    .padding(Tema.espaco)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(tema.painel ?? .clear)
    }

    @ViewBuilder private var conteudo: some View {
        switch aba {
        case .loops: LoopsDaSecaoView(editor: editor)
        case .mixer: PainelVazio(texto: "O mixer de escuta dos buses ainda não está pronto.")
        case .json: EditorDoPlanoView()
        case .log: RegistroDoJob()
        case .player:
            LinhaDoRenderDoEstudio()
            OndaDoRemixView()
        case .analise:
            if let analise = estudio.analise {
                CabecalhoDaFaixa()
                EstruturaDaOriginal(analise: analise)
            } else {
                PainelVazio(texto: "Sem análise ainda: use Só analisar ou Gerar remix completo.")
            }
        case .critica:
            LinhaDoRenderDoEstudio()
            if estudio.relatorio == nil { PainelVazio(texto: "Sem crítica ainda.") } else { CriticaView() }
        case .diagnostico:
            LinhaDoRenderDoEstudio()
            if estudio.diagnostico == nil { PainelVazio(texto: "Sem métricas v2 neste render.") } else { DiagnosticoView() }
        }
    }
}

/// A linha em cima do Player, da Crítica e do Diagnóstico: de que render eles são, porque pode não ser o Render de Referência da timeline
/// (Requisito 1.11, R1-M12).
struct LinhaDoRenderDoEstudio: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        Label(texto, systemImage: "waveform")
            .font(Tema.legenda)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
    }

    private var texto: String {
        guard let render = estudio.renderAtual else { return "Render do estúdio: nenhum aberto" }
        return "Render do estúdio: \(render.job) (\(render.tipoNoEditor))"
    }
}

