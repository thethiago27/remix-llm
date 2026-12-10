import RemixCore
import SwiftUI

/// Aba Partitura (tarefa 46.3), só de leitura: a partitura da versão atual do plano. A regra do quadro fica no núcleo (`QuadroDaPartitura`).
struct PartituraView: View {
    @Environment(EstudioStore.self) private var estudio
    @State private var quadro: QuadroDaPartitura?
    @State private var falha: String?

    /// Recarrega quando muda o projeto, a versão atual ou o número de versões.
    private var chave: String {
        guard let p = estudio.projeto else { return "" }
        return "\(p.id)-\(p.versaoAtual ?? 0)-\(p.versoesDoPlano.count)"
    }

    var body: some View {
        Group {
            if let quadro {
                conteudo(quadro)
            } else if let falha {
                Label(falha, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else {
                Text("Sem plano ainda: a partitura aparece com a primeira versão do plano.").foregroundStyle(.secondary)
            }
        }
        .task(id: chave) { await carregar() }
    }

    private func carregar() async {
        quadro = nil
        falha = nil
        guard let p = estudio.projeto, let versao = p.versaoAtual else { return }
        do {
            quadro = QuadroDaPartitura(try await estudio.repositorio.carregarPartitura(versao: versao, em: p.id))
        } catch {
            falha = "Não consegui abrir a partitura desta versão: \(error.localizedDescription)"
        }
    }

    @ViewBuilder private func conteudo(_ q: QuadroDaPartitura) -> some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            VStack(alignment: .leading, spacing: 2) {
                Text(q.origem).font(Tema.legenda).foregroundStyle(.secondary)
                Text(q.conceito)
                if let gancho = q.gancho { Label(gancho, systemImage: "sparkles").font(.callout) }
            }
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: Tema.espaco, verticalSpacing: Tema.espacoPequeno) {
                    GridRow {
                        Text("")
                        ForEach(Array(q.colunas.enumerated()), id: \.offset) { _, coluna in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(coluna.nome) · \(coluna.compassos)").font(.callout.weight(.semibold))
                                Text(coluna.fonte == QuadroDaPartitura.vazio ? coluna.funcao : "\(coluna.funcao) · \(coluna.fonte)")
                                    .font(Tema.legenda).foregroundStyle(.secondary)
                            }
                        }
                    }
                    GridRow {
                        Text("Energia").font(Tema.legenda).foregroundStyle(.secondary)
                        ForEach(Array(q.colunas.enumerated()), id: \.offset) { _, coluna in
                            BarraDeEnergia(valor: coluna.energia)
                        }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(q.linhas, id: \.naipe) { linha in
                        GridRow {
                            Text(linha.naipe).font(Tema.legenda).foregroundStyle(.secondary)
                            ForEach(Array(linha.celulas.enumerated()), id: \.offset) { _, celula in
                                Text(celula).font(.callout)
                                    .foregroundStyle(celula == QuadroDaPartitura.vazio ? .tertiary : .primary)
                                    .frame(minWidth: 90, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(.vertical, Tema.espacoPequeno)
            }
            if !q.riscos.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Riscos previstos").font(Tema.legenda).foregroundStyle(.secondary)
                    ForEach(Array(q.riscos.enumerated()), id: \.offset) { _, risco in
                        Label("\(risco.texto) (conferir: \(risco.conferir))", systemImage: "exclamationmark.circle").font(.callout)
                    }
                }
            }
        }
    }
}

/// A energia pretendida da seção, de 0 a 1, como uma barra curta.
private struct BarraDeEnergia: View {
    let valor: Double

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.quaternary)
            Capsule().fill(.tint).frame(width: 72 * max(0, min(1, valor)))
        }
        .frame(width: 72, height: 6)
        .accessibilityLabel("Energia \(Int((valor * 100).rounded())) por cento")
    }
}
