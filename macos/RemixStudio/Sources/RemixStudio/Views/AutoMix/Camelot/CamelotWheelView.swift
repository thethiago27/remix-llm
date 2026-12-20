import RemixCore
import SwiftUI

/// Set ▸ Harmonia: a roda de Camelot com os tons das faixas do set marcados; escolher um tom mostra os vizinhos compatíveis e as faixas que
/// caem neles.
struct CamelotWheelView: View {
    @Environment(AutoMixStore.self) private var autoMix
    @State private var hora: Int = 8
    @State private var letra: String = "A"

    private var codigo: String { "\(hora)\(letra)" }

    private var compativeis: [String] {
        [
            "\(hora)\(letra)",
            "\(hora)\(letra == "A" ? "B" : "A")",
            "\(((hora - 2 + 12) % 12) + 1)\(letra)",
            "\((hora % 12) + 1)\(letra)",
        ]
    }

    var body: some View {
        let biblioteca = autoMix.setAtivo?.library ?? []
        let tonsDoSet = Set(biblioteca.compactMap(\.key))
        HSplitView {
            GeometryReader { geo in
                let lado = min(geo.size.width, geo.size.height)
                let centro = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                ZStack {
                    Circle().strokeBorder(.separator).frame(width: lado * 0.92, height: lado * 0.92).position(centro)
                    Circle().strokeBorder(.separator).frame(width: lado * 0.62, height: lado * 0.62).position(centro)
                    ForEach(1...12, id: \.self) { h in
                        let angulo = Double(h - 1) * (2.0 * .pi / 12.0) - .pi / 2.0
                        botao(hora: h, letra: "B", raio: lado * 0.38, angulo: angulo, centro: centro, tonsDoSet: tonsDoSet)
                        botao(hora: h, letra: "A", raio: lado * 0.24, angulo: angulo, centro: centro, tonsDoSet: tonsDoSet)
                    }
                    VStack(spacing: 2) {
                        Text(codigo).font(.title.weight(.semibold)).monospacedDigit()
                        Text(letra == "A" ? "Menor" : "Maior").font(Tema.legenda).foregroundStyle(.secondary)
                    }
                    .position(centro)
                }
            }
            .frame(minWidth: 340, minHeight: 340)
            .padding(Tema.margem)

            List {
                Section("Compatíveis com \(codigo)") {
                    Text(compativeis.joined(separator: "  ·  ")).font(Tema.numero)
                }
                Section("Faixas nesses tons") {
                    let combinam = biblioteca.filter { $0.key.map(compativeis.contains) ?? false }
                    if combinam.isEmpty {
                        Text("Nenhuma faixa analisada nesta região.").foregroundStyle(.secondary)
                    }
                    ForEach(combinam) { item in
                        HStack {
                            Text((item.filename as NSString).deletingPathExtension).lineLimit(1)
                            Spacer()
                            Text(item.key ?? "").font(Tema.numeroPequeno).foregroundStyle(.secondary)
                            Text(Formato.bpm(item.bpm)).font(Tema.numeroPequeno).foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                        }
                    }
                }
                Section {
                    HStack(spacing: Tema.espaco) {
                        legenda(Color.accentColor, "Escolhido")
                        legenda(Color.accentColor.opacity(0.25), "Compatível")
                        HStack(spacing: 4) {
                            Circle().fill(.primary).frame(width: 5, height: 5)
                            Text("Tem faixa no set").font(Tema.legenda).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .frame(minWidth: 260, idealWidth: 320, maxWidth: 420)
        }
        .onAppear {
            // começa no tom da primeira faixa analisada, não num 8A arbitrário
            guard let tom = biblioteca.compactMap(\.key).first, let h = Int(tom.dropLast()), let l = tom.last.map(String.init) else { return }
            hora = h
            letra = l
        }
    }

    private func legenda(_ cor: Color, _ texto: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(cor).frame(width: 12, height: 8)
            Text(texto).font(Tema.legenda).foregroundStyle(.secondary)
        }
    }

    private func compativel(_ h: Int, _ l: String) -> Bool {
        if h == hora { return true }
        return l == letra && abs(camelotWheelSteps(from: hora, to: h)) == 1
    }

    private func botao(hora h: Int, letra l: String, raio: CGFloat, angulo: Double, centro: CGPoint, tonsDoSet: Set<String>) -> some View {
        let c = "\(h)\(l)"
        let escolhido = c == codigo
        let temFaixa = tonsDoSet.contains(c)
        let fundo: Color = escolhido ? .accentColor : (compativel(h, l) ? .accentColor.opacity(0.25) : .secondary.opacity(0.1))
        return Button {
            hora = h
            letra = l
        } label: {
            VStack(spacing: 1) {
                Text(c).font(.caption.weight(.semibold)).monospacedDigit()
                Circle().fill(temFaixa ? (escolhido ? Color.white : Color.primary) : .clear).frame(width: 4, height: 4)
            }
            .foregroundStyle(escolhido ? .white : .primary)
            .frame(width: 44, height: 32)
            .background(fundo, in: RoundedRectangle(cornerRadius: Tema.raio))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: centro.x + CGFloat(cos(angulo)) * raio, y: centro.y + CGFloat(sin(angulo)) * raio)
        .help(temFaixa ? "\(c): tem faixa no set" : c)
        .accessibilityAddTraits(escolhido ? .isSelected : [])
    }
}
