import RemixCore
import SwiftUI

/// Painel da letra na Tela de Análise (feature da Letra, 11.1): a Letra Alinhada por seção (origem, idioma, como; Ganchos e palavras incertas
/// destacados), o editor da Letra Colada (colar/editar/remover, limite de 20.000 caracteres) e o seletor de idioma. Mostra o aviso quando a Chave
/// está desligada em Ajustes ▸ Qualidade e dicas de como obter a letra.
struct LetraView: View {
    @Environment(EstudioStore.self) private var estudio
    @State private var texto = ""

    /// Idiomas oferecidos no seletor: comuns + o já fixado, se diferente. A lista completa dos instalados fica em Ajustes ▸ Modelos.
    private static let idiomasComuns = ["pt-BR", "en-US", "es-ES", "fr-FR", "de-DE", "it-IT", "ja-JP"]

    var body: some View {
        if estudio.projeto != nil {
            SecaoDaArea("Letra") {
                seletorDeIdioma
            } conteudo: {
                if !estudio.letraLigada {
                    rotulo("A letra está desligada em Ajustes ▸ Qualidade; o planejador não vai recebê-la.")
                }
                if let letra = estudio.letra {
                    cabecalho(letra)
                    corpo(letra)
                } else {
                    rotulo("Nenhuma letra ainda. Cole a letra abaixo, ou rode a análise para transcrever a voz (quando houver vocal).")
                }
                editorDaColada
            }
        }
    }

    // MARK: Cabeçalho e corpo

    private func cabecalho(_ letra: LetraAlinhada) -> some View {
        var partes = ["origem \(origem(letra.origem))", "idioma \(letra.idioma.isEmpty ? "—" : letra.idioma)", "como \(como(letra.comoEscolhido))"]
        if let c = letra.confiancaMedia { partes.append("confiança \(String(format: "%.2f", c))") }
        if let f = letra.fracaoAncorada { partes.append("ancoradas \(Int((f * 100).rounded()))%") }
        return rotulo(partes.joined(separator: " · "))
    }

    @ViewBuilder
    private func corpo(_ letra: LetraAlinhada) -> some View {
        if letra.semTempos {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(letra.linhas) { linha in linhaView(linha) }
            }
        } else {
            VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                ForEach(secoesComLetra(letra), id: \.id) { grupo in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tituloDaSecao(grupo.id)).font(Tema.legenda).foregroundStyle(.secondary)
                        ForEach(grupo.linhas) { linha in linhaView(linha) }
                    }
                }
            }
        }
    }

    /// Uma linha: as palavras, incertas em laranja; um selo com o id do Gancho quando a linha pertence a um refrão.
    private func linhaView(_ linha: LinhaDaLetra) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let g = linha.gancho {
                Text(g).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.separator))
            }
            if linha.palavras.isEmpty {
                Text(linha.texto)
            } else {
                WrapHStack(linha.palavras) { palavra in
                    Text(palavra.texto).foregroundStyle(palavra.incerta ? Color.orange : Color.primary)
                }
            }
        }
    }

    // MARK: Controles

    private var seletorDeIdioma: some View {
        let idiomas = Self.idiomasComuns + (estudio.idiomaDaLetra.map { Self.idiomasComuns.contains($0) ? [] : [$0] } ?? [])
        return Picker("Idioma da letra", selection: Binding(
            get: { estudio.idiomaDaLetra ?? "auto" },
            set: { novo in Task { await estudio.definirIdiomaDaLetra(novo == "auto" ? nil : novo) } }
        )) {
            Text("Automático").tag("auto")
            ForEach(idiomas, id: \.self) { Text($0).tag($0) }
        }
        .pickerStyle(.menu)
        .controlSize(.small)
        .fixedSize()
    }

    private var editorDaColada: some View {
        VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
            Text("Letra colada (opcional)").font(Tema.legenda).foregroundStyle(.secondary)
            TextEditor(text: $texto)
                .font(.callout).frame(minHeight: 96)
                .scrollContentBackground(.hidden)
                .padding(Tema.micro)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: Tema.raio))
                .overlay(RoundedRectangle(cornerRadius: Tema.raio).strokeBorder(.separator))
                .frame(maxWidth: 680)
            HStack {
                let excede = texto.count > EstudioStore.limiteDaLetraColada
                Text(excede ? "\(texto.count)/\(EstudioStore.limiteDaLetraColada) — passou do limite" : "\(texto.count)/\(EstudioStore.limiteDaLetraColada)")
                    .font(.caption2).foregroundStyle(excede ? .red : .secondary)
                Spacer()
                Button("Remover") { Task { await estudio.removerLetra(); texto = "" } }
                    .disabled(estudio.letraColadaAtual.isEmpty)
                Button("Salvar letra") { Task { await estudio.colarLetra(texto) } }
                    .disabled(excede)
            }
            .frame(maxWidth: 680)
        }
        .task(id: estudio.projeto?.id) { texto = estudio.letraColadaAtual }
    }

    // MARK: Helpers

    private struct GrupoDeSecao: Identifiable { let id: String; let linhas: [LinhaDaLetra] }

    private func secoesComLetra(_ letra: LetraAlinhada) -> [GrupoDeSecao] {
        var ordem: [String] = []
        var por: [String: [LinhaDaLetra]] = [:]
        for linha in letra.linhas {
            let id = linha.secao ?? "—"
            if por[id] == nil { ordem.append(id) }
            por[id, default: []].append(linha)
        }
        return ordem.map { GrupoDeSecao(id: $0, linhas: por[$0] ?? []) }
    }

    private func tituloDaSecao(_ id: String) -> String {
        guard id != "—" else { return "Sem seção" }
        if let rotulo = estudio.analise?.secoes.first(where: { $0.id == id })?.rotulo { return "\(id) (\(rotulo))" }
        return id
    }

    private func rotulo(_ texto: String) -> some View { Text(texto).font(Tema.legenda).foregroundStyle(.secondary) }

    private func origem(_ o: OrigemDaLetra) -> String {
        switch o { case .transcrita: "transcrita"; case .colada: "colada (corrigida)"; case .coladaSemTempos: "colada (sem tempos)" }
    }

    private func como(_ c: ComoEscolhido) -> String {
        switch c { case .fixado: "idioma fixado"; case .coladaDominante: "língua da colada"; case .trechoDeTeste: "trecho de teste"; case .unico: "único" }
    }
}

/// Um HStack que quebra em várias linhas (para as palavras de uma linha da letra).
private struct WrapHStack<Item, Conteudo: View>: View {
    let itens: [Item]
    let conteudo: (Item) -> Conteudo

    init(_ itens: [Item], @ViewBuilder conteudo: @escaping (Item) -> Conteudo) {
        self.itens = itens
        self.conteudo = conteudo
    }

    var body: some View {
        // Layout simples por fluxo; para letras curtas por linha, um HStack com quebra via FlowLayout nativo.
        FlowLayout(spacing: 4) {
            ForEach(Array(itens.enumerated()), id: \.offset) { _, item in conteudo(item) }
        }
    }
}

/// Layout de fluxo que quebra para a próxima linha quando não cabe (SwiftUI Layout, macOS 13+).
private struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let largura = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, alturaLinha: CGFloat = 0
        for sub in subviews {
            let t = sub.sizeThatFits(.unspecified)
            if x + t.width > largura, x > 0 { x = 0; y += alturaLinha + spacing; alturaLinha = 0 }
            x += t.width + spacing
            alturaLinha = max(alturaLinha, t.height)
        }
        return CGSize(width: largura == .infinity ? x : largura, height: y + alturaLinha)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, alturaLinha: CGFloat = 0
        for sub in subviews {
            let t = sub.sizeThatFits(.unspecified)
            if x + t.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += alturaLinha + spacing; alturaLinha = 0 }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(t))
            x += t.width + spacing
            alturaLinha = max(alturaLinha, t.height)
        }
    }
}
