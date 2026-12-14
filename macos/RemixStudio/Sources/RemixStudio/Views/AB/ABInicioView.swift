import RemixCore
import SwiftUI
import UniformTypeIdentifiers

/// Um par em edição: a música, os dois arquivos e o trecho.
private struct RascunhoDePar: Identifiable {
    let id = UUID()
    var musica = ""
    var linhaDeBase: URL?
    var candidata: URL?
    var inicioS = 30.0
    var fimS = 38.0

    var completo: Bool { !musica.trimmingCharacters(in: .whitespaces).isEmpty && linhaDeBase != nil && candidata != nil && fimS > inicioS }
}

private enum AlvoDoArquivo: Equatable {
    case linhaDeBase(UUID), candidata(UUID)
}

/// Início: sessões salvas (para continuar ou ver o resumo) e o formulário de uma sessão nova.
struct ABInicioView: View {
    @Environment(AppStore.self) private var store
    @State private var tipo: TipoDeSessaoAB = .abx
    @State private var rotuloDaLinhaDeBase = "Linha de base"
    @State private var rotuloDaCandidata = "Candidata"
    @State private var pares: [RascunhoDePar] = [RascunhoDePar()]
    @State private var repeticoes = 3
    @State private var controles = 2
    @State private var semente: UInt64 = .random(in: 1...UInt64(Int32.max))
    @State private var alvo: AlvoDoArquivo?
    @State private var escolhendo = false

    private var valido: Bool {
        !pares.isEmpty && pares.allSatisfy(\.completo) && rotuloDaLinhaDeBase != rotuloDaCandidata && !rotuloDaLinhaDeBase.isEmpty && !rotuloDaCandidata.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tema.margem) {
                if !store.ab.sessoes.isEmpty { sessoesSalvas }
                novaSessao
            }
            .padding(Tema.margem)
        }
        .fileImporter(isPresented: $escolhendo, allowedContentTypes: [.wav, .audio], allowsMultipleSelection: false) { resultado in
            guard case .success(let urls) = resultado, let url = urls.first, let alvo else { return }
            guard let i = pares.firstIndex(where: { $0.id == (alvo.id) }) else { return }
            switch alvo {
            case .linhaDeBase: pares[i].linhaDeBase = url
            case .candidata: pares[i].candidata = url
            }
            if pares[i].musica.isEmpty { pares[i].musica = url.deletingPathExtension().lastPathComponent }
        }
    }

    private var sessoesSalvas: some View {
        Cartao(titulo: "Sessões salvas") {
            ForEach(store.ab.sessoes) { s in
                HStack {
                    VStack(alignment: .leading) {
                        Text(s.tipo == .abx ? "ABX" : "Preferência").font(.body.weight(.medium))
                        Text("\(s.criadaEm.formatted(date: .abbreviated, time: .shortened)) · \(s.respondidos) de \(s.ensaios.count) respondidos\(s.revelada ? " · revelada" : "")")
                            .font(Tema.legenda).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(s.revelada ? "Ver resumo" : (s.respondidos == 0 ? "Começar" : "Continuar")) { Task { await store.ab.abrir(s.id) } }
                    Button(role: .destructive) { Task { await store.ab.apagar(s.id) } } label: { Image(systemName: "trash") }
                        .help("Apagar a sessão e os trechos preparados")
                }
            }
        }
    }

    private var novaSessao: some View {
        Cartao(titulo: "Nova sessão") {
            Picker("Tipo", selection: $tipo) {
                Text("ABX (paridade)").tag(TipoDeSessaoAB.abx)
                Text("Preferência (qualidade)").tag(TipoDeSessaoAB.preferencia)
            }
            .pickerStyle(.segmented)
            Text(tipo == .abx
                 ? "Em cada ensaio você ouve A, B e X e diz se X é A ou B. Se não acertar acima do acaso, a paridade passa."
                 : "Em cada ensaio você ouve X e Y, escolhe o melhor e dá uma nota por sintoma. Os lados são sorteados e a origem fica escondida.")
                .font(Tema.legenda).foregroundStyle(.secondary)
            HStack {
                TextField("Linha de base", text: $rotuloDaLinhaDeBase)
                TextField("Candidata", text: $rotuloDaCandidata)
            }
            ForEach($pares) { $par in
                VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                    HStack {
                        TextField("Música", text: $par.musica)
                        Button { pares.removeAll { $0.id == par.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).disabled(pares.count == 1).help("Remover o par")
                    }
                    HStack {
                        seletor("Linha de base", url: par.linhaDeBase) { alvo = .linhaDeBase(par.id); escolhendo = true }
                        seletor("Candidata", url: par.candidata) { alvo = .candidata(par.id); escolhendo = true }
                    }
                    HStack {
                        LabeledContent("Trecho de") { TextField("início", value: $par.inicioS, format: .number).frame(width: 64) }
                        LabeledContent("até") { TextField("fim", value: $par.fimS, format: .number).frame(width: 64) }
                        Text("s").foregroundStyle(.secondary)
                        if par.fimS - par.inicioS < PreparoAB.duracaoMinimaS {
                            Label("mínimo de 0,45 s", systemImage: "exclamationmark.triangle").font(Tema.legenda).foregroundStyle(.orange)
                        }
                    }
                }
                .padding(Tema.espaco)
                .background(.background, in: RoundedRectangle(cornerRadius: Tema.raio))
            }
            Button { pares.append(RascunhoDePar()) } label: { Label("Adicionar música", systemImage: "plus") }
            HStack(spacing: Tema.margem) {
                Stepper("Repetições: \(repeticoes)", value: $repeticoes, in: 2...8)
                Stepper("Controles: \(controles)", value: $controles, in: 0...4)
                LabeledContent("Semente") { TextField("semente", value: $semente, format: .number.grouping(.never)).frame(width: 110) }
            }
            HStack {
                Spacer()
                Button("Preparar sessão") {
                    store.ab.iniciarPreparo(montarPedido())
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(!valido)
            }
        }
    }

    private func seletor(_ titulo: String, url: URL?, acao: @escaping () -> Void) -> some View {
        Button(action: acao) {
            Label(url?.lastPathComponent ?? "\(titulo): escolher WAV…", systemImage: url == nil ? "doc.badge.plus" : "waveform")
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func montarPedido() -> PedidoDeSessaoAB {
        let base = OrigemAB(perfil: rotuloDaLinhaDeBase), candidata = OrigemAB(perfil: rotuloDaCandidata)
        return PedidoDeSessaoAB(tipo: tipo, semente: semente, pares: pares.map { par in
            let trecho = TrechoAB(inicioS: par.inicioS, fimS: par.fimS)
            return ParAB(musica: par.musica, linhaDeBase: ComponenteAB(origem: base, versaoDoPlano: 1, arquivo: par.linhaDeBase!, trecho: trecho),
                         candidata: ComponenteAB(origem: candidata, versaoDoPlano: 1, arquivo: par.candidata!, trecho: trecho))
        }, repeticoes: repeticoes, controles: controles)
    }
}

private extension AlvoDoArquivo {
    var id: UUID {
        switch self {
        case .linhaDeBase(let id), .candidata(let id): id
        }
    }
}
