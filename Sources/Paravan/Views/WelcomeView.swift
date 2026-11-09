// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Denetleyicide seçim yokken görünen karşılama kartı: süzgecin durumu, kurulum adımları, güncelleme duyurusu.
struct WelcomeCard: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading) {
                    Text(settings.t(.welcomeTitle)).font(.headline)
                    Text(settings.t(.appTagline)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(settings.t(.welcomeSubtitle))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            extensionGuidance
            HStack {
                Button(settings.t(.menuShowMonitor), systemImage: "waveform.path.ecg") { model.openWindow(WindowID.monitor) }
                SettingsLink { Label(settings.t(.buttonOpenSettings), systemImage: "gearshape") }
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            if case .available(let release) = model.appUpdateState {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(.tint)
                    Text(settings.t(.appUpdateAvailable, release.version, AppInfo.version)).font(.caption)
                    Spacer()
                    Button(settings.t(.appUpdateDownload)) { model.openAppDownload() }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                }
                .padding(10)
                .glassEffect(.regular, in: .rect(cornerRadius: 12))
            }
        }
    }

    @ViewBuilder
    private var extensionGuidance: some View {
        switch model.extensionStatus {
        case .unavailable(let reason):
            VStack(alignment: .leading, spacing: 6) {
                Label(settings.t(.filterStatusObserving), systemImage: "eye").font(.subheadline.weight(.semibold))
                Text(settings.t(reason == .unsignedBuild ? .filterUnavailableUnsigned : reason == .notBundled ? .filterUnavailableNotBundled : .filterUnavailableLocation))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(settings.t(.filterUnavailableHowTo))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .glassEffect(.regular.tint(.orange.opacity(0.12)), in: .rect(cornerRadius: 12))
        case .notInstalled:
            VStack(alignment: .leading, spacing: 6) {
                Label(settings.t(.extensionInstallTitle), systemImage: "shield.lefthalf.filled").font(.subheadline.weight(.semibold))
                Text(settings.t(.extensionInstallSteps)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(settings.t(.extensionInstall)) { Task { await model.installExtension() } }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
            }
            .padding(10)
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
        case .needsApproval:
            VStack(alignment: .leading, spacing: 6) {
                Label(settings.t(.filterStatusNeedsApproval), systemImage: "exclamationmark.shield").font(.subheadline.weight(.semibold))
                Text(settings.t(.filterStatusNeedsApprovalDetail)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(settings.t(.extensionOpenSettings)) { model.openLoginItemSettings() }
                    Button(settings.t(.extensionRecheck)) { Task { await model.refreshExtensionStatus() } }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(10)
            .glassEffect(.regular.tint(.orange.opacity(0.12)), in: .rect(cornerRadius: 12))
        case .running:
            Label(settings.t(.filterStatusOnDetail, model.ownRules.count), systemImage: "shield.checkered")
                .font(.caption)
                .foregroundStyle(.green)
        case .installedDisabled:
            HStack {
                Label(settings.t(.filterStatusOffDetail), systemImage: "shield.slash").font(.caption).foregroundStyle(.orange)
                Button(settings.t(.filterTurnOn)) { model.setFilterEnabled(true) }.controlSize(.small)
            }
        case .activating:
            Label { Text(settings.t(.filterStatusActivatingDetail)).font(.caption) } icon: { ProgressView().controlSize(.small) }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Label(settings.t(.filterStatusFailed), systemImage: "xmark.shield").font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                Text(message).font(.caption).foregroundStyle(.secondary)
                Button(settings.t(.extensionRetry)) { Task { await model.installExtension() } }.controlSize(.small)
            }
        }
    }
}
