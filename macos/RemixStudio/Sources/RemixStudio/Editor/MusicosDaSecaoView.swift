import RemixCore
import SwiftUI

/// Os músicos da seção: quem toca, com que som e com que intenção. As notas saem dos acordes; "Gerar de novo" pede outra ideia.
struct MusicosDaSecao: View {
    let editor: EditorDoRemix
    let secao: DocumentoDoPlano.Secao

    private var musicos: [InstrumentoDoPlano] { secao.objeto.objetos("instrumentos").compactMap { InstrumentoDoPlano(json: .objeto($0)) } }

    var body: some View {
        let musicos = musicos
        let faltam = TipoDeInstrumento.disponiveis.filter { tipo in !musicos.contains { $0.tipo == tipo } }
        Section {
            if musicos.isEmpty { Ajuda("Um músico compõe a parte dele nos acordes desta seção.") }
            // a chave é o tipo, e o músico vai por valor: um que sai não deixa a linha lendo uma posição que já não existe
            ForEach(musicos, id: \.tipo) { musico in
                Musico(musico: musico, estiloDoPlano: estiloDoPlano) { editor.aplicar(.instrumento(secao: secao.indice, $0)) } gerar: {
                    editor.aplicar(.regenerar(secao: secao.indice, $0))
                } tirar: {
                    editor.aplicar(.tirarInstrumento(secao: secao.indice, musico.tipo))
                }
            }
            if !faltam.isEmpty {
                Menu("Adicionar músico") {
                    ForEach(faltam, id: \.self) { tipo in
                        Button(tipo.rotulo) { editor.aplicar(.instrumento(secao: secao.indice, InstrumentoDoPlano(tipo: tipo))) }
                    }
                }
            }
        } header: {
            Text("Músicos")
        }
    }

    private var estiloDoPlano: String {
        guard case .objeto(let plano)? = editor.documento.json, case .texto(let kit)? = plano["kit"] else { return EstilosMusicais.padrao(do: .house) }
        return EstilosMusicais.padrao(do: Kit(rawValue: kit) ?? .house)
    }
}

private struct Musico: View {
    let musico: InstrumentoDoPlano
    let estiloDoPlano: String
    let mudar: (InstrumentoDoPlano) -> Void
    let gerar: ([CamadaDaGeracao]) -> Void
    let tirar: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.micro) {
            HStack {
                Text(musico.tipo.rotulo)
                Spacer(minLength: 0)
                Text(TextoDoVolume.decibeis(musico.volume)).font(Tema.numeroPequeno).foregroundStyle(.secondary)
                gerarDeNovo
                Button(action: tirar) { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help("Tirar da seção").accessibilityLabel("Tirar \(musico.tipo.rotulo)")
            }
            if musico.tipo.timbres.count > 1 {
                Picker("Som", selection: campo(\.timbre)) {
                    Text("O do estilo").tag(String?.none)
                    ForEach(musico.tipo.timbres, id: \.self) { Text(TipoDeInstrumento.rotulo(doTimbre: $0)).tag(String?.some($0)) }
                }
            }
            Picker("Estilo", selection: campo(\.estilo)) {
                Text("O do kit (\(EstilosMusicais.nome(estiloDoPlano)))").tag(String?.none)
                ForEach(EstilosMusicais.ids, id: \.self) { Text(EstilosMusicais.nome($0)).tag(String?.some($0)) }
            }
            Picker("Encaixa no ritmo de", selection: campo(\.segue)) {
                Text("Nenhum").tag(FonteDoRitmo?.none)
                Text("Voz").tag(FonteDoRitmo?.some(.voz))
                Text("Bateria original").tag(FonteDoRitmo?.some(.bateria))
            }
            De0A100(rotulo: "Complexidade", valor: musico.complexidade) { trocar(\.complexidade, $0) }
            De0A100(rotulo: "Intensidade", valor: musico.intensidade) { trocar(\.intensidade, $0) }
            De0A100(rotulo: "Volume", valor: Int((musico.volume * 100).rounded()), faixa: 20...150, automatico: false) { trocar(\.volume, Double($0 ?? 100) / 100) }
        }
        .controlSize(.small)
    }

    @ViewBuilder private var gerarDeNovo: some View {
        if musico.tipo.camadas.count == 1 {
            Button { gerar(musico.tipo.camadas) } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                .buttonStyle(.borderless).help("Gerar de novo").accessibilityLabel("Gerar de novo: \(musico.tipo.rotulo)")
        } else {
            Menu {
                ForEach(musico.tipo.camadas, id: \.self) { camada in Button(camada.rotulo) { gerar([camada]) } }
                Divider()
                Button("Tudo") { gerar(musico.tipo.camadas) }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
            .menuStyle(.borderlessButton).fixedSize().help("Gerar de novo só uma parte").accessibilityLabel("Gerar de novo: \(musico.tipo.rotulo)")
        }
    }

    private func trocar<T>(_ caminho: WritableKeyPath<InstrumentoDoPlano, T>, _ valor: T) {
        var novo = musico
        novo[keyPath: caminho] = valor
        mudar(novo)
    }

    private func campo<T>(_ caminho: WritableKeyPath<InstrumentoDoPlano, T>) -> Binding<T> {
        Binding(get: { musico[keyPath: caminho] }, set: { trocar(caminho, $0) })
    }
}

/// Um controle de 0 a 100 que só muda o plano ao soltar. No automático, o valor sai do papel e da energia da seção.
private struct De0A100: View {
    let rotulo: String
    let valor: Int?
    var faixa: ClosedRange<Double> = 0...100
    var automatico = true
    let mudar: (Int?) -> Void
    @State private var mao = 50.0
    @State private var arrastando = false

    var body: some View {
        HStack(spacing: Tema.espaco) {
            Text(rotulo)
            Slider(value: $mao, in: faixa) { Text(rotulo) } onEditingChanged: { mexendo in
                arrastando = mexendo
                if !mexendo { mudar(Int(mao.rounded())) }
            }
            .labelsHidden()
            .accessibilityValue(valor == nil && !arrastando ? "automático" : "\(Int(mao.rounded()))")
            Text(valor == nil && !arrastando ? "auto" : "\(Int(mao.rounded()))").font(Tema.numeroPequeno).foregroundStyle(.secondary).frame(width: 30, alignment: .trailing)
            if automatico {
                Button { mudar(nil) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.borderless).disabled(valor == nil).help("Voltar ao automático").accessibilityLabel("\(rotulo) no automático")
            }
        }
        .onChange(of: valor, initial: true) { _, novo in if !arrastando { mao = Double(novo ?? 50) } }
    }
}
