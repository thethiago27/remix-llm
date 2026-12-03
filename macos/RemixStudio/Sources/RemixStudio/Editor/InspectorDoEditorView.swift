import RemixCore
import SwiftUI

/// O inspector, à direita da timeline (Requisito 1.4): as abas Seção e Plano, que ganham os controles na task 5, e a aba Projeto com os
/// painéis de hoje, sem edição, nesta ordem (design, tabela dos painéis).
struct InspectorDoEditorView: View {
    enum Aba: String, CaseIterable, Identifiable {
        case secao = "Seção"
        case plano = "Plano"
        case projeto = "Projeto"

        var id: String { rawValue }
    }

    @AppStorage(TemaDoEditor.chave) private var tema = TemaDoEditor.sistema
    let editor: EditorDoRemix
    @State private var aba = Aba.projeto

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $aba) {
                ForEach(Aba.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(Tema.espacoPequeno)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: Tema.espaco) {
                    switch aba {
                    case .secao: abaDaSecao
                    case .plano: PainelVazio(texto: "Os campos do plano (bpm, kit, transposição e swing) ainda não estão prontos.")
                    case .projeto:
                        FonteView()
                        DirecaoView()
                        PlanejadorView()
                        SaidaView()
                    }
                }
                .padding(Tema.espaco)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(tema.painel ?? .clear)
    }

    @ViewBuilder private var abaDaSecao: some View {
        if let motivo = editor.motivoDeSoLeitura, editor.estudio?.ocupado == true {
            Label(motivo, systemImage: "lock.fill").font(Tema.legenda).foregroundStyle(.orange)  // Requisito 17.5
        }
        if let secao = editor.secao {
            Text("Seção \(secao.indice + 1): \(secao.nome)").font(Tema.secao)
            Text("\(secao.compassos) compassos, do \(secao.inicio + 1) ao \(secao.inicio + secao.compassos)").foregroundStyle(.secondary)
        }
        PainelVazio(texto: editor.secao == nil ? "Clique num bloco da timeline para escolher a seção."
                                               : "Os campos da seção ainda não estão prontos.")
    }
}

/// O lugar de um painel que ainda não tem conteúdo.
struct PainelVazio: View {
    let texto: String

    var body: some View {
        Text(texto)
            .font(Tema.legenda)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
