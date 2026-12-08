// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Genel Bakış: tek ekranda süzgecin durumu, kip kadranı, canlı trafik, sayılar, en etkin süreçler, ağ ve profil.
/// Paravan'ın giriş noktası; kurallar ve izleyici buradan bir tıkla açılır.
struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let summary = model.geoSummary
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 12) {
                        trafficCard
                        HStack(spacing: 10) {
                            StatTile(title: settings.t(.tileOpenConnections), value: settings.integer(model.connections.records.filter(\.isOpen).count), systemImage: "point.3.connected.trianglepath.dotted", tint: Theme.inbound, footnote: settings.t(settings.monitorTimeRange.titleKey))
                            StatTile(title: settings.t(.tileProcesses), value: settings.integer(summary.processCount), systemImage: "app.badge", tint: Theme.outbound, footnote: settings.t(.monitorSubtitle, summary.processCount, summary.domainCount))
                            if model.monitorMode == .sampling {
                                StatTile(title: settings.t(.tileShadowDenied), value: settings.integer(summary.shadowDeniedCount), systemImage: "xmark.octagon", tint: Theme.shadow, footnote: settings.t(.filterStatusObserving))
                            } else {
                                StatTile(title: settings.t(.tileDenied), value: settings.integer(summary.deniedCount), systemImage: "xmark.octagon", tint: Theme.deny, footnote: settings.t(.summaryUnconfirmed, summary.unconfirmedCount))
                            }
                            StatTile(title: settings.t(.tileSuggestions), value: settings.integer(model.suggestions.count), systemImage: "lightbulb", tint: Theme.caution, footnote: settings.t(.tileUnapproved, model.unapprovedCount))
                            if !model.signatureChanges.isEmpty {
                                StatTile(title: settings.t(.tileSignatureChanges), value: settings.integer(model.signatureChanges.count), systemImage: "exclamationmark.shield", tint: Theme.deny, footnote: model.signatureChanges.last?.displayName)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 12) {
                        topProcessesCard(summary)
                        networkCard
                    }
                    .frame(width: 300)
                }
            }
            .padding(20)
        }
        .accessibilityIdentifier("paravan.overview")
    }

    /// Üst kart: renkli zemin, süzgeç durumu, kip kadranı ve kısa yönlendirme.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: heroSymbol)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(heroTint.opacity(0.9), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(heroTitle).font(.system(.title2, design: .rounded).weight(.bold))
                    Text(heroDetail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                heroAction
            }
            HStack(spacing: 12) {
                Text(settings.t(.settingsOperationMode)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                // Kilitliyken kadran yalnızca daha sıkı bir kipe geçer; en sıkı kipteyken kapalıdır.
                ModeDial(mode: settings.operationMode, onChange: { model.chooseOperationMode($0) })
                    .frame(maxWidth: 420)
                    .disabled(LockPolicy.offered(current: settings.operationMode, canEdit: model.canEdit).count < 2)
                if !model.canEdit {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.secondary)
                        .help(settings.t(.lockRaiseOnlyHint))
                        .accessibilityLabel(settings.t(.lockRaiseOnlyHint))
                }
                Spacer()
                if let profile = model.activeProfile {
                    Chip(text: profile.name, systemImage: profile.systemImage, tint: Theme.outbound)
                }
            }
        }
        .padding(18)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
    }

    @ViewBuilder
    private var heroAction: some View {
        switch model.extensionStatus {
        case .notInstalled:
            Button(settings.t(.extensionInstall)) { Task { await model.installExtension() } }.buttonStyle(.glassProminent)
        case .needsApproval:
            Button(settings.t(.extensionOpenSettings)) { model.openLoginItemSettings() }.buttonStyle(.glass)
        case .installedDisabled:
            Button(settings.t(.filterTurnOn)) { model.setFilterEnabled(true) }.buttonStyle(.glassProminent)
        case .failed:
            Button(settings.t(.extensionRetry)) { Task { await model.installExtension() } }.buttonStyle(.glass)
        case .unavailable, .running, .activating:
            SettingsLink { Label(settings.t(.buttonOpenSettings), systemImage: "gearshape") }.buttonStyle(.glass)
        }
    }

    private var heroSymbol: String {
        switch model.extensionStatus {
        case .running: settings.filterEnabled ? "shield.checkered" : "shield.slash"
        case .unavailable: "eye"
        case .needsApproval, .failed: "exclamationmark.shield"
        default: "shield"
        }
    }

    private var heroTint: Color {
        switch model.extensionStatus {
        case .running: settings.filterEnabled ? Theme.allow : Theme.caution
        case .unavailable: Theme.shadow
        case .failed: Theme.deny
        default: Theme.caution
        }
    }

    private var heroTitle: String {
        switch model.extensionStatus {
        case .running: settings.t(settings.filterEnabled ? .filterStatusOn : .filterStatusOff)
        case .unavailable: settings.t(.filterStatusObserving)
        case .notInstalled: settings.t(.filterStatusNotInstalled)
        case .activating: settings.t(.filterStatusActivating)
        case .needsApproval: settings.t(.filterStatusNeedsApproval)
        case .installedDisabled: settings.t(.filterStatusOff)
        case .failed: settings.t(.filterStatusFailed)
        }
    }

    private var heroDetail: String {
        switch model.extensionStatus {
        case .running: settings.t(.filterStatusOnDetail, model.ownRules.count)
        case .unavailable: settings.t(.overviewObservingDetail, model.summary.shadowDeniedCount)
        case .notInstalled: settings.t(.filterStatusNotInstalledDetail)
        case .activating: settings.t(.filterStatusActivatingDetail)
        case .needsApproval: settings.t(.filterStatusNeedsApprovalDetail)
        case .installedDisabled: settings.t(.filterStatusOffDetail)
        case .failed(let message): message
        }
    }

    private var trafficCard: some View {
        PanelCard(tint: Theme.inbound) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(settings.t(.overviewLiveTraffic)).font(.headline)
                    Spacer()
                    LiveRatePills(showsPackets: false, width: 130)
                }
                LiveTrafficGraph(window: 600, buckets: 120)
                    .frame(height: 150)
            }
        }
    }

    private func topProcessesCard(_ summary: TrafficSummary) -> some View {
        PanelCard(tint: Theme.outbound) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(settings.t(.summaryTopProcesses)).font(.headline)
                    Spacer()
                    Button(settings.t(.menuShowMonitor)) { model.openWindow(WindowID.monitor) }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(Theme.outbound)
                }
                if summary.topProcesses.isEmpty {
                    Text(settings.t(.summaryNone)).font(.caption).foregroundStyle(.tertiary)
                }
                let peak = max(1, summary.topProcesses.map { $0.bytesIn + $0.bytesOut }.max() ?? 1)
                ForEach(summary.topProcesses) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(entry.title).font(.callout).lineLimit(1)
                            Spacer()
                            Text(settings.bytes(entry.bytesIn + entry.bytesOut)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        GeometryReader { proxy in
                            let total = CGFloat(entry.bytesIn + entry.bytesOut) / CGFloat(peak)
                            let outShare = entry.bytesIn + entry.bytesOut > 0 ? CGFloat(entry.bytesOut) / CGFloat(entry.bytesIn + entry.bytesOut) : 0
                            HStack(spacing: 1) {
                                Capsule().fill(Theme.outbound).frame(width: max(2, proxy.size.width * total * outShare))
                                Capsule().fill(Theme.inbound).frame(width: max(2, proxy.size.width * total * (1 - outShare)))
                                Spacer(minLength: 0)
                            }
                        }
                        .frame(height: 5)
                        .accessibilityHidden(true)
                    }
                }
            }
        }
    }

    private var networkCard: some View {
        PanelCard(tint: .secondary) {
            VStack(alignment: .leading, spacing: 8) {
                Text(settings.t(.overviewNetwork)).font(.headline)
                Label(model.currentNetworkName ?? settings.t(.networkUnknown), systemImage: (model.currentNetworkID ?? "").hasPrefix("wifi") ? "wifi" : "cable.connector")
                    .font(.callout)
                    .lineLimit(1)
                Label(model.activeProfile?.name ?? settings.t(.profileNone), systemImage: "person.crop.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if model.profileSwitching.isEnabled {
                    Chip(text: settings.t(.settingsAPSEnable), systemImage: "arrow.triangle.2.circlepath", tint: Theme.inbound)
                }
                Divider()
                Text(settings.t(.overviewQuickActions)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button(settings.t(.menuNewRule), systemImage: "plus") { model.beginNewRule() }
                    Button(settings.t(.scopeSuggestions), systemImage: "lightbulb") { model.selectedSection = .suggestions }
                        .disabled(model.suggestions.isEmpty)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
        }
    }
}
