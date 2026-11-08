// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Gönderilen (yukarı, mor) ve alınan (aşağı, mavi) trafiğin çubuk grafiği; tek renkli biçim de desteklenir.
struct TrafficGraphView: View {
    let history: TrafficHistory
    var window: TimeInterval = 300
    var buckets = 60
    var colored = true
    var showsLabels = true
    @Environment(AppSettings.self) private var settings

    static let outboundColor = Color(red: 0.78, green: 0.35, blue: 0.95)
    static let inboundColor = Color(red: 0.25, green: 0.55, blue: 1.0)

    var body: some View {
        let samples = history.buckets(count: buckets, window: window)
        let peak = max(1, samples.map { max($0.bytesIn, $0.bytesOut) }.max() ?? 1)
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { proxy in
                let width = proxy.size.width / CGFloat(buckets)
                let half = proxy.size.height / 2
                Canvas { context, size in
                    let midline = Path(CGRect(x: 0, y: half - 0.5, width: size.width, height: 1))
                    context.fill(midline, with: .color(.secondary.opacity(0.3)))
                    for (index, sample) in samples.enumerated() {
                        let x = CGFloat(index) * width + width * 0.2
                        let barWidth = max(1, width * 0.6)
                        let up = CGFloat(sample.bytesOut) / CGFloat(peak) * (half - 2)
                        let down = CGFloat(sample.bytesIn) / CGFloat(peak) * (half - 2)
                        if up > 0 {
                            context.fill(Path(roundedRect: CGRect(x: x, y: half - up, width: barWidth, height: up), cornerRadius: 1), with: .color(colored ? Self.outboundColor : .secondary))
                        }
                        if down > 0 {
                            context.fill(Path(roundedRect: CGRect(x: x, y: half, width: barWidth, height: down), cornerRadius: 1), with: .color(colored ? Self.inboundColor : .secondary.opacity(0.7)))
                        }
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if showsLabels, let top = samples.map(\.bytesOut).max(), top > 0 {
                    peakLabel(settings.bytes(top), color: colored ? Self.outboundColor : .secondary)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if showsLabels, let bottom = samples.map(\.bytesIn).max(), bottom > 0 {
                    peakLabel(settings.bytes(bottom), color: colored ? Self.inboundColor : .secondary)
                }
            }
            .accessibilityLabel(settings.t(.graphAccessibility, settings.bytes(samples.reduce(0) { $0 + $1.bytesOut }), settings.bytes(samples.reduce(0) { $0 + $1.bytesIn })))
            if showsLabels {
                HStack {
                    Text(settings.t(.graphAgo, Int(window / 60)))
                    Spacer()
                    Text(settings.t(.graphNow))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }
}

extension TrafficGraphView {
    /// Grafiğin köşesindeki tepe değer etiketi (en yüksek kovanın toplamı).
    func peakLabel(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.monospacedDigit().weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.35), in: RoundedRectangle(cornerRadius: 5))
            .padding(4)
            .accessibilityHidden(true)
    }
}

/// Hız rozeti: ok ve biçimlendirilmiş hız.
struct RatePill: View {
    let rate: Double
    let outbound: Bool
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: outbound ? "arrow.up" : "arrow.down").font(.caption.weight(.bold))
            Text(settings.rate(rate)).font(.callout.monospacedDigit().weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background((outbound ? TrafficGraphView.outboundColor : TrafficGraphView.inboundColor).opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel(settings.t(outbound ? .graphSent : .graphReceived) + " " + settings.rate(rate))
    }
}
