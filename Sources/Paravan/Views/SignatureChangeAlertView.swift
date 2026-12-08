// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Kod imzası değişikliği sorusu: önceki ve yeni imza; yeni imzaya güven, bağlantıları reddet ya da sonra karar ver.
struct SignatureChangeAlertView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let change: SignatureTracker.Change
    /// Panelin göründüğü an: ilk anlarda tıklama ve tuşlar karar sayılmaz (bir bağlantı uyarısına yapılan çift tıklama,
    /// aynı yerde açılan bu panelde "Güven"e düşmesin).
    @State private var shownAt = Date()
    @State private var armed = false

    /// Karar kabul edilir mi? Panel yeni açıldıysa ya da girdi benzetilmişse (başka bir programın gönderdiği tıklama)
    /// edilmez: "Güven", programın bütün kurallarını yeni imzaya taşır.
    private func accepts() -> Bool {
        AlertInputGate.isArmed(shownAt: shownAt) && model.acceptsAlertInput()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    ProcessIcon(process: change.current, size: 52)
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.title3)
                        .foregroundStyle(Theme.deny)
                        .background(Circle().fill(.background).padding(2))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(settings.t(.signatureAlertTitle, change.displayName))
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(settings.t(.signatureAlertMessage, model.seenSummary(change.previous), model.signatureSummary(change.current)))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(change.path)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            HStack(spacing: 10) {
                Button(settings.t(.signatureLater)) { if accepts() { model.postponeSignatureChange(change) } }
                    .buttonStyle(.glass)
                Spacer()
                Button {
                    if accepts() { model.denySignatureChange(change) }
                } label: {
                    Label(settings.t(.signatureDenyAction), systemImage: "xmark")
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.deny)
                .keyboardShortcut(armed ? .defaultAction : nil)
                Button {
                    if accepts() { model.trustSignatureChange(change) }
                } label: {
                    Label(settings.t(.signatureTrust), systemImage: "checkmark.seal")
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.allow)
            }
            .controlSize(.large)
        }
        .padding(18)
        .frame(width: 540)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.deny.opacity(0.7), lineWidth: 2))
        .padding(6)
        .onAppear { shownAt = Date() }
        .task {
            try? await Task.sleep(for: .seconds(AlertInputGate.armingDelay))
            armed = true
        }
        .accessibilityIdentifier("paravan.signatureAlert")
    }
}
