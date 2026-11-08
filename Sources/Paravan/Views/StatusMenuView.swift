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
                Label(settings.t(.filterStatusObserving), systemImage: "eye")
                    .font(.caption)
                    .foregroundStyle(.orange)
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

/// Menü çubuğu simgesi: kalkan ya da trafik çubukları; engellenen bağlantıda kısa süre kırmızı, etkin değilse uyarı.
struct StatusMenuLabel: View {
    let state: StatusIconState
    let rates: (inbound: Double, outbound: Double)
    let settings: AppSettings

    var body: some View {
        let text = rateText
        if let image = Self.render(state: state, style: settings.statusIconStyle, text: text, colored: settings.statusRateStyle == .colored) {
            Image(nsImage: image).accessibilityLabel(accessibilityText)
        } else {
            Image(systemName: symbol).accessibilityLabel(accessibilityText)
        }
    }

    private var symbol: String {
        if state.inactive { return "exclamationmark.triangle" }
        if state.recentlyBlocked { return "shield.slash.fill" }
        return state.filterEnabled ? "shield.checkered" : "shield"
    }

    private var rateText: String? {
        guard settings.statusRateStyle != .off else { return nil }
        return settings.rate(rates.outbound) + " " + settings.rate(rates.inbound)
    }

    private var accessibilityText: String {
        settings.t(.appName) + ", " + settings.t(state.operationMode.titleKey) + (rateText.map { ", " + $0 } ?? "")
    }

    /// Simge ve hızlar tek bir şablon resim olarak çizilir; menü çubuğunun rengini alır.
    @MainActor static func render(state: StatusIconState, style: StatusIconStyle, text: String?, colored: Bool) -> NSImage? {
        let content = HStack(spacing: 4) {
            if state.inactive {
                Image(systemName: "exclamationmark.triangle.fill")
            } else if state.recentlyBlocked {
                Image(systemName: "shield.slash.fill")
            } else if style == .plain {
                Image(systemName: state.filterEnabled ? "shield.checkered" : "shield")
            } else {
                Image(systemName: "chart.bar.fill")
            }
            if let text {
                Text(text).font(Font(NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)))
            }
        }
        .foregroundStyle(.black)
        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        guard let image = renderer.nsImage else { return nil }
        image.isTemplate = !colored || text == nil
        return image
    }
}
