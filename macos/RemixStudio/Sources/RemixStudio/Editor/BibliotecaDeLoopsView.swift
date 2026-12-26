import RemixCore
import SwiftUI

/// A biblioteca de loops do editor: a busca, os filtros e a lista na ordem do ranqueador, com o que serve à seção escolhida em cima. Cada linha
/// se ouve ali mesmo e vai para a timeline arrastada ou por "Adicionar à seção".
struct BibliotecaDeLoopsView: View {
    let editor: EditorDoRemix
    @State private var escolhido: String?

    var body: some View {
        @Bindable var biblioteca = editor.biblioteca
        VStack(spacing: 0) {
            VStack(spacing: Tema.espacoPequeno) {
                Picker("O que listar", selection: Binding(get: { biblioteca.filtro.tipo }, set: { biblioteca.escolher($0) })) {
                    Text("Loops").tag(TipoDeRecurso.loop)
                    Text("Batidas").tag(TipoDeRecurso.batida)
                }
                .pickerStyle(.segmented).labelsHidden()
                HStack(spacing: Tema.micro) {
                    TextField("Buscar", text: $biblioteca.filtro.texto, prompt: Text("Nome, instrumento, clima…"))
                        .textFieldStyle(.roundedBorder)
                    MenuDeFiltros(biblioteca: biblioteca)
                }
                if biblioteca.filtro.tipo == .batida { Ajuda("Batidas tocam uma vez só: servem para impactos, viradas e reforços.") }
            }
            .padding(Tema.espaco)
            Divider()
            lista
            Divider()
            rodape
        }
        .frame(minHeight: 0, maxHeight: .infinity)
    }

    @ViewBuilder private var lista: some View {
        let biblioteca = editor.biblioteca
        if !biblioteca.pronta {
            ProgressView("Lendo o catálogo…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if biblioteca.vazia {
            ContentUnavailableView("Nenhum loop no catálogo", systemImage: "books.vertical",
                                   description: Text("Ligue os Apple Loops ou uma pasta sua em Ajustes ▸ Timbres e indexe o catálogo."))
        } else if biblioteca.itens.isEmpty {
            ContentUnavailableView {
                Label("Nada com essa busca", systemImage: "magnifyingglass")
            } actions: {
                Button("Limpar a busca") { biblioteca.filtro = FiltroDaBiblioteca(tipo: biblioteca.filtro.tipo) }
            }
        } else {
            List(biblioteca.itens, selection: $escolhido) { item in
                LinhaDeSom(item: item, editor: editor)
                    .draggable(item.id) { Label(item.recurso.nome, systemImage: "waveform").padding(Tema.espacoPequeno) }
                    .contextMenu { menu(item) }
            }
            .listStyle(.inset)
            .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
                if let item = biblioteca.itens.first(where: { ids.contains($0.id) }) { editor.alternar(item) }
            }
        }
    }

    private var rodape: some View {
        @Bindable var biblioteca = editor.biblioteca
        let item = biblioteca.itens.first { $0.id == escolhido }
        let bloqueio = item == nil ? "Escolha um som da lista." : editor.motivoDeNaoAdicionar(item)
        return VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
            Picker("Ouvir", selection: $biblioteca.modoDeOuvir) {
                ForEach(BibliotecaDoEditor.ModoDeOuvir.allCases) { Text($0.rawValue).tag($0) }
            }
            .help("Como os sons tocam na biblioteca: no BPM e no tom do remix, por cima do que está tocando, ou como são no arquivo")
            HStack(spacing: Tema.espacoPequeno) {
                Text(biblioteca.total == 1 ? "1 som" : "\(biblioteca.total) sons").font(Tema.numeroPequeno).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if editor.blocoEscolhido != nil, biblioteca.filtro.tipo == .loop {
                    Button("Trocar") { if let item { editor.trocarOEscolhido(por: item) } }
                        .help("Põe este loop no lugar do loop escolhido na timeline")
                        .disabled(bloqueio != nil)
                }
                Button("Adicionar") { if let item { editor.adicionar(item) } }
                    .help(bloqueio ?? "Adiciona à seção \(editor.secao?.nome ?? "que está tocando")")
                    .disabled(bloqueio != nil)
            }
        }
        .controlSize(.small)
        .padding(Tema.espaco)
    }

    @ViewBuilder private func menu(_ item: ItemDaBiblioteca) -> some View {
        Button("Ouvir no BPM e no tom do remix") { editor.ouvir(item, como: .noRemix) }
        Button("Ouvir por cima do remix") { editor.ouvir(item, como: .porCima) }
        Button("Ouvir como é") { editor.ouvir(item, como: .original) }
        Divider()
        Button("Adicionar à seção") { editor.adicionar(item) }.disabled(editor.motivoDeNaoAdicionar(item) != nil)
        if item.recurso.tipo == .loop {
            Button("Trocar pelo loop escolhido na timeline") { editor.trocarOEscolhido(por: item) }
                .disabled(editor.blocoEscolhido == nil || editor.motivoDeNaoAdicionar(item) != nil)
        }
    }
}

/// Os filtros além do texto: papel, gênero, instrumento, pacote e fonte.
private struct MenuDeFiltros: View {
    @Bindable var biblioteca: BibliotecaDoEditor

    var body: some View {
        Menu {
            if biblioteca.filtro.tipo == .loop {
                Picker("Papel", selection: $biblioteca.filtro.papel) {
                    Text("Todos os papéis").tag(PapelDoLoop?.none)
                    ForEach(PapelDoLoop.allCases, id: \.self) { Text($0.rotulo).tag(PapelDoLoop?.some($0)) }
                }
                .pickerStyle(.menu)
            }
            opcoes("Gênero", "Todos os gêneros", biblioteca.generos, $biblioteca.filtro.genero)
            opcoes("Instrumento", "Todos os instrumentos", biblioteca.instrumentos, $biblioteca.filtro.instrumento)
            opcoes("Pacote", "Todos os pacotes", biblioteca.pacotes, $biblioteca.filtro.pacote)
            if biblioteca.filtro.tipo == .loop {
                Picker("Fonte", selection: $biblioteca.filtro.fonte) {
                    Text("Todas as fontes").tag(FonteDeSons?.none)
                    ForEach([FonteDeSons.appleLoops, .pastaDoUsuario]) { Text($0.rotulo).tag(FonteDeSons?.some($0)) }
                }
                .pickerStyle(.menu)
            }
            Divider()
            Button("Limpar filtros") { biblioteca.filtro.limpar() }.disabled(!biblioteca.filtro.temFiltro)
        } label: {
            Label("Filtros", systemImage: biblioteca.filtro.temFiltro ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(biblioteca.filtro.temFiltro ? "Há filtros ligados" : "Filtrar por papel, gênero, instrumento, pacote ou fonte")
        .accessibilityLabel(biblioteca.filtro.temFiltro ? "Filtros, ligados" : "Filtros")
    }

    @ViewBuilder private func opcoes(_ titulo: String, _ todos: String, _ valores: [String], _ escolha: Binding<String?>) -> some View {
        if !valores.isEmpty {
            Picker(titulo, selection: escolha) {
                Text(todos).tag(String?.none)
                ForEach(valores, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .pickerStyle(.menu)
        }
    }
}

/// Um som na biblioteca ou numa resposta do chat: ouvir, o nome, o que ele é e quanto combina. O que não cabe no remix fica apagado, com o motivo.
struct LinhaDeSom: View {
    let item: ItemDaBiblioteca
    let editor: EditorDoRemix
    /// No chat, a linha traz o próprio "Adicionar".
    var comAdicionar = false

    var body: some View {
        let tocando = editor.escuta.loopTocando == item.id
        let bloqueio = editor.motivoDeNaoAdicionar(item)
        HStack(spacing: Tema.espacoPequeno) {
            Button { editor.alternar(item) } label: {
                Image(systemName: tocando ? "stop.fill" : "play.fill").frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(tocando ? "Parar" : "Ouvir")
            .accessibilityLabel(tocando ? "Parar \(item.recurso.nome)" : "Ouvir \(item.recurso.nome)")
            VStack(alignment: .leading, spacing: 1) {
                Text(item.recurso.nome).lineLimit(1).truncationMode(.middle)
                Text(detalhe).font(Tema.numeroPequeno).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let combinacao = item.combinacao {
                Text("\(Int((combinacao * 100).rounded()))%").font(Tema.numeroPequeno).foregroundStyle(.secondary)
                    .help("Quanto as notas do loop combinam com os acordes da seção escolhida")
                    .accessibilityLabel("Combina \(Int((combinacao * 100).rounded())) por cento")
            }
            if comAdicionar {
                Button { editor.adicionar(item) } label: { Image(systemName: "plus.circle") }
                    .buttonStyle(.borderless)
                    .disabled(bloqueio != nil)
                    .help(bloqueio ?? "Adicionar à seção \(editor.secao?.nome ?? "que está tocando")")
                    .accessibilityLabel("Adicionar \(item.recurso.nome)")
            }
        }
        .opacity(item.motivoDeNaoCaber == nil ? 1 : 0.5)
        .help(item.motivoDeNaoCaber ?? item.recurso.nome)
    }

    /// "120 BPM · 4c · +3% · Percussão": o que decide vem antes, porque a coluna é estreita.
    private var detalhe: String {
        let recurso = item.recurso
        var partes: [String] = []
        if recurso.tipo == .batida {
            partes = [recurso.subcategoria, recurso.pacote]
        } else {
            if let bpm = recurso.bpmOriginal { partes.append("\(Int(bpm.rounded())) BPM") }
            partes.append("\(recurso.compassos)c")
            if item.motivoDeNaoCaber != nil {
                partes.append("não cabe no BPM")
            } else if let esticamento = item.som.esticamento, abs(esticamento - 1) >= 0.005 {
                partes.append(String(format: "%+.0f%%", (esticamento - 1) * 100))
            }
            if let papel = recurso.papelPadrao { partes.append(papel.rotulo) }
        }
        return partes.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
