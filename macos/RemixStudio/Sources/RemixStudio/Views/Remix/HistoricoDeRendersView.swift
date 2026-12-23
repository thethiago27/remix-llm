import RemixCore
import SwiftUI

/// Os renders do remix, do mais novo para o mais antigo (item 3.3 do mapeamento de 22/12). Clicar mostra e toca a versão (a onda, os marcos e a
/// crítica passam a ser os dela, e o transporte compara com a original na mesma posição). A estrela mantém o render completo quando os antigos
/// são compactados (Ajustes ▸ Armazenamento).
struct HistoricoDeRendersView: View {
    @Environment(EstudioStore.self) private var estudio

    var body: some View {
        let renders = Array((estudio.projeto?.renders ?? []).enumerated().reversed())
        VStack(alignment: .leading, spacing: 0) {
            ForEach(renders, id: \.element.job) { indice, render in
                LinhaDoRender(numero: indice + 1, render: render, atual: estudio.renderAtual?.job == render.job,
                              comStems: estudio.temStems(render))
                if indice > 0 { Divider() }
            }
        }
        .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: Tema.raio))
    }
}

private struct LinhaDoRender: View {
    @Environment(EstudioStore.self) private var estudio
    let numero: Int
    let render: RenderDoProjeto
    let atual: Bool
    let comStems: Bool

    var body: some View {
        HStack(spacing: Tema.espaco) {
            Image(systemName: atual ? "speaker.wave.2.fill" : "waveform")
                .foregroundStyle(atual ? Color.accentColor : .secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(titulo).font(.callout.weight(atual ? .semibold : .regular))
                Text(detalhes).font(Tema.legenda).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if !comStems {
                Text("sem stems")
                    .font(Tema.legenda).foregroundStyle(.secondary)
                    .help("Este render não tem os stems no disco (compactado, ou gerado sem “Exportar stems”). Renderize esta versão do plano "
                          + "para tê-los de novo.")
            }
            Button {
                Task { await estudio.marcarParaManter(render, render.manter != true) }
            } label: {
                Image(systemName: render.manter == true ? "star.fill" : "star")
                    .foregroundStyle(render.manter == true ? Color.yellow : .secondary)
            }
            .buttonStyle(.borderless)
            .help(render.manter == true ? "Deixar a compactação tirar os stems deste render" : "Manter este render completo (stems e Atmos)")
            .accessibilityLabel(render.manter == true ? "Desmarcar manter" : "Manter completo")
        }
        .padding(.horizontal, Tema.espaco)
        .padding(.vertical, Tema.espacoPequeno)
        .contentShape(Rectangle())
        .onTapGesture { if !atual { Task { await estudio.abrirRender(render) } } }
        .contextMenu {
            Button("Ouvir este render") { Task { await estudio.abrirRender(render) } }.disabled(atual)
            Button(render.manter == true ? "Deixar compactar" : "Manter completo") {
                Task { await estudio.marcarParaManter(render, render.manter != true) }
            }
            Divider()
            Button("Mostrar no Finder") { estudio.revelarRender(render) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(atual ? [.isSelected, .isButton] : .isButton)
        .help(atual ? "O render que está tocando" : "Ouvir este render")
    }

    private var titulo: String {
        let rotulo = render.rotulo.map { " · \($0)" } ?? ""
        return "Render \(numero)\(rotulo)"
    }

    private var detalhes: String {
        var partes = [String(format: "plano %04d", render.versaoDoPlano)]
        if !render.secoes.isEmpty { partes.append("só \(render.secoes)") }
        if !render.flagsEfetivas.isEmpty { partes.append(render.flagsEfetivas.count == 1 ? "1 flag" : "\(render.flagsEfetivas.count) flags") }
        if let quando = render.criadoEm { partes.append(quando.formatted(date: .abbreviated, time: .shortened)) }
        return partes.joined(separator: " · ")
    }
}
