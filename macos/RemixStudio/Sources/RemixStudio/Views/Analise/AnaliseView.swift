import RemixCore
import SwiftUI

/// Análise: BPM, tom com Camelot, compassos, duração, stems disponíveis e a timeline de seções (rótulo, energia, vocal e acordes).
struct AnaliseView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        if let analise = estudio.analise {
            Cartao(titulo: "Análise") {
                Grid(alignment: .leading, horizontalSpacing: Tema.margem, verticalSpacing: Tema.espacoPequeno) {
                    GridRow {
                        dado("BPM", String(format: "%.1f", analise.bpm))
                        dado("Tom", "\(analise.tonalidade.nome) (\(analise.tonalidade.camelot))")
                        dado("Compassos", "\(analise.nCompassos)")
                        dado("Duração", String(format: "%.1f s", analise.duracao))
                    }
                }
                Text("Stems: " + (estudio.stemsDisponiveis.isEmpty ? "—" : estudio.stemsDisponiveis.sorted().joined(separator: ", ")))
                    .font(Tema.legenda).foregroundStyle(.secondary)
                TimelineDeSecoes(analise: analise)
            }
        }
    }

    private func dado(_ rotulo: String, _ valor: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(rotulo).font(Tema.legenda).foregroundStyle(.secondary)
            Text(valor).font(Tema.numero)
        }
    }
}

private struct TimelineDeSecoes: View {
    let analise: Analise

    var body: some View {
        GeometryReader { geo in
            let total = max(1, analise.nCompassos)
            HStack(spacing: 1) {
                ForEach(analise.secoes, id: \.id) { secao in
                    VStack(spacing: 2) {
                        Text(secao.rotulo).font(.caption.bold())
                        Text(secao.id).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(width: max(8, geo.size.width * CGFloat(secao.compassos) / CGFloat(total) - 1), height: geo.size.height)
                    .background(Color.accentColor.opacity(0.15 + 0.6 * secao.energia), in: RoundedRectangle(cornerRadius: 4))
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(.green.opacity(0.8)).frame(height: 3 * CGFloat(secao.vocal) + 0.5)
                    }
                    .help(ajuda(secao))
                }
            }
        }
        .frame(height: 44)
    }

    private func ajuda(_ secao: Secao) -> String {
        let fim = secao.compassoInicio + secao.compassos
        let acordes = (secao.compassoInicio..<min(fim, analise.acordes.count)).map { analise.nomeDoAcorde($0) }
        return "\(secao.id) (\(secao.rotulo)): compassos \(secao.compassoInicio + 1)–\(fim), energia \(String(format: "%.2f", secao.energia)), "
            + "vocal \(Int((secao.vocal * 100).rounded()))%\nAcordes: \(acordes.joined(separator: " "))"
    }
}
