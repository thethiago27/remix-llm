import RemixCore
import SwiftUI

struct BadgePill: View {
    let text: String
    var color: Color = .accentColor

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}

struct VUMeterView: View {
    let level: Float
    var label: String = ""

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let clamped = CGFloat(min(1.0, max(0.0, level)))
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 3).fill(.quaternary)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LinearGradient(colors: [.green, .yellow, .red], startPoint: .bottom, endPoint: .top))
                        .frame(height: geo.size.height * clamped)
                }
            }
            if !label.isEmpty {
                Text(label).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
        }
    }
}

struct RotaryKnob: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var unit: String = ""

    var body: some View {
        VStack(spacing: 4) {
            let norm = (value - range.lowerBound) / max(1e-9, range.upperBound - range.lowerBound)
            ZStack {
                Circle()
                    .stroke(.quaternary, lineWidth: 4)
                Circle()
                    .trim(from: 0, to: CGFloat(min(1, max(0, norm))))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Text(String(format: "%.0f%@", value, unit))
                    .font(.caption2.monospacedDigit())
            }
            .frame(width: 48, height: 48)
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let span = range.upperBound - range.lowerBound
                let delta = Double(-g.translation.height) / 140.0 * span
                value = min(range.upperBound, max(range.lowerBound, value + delta * 0.08))
            })
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct WaveformRGBCanvas: View {
    let waveform: WaveformRGB?
    var progress: Double? = nil
    var onSeek: ((Double) -> Void)? = nil

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                guard let wf = waveform, !wf.amp.isEmpty else {
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.secondary.opacity(0.08)))
                    return
                }
                let mid = size.height / 2
                let w = size.width / CGFloat(wf.amp.count)
                for i in wf.amp.indices {
                    let a = CGFloat(min(1.0, max(0.0, wf.amp[i])))
                    let low = i < wf.low.count ? Double(wf.low[i]) : 0.3
                    let midB = i < wf.mid.count ? Double(wf.mid[i]) : 0.3
                    let high = i < wf.high.count ? Double(wf.high[i]) : 0.3
                    let sum = max(1e-5, low + midB + high)
                    let col = Color(red: min(1, 0.25 + 0.75 * low / sum), green: min(1, 0.2 + 0.8 * midB / sum), blue: min(1, 0.25 + 0.75 * high / sum))
                    let h = max(1, a * mid)
                    let rect = CGRect(x: CGFloat(i) * w, y: mid - h, width: max(1, w - 0.5), height: h * 2)
                    ctx.fill(Path(rect), with: .color(col.opacity(0.85)))
                }
                if let p = progress {
                    let x = size.width * CGFloat(min(1, max(0, p)))
                    ctx.fill(Path(CGRect(x: x, y: 0, width: 2, height: size.height)), with: .color(.white))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { pt in
                guard let onSeek, geo.size.width > 0 else { return }
                onSeek(Double(min(1, max(0, pt.x / geo.size.width))))
            }
        }
    }
}

struct InstrumentLanesView: View {
    let analysis: AutoMixTrackAnalysis

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            lane("Voz", values: analysis.profile.vocalActivity.map(Double.init), color: .pink)
            lane("Percussão", values: analysis.profile.percussiveRatio.map(Double.init), color: .orange)
            if !analysis.drumActivity.isEmpty {
                lane("Bateria", values: analysis.drumActivity, color: .cyan)
            }
            if !analysis.bassActivity.isEmpty {
                lane("Baixo", values: analysis.bassActivity, color: .purple)
            }
        }
    }

    private func lane(_ title: String, values: [Double], color: Color) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.caption2).foregroundStyle(.secondary).frame(width: 68, alignment: .leading)
            Canvas { ctx, size in
                guard !values.isEmpty else { return }
                let w = size.width / CGFloat(values.count)
                for (i, v) in values.enumerated() {
                    let h = max(1, CGFloat(min(1, max(0, v))) * size.height)
                    ctx.fill(Path(CGRect(x: CGFloat(i) * w, y: size.height - h, width: max(1, w), height: h)), with: .color(color.opacity(0.75)))
                }
            }
            .frame(height: 16)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 3))
        }
    }
}
