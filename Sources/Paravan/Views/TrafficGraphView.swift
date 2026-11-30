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
    /// Grafiğin dondurulduğu an (barındıran pencere görünmezken); nil ise canlı.
    var frozenAt: Date?
    @Environment(AppSettings.self) private var settings

    static let outboundColor = Theme.outbound
    static let inboundColor = Theme.inbound

    var body: some View {
        if let fixed = end ?? frozenAt {
            // Sabit an: zaman çizelgesi kurulmaz, grafik bir kez çizilir.
            graph(now: fixed)
        } else {
            // Saniyede bir yeniden çizilir: pencere "şimdi"ye göre kaydığından örnek gelmese de eğri sola akar.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                graph(now: context.date)
            }
        }
    }

    private func graph(now: Date) -> some View {
        let samples = history.buckets(count: buckets, window: window, now: now)
        let peak = max(1, samples.map { max($0.bytesIn, $0.bytesOut) }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { proxy in
                if settings.trafficGraphShape == .bars {
                    bars(samples: samples, peak: peak, size: proxy.size)
                } else {
                    curves(samples: samples, peak: peak, size: proxy.size)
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

    /// Aynalı dikey çubuklar: her kova bir çubuk, gönderilen eksenin üstünde, alınan altında; arkada kova başına
    /// koyu bir yuva. Hepsi tek `Canvas` çizimidir (150 çubuk, saniyede bir).
    private func bars(samples: [TrafficSample], peak: Int64, size: CGSize) -> some View {
        let outColor = colored ? Self.outboundColor : Color.secondary
        let inColor = colored ? Self.inboundColor : Color.secondary.opacity(0.7)
        return Canvas { context, _ in
            let half = size.height / 2
            let count = max(1, samples.count)
            let step = size.width / CGFloat(count)
            let barWidth = max(1.5, step * 0.62)
            let amplitude = half - 3
            for (index, sample) in samples.enumerated() {
                let x = CGFloat(index) * step + (step - barWidth) / 2
                // Yuva: arka plandaki koyu şerit.
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: barWidth, height: size.height), cornerRadius: 1), with: .color(Color.primary.opacity(0.06)))
                let up = CGFloat(Double(sample.bytesOut) / Double(peak)) * amplitude
                let down = CGFloat(Double(sample.bytesIn) / Double(peak)) * amplitude
                // En küçük trafik de bir piksellik iz bırakır.
                if sample.bytesOut > 0 {
                    context.fill(Path(roundedRect: CGRect(x: x, y: half - max(1.5, up), width: barWidth, height: max(1.5, up)), cornerRadius: 1), with: .color(outColor))
                }
                if sample.bytesIn > 0 {
                    context.fill(Path(roundedRect: CGRect(x: x, y: half, width: barWidth, height: max(1.5, down)), cornerRadius: 1), with: .color(inColor))
                }
            }
            var axis = Path()
            axis.move(to: CGPoint(x: 0, y: half))
            axis.addLine(to: CGPoint(x: size.width, y: half))
            context.stroke(axis, with: .color(Color.secondary.opacity(0.35)), lineWidth: 1)
        }
    }

    private func curves(samples: [TrafficSample], peak: Int64, size: CGSize) -> some View {
        let half = size.height / 2
        let width = size.width
        let upper = Self.area(values: samples.map { Double($0.bytesOut) / Double(peak) }, width: width, baseline: half, amplitude: -(half - 2))
        let lower = Self.area(values: samples.map { Double($0.bytesIn) / Double(peak) }, width: width, baseline: half, amplitude: half - 2)
        let outColor = colored ? Self.outboundColor : Color.secondary
        let inColor = colored ? Self.inboundColor : Color.secondary
        return ZStack {
            upper.fill(LinearGradient(colors: [outColor.opacity(0.75), outColor.opacity(0.15)], startPoint: .top, endPoint: .bottom))
            upper.stroke(outColor, lineWidth: 1.5)
            lower.fill(LinearGradient(colors: [inColor.opacity(0.15), inColor.opacity(0.75)], startPoint: .top, endPoint: .bottom))
            lower.stroke(colored ? Self.inboundColor : Color.secondary.opacity(0.7), lineWidth: 1.5)
            Path { path in
                path.move(to: CGPoint(x: 0, y: half))
                path.addLine(to: CGPoint(x: width, y: half))
            }
            .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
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
                // Halkanın içi dardır: tam sayı yüzde (ayrıntı ipucunda ve erişilebilirlik etiketinde).
                Text(settings.percent(outboundShare, fractionDigits: 0...0)).font(.caption2.monospacedDigit().weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(lineWidth / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
        .help(description)
    }
}

/// Canlı hız kutuları: `traffic`i yalnızca bu küçük görünüm okur; saniyede bir yalnızca bu yeniden çizilir, onu
/// barındıran büyük pencere değil.
struct LiveRatePills: View {
    @Environment(AppModel.self) private var model
    var showsPackets = true
    var width: CGFloat?

    var body: some View {
        RatePills(rates: model.currentRates, packets: showsPackets ? model.currentPacketRates : (inbound: 0, outbound: 0), width: width)
    }
}

/// Hız kutuları çifti (gönderilen, alınan); veriler dışarıdan verilir (dondurulmuş panel için).
struct RatePills: View {
    let rates: (inbound: Double, outbound: Double)
    var packets: (inbound: Double, outbound: Double) = (0, 0)
    var width: CGFloat?

    var body: some View {
        // Sabit (ya da kabın tamamına yayılan) genişlik: metin "1 kB/sn"den "12 kB/sn"ye geçince kutu büyümez. Büyüseydi
        // AppKit her saniye pencerenin bütün barındırma ağacını yeniden yerleştirirdi (izleyicide ölçülen %10 işlemci).
        HStack(spacing: 6) {
            RatePill(rate: rates.outbound, outbound: true, packets: packets.outbound).frame(width: width).frame(maxWidth: width == nil ? .infinity : nil)
            RatePill(rate: rates.inbound, outbound: false, packets: packets.inbound).frame(width: width).frame(maxWidth: width == nil ? .infinity : nil)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Canlı trafik grafiği: `traffic`i yalnızca bu görünüm okur (bkz. `LiveRatePills`).
struct LiveTrafficGraph: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    var window: TimeInterval = 600
    var buckets = 120

    var body: some View {
        TrafficGraphView(history: model.traffic, window: window, buckets: buckets, colored: settings.monitorColoredGraph)
    }
}
