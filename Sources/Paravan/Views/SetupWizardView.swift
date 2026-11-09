// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// İlk açılış sihirbazı: çalışma kipi, reklam ve izleyici engeli, özet.
struct SetupWizardView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var step = 0
    @State private var mode: OperationMode = .silentAllow
    @State private var blockAds = true
    @State private var license: LicenseViewerItem?

    /// İlk açılışta lisans bilgisi de gösterilir; yeniden çalıştırmada atlanır.
    private var steps: [Step] { settings.setupCompleted ? [.mode, .block, .done] : [.license, .mode, .block, .done] }
    private var stepCount: Int { steps.count }

    enum Step { case license, mode, block, done }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(settings.t(.setupTitle)).font(.title2.weight(.semibold))
                Spacer()
                Text(settings.t(.setupStep, step + 1, stepCount)).font(.caption).foregroundStyle(.secondary)
            }
            Group {
                switch steps[min(step, stepCount - 1)] {
                case .license: licenseStep
                case .mode: modeStep
                case .block: blockStep
                case .done: doneStep
                }
            }
            .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
            HStack {
                if step > 0 {
                    Button(settings.t(.buttonBack)) { step -= 1 }
                } else if settings.setupCompleted {
                    // Yeniden açılan sihirbazdan hiçbir şey değiştirmeden çıkılabilir.
                    Button(settings.t(.buttonCancel)) { model.showSetupWizard = false }
                        .keyboardShortcut(.cancelAction)
                }
                Spacer()
                if step < stepCount - 1 {
                    Button(settings.t(.buttonNext)) { step += 1 }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.glassProminent)
                } else {
                    Button(settings.t(.buttonFinish)) { model.completeSetup(mode: mode, blockAds: blockAds) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.glassProminent)
                }
            }
        }
        .padding(24)
        .frame(width: 520)
        .interactiveDismissDisabled()
        .sheet(item: $license) { LicenseViewerSheet(item: $0) }
        .onAppear {
            // Yeniden çalıştırmada seçimler şimdiki ayarlardan başlar.
            if settings.setupCompleted {
                mode = settings.operationMode
                blockAds = model.setupAdBlockingActive
            }
        }
        .accessibilityIdentifier("paravan.setup")
    }

    /// Lisans bilgisi: Paravan özgür yazılımdır; kabul gerektirmez, metni okunabilir.
    private var licenseStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(settings.t(.setupLicenseTitle), systemImage: "checkmark.seal").font(.headline)
            Text(settings.t(.setupLicenseBody)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(settings.t(.aboutAppLicense)) {
                    if let text = LicenseDocument.app.text() { license = LicenseViewerItem(document: .app, text: text) }
                }
                Button(settings.t(.aboutNotices)) {
                    if let text = LicenseDocument.notices.text() { license = LicenseViewerItem(document: .notices, text: text) }
                }
            }
            .controlSize(.small)
        }
    }

    private var modeStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(settings.t(.setupModeTitle)).font(.headline)
            option(selected: mode == .silentAllow, title: settings.t(.setupModeSilent), note: settings.t(.setupModeSilentNote), symbol: "eye") { mode = .silentAllow }
            option(selected: mode == .alert, title: settings.t(.setupModeAlert), note: settings.t(.setupModeAlertNote), symbol: "bell.badge") { mode = .alert }
        }
    }

    private var blockStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(settings.t(.setupBlockTitle)).font(.headline)
            option(selected: blockAds, title: settings.t(.setupBlockAds), note: settings.t(.setupBlockAdsNote), symbol: "hand.raised") { blockAds = true }
            option(selected: !blockAds, title: settings.t(.setupBlockNone), note: settings.t(.setupBlockNoneNote), symbol: "circle.slash") { blockAds = false }
        }
    }

    private var doneStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(settings.t(.setupDoneTitle)).font(.headline)
            Label(settings.t(mode == .alert ? .setupModeAlert : .setupModeSilent), systemImage: mode == .alert ? "bell.badge" : "eye")
            Label(settings.t(blockAds ? .setupBlockAds : .setupBlockNone), systemImage: blockAds ? "hand.raised" : "circle.slash")
            Text(settings.t(.setupDoneNote)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func option(selected: Bool, title: String, note: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
                Image(systemName: symbol).frame(width: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium))
                    Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color.secondary.opacity(selected ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
