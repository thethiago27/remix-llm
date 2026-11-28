import RemixCore
import SwiftUI

/// O resumo estatístico, depois de revelada a sessão. É a única tela que lê a origem dos estímulos.
struct ABResumoView: View {
    @Environment(AppStore.self) private var store
    @State private var sintomaAlvo: Criterio = .grave
    @State private var confirmada = false

    var body: some View {
        let ab = store.ab
        ScrollView {
            VStack(alignment: .leading, spacing: Tema.margem) {
                HStack {
                    Text("Resumo").font(Tema.titulo)
                    Spacer()
                    Button("Voltar ao início") { Task { await ab.voltarAoInicio() } }
                }
                if let sessao = ab.sessao, let resumo = ab.resumo {
                    comparacao(sessao)
                    if let abx = resumo.abx { paridade(abx) } else { tabela(resumo) }
                    notas(resumo)
                    if resumo.tipo == .preferencia { decisao(ab) }
                    ensaios(sessao)
                }
            }
            .padding(Tema.margem)
        }
    }

    private func comparacao(_ sessao: SessaoAB) -> some View {
        Cartao(titulo: "O que foi comparado") {
            LabeledContent("Linha de base", value: sessao.comparacao.linhaDeBase.descricao)
            LabeledContent("Candidata", value: sessao.comparacao.candidata.descricao)
            LabeledContent("Músicas", value: Set(sessao.estimulos.map(\.musica)).sorted().joined(separator: ", "))
            LabeledContent("Semente", value: String(sessao.semente))
        }
    }

    private func paridade(_ abx: ResumoABX) -> some View {
        Cartao(titulo: "ABX") {
            LabeledContent("Acertos", value: "\(abx.acertos) de \(abx.n)")
            LabeledContent("Proporção") { Text(abx.proporcao.map(porcentagem) ?? "—") }
            LabeledContent("IC de 95% (Clopper-Pearson)") { Text(abx.ic95.map(intervalo) ?? "—") }
            LabeledContent("p (acertar tanto ou mais por acaso)") { Text(abx.p, format: .number.precision(.fractionLength(4))) }
            HStack {
                Image(systemName: abx.aprovada ? "checkmark.seal.fill" : "xmark.seal.fill").foregroundStyle(abx.aprovada ? .green : .red)
                Text(abx.aprovada
                     ? "Não distinguiu acima do acaso (α = 0,05). Isso não prova igualdade: a paridade também exige as tolerâncias numéricas."
                     : "Distinguiu acima do acaso. A diferença é defeito da porta e deve ser investigada, mesmo que o nativo pareça melhor.")
            }
        }
    }

    private func tabela(_ resumo: ResumoAB) -> some View {
        Cartao(titulo: "Preferência da candidata, por critério") {
            Grid(alignment: .trailing, horizontalSpacing: Tema.espaco, verticalSpacing: Tema.espacoPequeno) {
                GridRow {
                    Text("Critério").gridColumnAlignment(.leading)
                    Text("Vitórias"); Text("Derrotas"); Text("Empates"); Text("Proporção"); Text("IC 95%"); Text("p melhora"); Text("p piora")
                }
                .font(Tema.legenda.weight(.semibold)).foregroundStyle(.secondary)
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(Criterio.allCases, id: \.self) { criterio in
                    if let r = resumo.criterios[criterio] {
                        GridRow {
                            Text(criterio == .geral ? "Geral" : criterio.rawValue.capitalized).gridColumnAlignment(.leading)
                            Text("\(r.vitorias)"); Text("\(r.derrotas)"); Text("\(r.empates)")
                            Text(r.proporcao.map(porcentagem) ?? "—")
                            Text(r.ic95.map(intervalo) ?? "—")
                            Text(r.n > 0 ? r.pMelhora.formatted(.number.precision(.fractionLength(3))) : "—")
                                .bold(r.n > 0 && r.pMelhora <= 0.05).foregroundStyle(r.n > 0 && r.pMelhora <= 0.05 ? .green : .primary)
                            Text(r.n > 0 ? r.pPiora.formatted(.number.precision(.fractionLength(3))) : "—")
                                .bold(r.n > 0 && r.pPiora <= 0.05).foregroundStyle(r.n > 0 && r.pPiora <= 0.05 ? .red : .primary)
                        }
                        .font(Tema.numero)
                    }
                }
            }
            Text("Empates ficam fora de n. p é a cauda exata da binomial com p = 0,5.").font(Tema.legenda).foregroundStyle(.secondary)
        }
    }

    private func notas(_ resumo: ResumoAB) -> some View {
        Cartao(titulo: "Confiabilidade da sessão") {
            LabeledContent("Ensaios contados", value: "\(resumo.ensaiosContados)")
            LabeledContent("Consistência entre repetições") { Text(resumo.consistencia.map(porcentagem) ?? "sem pares repetidos") }
            LabeledContent(resumo.tipo == .abx ? "Viés de lado nos controles (A)" : "Viés de lado nos controles (X)") {
                Text(resumo.viesDeLado.map(porcentagem) ?? "sem controles respondidos")
            }
            if resumo.semResposta > 0 { LabeledContent("Sem resposta", value: "\(resumo.semResposta)") }
            if resumo.descartados > 0 {
                Label("\(resumo.descartados) ensaio(s) descartado(s): faltam os arquivos de um estímulo.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func decisao(_ ab: ControladorAB) -> some View {
        Cartao(titulo: "Aprovar a correção?") {
            Picker("Sintoma-alvo", selection: $sintomaAlvo) {
                ForEach(Criterio.sintomas, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            Toggle("Vi o resumo e confirmo a aprovação", isOn: $confirmada)
            if let decisao = ab.decidir(sintomaAlvo: sintomaAlvo, confirmadaPeloOuvinte: confirmada) {
                if decisao.aprovada {
                    Label("Aprovada: a candidata vence no sintoma-alvo e nenhum outro piora.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                } else {
                    ForEach(decisao.motivos, id: \.self) { Label($0, systemImage: "xmark.circle").foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func ensaios(_ sessao: SessaoAB) -> some View {
        DisclosureGroup("Ensaio por ensaio") {
            VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                ForEach(sessao.ensaios, id: \.indice) { e in
                    Text(linha(e, sessao)).font(Tema.numero).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func linha(_ e: EnsaioAB, _ s: SessaoAB) -> String {
        func origem(_ id: String?) -> String { id.flatMap(s.estimulo)?.origem.descricao ?? "?" }
        let lados = s.tipo == .preferencia ? "X = \(origem(e.x)), Y = \(origem(e.y))" : "A = \(origem(e.a)), B = \(origem(e.b)), X = \(origem(e.x))"
        let resposta: String
        if let r = e.resposta {
            resposta = s.tipo == .abx ? "disse X = \(r.xE?.rawValue.uppercased() ?? "?")" : "geral: \(r.preferido?.rawValue.uppercased() ?? "sem preferência")"
        } else {
            resposta = "sem resposta"
        }
        return "\(e.indice). \(e.controle ? "[controle] " : "")\(lados) → \(resposta)"
    }

    private func porcentagem(_ x: Double) -> String { x.formatted(.percent.precision(.fractionLength(0))) }
    private func intervalo(_ i: ClosedRange<Double>) -> String { "\(porcentagem(i.lowerBound)) a \(porcentagem(i.upperBound))" }
}
