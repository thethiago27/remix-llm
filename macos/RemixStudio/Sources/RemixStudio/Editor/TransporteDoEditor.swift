import RemixCore
import SwiftUI

/// O transporte na barra (corte 1, R1-M18): voltar ao início, tocar e parar, a posição em compasso.tempo e mm:ss, e a fonte Arranjo. Ele
/// toca o `PlayerDoEstudio` de hoje (`estudio.player`, faixa Remix), o mesmo da aba Player; nada de `AVAudioEngine` antes da task 7. A
/// fonte Preview fica desligada até a task 6.
struct TransporteDoEditor: ToolbarContent {
    enum Fonte: String, CaseIterable, Identifiable {
        case arranjo = "Arranjo"
        case preview = "Preview"

        var id: String { rawValue }
    }

    @Environment(EstudioStore.self) private var estudio
    let editor: EditorDoRemix

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .principal) {
            Button { editor.voltarAoInicio(estudio.player) } label: { Label("Voltar ao início", systemImage: "backward.end.fill") }
                .help("Voltar ao início")
                .disabled(!editor.temRemix)
            Button { editor.tocarOuParar(estudio.player) } label: {
                Label(editor.tocando ? "Parar" : "Tocar", systemImage: editor.tocando ? "pause.fill" : "play.fill")
            }
            .help(editor.temRemix ? (editor.tocando ? "Parar" : "Tocar o remix do render do estúdio") : "Sem render ainda: gere o remix primeiro")
            .disabled(!editor.temRemix)
            Text(posicao)
                .font(Tema.numero)
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Posição do transporte")
                .accessibilityValue(valorDeAcessibilidade)
            Picker("Fonte do transporte", selection: .constant(Fonte.arranjo)) {
                Text(Fonte.arranjo.rawValue).tag(Fonte.arranjo)
                Text(Fonte.preview.rawValue).tag(Fonte.preview).disabled(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("O preview de uma seção chega com o Ouvir seção")
        }
    }

    /// "13.2  0:26 / 2:42 · 120 BPM"; sem a cabeça no arranjo (preview no estúdio, faixa Original ou sem render), o compasso vira "–.–".
    private var posicao: String {
        let bpm = editor.tocado?.bpm.map { " · \(Int($0.rounded())) BPM" } ?? ""
        return "\(compassoETempo ?? "–.–")  \(tempo(editor.posicao)) / \(tempo(editor.duracao))\(bpm)"
    }

    private var compassoETempo: String? {
        guard let compasso = editor.cabeca else { return nil }
        let (numero, tempo) = Self.compassoETempo(compasso)
        return "\(numero).\(tempo)"
    }

    private var valorDeAcessibilidade: String {
        let total = Int(editor.posicao.rounded(.down))
        let segundos = "\(total / 60) minutos e \(total % 60) segundos"
        guard let compasso = editor.cabeca else { return segundos }
        let (numero, tempo) = Self.compassoETempo(compasso)
        return "compasso \(numero), tempo \(tempo), \(segundos)"
    }

    /// O compasso (a partir de 1) e o tempo dentro dele (1 a 4).
    private static func compassoETempo(_ compasso: Double) -> (Int, Int) {
        let inteiro = compasso.rounded(.down)
        return (Int(inteiro) + 1, min(4, Int(((compasso - inteiro) * 4).rounded(.down)) + 1))
    }

    private func tempo(_ segundos: Double) -> String {
        let total = Int(max(0, segundos).rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
