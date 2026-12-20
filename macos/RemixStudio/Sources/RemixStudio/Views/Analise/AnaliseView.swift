import RemixCore
import SwiftUI

/// O topo da área do remix: o nome da música e o que a análise mediu (BPM, tom com Camelot, compassos, duração, stems).
struct CabecalhoDaFaixa: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        let nome = estudio.projeto?.musica.map { URL(fileURLWithPath: $0.arquivo).deletingPathExtension().lastPathComponent }
        VStack(alignment: .leading, spacing: Tema.espaco) {
            VStack(alignment: .leading, spacing: 2) {
                Text(nome ?? "Sem música").font(Tema.titulo).lineLimit(2).textSelection(.enabled)
                if let projeto = estudio.projeto, projeto.nome != nome {
                    Text(projeto.nome).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if let analise = estudio.analise {
                HStack(alignment: .top, spacing: Tema.grande) {
                    Metrica(rotulo: "BPM", valor: String(format: "%.1f", analise.bpm), destaque: true)
                    Metrica(rotulo: "Tom", valor: "\(analise.tonalidade.camelot)  \(analise.tonalidade.nome)", destaque: true)
                    Metrica(rotulo: "Compassos", valor: "\(analise.nCompassos)", destaque: true)
                    Metrica(rotulo: "Duração", valor: Formato.tempo(analise.duracao), destaque: true)
                    Metrica(rotulo: "Stems", valor: estudio.stemsDisponiveis.isEmpty ? "–" : estudio.stemsDisponiveis.sorted().joined(separator: ", "))
                        .frame(maxWidth: 260, alignment: .leading)
                }
            } else if estudio.projeto?.musica != nil {
                Ajuda("Ainda sem análise. Gere o remix (⌘R) ou rode Etapas ▸ Só analisar para medir BPM, tom e seções.")
            }
        }
    }
}

/// A estrutura da música original: as seções em proporção dos compassos, com a energia no tom do acento e a presença da voz numa linha embaixo.
struct EstruturaDaOriginal: View {
    let analise: Analise

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
            GeometryReader { geo in
                let total = max(1, analise.nCompassos)
                HStack(spacing: 2) {
                    ForEach(analise.secoes, id: \.id) { secao in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(secao.rotulo).font(.caption.weight(.semibold)).lineLimit(1)
                            Text(secao.id).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(.horizontal, Tema.micro + 2)
                        .frame(width: max(10, geo.size.width * CGFloat(secao.compassos) / CGFloat(total) - 2), height: geo.size.height, alignment: .leading)
                        .background(Color.accentColor.opacity(0.08 + 0.32 * secao.energia), in: RoundedRectangle(cornerRadius: 4))
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(.primary.opacity(0.55)).frame(height: max(0.5, 3 * CGFloat(secao.vocal)))
                                .padding(.horizontal, 3).padding(.bottom, 3)
                        }
                        .help(ajuda(secao))
                    }
                }
            }
            .frame(height: 40)
            Ajuda("Cor mais forte, mais energia; a linha embaixo mostra quanto de voz tem a seção.")
        }
    }

    private func ajuda(_ secao: Secao) -> String {
        let fim = secao.compassoInicio + secao.compassos
        let acordes = (secao.compassoInicio..<min(fim, analise.acordes.count)).map { analise.nomeDoAcorde($0) }
        return "\(secao.id) (\(secao.rotulo)): compassos \(secao.compassoInicio + 1)–\(fim), energia \(String(format: "%.2f", secao.energia)), "
            + "voz \(Int((secao.vocal * 100).rounded()))%\nAcordes: \(acordes.joined(separator: " "))"
    }
}
