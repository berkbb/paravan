// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Menü çubuğu penceresi: çalışma kipi, hızlar, trafik grafiği, son etkinlik, reddedilenler ve kısayollar.
struct StatusMenuView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings
    @State private var showDenied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(OperationMode.allCases, id: \.self) { mode in
                        Button {
                            model.setOperationMode(mode)
                        } label: {
                            Label(settings.t(mode.titleKey), systemImage: mode.systemImage)
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: settings.operationMode.systemImage)
                            .font(.title2)
                            .foregroundStyle(settings.operationMode.tint)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(settings.t(.settingsOperationMode)).font(.caption).foregroundStyle(.secondary)
                            Text(settings.t(settings.operationMode.titleKey)).font(.headline)
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: .rect(cornerRadius: 12))
                .accessibilityIdentifier("paravan.status.mode")

                Button {
                    model.setFilterEnabled(!settings.filterEnabled)
                } label: {
                    Image(systemName: model.statusIconState.filterEnabled ? "shield.checkered" : "shield.slash")
                        .font(.title2)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.glass)
                .help(settings.t(.menuFilterEnabled))
                .accessibilityLabel(settings.t(.menuFilterEnabled))
                .disabled(!model.extensionStatus.isRunning && model.extensionStatus != .installedDisabled)
            }

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    RatePill(rate: model.currentRates.outbound, outbound: true)
                    RatePill(rate: model.currentRates.inbound, outbound: false)
                }
                TrafficGraphView(history: model.traffic, colored: settings.monitorColoredGraph)
                    .frame(height: 90)
            }
            .padding(10)
            .glassEffect(.regular, in: .rect(cornerRadius: 12))

            if model.monitorMode == .sampling {
                let shadow = model.summary.shadowDeniedCount
                Label(shadow > 0 ? settings.t(.statusShadowDenied, shadow) : settings.t(.filterStatusObserving), systemImage: shadow > 0 ? "xmark.circle" : "eye")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help(settings.t(.shadowHelp))
            }

            Text(settings.t(.statusRecentActivity))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            let recent = model.connections.recentProcesses(limit: 4)
            if recent.isEmpty {
                Text(settings.t(.statusNoActivity)).font(.callout).foregroundStyle(.tertiary)
            }
            ForEach(recent, id: \.matchKey) { process in
                Button {
                    model.monitorSelectedProcessKey = process.matchKey
                    model.openWindow(WindowID.monitor)
                } label: {
                    HStack(spacing: 8) {
                        ProcessIcon(process: process, size: 18)
                        Text(model.processName(process)).lineLimit(1)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }

            Divider()
            DisclosureGroup(isExpanded: $showDenied) {
                let denied = model.connections.recentlyDenied(limit: 5)
                if denied.isEmpty {
                    Text(settings.t(.statusNoDenied)).font(.caption).foregroundStyle(.tertiary)
                }
                ForEach(denied) { record in
                    HStack(spacing: 6) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red).font(.caption)
                        Text(record.process.displayName).font(.caption).lineLimit(1)
                        Text("→").font(.caption).foregroundStyle(.secondary)
                        Text(record.remoteDisplay).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            } label: {
                Text(settings.t(.statusRecentlyDenied)).font(.callout)
            }
            Divider()
            Button(settings.t(.statusManageRules)) { model.presentMainWindow() }
                .buttonStyle(.plain)
            Button(settings.t(.menuShowMonitor)) { model.openWindow(WindowID.monitor) }
                .buttonStyle(.plain)
            Button(settings.t(.statusSettings)) {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
            .buttonStyle(.plain)
            HStack {
                Spacer()
                Button(settings.t(.menuBarQuit)) { NSApp.terminate(nil) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 320)
    }
}

/// Menü çubuğu simgesi: son saniyelerin trafiğini gösteren canlı çubuklar (üst yarı gönderilen, alt yarı alınan) ya da
/// kalkan; yanında çalışma kipi işareti; engellenen bağlantıda kısa süre kırmızı kalkan, izleme kapalıysa uyarı.
struct StatusMenuLabel: View {
    let state: StatusIconState
    let rates: (inbound: Double, outbound: Double)
    let history: TrafficHistory
    let settings: AppSettings

    var body: some View {
        let text = rateText
        if let image = Self.render(state: state, style: settings.statusIconStyle, showsMode: settings.statusShowSilentMode, history: history, text: text, colored: settings.statusRateStyle == .colored) {
            Image(nsImage: image).accessibilityLabel(accessibilityText)
        } else {
            Image(systemName: "shield").accessibilityLabel(accessibilityText)
        }
    }

    private var rateText: String? {
        guard settings.statusRateStyle != .off else { return nil }
        return settings.rate(rates.outbound) + " " + settings.rate(rates.inbound)
    }

    private var accessibilityText: String {
        settings.t(.appName) + ", " + settings.t(state.operationMode.titleKey) + (rateText.map { ", " + $0 } ?? "")
    }

    static let barCount = 8
    static let outboundColor = NSColor(srgbRed: 0.78, green: 0.35, blue: 0.95, alpha: 1)
    static let inboundColor = NSColor(srgbRed: 0.25, green: 0.55, blue: 1.0, alpha: 1)

    /// Simge menü çubuğu yüksekliğinde (18 pt) çizilir. Tek renkli biçimler şablon resimdir (menü çubuğunun rengini alır);
    /// renkli çubuklar ve renkli hızlar kendi renkleriyle kalır.
    @MainActor static func render(state: StatusIconState, style: StatusIconStyle, showsMode: Bool, history: TrafficHistory, text: String?, colored: Bool) -> NSImage? {
        let height: CGFloat = 18
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let textSize = text.map { ($0 as NSString).size(withAttributes: [.font: font]) } ?? .zero
        let barsWidth: CGFloat = style == .plain ? 0 : CGFloat(barCount) * 3 - 1
        let glyphWidth: CGFloat = style == .plain || state.inactive || state.recentlyBlocked ? 16 : 0
        let modeWidth: CGFloat = showsMode && !state.inactive && !state.recentlyBlocked ? 16 : 0
        let gaps: CGFloat = [barsWidth, glyphWidth, modeWidth, textSize.width].filter { $0 > 0 }.count > 1 ? 3 : 0
        let width = max(16, barsWidth + glyphWidth + modeWidth + textSize.width + gaps * 3)
        let isTemplate = !(style == .coloredBars && !state.inactive && !state.recentlyBlocked) && !(colored && text != nil)
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            var x: CGFloat = 0
            let color = NSColor.black
            // Kalkan / uyarı glifi
            if glyphWidth > 0 {
                let name = state.inactive ? "exclamationmark.triangle.fill" : state.recentlyBlocked ? "shield.slash.fill" : (state.filterEnabled ? "shield.checkered" : "shield")
                if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) {
                    let tinted = state.recentlyBlocked && !isTemplate ? symbol.tinted(.systemRed) : symbol
                    tinted.draw(in: NSRect(x: x, y: (height - 14) / 2, width: 16, height: 14))
                }
                x += glyphWidth + 3
            }
            // Trafik çubukları: son 8 saniye, üst yarı gönderilen, alt yarı alınan.
            if barsWidth > 0 {
                let buckets = history.buckets(count: barCount, window: Double(barCount))
                let peak = max(1, buckets.map { max($0.bytesIn, $0.bytesOut) }.max() ?? 1)
                let mid = height / 2
                for (index, bucket) in buckets.enumerated() {
                    let bx = x + CGFloat(index) * 3
                    let up = max(1, CGFloat(bucket.bytesOut) / CGFloat(peak) * (mid - 2))
                    let down = max(1, CGFloat(bucket.bytesIn) / CGFloat(peak) * (mid - 2))
                    (isTemplate ? color : outboundColor).setFill()
                    NSBezierPath(roundedRect: NSRect(x: bx, y: mid + 0.5, width: 2, height: up), xRadius: 0.5, yRadius: 0.5).fill()
                    (isTemplate ? color.withAlphaComponent(0.6) : inboundColor).setFill()
                    NSBezierPath(roundedRect: NSRect(x: bx, y: mid - 0.5 - down, width: 2, height: down), xRadius: 0.5, yRadius: 0.5).fill()
                }
                x += barsWidth + 3
            }
            // Çalışma kipi işareti
            if modeWidth > 0 {
                let name = state.operationMode == .alert ? "bell.circle" : state.operationMode == .silentAllow ? "checkmark.circle" : "xmark.circle"
                if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium)) {
                    let drawn = !isTemplate && state.operationMode != .alert ? symbol.tinted(state.operationMode == .silentAllow ? .systemGreen : .systemRed) : symbol
                    drawn.draw(in: NSRect(x: x, y: (height - 14) / 2, width: 14, height: 14))
                }
                x += modeWidth + 3
            }
            if let text {
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: isTemplate ? color : NSColor.labelColor]
                (text as NSString).draw(at: NSPoint(x: x, y: (height - textSize.height) / 2), withAttributes: attributes)
            }
            return true
        }
        image.isTemplate = isTemplate
        return image
    }
}

extension NSImage {
    /// Sembolü verilen renkle boyar.
    func tinted(_ color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}
