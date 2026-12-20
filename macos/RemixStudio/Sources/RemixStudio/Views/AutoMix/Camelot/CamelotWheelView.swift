import RemixCore
import SwiftUI

struct CamelotWheelView: View {
    @Environment(AutoMixStore.self) private var store
    @State private var selectedHour: Int = 8
    @State private var selectedLetter: String = "A"

    private var selectedCode: String { "\(selectedHour)\(selectedLetter)" }

    private func isCompatible(hour: Int, letter: String) -> Bool {
        if hour == selectedHour { return true }
        let dist = abs(camelotWheelSteps(from: selectedHour, to: hour))
        return letter == selectedLetter && dist == 1
    }

    var body: some View {
        let libraryKeys = Set((store.setAtivo?.library ?? []).compactMap(\.key))
        VStack(alignment: .leading, spacing: Tema.espaco) {
            Text("Roda de Camelot").font(Tema.titulo)
            HStack(spacing: Tema.margem) {
                GeometryReader { geo in
                    let side = min(geo.size.width, geo.size.height)
                    let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                    ZStack {
                        ForEach(1...12, id: \.self) { hour in
                            let angle = Double(hour - 1) * (2.0 * .pi / 12.0) - .pi / 2.0
                            let outerR = side * 0.40
                            let innerR = side * 0.26
                            wheelButton(hour: hour, letter: "B", radius: outerR, angle: angle, center: center, activeKeys: libraryKeys)
                            wheelButton(hour: hour, letter: "A", radius: innerR, angle: angle, center: center, activeKeys: libraryKeys)
                        }
                        VStack(spacing: 4) {
                            Text(selectedCode).font(.title.bold())
                            Text(selectedLetter == "A" ? "Menor" : "Maior").font(.caption).foregroundStyle(.secondary)
                        }
                        .position(center)
                    }
                }
                .frame(minWidth: 320, minHeight: 320)

                VStack(alignment: .leading, spacing: Tema.espaco) {
                    Cartao(titulo: "Tonalidade Selecionada: \(selectedCode)") {
                        let compatCodes = [
                            "\(selectedHour)\(selectedLetter)",
                            "\(selectedHour)\(selectedLetter == "A" ? "B" : "A")",
                            "\(((selectedHour - 2 + 12) % 12) + 1)\(selectedLetter)",
                            "\((selectedHour % 12) + 1)\(selectedLetter)",
                        ]
                        HStack {
                            ForEach(compatCodes, id: \.self) { BadgePill(text: $0, color: .green) }
                        }
                        let matching = (store.setAtivo?.library ?? []).filter { item in
                            guard let k = item.key else { return false }
                            return compatCodes.contains(k)
                        }
                        if matching.isEmpty {
                            Text("Nenhuma faixa analisada nesta região harmônica.").font(.caption).foregroundStyle(.secondary)
                        } else {
                            ForEach(matching) { item in
                                HStack {
                                    Text(item.filename).font(.callout)
                                    Spacer()
                                    if let k = item.key { BadgePill(text: k, color: .purple) }
                                    if let bpm = item.bpm { BadgePill(text: String(format: "%.1f", bpm), color: .blue) }
                                }
                            }
                        }
                    }
                    Spacer()
                }
                .frame(minWidth: 280, maxWidth: 380)
            }
        }
        .padding(Tema.margem)
    }

    private func wheelButton(hour: Int, letter: String, radius: CGFloat, angle: Double, center: CGPoint, activeKeys: Set<String>) -> some View {
        let code = "\(hour)\(letter)"
        let x = center.x + CGFloat(cos(angle)) * radius
        let y = center.y + CGFloat(sin(angle)) * radius
        let isSelected = (code == selectedCode)
        let compat = isCompatible(hour: hour, letter: letter)
        let hasTrack = activeKeys.contains(code)
        let bg: Color = isSelected ? .accentColor : (compat ? .green.opacity(0.35) : (hasTrack ? .purple.opacity(0.28) : .secondary.opacity(0.12)))

        return Button {
            selectedHour = hour
            selectedLetter = letter
        } label: {
            Text(code)
                .font(.caption.bold())
                .frame(width: 42, height: 30)
                .background(bg, in: Capsule())
                .overlay(Capsule().stroke(hasTrack ? Color.purple : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .position(x: x, y: y)
    }
}
