import RemixCore
import SwiftUI

/// Os loops da seção escolhida (`secoes[].loops`): o nome, o papel, o volume e o botão de tirar. O clique só edita o texto do plano; "Salvar
/// versão" grava. Um loop novo entra pelo planejador ou pelo JSON (avançado), com um ID do Catálogo de Sons.
struct LoopsDaSecaoView: View {
    @Environment(EstudioStore.self) private var estudio
    let editor: EditorDoRemix

    var body: some View {
        if let secao = editor.secao {
            VStack(alignment: .leading, spacing: Tema.espaco) {
                Text("Seção \(secao.indice + 1): \(secao.nome)").font(Tema.secao)
                Text("As mudanças só editam o plano: nada é renderizado nem gravado. \"Salvar versão\" (⌘S) grava a versão.")
                    .font(Tema.legenda)
                    .foregroundStyle(.secondary)
                if let motivo = editor.motivoDeSoLeitura {
                    Label(motivo, systemImage: "lock.fill").font(Tema.legenda).foregroundStyle(.orange)
                }
                lista(secao)
            }
        } else if editor.documento.secoes.isEmpty {
            PainelVazio(texto: editor.documento.json == nil && !editor.documento.texto.isEmpty
                        ? (editor.documento.erro ?? "O plano não abre.") : "Sem seções no plano.")
        } else {
            PainelVazio(texto: "Clique num bloco da timeline para escolher a seção.")
        }
    }

    @ViewBuilder private func lista(_ secao: DocumentoDoPlano.Secao) -> some View {
        if let loops = editor.loops(em: secao) {
            if loops.isEmpty {
                Text("Sem loops nesta seção: tocam só a voz, os chops e os stems da música.").foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: Tema.espaco, verticalSpacing: Tema.espacoPequeno) {
                    ForEach(Array(loops.enumerated()), id: \.offset) { posicao, loop in linha(posicao, loop) }
                }
                .disabled(editor.motivoDeSoLeitura != nil)
            }
        } else {
            Label("A lista de loops está fora do formato: edite no JSON (avançado)", systemImage: "exclamationmark.triangle")
                .font(Tema.legenda)
                .foregroundStyle(.red)
        }
    }

    private func linha(_ posicao: Int, _ loop: ObjetoJSON) -> some View {
        let id = Self.texto(loop["id"]) ?? "sem ID"
        let item = estudio.renderAtual?.trava?.item(id: id)
        let nome = item?.nome ?? id.split(separator: "/").last.map(String.init) ?? id
        let papel = Self.texto(loop["papel"]) ?? item?.papel?.rawValue ?? "papel do loop"
        let volume = Self.numero(loop["volume"]) ?? 1
        return GridRow {
            Text(nome).lineLimit(1).truncationMode(.middle).help(id)
            Text(papel).foregroundStyle(.secondary)
            Stepper {
                Text(String(format: "%.2f", volume)).monospacedDigit()
            } onIncrement: {
                editor.mudarVolume(doLoop: posicao, para: volume + 0.05)
            } onDecrement: {
                editor.mudarVolume(doLoop: posicao, para: volume - 0.05)
            }
            .accessibilityLabel("Volume de \(nome)")
            Button("Tirar", systemImage: "minus.circle") { editor.removerLoop(posicao) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Tirar o loop desta seção")
                .accessibilityLabel("Tirar \(nome) da seção")
        }
    }

    private static func texto(_ valor: JSONValor?) -> String? { if case .texto(let t)? = valor, !t.isEmpty { t } else { nil } }

    private static func numero(_ valor: JSONValor?) -> Double? {
        switch valor {
        case .inteiro(let i)?: Double(i)
        case .real(let r)?: r
        default: nil
        }
    }
}
