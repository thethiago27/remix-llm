import AppKit
import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Plano: timeline clicável (monta o preview parcial), editor JSON com Formatar, Validar e "Aplicar e renderizar", avisos,
/// histórico de versões e Importar plano JSON.
struct PlanoView: View {
    @Environment(EstudioStore.self) private var estudio
    @State private var selecao: TextSelection?
    @State private var aba = Aba.json

    /// A aba do cartão: o editor do plano em JSON ou a partitura da versão atual (tarefa 46.3).
    enum Aba: String, CaseIterable, Identifiable {
        case json = "Plano JSON"
        case partitura = "Partitura"
        var id: String { rawValue }
    }

    var body: some View {
        Cartao(titulo: "Plano") {
            Picker("Aba", selection: $aba) {
                ForEach(Aba.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 260)
            TimelineDoPlano(secoes: estudio.secoesDoPlano, escolhidas: escolhidas) { estudio.alternarSecaoDoPreview($0) }
            if aba == .partitura {
                PartituraView()
            } else {
                editor
            }
            historico
        }
    }

    @ViewBuilder private var editor: some View {
        @Bindable var estudio = estudio
        TextEditor(text: $estudio.textoDoPlano, selection: $selecao)
            .font(.system(.caption, design: .monospaced))
            .frame(minHeight: 180, maxHeight: 360)
            .scrollContentBackground(.hidden)
            .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        HStack {
            Button("Formatar") { estudio.formatarPlano() }
            Button("Validar") { posicionar(estudio.validarPlano()) }
            Button("Aplicar e renderizar") { estudio.aplicarERenderizar(); posicionar(estudio.verificacao) }
                .buttonStyle(.borderedProminent).disabled(estudio.ocupado || estudio.textoDoPlano.isEmpty)
            Spacer()
            Button("Importar plano JSON…") { importar() }
        }
        verificacao
        if !estudio.avisos.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Avisos").font(Tema.legenda).foregroundStyle(.secondary)
                ForEach(estudio.avisos, id: \.self) { Label($0, systemImage: "info.circle").font(.callout) }
            }
        }
    }

    private var escolhidas: Set<Int> {
        Set(estudio.opcoes.secoes.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
    }

    @ViewBuilder private var verificacao: some View {
        switch estudio.verificacao {
        case .jsonInvalido(let mensagem, _, _)?:
            Label(mensagem, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        case .reprovado(let erros)?:
            VStack(alignment: .leading, spacing: 2) {
                Text("O plano não passou na validação; nada foi renderizado.").foregroundStyle(.red)
                ForEach(erros, id: \.self) { Label($0, systemImage: "xmark.circle").font(.callout) }
            }
        case .aprovado?:
            Label("Plano válido.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private var historico: some View {
        if let projeto = estudio.projeto, !projeto.versoesDoPlano.isEmpty {
            DisclosureGroup("Histórico de versões (\(projeto.versoesDoPlano.count))") {
                ForEach(projeto.versoesDoPlano.reversed(), id: \.numero) { versao in
                    HStack {
                        Text(String(format: "%04d", versao.numero)).font(Tema.numero)
                        Text(versao.origem.rawValue)
                        if let modelo = versao.modelo { Text(modelo).foregroundStyle(.secondary) }
                        Text(versao.criadoEm.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                        Spacer()
                        if versao.numero == projeto.versaoAtual {
                            Text("atual").font(Tema.legenda).foregroundStyle(.secondary)
                        } else {
                            Button("Usar esta") { Task { await estudio.usarVersao(versao.numero) } }.controlSize(.small)
                        }
                    }
                    .font(.callout)
                }
            }
        }
    }

    /// JSON malformado: o cursor vai para a linha e a coluna do erro.
    private func posicionar(_ resultado: EditorDoPlano.Verificacao?) {
        guard case .jsonInvalido(_, let linha, let coluna)? = resultado else { return }
        let escalares = Array(estudio.textoDoPlano.unicodeScalars)
        var deslocamento = 0
        var linhaAtual = 1
        while linhaAtual < linha, deslocamento < escalares.count {
            if escalares[deslocamento] == "\n" { linhaAtual += 1 }
            deslocamento += 1
        }
        deslocamento = min(escalares.count, deslocamento + max(0, coluna - 1))
        let indice = estudio.textoDoPlano.unicodeScalars.index(estudio.textoDoPlano.startIndex, offsetBy: deslocamento)
        selecao = TextSelection(insertionPoint: indice)
    }

    private func importar() {
        let painel = NSOpenPanel()
        painel.allowedContentTypes = [.json]
        guard painel.runModal() == .OK, let url = painel.url else { return }
        Task { await estudio.importarPlano(url); posicionar(estudio.verificacao) }
    }
}

/// As seções do plano em proporção dos compassos; clicar liga ou desliga a seção no preview parcial.
private struct TimelineDoPlano: View {
    let secoes: [SecaoDoPlano]
    let escolhidas: Set<Int>
    let aoClicar: (Int) -> Void

    var body: some View {
        if !secoes.isEmpty {
            GeometryReader { geo in
                let total = max(1, secoes.reduce(0) { $0 + $1.compassos })
                HStack(spacing: 1) {
                    ForEach(Array(secoes.enumerated()), id: \.offset) { i, secao in
                        let ligada = escolhidas.contains(i + 1)
                        Button { aoClicar(i + 1) } label: {
                            VStack(spacing: 1) {
                                Text(secao.nome).font(.caption.bold()).lineLimit(1)
                                Text("\(secao.compassos)c").font(.caption2)
                            }
                            .frame(width: max(10, geo.size.width * CGFloat(secao.compassos) / CGFloat(total) - 1), height: geo.size.height)
                            .background(ligada ? Color.accentColor.opacity(0.6) : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .help("Seção \(i + 1): \(secao.nome), fonte \(secao.fonte.isEmpty ? "-" : secao.fonte), vocal \(secao.vocal.rawValue)")
                    }
                }
            }
            .frame(height: 36)
            Text(escolhidas.isEmpty ? "Clique nas seções para montar um preview parcial." : "Preview parcial: seções \(escolhidas.sorted().map(String.init).joined(separator: ", ")).")
                .font(Tema.legenda).foregroundStyle(.secondary)
        }
    }
}
