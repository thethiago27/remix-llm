import AppKit
import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Inspetor ▸ Plano: o plano da versão atual em JSON (Formatar, Validar, "Aplicar e renderizar", Importar) ou a partitura, os avisos e o
/// histórico de versões. A faixa clicável das seções, que monta o preview parcial, fica na área principal (`ArranjoDoRemixView`).
struct EditorDoPlanoView: View {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @State private var selecao: TextSelection?
    @State private var aba = Aba.json

    enum Aba: String, CaseIterable, Identifiable {
        case json = "JSON"
        case partitura = "Partitura"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            Picker("Mostrar", selection: $aba) {
                ForEach(Aba.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            if aba == .partitura {
                ScrollView { PartituraView().frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                editor
            }
            historico
        }
    }

    @ViewBuilder private var editor: some View {
        @Bindable var estudio = estudio
        AvisoDePlanoAntigo()
        TextEditor(text: $estudio.textoDoPlano, selection: $selecao)
            .font(Tema.codigo)
            .frame(minHeight: 220, maxHeight: .infinity)
            .scrollContentBackground(.hidden)
            .padding(Tema.micro)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: Tema.raio))
            .overlay(RoundedRectangle(cornerRadius: Tema.raio).strokeBorder(.separator))
            .overlay {
                if estudio.textoDoPlano.isEmpty {
                    Text("Sem plano ainda. Ele aparece depois de planejar.").font(Tema.legenda).foregroundStyle(.secondary)
                }
            }
        HStack {
            Button("Formatar") { estudio.formatarPlano() }
            Button("Validar") { posicionar(estudio.validarPlano()) }
            Spacer()
            Menu {
                Button("Importar plano em JSON…") { importar() }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Mais ações do plano")
        }
        .controlSize(.small)
        Button("Aplicar e renderizar") { estudio.aplicarERenderizar(); posicionar(estudio.verificacao) }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .disabled(estudio.ocupado || autoMix.isBusy || estudio.textoDoPlano.isEmpty)
        verificacao
        if !estudio.avisos.isEmpty {
            VStack(alignment: .leading, spacing: Tema.micro) {
                Text("Avisos").font(Tema.secao)
                ForEach(estudio.avisos, id: \.self) { Label($0, systemImage: "info.circle").font(Tema.legenda) }
            }
        }
    }

    @ViewBuilder private var verificacao: some View {
        switch estudio.verificacao {
        case .jsonInvalido(let mensagem, _, _)?:
            Estado(tipo: .erro, texto: mensagem)
        case .reprovado(let erros)?:
            VStack(alignment: .leading, spacing: Tema.micro) {
                Estado(tipo: .erro, texto: "O plano não passou na validação; nada foi renderizado.")
                ForEach(erros, id: \.self) { Text($0).font(Tema.legenda) }
            }
        case .aprovado?:
            Estado(tipo: .ok, texto: "Plano válido.")
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private var historico: some View {
        if let projeto = estudio.projeto, !projeto.versoesDoPlano.isEmpty {
            DisclosureGroup("Versões do plano (\(projeto.versoesDoPlano.count))") {
                VStack(alignment: .leading, spacing: Tema.micro) {
                    ForEach(projeto.versoesDoPlano.reversed(), id: \.numero) { versao in
                        HStack(alignment: .firstTextBaseline) {
                            Text(String(format: "%04d", versao.numero)).font(Tema.numeroPequeno)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(versao.origem.rawValue + (versao.modelo.map { " · \($0)" } ?? ""))
                                Text(versao.criadoEm.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if versao.numero == projeto.versaoAtual {
                                Text("Atual").foregroundStyle(.secondary)
                            } else {
                                Button("Usar") { Task { await estudio.usarVersao(versao.numero) } }.controlSize(.small)
                            }
                        }
                        .font(Tema.legenda)
                    }
                }
                .padding(.top, Tema.micro)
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

/// O arranjo do remix na área principal: as seções do plano em proporção dos compassos. Clicar liga ou desliga a seção no preview parcial
/// ("ouvir uma seção antes de gerar a música inteira").
struct ArranjoDoRemixView: View {
    @Environment(EstudioStore.self) private var estudio

    private var escolhidas: Set<Int> {
        Set(estudio.opcoes.secoes.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
    }

    var body: some View {
        let secoes = estudio.secoesDoPlano
        if !secoes.isEmpty {
            VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                GeometryReader { geo in
                    let total = max(1, secoes.reduce(0) { $0 + $1.compassos })
                    HStack(spacing: 2) {
                        ForEach(Array(secoes.enumerated()), id: \.offset) { i, secao in
                            let ligada = escolhidas.contains(i + 1)
                            Button { estudio.alternarSecaoDoPreview(i + 1) } label: {
                                let largura = max(14, geo.size.width * CGFloat(secao.compassos) / CGFloat(total) - 2)
                                VStack(alignment: .leading, spacing: 1) {
                                    // bloco estreito fica só com a cor; o nome e os compassos vão para a dica
                                    if largura >= 44 {
                                        Text(secao.nome).font(.caption.weight(.semibold)).lineLimit(1)
                                        Text("\(secao.compassos) c").font(Tema.numeroPequeno).foregroundStyle(ligada ? .white.opacity(0.85) : .secondary)
                                    }
                                }
                                .padding(.horizontal, Tema.micro + 2)
                                .frame(width: largura, height: geo.size.height, alignment: .leading)
                                .foregroundStyle(ligada ? .white : .primary)
                                .background(ligada ? Color.accentColor : Color.secondary.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 4))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Seção \(i + 1): \(secao.nome), \(secao.compassos) compassos, fonte \(secao.fonte.isEmpty ? "–" : secao.fonte), voz \(secao.vocal.rawValue)")
                            .accessibilityAddTraits(ligada ? .isSelected : [])
                        }
                    }
                }
                .frame(height: 40)
                Ajuda(escolhidas.isEmpty
                      ? "Clique nas seções para ouvir só elas no próximo render (preview parcial)."
                      : "Preview parcial: seções \(escolhidas.sorted().map(String.init).joined(separator: ", ")). Clique de novo para tirar.")
            }
        }
    }
}

/// O plano aberto usa instrumentos que saíram do app: o áudio já renderizado continua tocando, e um render novo pede outro plano.
struct AvisoDePlanoAntigo: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        let partes = estudio.partesRemovidasDoPlano
        if !partes.isEmpty {
            Aviso(texto: "Este plano usa instrumentos que saíram do app (\(partes.joined(separator: ", "))). O áudio já renderizado continua valendo; "
                  + "para renderizar de novo, gere outro plano.")
        }
    }
}
