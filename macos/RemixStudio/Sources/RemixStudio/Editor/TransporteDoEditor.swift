import RemixCore
import SwiftUI

/// O transporte no modo Editor: toca a escuta (o plano ao vivo, o último render ou a prévia de seções), com a posição em compasso e tempo. Fica na mesma faixa de
/// baixo da janela que o do Remix e o do Set.
struct TransporteDoEditor: View {
    @Environment(EstudioStore.self) private var estudio
    let editor: EditorDoRemix

    var body: some View {
        // na janela mínima os três segmentos não cabem: a fonte vira um menu
        ViewThatFits(in: .horizontal) {
            faixa(fonteEmMenu: false)
            faixa(fonteEmMenu: true)
        }
    }

    private func faixa(fonteEmMenu: Bool) -> some View {
        let escuta = editor.escuta
        let aoVivo = escuta.fonte == .aoVivo
        return HStack(spacing: Tema.espaco) {
            BotaoTocar(tocando: escuta.tocando, desligado: escuta.material == nil) { escuta.alternarTocar() }
            Group {
                if fonteEmMenu { fonte.pickerStyle(.menu) } else { fonte.pickerStyle(.segmented) }
            }
            .labelsHidden().controlSize(.small).fixedSize()
            .help("Ao vivo é o plano da tela, com as edições; Remix é o último render inteiro; Prévia são seções renderizadas à parte")
            Toggle(isOn: aoVivo ? Bindable(escuta).repetirSecao : Bindable(escuta).repetir) { Image(systemName: "repeat") }
                .toggleStyle(.button).buttonStyle(.borderless).controlSize(.small)
                .help(aoVivo ? "Repetir a seção escolhida" : "Repetir a prévia")
                .accessibilityLabel(aoVivo ? "Repetir a seção escolhida" : "Repetir a prévia")
                .disabled(escuta.fonte == .remix || (aoVivo && editor.secao == nil))
            Text(compassoETempo)
                .font(Tema.numero).frame(width: 52, alignment: .trailing)
                .help("Compasso e tempo no arranjo")
                .accessibilityLabel("Posição no arranjo")
                .accessibilityValue(valorDeAcessibilidade)
            Text(Formato.tempo(escuta.posicao)).font(Tema.numeroPequeno).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
            RegiaoDeOnda(picos: picos, progresso: escuta.duracao > 0 ? escuta.posicao / escuta.duracao : nil) { fracao in
                escuta.buscar(fracao * escuta.duracao)
            }
            .frame(height: 26)
            .frame(minWidth: fonteEmMenu ? 24 : 80, idealWidth: fonteEmMenu ? 24 : 80, maxWidth: .infinity)
            .disabled(escuta.material == nil)
            Text(Formato.tempo(escuta.duracao)).font(Tema.numeroPequeno).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
        }
    }

    private var fonte: some View {
        let escuta = editor.escuta
        return Picker("O que tocar", selection: Binding(get: { escuta.fonte }, set: { editor.escolherFonte($0) })) {
            ForEach(EscutaDoEditor.Fonte.allCases) { fonte in Text(fonte.rawValue).tag(fonte).disabled(!escuta.tem(fonte)) }
        }
    }

    /// A onda do remix é a que o estúdio já leu, quando o render aberto é o mesmo que a escuta toca.
    private var picos: [Float] {
        if editor.escuta.fonte != .remix { return editor.escuta.material?.picos ?? [] }
        return estudio.renderAtual?.job == editor.referencia?.render.job ? estudio.formaDeOnda : []
    }

    /// O compasso (a partir de 1) e o tempo dentro dele (1 a 4).
    private var posicao: (compasso: Int, tempo: Int)? {
        editor.cabeca.map { compasso in
            let inteiro = compasso.rounded(.down)
            return (Int(inteiro) + 1, min(4, Int(((compasso - inteiro) * 4).rounded(.down)) + 1))
        }
    }

    private var compassoETempo: String { posicao.map { "\($0.compasso).\($0.tempo)" } ?? "–.–" }

    private var valorDeAcessibilidade: String {
        posicao.map { "compasso \($0.compasso), tempo \($0.tempo)" } ?? "fora do arranjo"
    }
}
