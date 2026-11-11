// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// İzleyicinin canlı sütunu (hız kutuları + 10 dakikalık grafik) AppKit'te elle çizilir. SwiftUI sürümü saniyede bir
/// güncellenince AppKit bütün pencerenin yerleşim geçişini tetikliyordu (tek başına %1 olan sütun pencerede %3–4
/// tutuyordu); burada güncelleme yalnızca `needsDisplay`dir, yerleşim değişmez. Pencere görünmezken zamanlayıcı çizmez.
struct LiveColumnView: NSViewRepresentable {
    let model: AppModel
    let settings: AppSettings

    func makeNSView(context: Context) -> TrafficCanvasView {
        TrafficCanvasView(model: model, settings: settings)
    }

    func updateNSView(_ view: TrafficCanvasView, context: Context) {}
}

final class TrafficCanvasView: NSView {
    private let model: AppModel
    private let settings: AppSettings
    private var timer: Timer?
    static let window: TimeInterval = 600
    static let buckets = 120
    static let pillHeight: CGFloat = 28
    static let spacing: CGFloat = 6
    static let inset: CGFloat = 10

    init(model: AppModel, settings: AppSettings) {
        self.model = model
        self.settings = settings
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        needsDisplay = true
    }

    private func tick() {
        // Görünmeyen pencerede (kapalı, küçültülmüş, örtülmüş) çizim yok.
        guard let window, window.isVisible, window.occlusionState.contains(.visible) else { return }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let now = Date()
        let rates = model.currentRates
        let packets = model.currentPacketRates
        let samples = model.traffic.buckets(count: Self.buckets, window: Self.window, now: now)
        let colored = settings.monitorColoredGraph
        let outbound = colored ? NSColor(Theme.outbound) : NSColor.secondaryLabelColor
        let inbound = colored ? NSColor(Theme.inbound) : NSColor.secondaryLabelColor.withAlphaComponent(0.7)

        let content = bounds.insetBy(dx: Self.inset, dy: Self.inset)
        let pillWidth = (content.width - Self.spacing) / 2
        drawPill(in: CGRect(x: content.minX, y: content.minY, width: pillWidth, height: Self.pillHeight), rate: rates.outbound, packets: packets.outbound, outbound: true, context: context)
        drawPill(in: CGRect(x: content.minX + pillWidth + Self.spacing, y: content.minY, width: pillWidth, height: Self.pillHeight), rate: rates.inbound, packets: packets.inbound, outbound: false, context: context)

        let captionHeight: CGFloat = 14
        let graphTop = content.minY + Self.pillHeight + Self.spacing
        let graph = CGRect(x: content.minX, y: graphTop, width: content.width, height: max(10, content.maxY - captionHeight - 4 - graphTop))
        let peak = max(1, samples.map { max($0.bytesIn, $0.bytesOut) }.max() ?? 1)
        if settings.trafficGraphShape == .bars {
            drawBars(samples: samples, peak: peak, in: graph, outbound: outbound, inbound: inbound, context: context)
        } else {
            drawCurves(samples: samples, peak: peak, in: graph, outbound: outbound, inbound: inbound, context: context)
        }
        if let top = samples.map(\.bytesOut).max(), top > 0 {
            drawPeakLabel(settings.bytes(top), color: outbound, at: CGPoint(x: graph.minX + 4, y: graph.minY + 4), context: context)
        }
        if let bottom = samples.map(\.bytesIn).max(), bottom > 0 {
            let text = settings.bytes(bottom)
            let size = labelSize(text)
            drawPeakLabel(text, color: inbound, at: CGPoint(x: graph.minX + 4, y: graph.maxY - 4 - size.height), context: context)
        }
        // Alt satır: "10 dakika önce" … "şimdi".
        let captionFont = NSFont.systemFont(ofSize: 10)
        let captionAttributes: [NSAttributedString.Key: Any] = [.font: captionFont, .foregroundColor: NSColor.secondaryLabelColor]
        let ago = settings.t(.graphAgo, Int(Self.window / 60)) as NSString
        let nowText = settings.t(.graphNow) as NSString
        let captionY = content.maxY - captionHeight
        ago.draw(at: CGPoint(x: content.minX, y: captionY), withAttributes: captionAttributes)
        let nowSize = nowText.size(withAttributes: captionAttributes)
        nowText.draw(at: CGPoint(x: content.maxX - nowSize.width, y: captionY), withAttributes: captionAttributes)

        setAccessibilityLabel(settings.t(.graphAccessibility, settings.bytes(samples.reduce(0) { $0 + $1.bytesOut }), settings.bytes(samples.reduce(0) { $0 + $1.bytesIn })) + ". " + settings.t(.graphSent) + " " + settings.rate(rates.outbound) + ", " + settings.t(.graphReceived) + " " + settings.rate(rates.inbound))
    }

    /// `RatePill`: ok simgesi, hız, varsa paket hızı; yönün renginde saydam kapsül.
    private func drawPill(in rect: CGRect, rate: Double, packets: Double, outbound: Bool, context: CGContext) {
        let tint = NSColor(outbound ? Theme.outbound : Theme.inbound)
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil))
        context.setFillColor(tint.withAlphaComponent(0.22).cgColor)
        context.fillPath()
        context.restoreGState()
        var x = rect.minX + 10
        if let image = arrowImage(outbound: outbound) {
            let size = CGSize(width: 11, height: 11)
            image.draw(in: CGRect(x: x, y: rect.midY - size.height / 2, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += size.width + 6
        }
        let rateFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let rateText = settings.rate(rate) as NSString
        let rateAttributes: [NSAttributedString.Key: Any] = [.font: rateFont, .foregroundColor: NSColor.labelColor]
        let rateSize = rateText.size(withAttributes: rateAttributes)
        rateText.draw(at: CGPoint(x: x, y: rect.midY - rateSize.height / 2), withAttributes: rateAttributes)
        x += rateSize.width + 6
        if packets > 0 {
            let packetText = settings.t(.packetRate, packets) as NSString
            let packetAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
            let size = packetText.size(withAttributes: packetAttributes)
            if x + size.width <= rect.maxX - 6 {
                packetText.draw(at: CGPoint(x: x, y: rect.midY - size.height / 2), withAttributes: packetAttributes)
            }
        }
    }

    /// Ok simgeleri bir kez boyanır (görünüm değişince yeniden): her çizimde sembol üretmek çizimin yarısını tutuyordu.
    private var arrowCache: (appearance: String, up: NSImage?, down: NSImage?)?

    private func arrowImage(outbound: Bool) -> NSImage? {
        let appearance = effectiveAppearance.name.rawValue
        if arrowCache?.appearance != appearance {
            func make(_ name: String) -> NSImage? {
                NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .bold))?.tinted(.labelColor)
            }
            arrowCache = (appearance, make("arrow.up.right"), make("arrow.down.left"))
        }
        return outbound ? arrowCache?.up : arrowCache?.down
    }

    /// Aynalı çubuklar: gönderilen eksenin üstünde, alınan altında; arkada kova başına koyu yuva (bkz. `TrafficGraphView`).
    private func drawBars(samples: [TrafficSample], peak: Int64, in rect: CGRect, outbound: NSColor, inbound: NSColor, context: CGContext) {
        let half = rect.height / 2
        let count = max(1, samples.count)
        let step = rect.width / CGFloat(count)
        let barWidth = max(1.5, step * 0.62)
        let amplitude = half - 3
        let slot = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        for (index, sample) in samples.enumerated() {
            let x = rect.minX + CGFloat(index) * step + (step - barWidth) / 2
            context.addPath(CGPath(roundedRect: CGRect(x: x, y: rect.minY, width: barWidth, height: rect.height), cornerWidth: 1, cornerHeight: 1, transform: nil))
            context.setFillColor(slot)
            context.fillPath()
            let up = CGFloat(Double(sample.bytesOut) / Double(peak)) * amplitude
            let down = CGFloat(Double(sample.bytesIn) / Double(peak)) * amplitude
            if sample.bytesOut > 0 {
                context.addPath(CGPath(roundedRect: CGRect(x: x, y: rect.minY + half - max(1.5, up), width: barWidth, height: max(1.5, up)), cornerWidth: 1, cornerHeight: 1, transform: nil))
                context.setFillColor(outbound.cgColor)
                context.fillPath()
            }
            if sample.bytesIn > 0 {
                context.addPath(CGPath(roundedRect: CGRect(x: x, y: rect.minY + half, width: barWidth, height: max(1.5, down)), cornerWidth: 1, cornerHeight: 1, transform: nil))
                context.setFillColor(inbound.cgColor)
                context.fillPath()
            }
        }
        context.setStrokeColor(NSColor.secondaryLabelColor.withAlphaComponent(0.35).cgColor)
        context.setLineWidth(1)
        context.move(to: CGPoint(x: rect.minX, y: rect.minY + half))
        context.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + half))
        context.strokePath()
    }

    /// Aynalı alan grafiği: `TrafficGraphView.area` ile aynı eğriler, eksenden dışa doğru solan dolgu.
    private func drawCurves(samples: [TrafficSample], peak: Int64, in rect: CGRect, outbound: NSColor, inbound: NSColor, context: CGContext) {
        let half = rect.height / 2
        let upper = TrafficGraphView.area(values: samples.map { Double($0.bytesOut) / Double(peak) }, width: rect.width, baseline: half, amplitude: -(half - 2)).cgPath
        let lower = TrafficGraphView.area(values: samples.map { Double($0.bytesIn) / Double(peak) }, width: rect.width, baseline: half, amplitude: half - 2).cgPath
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        for (path, color, fromTop) in [(upper, outbound, true), (lower, inbound, false)] {
            context.saveGState()
            context.addPath(path)
            context.clip()
            let colors = [color.withAlphaComponent(fromTop ? 0.75 : 0.15).cgColor, color.withAlphaComponent(fromTop ? 0.15 : 0.75).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: rect.height), options: [])
            }
            context.restoreGState()
            context.addPath(path)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(1.5)
            context.strokePath()
        }
        context.setStrokeColor(NSColor.secondaryLabelColor.withAlphaComponent(0.35).cgColor)
        context.setLineWidth(1)
        context.setLineDash(phase: 0, lengths: [3, 3])
        context.move(to: CGPoint(x: 0, y: half))
        context.addLine(to: CGPoint(x: rect.width, y: half))
        context.strokePath()
        context.restoreGState()
    }

    private static let peakFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)

    private func labelSize(_ text: String) -> CGSize {
        let size = (text as NSString).size(withAttributes: [.font: Self.peakFont])
        return CGSize(width: size.width + 12, height: size.height + 4)
    }

    /// Köşedeki tepe değer etiketi: renkli, yarı saydam zemin (eğrinin tepesine denk gelse de okunur).
    private func drawPeakLabel(_ text: String, color: NSColor, at origin: CGPoint, context: CGContext) {
        let size = labelSize(text)
        let rect = CGRect(origin: origin, size: size)
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil))
        context.setFillColor(NSColor.windowBackgroundColor.withAlphaComponent(0.85).cgColor)
        context.fillPath()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil))
        context.setFillColor(color.withAlphaComponent(0.35).cgColor)
        context.fillPath()
        context.restoreGState()
        (text as NSString).draw(at: CGPoint(x: origin.x + 6, y: origin.y + 2), withAttributes: [.font: Self.peakFont, .foregroundColor: NSColor.labelColor])
    }
}
