import RemixCore
import SwiftUI

/// Inspetor ▸ Seção, no modo Editor: os campos da seção escolhida na timeline. Cada mudança é um passo do desfazer.
struct SecaoDoEditorView: View {
    let editor: EditorDoRemix

    var body: some View {
        if let secao = editor.secao {
            CamposDaSecao(editor: editor, secao: secao)
                .disabled(editor.motivoDeSoLeitura != nil)
                .id(secao.indice)
        } else {
            ContentUnavailableView("Nenhuma seção escolhida", systemImage: "rectangle.split.3x1",
                                   description: Text("Clique numa seção da timeline para mudar a fonte, a voz, os efeitos e os loops dela."))
        }
    }
}

private struct CamposDaSecao: View {
    @Environment(EstudioStore.self) private var estudio
    let editor: EditorDoRemix
    let secao: DocumentoDoPlano.Secao

    private enum Bateria: String, CaseIterable, Identifiable {
        case nenhuma = "Nenhuma", inteira = "Inteira", pecas = "Por peças"
        var id: String { rawValue }
    }

    private var objeto: ObjetoJSON { secao.objeto }

    var body: some View {
        Form {
            Section("Seção") {
                CampoDeTexto(rotulo: "Nome", valor: secao.nome) { mudar(.nome, .texto($0)) }
                Picker("Compassos", selection: Binding(get: { secao.compassos }, set: { editor.aplicar(.redimensionarSecao(secao.indice, compassos: $0)) })) {
                    ForEach(tamanhos, id: \.self) { Text("\($0)").tag($0) }
                }
                fonte("Fonte", nenhuma: "Nenhuma", atual: objeto.texto("fonte")) { mudar(.fonte, $0.isEmpty ? nil : .texto($0)) }
                    .help("A seção da música original de onde vêm a voz, a bateria e a harmonia")
            }
            Section("Original") {
                Picker("Voz", selection: Binding(get: { objeto["vocal"] == nil ? "nenhum" : objeto.texto("vocal") }, set: { mudar(.vocal, .texto($0)) })) {
                    ForEach(LimitesDoPlano.modosDeVocal, id: \.self) { Text(Self.vocal($0)).tag($0) }
                }
                if objeto.texto("vocal") == "loop" {
                    Picker("Trecho repetido", selection: Binding(get: { objeto.inteiro("loop_compassos") ?? 2 }, set: { mudar(.loopCompassos, .inteiro(Int64($0))) })) {
                        ForEach([1, 2, 4], id: \.self) { Text($0 == 1 ? "1 compasso" : "\($0) compassos").tag($0) }
                    }
                }
                Picker("Bateria", selection: Binding(get: { bateria }, set: { mudarBateria($0) })) {
                    ForEach(Bateria.allCases) { Text($0.rawValue).tag($0) }
                }
                if bateria == .pecas {
                    ForEach(pecas, id: \.id) { peca in
                        Toggle(peca.nome, isOn: naLista(.bateriaPecas, "bateria_pecas", peca.id))
                            // sem nenhuma peça a lista fica inválida: para tirar tudo existe "Nenhuma"
                            .disabled(objeto.textos("bateria_pecas") == [peca.id])
                    }
                }
                Toggle("Harmonia", isOn: Binding(get: { objeto.ligado("harmonia_original") }, set: { mudar(.harmoniaOriginal, $0 ? .booleano(true) : nil) }))
            }
            Section("Efeitos") {
                ForEach(LimitesDoPlano.efeitos(flags: estudio.opcoes.flags), id: \.self) { efeito in
                    Toggle(Self.efeito(efeito), isOn: naLista(.fx, "fx", efeito))
                }
                breque
            }
            chops
            loops
            if estudio.opcoes.flags.contains(LimitesDoPlano.flagDosInstrumentos) { MusicosDaSecao(editor: editor, secao: secao) }
            batidas
        }
        .formStyle(.grouped)
    }

    private func mudar(_ campo: CampoDaSecao, _ valor: JSONValor?) { editor.aplicar(.campoDaSecao(secao.indice, campo, valor)) }

    /// Os tamanhos que cabem no remix; o de agora fica sempre na lista, mesmo fora do padrão.
    private var tamanhos: [Int] {
        let teto = secao.compassos + GestosDaTimeline.compassosLivres(editor.documento.secoes)
        let validos = stride(from: LimitesDoPlano.compassosDaSecao.lowerBound, through: LimitesDoPlano.compassosDaSecao.upperBound, by: LimitesDoPlano.passoDaSecao)
        return Set(validos.filter { $0 <= teto } + [secao.compassos]).sorted()
    }

    private func fonte(_ rotulo: String, nenhuma: String, atual: String, _ escolher: @escaping @MainActor @Sendable (String) -> Void) -> some View {
        let secoes = estudio.analise?.secoes ?? []
        return Picker(rotulo, selection: Binding(get: { atual }, set: escolher)) {
            Text(nenhuma).tag("")
            ForEach(secoes, id: \.id) { Text("\($0.id) · \($0.compassos)c · voz \(Int(($0.vocal * 100).rounded()))%").tag($0.id) }
            if !atual.isEmpty, !secoes.contains(where: { $0.id == atual }) { Text(atual).tag(atual) }
        }
    }

    /// Um item de uma lista de textos do plano (efeitos, peças), sem mexer nos outros.
    private func naLista(_ campo: CampoDaSecao, _ chave: String, _ item: String) -> Binding<Bool> {
        Binding(get: { objeto.textos(chave).contains(item) }, set: { ligar in
            let outros = objeto.textos(chave).filter { $0 != item }
            let nova = ligar ? outros + [item] : outros
            mudar(campo, nova.isEmpty ? nil : .textos(nova))
        })
    }

    // MARK: Bateria e breque

    private var pecas: [(id: String, nome: String)] { [("kick", "Bumbo"), ("snare", "Caixa"), ("toms", "Tons"), ("cymbals", "Pratos")] }

    private var bateria: Bateria {
        if objeto.ligado("bateria_original") { return .inteira }
        return objeto.textos("bateria_pecas").isEmpty ? .nenhuma : .pecas
    }

    private func mudarBateria(_ modo: Bateria) {
        editor.aplicar([
            .campoDaSecao(secao.indice, .bateriaOriginal, modo == .inteira ? .booleano(true) : nil),
            .campoDaSecao(secao.indice, .bateriaPecas, modo == .pecas ? .textos(["kick", "snare"]) : nil),
        ], nome: "bateria original")
    }

    @ViewBuilder private var breque: some View {
        let atual = objeto.objeto("breque")
        Picker("Breque no fim", selection: Binding(get: { atual.map { $0.inteiro("tempos") ?? 1 } ?? 0 }, set: { tempos in
            var novo = atual ?? ObjetoJSON()
            novo["tempos"] = .inteiro(Int64(tempos))
            mudar(.breque, tempos == 0 ? nil : .objeto(novo))
        })) {
            Text("Nenhum").tag(0)
            ForEach([1, 2, 4], id: \.self) { Text($0 == 1 ? "1 tempo" : "\($0) tempos").tag($0) }
        }
        if var atual {
            Toggle("Deixar a cauda soar", isOn: Binding(get: { atual["cauda"] != .booleano(false) }, set: { ligar in
                atual["cauda"] = .booleano(ligar)
                mudar(.breque, .objeto(atual))
            }))
        }
    }

    // MARK: Chops

    @ViewBuilder private var chops: some View {
        let atual = objeto.objeto("chops")
        Section {
            Toggle("Chops da voz", isOn: Binding(get: { atual != nil }, set: { ligar in
                mudar(.chops, ligar ? .objeto(ObjetoJSON([("padrao", "x..x..x...x.x..."), ("graus", [1, 3, 5])])) : nil)
            }))
            .help("Sílabas da voz original afinadas na escala, no desenho abaixo")
            if let atual {
                PadraoDosChops(padrao: atual.texto("padrao")) { trocarNosChops("padrao", .texto($0)) }
                CampoDeTexto(rotulo: "Graus da escala", valor: graus(atual), ajuda: "De 1 a 14, separados por vírgula: a nota de cada batida, em ordem.") { texto in
                    let numeros = texto.split { !$0.isNumber }.compactMap { Int64($0) }.filter { (1...14).contains($0) }.prefix(32)
                    if !numeros.isEmpty { trocarNosChops("graus", .lista(numeros.map { .inteiro($0) })) }
                }
                fonte("Voz de", nenhuma: "A mesma fonte da seção", atual: atual.texto("fonte")) { trocarNosChops("fonte", $0.isEmpty ? nil : .texto($0)) }
            }
        } header: {
            Text("Chops")
        }
    }

    private func graus(_ chops: ObjetoJSON) -> String {
        guard case .lista(let itens)? = chops["graus"] else { return "1" }
        return itens.compactMap { if case .inteiro(let n) = $0 { String(n) } else { nil } }.joined(separator: ", ")
    }

    private func trocarNosChops(_ chave: String, _ valor: JSONValor?) {
        guard var chops = objeto.objeto("chops") else { return }
        chops[chave] = valor
        mudar(.chops, .objeto(chops))
    }

    // MARK: Loops e batidas

    @ViewBuilder private var loops: some View {
        let blocos = editor.blocos.filter { $0.secao == secao.indice }
        Section {
            if blocos.isEmpty { Ajuda("Arraste um loop da biblioteca para a timeline, ou use Adicionar.") }
            ForEach(blocos) { bloco in
                VStack(alignment: .leading, spacing: Tema.micro) {
                    HStack {
                        Button { editor.ouvir(loop: bloco.recurso) } label: { Image(systemName: "play.fill") }
                            .buttonStyle(.borderless).help("Ouvir").accessibilityLabel("Ouvir \(editor.nomeDoSom(bloco.recurso))")
                        Text(editor.nomeDoSom(bloco.recurso)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(TextoDoVolume.decibeis(bloco.volume)).font(Tema.numeroPequeno).foregroundStyle(.secondary)
                        tirar("o loop \(editor.nomeDoSom(bloco.recurso))") { .tirarLoop(secao: bloco.secao, loop: bloco.loop) }
                    }
                    HStack(spacing: Tema.espaco) {
                        compasso("Entra", bloco.intervalo.lowerBound, 1...bloco.intervalo.upperBound) { mover(bloco, entra: $0, sai: bloco.intervalo.upperBound) }
                        compasso("Sai", bloco.intervalo.upperBound, bloco.intervalo.lowerBound...max(bloco.intervalo.upperBound, secao.compassos)) {
                            mover(bloco, entra: bloco.intervalo.lowerBound, sai: $0)
                        }
                    }
                    .controlSize(.small)
                    HStack {
                        Picker("Papel", selection: Binding(get: { bloco.papel }, set: { editor.aplicar(.papelDoLoop(secao: bloco.secao, loop: bloco.loop, $0)) })) {
                            Text("O padrão do loop").tag(PapelDoLoop?.none)
                            ForEach(editor.papeis(doLoop: bloco.recurso), id: \.self) { Text($0.rotulo).tag(PapelDoLoop?.some($0)) }
                        }
                    }
                    .controlSize(.small)
                }
            }
        } header: {
            Text("Loops (\(blocos.count) de \(LimitesDoPlano.maximoDeLoops))")
        }
    }

    @ViewBuilder private var batidas: some View {
        let batidas = objeto.objetos("batidas")
        if !batidas.isEmpty {
            Section("Batidas avulsas") {
                ForEach(Array(batidas.enumerated()), id: \.offset) { posicao, batida in
                    HStack {
                        Button { editor.ouvir(loop: batida.texto("id")) } label: { Image(systemName: "play.fill") }
                            .buttonStyle(.borderless).help("Ouvir").accessibilityLabel("Ouvir \(editor.nomeDoSom(batida.texto("id")))")
                        Text(editor.nomeDoSom(batida.texto("id"))).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text("compasso \(batida.inteiro("compasso") ?? 1), tempo \(Formato.numero(batida["tempo"]?.comoNumero ?? 1, 0))")
                            .font(Tema.numeroPequeno).foregroundStyle(.secondary)
                        tirar("a batida \(editor.nomeDoSom(batida.texto("id")))") { .tirarBatida(secao: secao.indice, batida: posicao) }
                    }
                }
            }
        }
    }

    private func tirar(_ nome: String, _ operacao: @escaping () -> OperacaoDoPlano) -> some View {
        Button { editor.aplicar(operacao()) } label: { Image(systemName: "minus.circle") }
            .buttonStyle(.borderless).help("Tirar da seção").accessibilityLabel("Tirar \(nome)")
    }

    private func compasso(_ rotulo: String, _ valor: Int, _ faixa: ClosedRange<Int>, _ mudar: @escaping @MainActor @Sendable (Int) -> Void) -> some View {
        // o rótulo fica fora: dentro de um `Form`, o do próprio `Stepper` ocupa a linha inteira
        HStack(spacing: Tema.micro) {
            Text("\(rotulo) \(valor)").font(Tema.numeroPequeno)
            Stepper(rotulo, value: Binding(get: { valor }, set: mudar), in: faixa).labelsHidden()
        }
        .fixedSize()
    }

    private func mover(_ bloco: BlocoDeLoop, entra: Int, sai: Int) {
        editor.aplicar(.moverLoop(secao: bloco.secao, loop: bloco.loop, paraSecao: bloco.secao, entra: entra, sai: sai))
    }

    // MARK: Nomes

    private static func vocal(_ modo: String) -> String {
        switch modo {
        case "normal": "Inteira"
        case "loop": "Trecho repetido"
        case "stutter": "Picotada"
        default: "Nenhuma"
        }
    }

    private static func efeito(_ nome: String) -> String {
        switch nome {
        case "filtro_abrindo": "Filtro abrindo"
        case "filtro_fechando": "Filtro fechando"
        case "pausa_antes_do_drop": "Pausa antes do drop"
        case "reverb_no_vocal": "Reverb na voz"
        case "parada_de_fita": "Parada de fita"
        case "eco_no_vocal": "Eco na voz"
        case "gate_ritmico": "Gate rítmico"
        default: nome
        }
    }
}

/// Um campo de texto que só muda o plano com Return ou ao sair dele, e não a cada letra.
private struct CampoDeTexto: View {
    let rotulo: String
    let valor: String
    var ajuda: String?
    let confirmar: (String) -> Void
    @State private var texto = ""
    @FocusState private var focado: Bool

    var body: some View {
        TextField(rotulo, text: $texto)
            .focused($focado)
            .onSubmit(enviar)
            .onChange(of: focado) { _, dentro in if !dentro { enviar() } }
            .onChange(of: valor, initial: true) { _, novo in texto = novo }
            .help(ajuda ?? rotulo)
    }

    private func enviar() {
        let novo = texto.trimmingCharacters(in: .whitespaces)
        guard novo != valor else { return }
        if novo.isEmpty { texto = valor } else { confirmar(novo) }
    }
}

/// O desenho dos chops: 16 passos por compasso. Cada clique passa de silêncio a batida, a batida fraca e de volta.
private struct PadraoDosChops: View {
    let padrao: String
    let mudar: (String) -> Void

    var body: some View {
        let passos = Array(padrao)
        VStack(alignment: .leading, spacing: Tema.micro) {
            // o passo vai por valor: um desenho que encolhe não pode ler uma posição que já saiu
            ForEach(linhas(passos)) { linha in
                HStack(spacing: 2) {
                    ForEach(linha.passos) { passo in
                        Button { trocar(passo.id, passos) } label: {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(passo.valor == "x" ? Color.accentColor : passo.valor == "o" ? Color.accentColor.opacity(0.4) : Color.secondary.opacity(0.18))
                                .frame(height: 18)
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, passo.id % 4 == 0 && passo.id != linha.id ? 3 : 0)
                        .accessibilityLabel("Passo \(passo.id + 1)")
                        .accessibilityValue(passo.valor == "x" ? "batida" : passo.valor == "o" ? "batida fraca" : "silêncio")
                    }
                }
            }
            Picker("Tamanho do desenho", selection: Binding(get: { passos.count }, set: { redimensionar($0) })) {
                Text("1 compasso").tag(16)
                Text("2 compassos").tag(32)
            }
        }
    }

    private struct Passo: Identifiable {
        let id: Int
        let valor: Character
    }

    /// Um compasso do desenho; o `id` é a posição do primeiro passo.
    private struct Linha: Identifiable {
        let id: Int
        let passos: [Passo]
    }

    private func linhas(_ passos: [Character]) -> [Linha] {
        stride(from: 0, to: passos.count, by: 16).map { inicio in
            Linha(id: inicio, passos: (inicio..<min(inicio + 16, passos.count)).map { Passo(id: $0, valor: passos[$0]) })
        }
    }

    private func trocar(_ i: Int, _ passos: [Character]) {
        guard passos.indices.contains(i) else { return }
        var novos = passos
        novos[i] = passos[i] == "." ? "x" : passos[i] == "x" ? "o" : "."
        mudar(String(novos))
    }

    private func redimensionar(_ passos: Int) {
        guard passos != padrao.count else { return }
        mudar(passos == 32 ? padrao + padrao : String(padrao.prefix(16)))
    }
}

/// Inspetor ▸ Plano, no modo Editor: os campos do remix inteiro e, na outra aba, o JSON de sempre.
struct PlanoDoEditorView: View {
    @Environment(EstudioStore.self) private var estudio
    let editor: EditorDoRemix
    @State private var emJSON = false
    @State private var swing: Double?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Mostrar", selection: $emJSON) {
                Text("Campos").tag(false)
                Text("Avançado").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            .padding(.top, Tema.espacoPequeno)
            if emJSON {
                EditorDoPlanoView().padding(Tema.medio)
            } else {
                campos.disabled(editor.motivoDeSoLeitura != nil)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var plano: ObjetoJSON { if case .objeto(let objeto)? = editor.documento.json { objeto } else { ObjetoJSON() } }

    private var campos: some View {
        let bpm = plano["bpm"]?.comoNumero
        let semitons = plano["transpor_semitons"]?.comoNumero.map { Int($0) } ?? 0
        let doPlano = plano["swing"]?.comoNumero ?? 0
        return Form {
            Section {
                CampoDeTexto(rotulo: "BPM", valor: bpm.map { $0 == $0.rounded() ? String(Int($0)) : Formato.numero($0, 1) } ?? "", ajuda: faixaDoBPM) { texto in
                    guard let novo = Double(texto.replacingOccurrences(of: ",", with: ".")) else { return }
                    editor.aplicar(.campoDoPlano(.bpm, novo == novo.rounded() && abs(novo) < 1000 ? .inteiro(Int64(novo)) : .real(novo)))
                }
                if let faixaDoBPM { Ajuda(faixaDoBPM) }
                Picker("Kit", selection: Binding(get: { plano["kit"] == nil ? "house" : plano.texto("kit") }, set: { editor.aplicar(.campoDoPlano(.kit, .texto($0))) })) {
                    ForEach(LimitesDoPlano.kitsDisponiveis(flags: estudio.opcoes.flags), id: \.self) { Text($0.capitalized).tag($0) }
                }
                .help("O estilo que orienta a escolha dos loops")
                Stepper(value: Binding(get: { semitons }, set: { editor.aplicar(.campoDoPlano(.transporSemitons, $0 == 0 ? nil : .inteiro(Int64($0)))) }),
                        in: -LimitesDoPlano.transposicaoMaxima...LimitesDoPlano.transposicaoMaxima) {
                    LabeledContent("Transposição", value: semitons == 0 ? "No tom original" : String(format: "%+d semitom(ns)", semitons))
                }
                LabeledContent("Swing dos chops") {
                    Slider(value: Binding(get: { swing ?? doPlano }, set: { swing = $0 }), in: 0...0.4) { mexendo in
                        guard !mexendo, let novo = swing else { return }
                        swing = nil
                        let redondo = (novo * 100).rounded() / 100
                        if redondo != doPlano { editor.aplicar(.campoDoPlano(.swing, redondo == 0 ? nil : .real(redondo))) }
                    }
                    Text("\(Int(((swing ?? doPlano) * 100).rounded()))%").font(Tema.numeroPequeno).frame(width: 34, alignment: .trailing)
                }
            } footer: {
                Ajuda("Mudar o BPM ou o tom leva alguns segundos para soar, porque refaz a música inteira, e muda quais loops cabem.")
            }
        }
        .formStyle(.grouped)
    }

    private var faixaDoBPM: String? {
        guard let original = estudio.analise?.bpm else { return nil }
        let razao = LimitesDoPlano.razaoDoBPM
        return "A original tem \(Int(original.rounded())) BPM: vale de \(Int((original * razao.minimo).rounded(.up))) a \(Int((original * razao.maximo).rounded(.down)))."
    }
}
