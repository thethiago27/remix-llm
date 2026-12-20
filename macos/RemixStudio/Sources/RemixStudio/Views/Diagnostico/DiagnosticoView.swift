import RemixCore
import SwiftUI

/// Diagnóstico (tarefa 31.1): as métricas v2 do render por seção e por compasso, sobre a forma de onda, e o relatório do verificador (33.7); com o
/// planejador v2 (40.6), os achados do lint com o link para a skill, as skills carregadas, o consumo do orçamento e os vereditos de áudio. A conta
/// fica no `DiagnosticoDoRender`, no `Verificador` e no `ResumoDaSessaoV2` (com teste); aqui só se desenha.
struct DiagnosticoView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        if estudio.diagnostico != nil || !estudio.sessoesV2.isEmpty {
            SecaoDaArea("Diagnóstico do render") {
                if let d = estudio.diagnostico {
                    Grid(alignment: .leading, horizontalSpacing: Tema.medio, verticalSpacing: Tema.espacoPequeno) {
                        GridRow {
                            Metrica(rotulo: "LUFS", valor: numero(d.lufsIntegrado, 1))
                            Metrica(rotulo: "True peak", valor: numero(d.truePeakDBTP, 2) + " dBTP")
                        }
                        GridRow {
                            Metrica(rotulo: "PLR", valor: numero(d.plrDB, 1) + " dB")
                            Metrica(rotulo: "LRA", valor: numero(d.lraLU, 1) + " LU")
                        }
                    }
                    if !estudio.procedenciaDosTimbres.isEmpty {
                        let resumo = estudio.procedenciaDosTimbres
                            .sorted { $0.key < $1.key }
                            .map { "\($0.key) (\($0.value.rotuloCurto))" }
                            .joined(separator: " · ")
                        Text("Timbres: \(resumo)")
                            .font(Tema.legenda)
                            .foregroundStyle(.secondary)
                    }
                    if let trava = estudio.renderAtual?.trava, !trava.itens.isEmpty {
                        TravaDeSonsView(trava: trava)
                    }
                    if let m = d.masterEstudio {
                        Text("Master estúdio (\(m.perfil)): largura \(String(format: "%.2f", m.largura)) · cola \(String(format: "%.2f", m.cola)) · spread \(String(format: "%.2f×", m.fatorSpread)) · correlação \(String(format: "%.2f→%.2f", m.correlacaoAntes, m.correlacaoDepois)) · release \(String(format: "%.0f ms", m.releaseEstagio2Ms)) · pico \(String(format: "%.1f dB", m.reducaoPicoDb))")
                            .font(Tema.legenda)
                        if m.ganhosMatchEqDb.count == 6 {
                            let bandas = ["60 Hz", "150 Hz", "380 Hz", "1.1 kHz", "3.5 kHz", "9.5 kHz"]
                            let ganhos = zip(bandas, m.ganhosMatchEqDb).map { "\($0): \(String(format: "%+.1f", $1)) dB" }.joined(separator: " · ")
                            Text("Match EQ: \(ganhos)")
                                .font(Tema.legenda)
                                .foregroundStyle(.secondary)
                        }
                    }
                    PorCompassoView(diagnostico: d, picos: estudio.formaDeOnda, duracao: estudio.duracaoDoRemix)
                        .frame(height: 150)
                    legenda
                    ScrollView(.horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: Tema.espaco, verticalSpacing: 3) {
                        GridRow {
                            ForEach(["Seção", "LUFS", "ST p50", "Limiter p95", "Grave/pico", "Emendas", "Ataques p90", "Impacto (LU · grave · fluxo)"], id: \.self) {
                                Text($0).font(Tema.legenda).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(d.secoes) { s in
                            GridRow {
                                Text(s.nome)
                                Text(numero(s.lufsIntegrado, 1))
                                Text(numero(s.shortTermP50, 1))
                                Text(s.limiterReducaoP95Db.map { String(format: "%.1f dB", $0) } ?? "-")
                                Text(s.graveParcelaDoPico.map { String(format: "%.0f%%", $0 * 100) } ?? "-")
                                Text(s.emendasQuedaDb.map { String(format: "%.1f dB", $0) } ?? "-")
                                Text(s.ataquesAtrasoP90Ms.map { String(format: "%.0f ms", $0) } ?? "-")
                                Text(impacto(s))
                            }
                            .font(Tema.numeroPequeno)
                        }
                    }
                    .padding(.bottom, Tema.micro)
                    }
                    Divider()
                    VerificadorView(relatorio: estudio.relatorioDoVerificador)
                }
                PlanejadorV2View()
            }
        }
    }

    /// O planejador v2: os achados do lint, cada sessão (a parada, as skills, o consumo e os vereditos de áudio) e as skills fora do catálogo.
    private struct PlanejadorV2View: View {
        @Environment(EstudioStore.self) private var estudio
        @Environment(\.openWindow) private var abrirJanela

        var body: some View {
            Divider()
            if estudio.sessoesV2.isEmpty {
                Text("Lint, skills e orçamento do LLM: só com o planejador Gemini v2 ou Claude.").font(.callout).foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("Lint musical")
                    Spacer()
                    Text(resumoDoLint).foregroundStyle(.secondary)
                }
                .font(.callout)
                ForEach(Array(estudio.lint.enumerated()), id: \.offset) { _, achado in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(achado.severidade == .sugestao ? "sugestão" : achado.severidade.rawValue)
                                .foregroundStyle(achado.severidade == .forte ? Color.orange : .secondary)
                            Text(achado.regra).monospaced()
                            Text(achado.secoes.isEmpty ? "plano inteiro" : "seções \(achado.secoes.map(String.init).joined(separator: ", "))")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(achado.skill) {
                                estudio.skillEmFoco = FocoDaSkill(nome: achado.nomeDaSkill, ancora: achado.ancoraDaSkill)
                                abrirJanela(id: JanelaSkills.id)
                            }
                            .buttonStyle(.link)
                            .help("Abrir a skill neste título (Ajuda ▸ Skills)")
                        }
                        Text(achado.explicacao)
                    }
                    .font(Tema.legenda)
                }
                ForEach(Array(estudio.sessoesV2.enumerated()), id: \.offset) { _, sessao in
                    SessaoV2View(sessao: sessao)
                }
            }
            ForEach(estudio.skillsForaDoCatalogo, id: \.nome) { fora in
                Label(fora.mensagem, systemImage: "exclamationmark.triangle").font(Tema.legenda).foregroundStyle(.orange)
            }
        }

        private var resumoDoLint: String {
            guard !estudio.lint.isEmpty else { return "nenhum achado" }
            return SeveridadeDoLint.allCases.map { s in
                "\(estudio.lint.filter { $0.severidade == s }.count) \(s == .sugestao ? "sugestão" : s.rawValue)"
            }.joined(separator: " · ")
        }
    }

    private struct SessaoV2View: View {
        let sessao: ResumoDaSessaoV2

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text((sessao.papel == .planejamento ? "Sessão do " : "Revisão do ") + sessao.nomeDoPlanejador)
                    Spacer()
                    Text("\(sessao.motivoDaParada.descricao) · plano do registro \(sessao.registro) de \(sessao.registros)").foregroundStyle(.secondary)
                }
                .font(.callout)
                Text("Skills: " + sessao.skills.map { "\($0.nome) \($0.versao)" }.joined(separator: ", ")).font(Tema.legenda)
                Grid(alignment: .leading, horizontalSpacing: Tema.espaco, verticalSpacing: 1) {
                    ForEach(Array(sessao.consumo.enumerated()), id: \.offset) { _, item in
                        GridRow {
                            Text(item.rotulo)
                            Text("\(item.usadas) de \(item.limite)").font(Tema.numero)
                            ProgressView(value: Double(item.usadas), total: Double(max(1, item.limite))).frame(width: 90)
                        }
                    }
                }
                .font(Tema.legenda)
                if let motivo = sessao.audioDesligado {
                    Text("Áudio desligado nesta sessão: \(motivo)").font(Tema.legenda).foregroundStyle(.orange)
                }
                ForEach(Array(sessao.vereditosDeAudio.enumerated()), id: \.offset) { _, veredito in
                    Text("Veredito do áudio (\(veredito.idDaChamada)): \(veredito.texto)").font(Tema.legenda)
                }
                if !sessao.vereditosDeAudio.isEmpty {
                    Text("Os vereditos de áudio ficam só aqui: nenhum portão, reparo ou aprovação depende deles.")
                        .font(Tema.legenda).foregroundStyle(.secondary)
                }
            }
        }
    }

    private struct VerificadorView: View {
        let relatorio: RelatorioDoVerificador?

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Verificador")
                    Spacer()
                    Text(resumo).foregroundStyle(.secondary)
                }
                .font(.callout)
                ForEach(Array((relatorio?.portoes ?? []).enumerated()), id: \.offset) { _, p in
                    Text("\(p.id) · seções \(p.secoes.map(String.init).joined(separator: ", ")) · \(p.valor.map { String(format: "%.2f", $0) } ?? "-")"
                         + " contra \(p.limiar ?? "-") \(p.valorDoLimiar.map { String(format: "%.2f", $0) } ?? "")")
                        .font(Tema.legenda).foregroundStyle(p.reprova ? .orange : .secondary)
                }
                ForEach(Array((relatorio?.reparosAplicados ?? []).enumerated()), id: \.offset) { _, r in
                    Text("Reparo (\(r.portao)): \(r.edicao)").font(Tema.legenda)
                }
            }
        }

        private var resumo: String {
            guard let relatorio else { return "não rodou neste render" }
            let avisos = relatorio.portoes.filter { !$0.reprova }.count, reprovados = relatorio.portoes.filter(\.reprova).count
            return "\(relatorio.aprovado ? "aprovado" : "reprovado") · \(reprovados) reprovado(s), \(avisos) aviso(s) · \(relatorio.rodadasDeReparo) rodada(s) de reparo"
        }
    }

    /// Requisito 18.6: exibe os loops por seção e o timbre por instrumento a partir da Trava de Sons do render aberto.
    private struct TravaDeSonsView: View {
        let trava: TravaDeSons

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                Text("Sons do Catálogo (Trava \(trava.assinaturaCatalogo.prefix(8)))")
                    .font(.callout)
                if let porSecao = trava.loopsPorSecao, !porSecao.isEmpty {
                    ForEach(porSecao.keys.sorted(), id: \.self) { secao in
                        let ids = porSecao[secao] ?? []
                        let descricoes = ids.compactMap { id -> String? in
                            guard let item = trava.item(id: id) else { return id }
                            let nome = item.nome ?? item.id
                            let papel = item.papel?.rawValue ?? "loop"
                            let est = item.esticamento.map { String(format: "%.2f×", $0) } ?? "-"
                            return "\(nome) [\(papel), \(est)]"
                        }
                        if !descricoes.isEmpty {
                            Text("• \(secao): \(descricoes.joined(separator: " · "))")
                                .font(Tema.legenda)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let timbres = trava.timbresResolvidos, !timbres.isEmpty {
                    let itens = timbres.keys.sorted().map { chave -> String in
                        let id = timbres[chave] ?? "sintese"
                        if id == "sintese" { return "\(chave): síntese" }
                        let fonte = trava.item(id: id)?.fonte.rotulo ?? "catálogo"
                        return "\(chave): \(id) (\(fonte))"
                    }
                    Text("Timbres travados: \(itens.joined(separator: " · "))")
                        .font(Tema.legenda)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var legenda: some View {
        HStack(spacing: Tema.espaco) {
            Label("SMR da voz (1,6–4 kHz), por compasso", systemImage: "square.fill").foregroundStyle(.blue)
            Label("choque harmônico, por compasso", systemImage: "circle.fill").foregroundStyle(.orange)
        }
        .font(Tema.legenda)
    }

    private func impacto(_ s: DiagnosticoDoRender.Secao) -> String {
        guard let lu = s.impactoLU else { return "-" }
        return String(format: "%+.1f LU · %@ dB · %@", lu, s.impactoGraveDB.map { String(format: "%+.1f", $0) } ?? "-", s.impactoFluxo.map { String(format: "%+.2f", $0) } ?? "-")
    }

    private func numero(_ x: Double?, _ casas: Int) -> String {
        guard let x, x.isFinite else { return "-" }
        return String(format: "%.\(casas)f", x)
    }
}

/// A forma de onda com uma faixa por seção e, por compasso, uma barra do SMR da voz e um ponto do choque (escalas fixas: SMR de -12 a +12 dB, choque de 0 a 1).
private struct PorCompassoView: View {
    let diagnostico: DiagnosticoDoRender
    let picos: [Float]
    let duracao: Double

    private static let smrMaximoDB = 12.0

    var body: some View {
        Canvas { contexto, tamanho in
            let total = duracao > 0 ? duracao : (diagnostico.secoes.last?.fimS ?? 1)
            func x(_ s: Double) -> CGFloat { tamanho.width * CGFloat(s / total) }
            let meio = tamanho.height / 2
            if !picos.isEmpty {
                let largura = tamanho.width / CGFloat(picos.count)
                var caminho = Path()
                for (i, pico) in picos.enumerated() {
                    let altura = max(0.5, CGFloat(min(1, pico)) * meio * 0.55)
                    caminho.addRect(CGRect(x: CGFloat(i) * largura, y: meio - altura, width: max(1, largura - 0.5), height: altura * 2))
                }
                contexto.fill(caminho, with: .color(.secondary.opacity(0.35)))
            }
            for (i, secao) in diagnostico.secoes.enumerated() {
                let faixa = CGRect(x: x(secao.inicioS), y: 0, width: max(1, x(secao.fimS) - x(secao.inicioS)), height: tamanho.height)
                if i % 2 == 0 { contexto.fill(Path(faixa), with: .color(.accentColor.opacity(0.07))) }
                contexto.draw(Text(secao.nome).font(.caption2), at: CGPoint(x: faixa.minX + 3, y: 6), anchor: .leading)
            }
            for c in diagnostico.compassos {
                let esquerda = x(c.inicioS), largura = max(1, x(c.fimS) - x(c.inicioS) - 1)
                if let smr = c.smrDb {
                    let altura = CGFloat(min(1, abs(smr) / Self.smrMaximoDB)) * meio * 0.9
                    let retangulo = CGRect(x: esquerda, y: smr >= 0 ? meio - altura : meio, width: largura, height: max(1, altura))
                    contexto.fill(Path(retangulo), with: .color(smr >= 0 ? .blue.opacity(0.75) : .red.opacity(0.75)))
                }
                if let choque = c.choque {
                    let y = tamanho.height - 8 - CGFloat(min(1, max(0, choque))) * (tamanho.height - 24)
                    contexto.fill(Path(ellipseIn: CGRect(x: esquerda + largura / 2 - 3, y: y - 3, width: 6, height: 6)), with: .color(.orange))
                }
            }
            contexto.fill(Path(CGRect(x: 0, y: meio, width: tamanho.width, height: 0.5)), with: .color(.secondary))
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }
}
