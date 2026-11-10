// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Aynalı alan grafiği: gönderilen trafik eksenin üstünde menekşe, alınan trafik altında turkuaz, yumuşak eğrilerle.
/// Tek renkli biçimde iki yüzey gri tonlarıdır.
struct TrafficGraphView: View {
    let history: TrafficHistory
    var window: TimeInterval = 300
    var buckets = 60
    var colored = true
    var showsLabels = true
    /// Pencerenin bitişi (sayfalarken geçmişte bir an); nil ise şimdi.
    var end: Date?
    @Environment(AppSettings.self) private var settings

    static let outboundColor = Theme.outbound
    static let inboundColor = Theme.inbound

    var body: some View {
        // Saniyede bir yeniden çizilir: pencere "şimdi"ye göre kaydığından örnek gelmese de eğri sola akar.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            graph(now: end ?? context.date)
        }
    }

    private func graph(now: Date) -> some View {
        let samples = history.buckets(count: buckets, window: window, now: now)
        let peak = max(1, samples.map { max($0.bytesIn, $0.bytesOut) }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { proxy in
                let half = proxy.size.height / 2
                let width = proxy.size.width
                let upper = Self.area(values: samples.map { Double($0.bytesOut) / Double(peak) }, width: width, baseline: half, amplitude: -(half - 2))
                let lower = Self.area(values: samples.map { Double($0.bytesIn) / Double(peak) }, width: width, baseline: half, amplitude: half - 2)
                ZStack {
                    upper.fill(LinearGradient(colors: [(colored ? Self.outboundColor : Color.secondary).opacity(0.75), (colored ? Self.outboundColor : Color.secondary).opacity(0.15)], startPoint: .top, endPoint: .bottom))
                    upper.stroke(colored ? Self.outboundColor : Color.secondary, lineWidth: 1.5)
                    lower.fill(LinearGradient(colors: [(colored ? Self.inboundColor : Color.secondary).opacity(0.15), (colored ? Self.inboundColor : Color.secondary).opacity(0.75)], startPoint: .top, endPoint: .bottom))
                    lower.stroke(colored ? Self.inboundColor : Color.secondary.opacity(0.7), lineWidth: 1.5)
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: half))
                        path.addLine(to: CGPoint(x: width, y: half))
                    }
                    .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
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
                    if let end {
                        Text(settings.date(end.addingTimeInterval(-window)))
                    } else {
                        Text(settings.t(.graphAgo, Int(window / 60)))
                    }
                    Spacer()
                    Text(end.map { settings.date($0) } ?? settings.t(.graphNow))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }

    /// Değerleri (0…1) yumuşak bir eğriyle çizip eksene kapatır; `amplitude` negatifse eğri eksenin üstüne çıkar.
    static func area(values: [Double], width: CGFloat, baseline: CGFloat, amplitude: CGFloat) -> Path {
        var path = Path()
        guard values.count > 1, width > 0 else { return path }
        let step = width / CGFloat(values.count - 1)
        let points = values.enumerated().map { CGPoint(x: CGFloat($0.offset) * step, y: baseline + CGFloat($0.element) * amplitude) }
        path.move(to: CGPoint(x: 0, y: baseline))
        path.addLine(to: points[0])
        for index in 1..<points.count {
            let previous = points[index - 1], current = points[index]
            let control1 = CGPoint(x: (previous.x + current.x) / 2, y: previous.y)
            let control2 = CGPoint(x: (previous.x + current.x) / 2, y: current.y)
            path.addCurve(to: current, control1: control1, control2: control2)
        }
        path.addLine(to: CGPoint(x: width, y: baseline))
        path.closeSubpath()
        return path
    }

    /// Grafiğin köşesindeki tepe değer etiketi (en yüksek kovanın toplamı).
    func peakLabel(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.monospacedDigit().weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            // Opak zemin: etiket eğrinin tepesine denk gelse de okunur.
            .background(color.opacity(0.35), in: RoundedRectangle(cornerRadius: 5))
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
            .padding(4)
            .accessibilityHidden(true)
    }
}

/// Hız rozeti: ok ve biçimlendirilmiş hız.
struct RatePill: View {
    let rate: Double
    let outbound: Bool
    /// Paket hızı (paket/sn); bilinmiyorsa (süzgeç kipi) gösterilmez.
    var packets: Double = 0
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: outbound ? "arrow.up.right" : "arrow.down.left").font(.caption.weight(.bold))
            Text(settings.rate(rate)).font(.callout.monospacedDigit().weight(.semibold))
            if packets > 0 {
                Text(settings.t(.packetRate, packets)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background((outbound ? Theme.outbound : Theme.inbound).opacity(0.22), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel(settings.t(outbound ? .graphSent : .graphReceived) + " " + settings.rate(rate))
    }
}

/// Gelen/giden oranı halkası: giden ve gelen baytların payı; ortada giden payı. Veri yoksa boş halka.
struct TrafficRing: View {
    let bytesIn: Int64
    let bytesOut: Int64
    var lineWidth: CGFloat = 9
    @Environment(AppSettings.self) private var settings

    var outboundShare: Double {
        let total = bytesIn + bytesOut
        return total > 0 ? Double(bytesOut) / Double(total) : 0
    }

    var body: some View {
        let description = settings.t(.ringAccessibility, settings.percent(outboundShare), settings.bytes(bytesOut), settings.bytes(bytesIn))
        ZStack {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.15), lineWidth: lineWidth)
                if bytesIn + bytesOut > 0 {
                    Circle().trim(from: 0, to: outboundShare).stroke(Theme.outbound, style: StrokeStyle(lineWidth: lineWidth))
                    Circle().trim(from: outboundShare, to: 1).stroke(Theme.inbound, style: StrokeStyle(lineWidth: lineWidth))
                }
            }
            .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.outbound)
                Text(settings.percent(outboundShare)).font(.caption2.monospacedDigit().weight(.semibold))
            }
        }
        .padding(lineWidth / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
        .help(description)
    }
}
