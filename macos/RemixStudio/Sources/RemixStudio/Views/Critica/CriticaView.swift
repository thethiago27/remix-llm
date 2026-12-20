import AppKit
import RemixCore
import SwiftUI

/// O resumo da crítica na área principal: o veredito, a loudness contra o alvo e o pico, e os pontos de atenção. O detalhe por seção, o
/// diagnóstico do render e o verificador ficam no inspetor ▸ Qualidade.
struct ResumoDaQualidadeView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    var body: some View {
        if let relatorio = estudio.relatorio {
            VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                HStack(alignment: .firstTextBaseline, spacing: Tema.medio) {
                    Estado(tipo: relatorio.ok ? .ok : .atencao,
                           texto: relatorio.ok ? "Nenhum problema relevante" : pontos(relatorio.problemas.count))
                    Text("LUFS \(Formato.numero(relatorio.lufsIntegrado, 1)) (alvo \(Formato.numero(relatorio.lufsAlvo, 1))) · pico \(Formato.numero(relatorio.picoDBFS, 2)) dBFS")
                        .font(Tema.numeroPequeno).foregroundStyle(.secondary)
                    Spacer()
                    Button("Detalhes") { navegacao.mostrarNoInspetor(.qualidade) }
                        .buttonStyle(.link).font(Tema.legenda)
                }
                ForEach(relatorio.problemas.prefix(3), id: \.self) { problema in
                    Text(problema).font(.callout).foregroundStyle(.secondary)
                }
                if relatorio.problemas.count > 3 {
                    Text("E mais \(relatorio.problemas.count - 3) no inspetor.").font(Tema.legenda).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func pontos(_ n: Int) -> String { n == 1 ? "1 ponto de atenção" : "\(n) pontos de atenção" }
}

/// Inspetor ▸ Qualidade ▸ Crítica: situação, LUFS integrado e alvo, pico, problemas, tabela por seção e "Copiar relatório".
struct CriticaView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        if let relatorio = estudio.relatorio {
            SecaoDaArea("Crítica") {
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(relatorio.resumoTexto(), forType: .string)
                }
                .controlSize(.small)
                .help("Copiar o relatório como texto")
            } conteudo: {
                Estado(tipo: relatorio.ok ? .ok : .atencao,
                       texto: relatorio.ok ? "Nenhum problema relevante" : "\(relatorio.problemas.count) ponto(s) de atenção")
                Text("LUFS \(Formato.numero(relatorio.lufsIntegrado, 1, vazio: "-inf")) (alvo \(Formato.numero(relatorio.lufsAlvo, 1))) · pico \(Formato.numero(relatorio.picoDBFS, 2, vazio: "-inf")) dBFS")
                    .font(Tema.numeroPequeno)
                ForEach(relatorio.problemas, id: \.self) { problema in
                    Label(problema, systemImage: "exclamationmark.circle").font(Tema.legenda)
                }
                ScrollView(.horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: Tema.espaco, verticalSpacing: 3) {
                        GridRow {
                            ForEach(["Seção", "Início", "Fim", "Mix", "Voz/base", "Exposto"], id: \.self) {
                                Text($0).foregroundStyle(.secondary)
                            }
                        }
                        Divider().gridCellUnsizedAxes(.horizontal)
                        ForEach(Array(relatorio.secoes.enumerated()), id: \.offset) { _, s in
                            GridRow {
                                Text(s.nome)
                                Text(Formato.numero(s.inicioS, 1) + " s")
                                Text(Formato.numero(s.fimS, 1) + " s")
                                Text(s.lufsMix.map { Formato.numero($0, 1) } ?? "–")
                                Text(s.diferencaVocalBaseLU.map { String(format: "%+.1f LU", $0) } ?? "–")
                                Text("\(Int((s.vocalExpostoFrac * 100).rounded()))%")
                            }
                        }
                    }
                    .font(Tema.numeroPequeno)
                    .padding(.bottom, Tema.micro)
                }
            }
        }
    }
}
