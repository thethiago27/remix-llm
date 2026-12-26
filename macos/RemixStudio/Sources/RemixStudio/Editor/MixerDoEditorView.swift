import RemixCore
import SwiftUI

/// O mixer: os volumes da voz, da bateria, da harmonia e dos chops e o de cada loop, na seção escolhida ou na música toda. Eles vão para o plano
/// e valem no remix; o mudo e o solo são só da escuta.
struct MixerDoEditorView: View {
    let editor: EditorDoRemix
    /// O fader que está em movimento: o plano só muda quando ele é solto.
    @State private var emMovimento: (canal: String, volume: Double)?

    /// Um fader: o que ele lê e a operação que ele escreve.
    private struct Canal: Identifiable {
        let id: String
        let nome: String
        /// O bus da escuta, para o mudo e o solo; os loops não têm um só deles.
        let bus: String?
        let volume: Double
        /// As seções têm volumes diferentes: mexer iguala todas.
        var varia = false
        var motivoDesligado: String?
        let operacao: (Double) -> OperacaoDoPlano
    }

    var body: some View {
        @Bindable var editor = editor
        let naMusica = editor.mixerNaMusicaToda || editor.secao == nil
        VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
            HStack(spacing: Tema.espaco) {
                Text("Mixer").font(Tema.secao).lineLimit(1).fixedSize()
                Picker("Onde", selection: Binding(get: { naMusica }, set: { editor.mixerNaMusicaToda = $0 })) {
                    Text(editor.secao == nil ? "Escolha uma seção" : "Nesta seção").tag(false).disabled(editor.secao == nil)
                    Text("Música toda").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                Spacer(minLength: 0)
            }
            ScrollView(.vertical) {
                Grid(alignment: .leading, horizontalSpacing: Tema.espaco, verticalSpacing: Tema.micro) {
                    ForEach(canais(naMusica: naMusica)) { linha($0) }
                }
                Ajuda(nota).frame(maxWidth: .infinity, alignment: .leading).padding(.top, Tema.micro)
            }
        }
        .padding(Tema.espaco)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var nota: String {
        editor.escuta.fonte == .aoVivo ? "Tudo aqui muda na hora."
            : editor.escuta.material == nil || editor.escuta.temBuses
            ? "Voz, harmonia e chops mudam na hora; bateria e loops, na próxima prévia."
            : "Este render não guarda mais os stems: os volumes valem para a próxima prévia e para o remix."
    }

    private func canais(naMusica: Bool) -> [Canal] {
        let secoes = editor.documento.secoes
        let secao = naMusica ? nil : editor.secao
        var canais = CanalDoMixer.allCases.map { canal in
            // sem chops na seção não há o que nivelar; na música toda, contam só as seções que os têm
            let com = (secao.map { [$0] } ?? secoes).filter { canal != .chops || $0.objeto.objeto("chops") != nil }
            let volumes = com.map { canal.volume(em: $0.objeto) }
            let primeiro = volumes.first ?? 1
            return Canal(id: canal.rawValue, nome: canal.nome, bus: canal.bus, volume: primeiro, varia: volumes.contains { abs($0 - primeiro) > 0.004 },
                         motivoDesligado: com.isEmpty ? (secao == nil ? "Nenhuma seção tem chops." : "A seção não tem chops.") : nil) {
                .volumeDoCanal(secao: secao?.indice, canal, $0)
            }
        }
        if let secao {
            canais += editor.blocos.filter { $0.secao == secao.indice }.map { bloco in
                Canal(id: "loop.\(bloco.id)", nome: editor.nomeDoSom(bloco.recurso), bus: nil, volume: bloco.volume) {
                    .volumeDoLoop(secao: bloco.secao, loop: bloco.loop, $0)
                }
            }
        }
        return canais
    }

    private func linha(_ canal: Canal) -> some View {
        let mostrado = emMovimento?.canal == canal.id ? emMovimento?.volume ?? canal.volume : canal.volume
        let desligado = canal.motivoDesligado ?? editor.motivoDeSoLeitura
        return GridRow {
            Text(canal.nome).lineLimit(1).truncationMode(.middle).frame(width: 130, alignment: .leading).help(canal.nome)
            HStack(spacing: 2) {
                if let bus = canal.bus {
                    BotaoDeEscuta(letra: "M", nome: "Mudo", canal: canal.nome, ligado: editor.escuta.mixagem.mudos.contains(bus), cor: .orange) {
                        editor.escuta.mixagem.alternarMudo(bus)
                    }
                    BotaoDeEscuta(letra: "S", nome: "Solo", canal: canal.nome, ligado: editor.escuta.mixagem.solos.contains(bus), cor: .yellow) {
                        editor.escuta.mixagem.alternarSolo(bus)
                    }
                }
            }
            .disabled(!editor.escuta.temBuses)
            .gridColumnAlignment(.center)
            Slider(value: Binding(get: { Self.decibeis(mostrado) }, set: { mover(canal, para: Self.volume($0)) }), in: Self.faixa) {
                Text("Volume de \(canal.nome)")
            } onEditingChanged: { comecou in
                if comecou { emMovimento = (canal.id, canal.volume) } else { soltar(canal) }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(minWidth: 120)
            .disabled(desligado != nil)
            .help(desligado ?? "Volume de \(canal.nome)")
            .accessibilityValue(TextoDoVolume.decibeis(mostrado))
            Button { editor.aplicar(canal.operacao(1)) } label: {
                Text(canal.varia && emMovimento?.canal != canal.id ? "vários" : TextoDoVolume.decibeis(mostrado))
                    .font(Tema.numeroPequeno).frame(width: 58, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .disabled(desligado != nil || (canal.volume == 1 && !canal.varia))
            .help(canal.varia ? "As seções têm volumes diferentes. Clique para voltar todas a 0 dB" : "Clique para voltar a 0 dB")
            .accessibilityLabel("Voltar \(canal.nome) a 0 dB")
        }
    }

    private func mover(_ canal: Canal, para volume: Double) {
        guard emMovimento != nil else {
            // o teclado e o VoiceOver mudam o valor sem arrasto
            editor.aplicar(canal.operacao(volume))
            return
        }
        emMovimento = (canal.id, volume)
        editor.experimentar(canal.operacao(volume))
    }

    private func soltar(_ canal: Canal) {
        guard let final = emMovimento else { return }
        emMovimento = nil
        if final.canal == canal.id, abs(final.volume - canal.volume) > 0.004 {
            editor.aplicar(canal.operacao(final.volume))
        } else {
            editor.desistirDoExperimento()
        }
    }

    private static let faixa = decibeis(LimitesDoPlano.faixaDoVolume.minimo)...decibeis(LimitesDoPlano.faixaDoVolume.maximo)
    private static func decibeis(_ volume: Double) -> Double { 20 * log10(max(volume, 0.01)) }
    private static func volume(_ decibeis: Double) -> Double { pow(10, decibeis / 20) }
}

/// O M e o S de um canal, coloridos quando ligados, como numa mesa.
private struct BotaoDeEscuta: View {
    let letra: String
    let nome: String
    let canal: String
    let ligado: Bool
    let cor: Color
    let acao: () -> Void

    var body: some View {
        Button(action: acao) {
            Text(letra).font(.caption2.bold())
                .frame(width: 20, height: 18)
                .foregroundStyle(ligado ? Color.black : Color.primary)
                .background(ligado ? cor : Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help("\(nome): só para escutar, não muda o remix")
        .accessibilityLabel("\(nome) de \(canal)")
        .accessibilityAddTraits(ligado ? .isSelected : [])
    }
}
