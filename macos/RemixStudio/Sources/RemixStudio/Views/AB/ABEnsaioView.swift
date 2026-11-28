import RemixCore
import SwiftUI

/// A escolha da preferência geral; `nenhuma` = ainda não respondeu (diferente de "sem preferência").
private enum EscolhaGeral: Hashable { case nenhuma, x, y, semPreferencia }

/// Um ensaio. Só enxerga a visão cega (`EnsaioParaOuvinte`): botões "X" e "Y" (ou "A", "B" e "X") e arquivos.
struct ABEnsaioView: View {
    @Environment(AppStore.self) private var store
    @State private var player = PlayerAB()

    var body: some View {
        let ab = store.ab
        VStack(spacing: 0) {
            cabecalho(ab)
            Divider()
            if let ensaio = ab.ensaioAtual {
                ScrollView {
                    VStack(alignment: .leading, spacing: Tema.margem) {
                        ReproducaoView(ensaio: ensaio, player: player)
                        FormularioDeRespostaView(ensaio: ensaio, player: player)
                            .id(ensaio.indice)  // um formulário novo a cada ensaio
                    }
                    .padding(Tema.margem)
                }
                .task(id: ensaio.indice) { player.carregar(ensaio) }
                .onDisappear { player.parar() }
            }
        }
    }

    private func cabecalho(_ ab: ControladorAB) -> some View {
        VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
            HStack {
                Text(ab.sessao?.tipo == .abx ? "ABX" : "Preferência").font(Tema.titulo)
                Spacer()
                Text("Ensaio \(ab.respondidos + 1) de \(ab.total)").font(Tema.numero).foregroundStyle(.secondary)
                Button("Sair") { player.parar(); Task { await ab.voltarAoInicio() } }
                    .help("A sessão fica salva e continua do próximo ensaio sem resposta")
            }
            ProgressView(value: Double(ab.respondidos), total: Double(max(1, ab.total)))
        }
        .padding(Tema.margem)
    }
}

/// Os botões de reprodução e a posição.
private struct ReproducaoView: View {
    let ensaio: EnsaioParaOuvinte
    let player: PlayerAB

    var body: some View {
        Cartao(titulo: "Ouça") {
            HStack(spacing: Tema.espaco) {
                ForEach(ensaio.botoes, id: \.rotulo) { botao in
                    Button { player.tocar(botao.rotulo) } label: {
                        Label(botao.rotulo, systemImage: player.ativo == botao.rotulo ? "pause.fill" : "play.fill")
                            .font(.title3.weight(.semibold)).frame(minWidth: 56)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(player.ativo == botao.rotulo ? .accentColor : .gray)
                    .controlSize(.large)
                    .keyboardShortcut(KeyEquivalent(Character(botao.rotulo.lowercased())), modifiers: [])
                }
                if !ensaio.trocaSincronizada {
                    Button { player.tocarEmSequencia(ensaio.botoes.map(\.rotulo)) } label: {
                        Label("Em sequência", systemImage: "forward.fill")
                    }
                    .controlSize(.large)
                }
                Button { player.parar() } label: { Label("Parar", systemImage: "stop.fill") }.controlSize(.large)
                Spacer()
            }
            TimelineView(.animation(minimumInterval: 0.1)) { _ in
                HStack {
                    Slider(value: Binding(get: { player.posicao }, set: { player.posicionar($0) }), in: 0...max(0.1, player.duracao))
                    Text("\(player.posicao.formatted(.number.precision(.fractionLength(1)))) / \(player.duracao.formatted(.number.precision(.fractionLength(1)))) s")
                        .font(Tema.numero).foregroundStyle(.secondary)
                }
            }
            Text(ensaio.trocaSincronizada
                 ? "Trocar de botão continua do mesmo ponto da música. Atalhos: as letras dos botões."
                 : "Os trechos não têm o mesmo começo ou a mesma duração: cada botão toca do início, ou toque em sequência.")
                .font(Tema.legenda).foregroundStyle(.secondary)
            if let erro = player.erro { Label(erro, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        }
    }
}

private struct FormularioDeRespostaView: View {
    @Environment(AppStore.self) private var store
    let ensaio: EnsaioParaOuvinte
    let player: PlayerAB
    @State private var geral: EscolhaGeral = .nenhuma
    @State private var notas: [Criterio: Int] = [:]
    @State private var comentario = ""
    @State private var enviando = false

    var body: some View {
        if ensaio.tipo == .abx { abx } else { preferencia }
    }

    private var abx: some View {
        Cartao(titulo: "X é A ou B?") {
            HStack(spacing: Tema.margem) {
                Button { responder(RespostaAB(xE: .a)) } label: { Text("X é A").frame(minWidth: 90) }
                Button { responder(RespostaAB(xE: .b)) } label: { Text("X é B").frame(minWidth: 90) }
            }
            .controlSize(.large).buttonStyle(.borderedProminent).disabled(enviando)
            Text("Se não souber, escolha um: a estatística conta com os palpites.").font(Tema.legenda).foregroundStyle(.secondary)
        }
    }

    private var preferencia: some View {
        VStack(alignment: .leading, spacing: Tema.margem) {
            Cartao(titulo: "Qual soa melhor no geral?") {
                Picker("Preferência", selection: $geral) {
                    Text("X").tag(EscolhaGeral.x)
                    Text("Y").tag(EscolhaGeral.y)
                    Text("Sem preferência").tag(EscolhaGeral.semPreferencia)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            Cartao(titulo: "Nota por sintoma") {
                Text("−2: X muito melhor · 0: sem diferença · +2: Y muito melhor. O que você não mexer fica como sem diferença.")
                    .font(Tema.legenda).foregroundStyle(.secondary)
                ForEach(Criterio.sintomas, id: \.self) { sintoma in
                    HStack {
                        Text(Self.nome(sintoma)).frame(width: 90, alignment: .leading)
                        Picker(Self.nome(sintoma), selection: Binding(get: { notas[sintoma] ?? 0 }, set: { notas[sintoma] = $0 })) {
                            ForEach(-2...2, id: \.self) { n in Text(n > 0 ? "+\(n)" : "\(n)").tag(n) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                }
                TextField("Comentário (opcional)", text: $comentario, axis: .vertical).lineLimit(1...3)
            }
            HStack {
                Spacer()
                Button("Confirmar e seguir") { responder(montar()) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(geral == .nenhuma || enviando)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }

    private func montar() -> RespostaAB {
        let preferido: LadoAB? = switch geral { case .x: .x; case .y: .y; case .semPreferencia, .nenhuma: nil }
        var sintomas: [String: Int] = [:]
        for (criterio, nota) in notas { sintomas[criterio.rawValue] = nota }
        return RespostaAB(preferido: preferido, sintomas: sintomas, comentario: comentario)
    }

    private func responder(_ resposta: RespostaAB) {
        enviando = true
        player.parar()
        Task {
            await store.ab.responder(resposta)  // grava em disco antes de avançar
            enviando = false
        }
    }

    static func nome(_ criterio: Criterio) -> String {
        switch criterio {
        case .geral: "Geral"
        case .grave: "Grave"
        case .voz: "Voz"
        case .tempo: "Tempo"
        case .afinacao: "Afinação"
        case .artefatos: "Artefatos"
        case .arranjo: "Arranjo"
        }
    }
}
