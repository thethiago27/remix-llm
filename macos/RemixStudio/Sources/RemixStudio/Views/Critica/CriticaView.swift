import AppKit
import RemixCore
import SwiftUI

/// Crítica: situação, LUFS integrado e alvo, pico, problemas, tabela por seção e "Copiar relatório como texto".
struct CriticaView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        if let relatorio = estudio.relatorio {
            Cartao(titulo: "Crítica") {
                HStack {
                    Label(relatorio.ok ? "Nenhum problema relevante" : "\(relatorio.problemas.count) ponto(s) de atenção",
                          systemImage: relatorio.ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(relatorio.ok ? .green : .orange)
                    Spacer()
                    Button("Copiar relatório como texto") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(relatorio.resumoTexto(), forType: .string)
                    }
                }
                Text("LUFS \(numero(relatorio.lufsIntegrado, 1)) (alvo \(numero(relatorio.lufsAlvo, 1))) · pico \(numero(relatorio.picoDBFS, 2)) dBFS")
                    .font(Tema.numero)
                ForEach(relatorio.problemas, id: \.self) { problema in
                    Label(problema, systemImage: "exclamationmark.circle").font(.callout)
                }
                Grid(alignment: .leading, horizontalSpacing: Tema.espaco, verticalSpacing: 2) {
                    GridRow {
                        ForEach(["Seção", "Início", "Fim", "Mix", "Voz/base", "Exposto"], id: \.self) { Text($0).font(Tema.legenda).foregroundStyle(.secondary) }
                    }
                    ForEach(Array(relatorio.secoes.enumerated()), id: \.offset) { _, s in
                        GridRow {
                            Text(s.nome)
                            Text(numero(s.inicioS, 1) + " s")
                            Text(numero(s.fimS, 1) + " s")
                            Text(s.lufsMix.map { numero($0, 1) } ?? "-")
                            Text(s.diferencaVocalBaseLU.map { String(format: "%+.1f LU", $0) } ?? "-")
                            Text("\(Int((s.vocalExpostoFrac * 100).rounded()))%")
                        }
                        .font(Tema.numero)
                    }
                }
            }
        }
    }

    private func numero(_ x: Double?, _ casas: Int) -> String {
        guard let x, x.isFinite else { return "-inf" }
        return String(format: "%.\(casas)f", x)
    }
}
