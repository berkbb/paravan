// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Kaldırma: neyin kaldırılacağını açıklar, verilerin silinip silinmeyeceğini sorar, sonra her adımın sonucunu gösterir.
struct UninstallSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var deleteData = false
    @State private var running = false
    @State private var report: [UninstallStep]?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(settings.t(.uninstallTitle), systemImage: "trash").font(.title3.weight(.semibold))
            if let report {
                ForEach(report) { step in
                    Label(step.text, systemImage: step.done ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(step.done ? Theme.allow : Theme.caution)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(settings.t(.uninstallRestartNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(settings.t(.uninstallQuit)) { NSApp.terminate(nil) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.glassProminent)
                }
            } else {
                Text(settings.t(.uninstallExplanation)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle(settings.t(.uninstallDeleteData), isOn: $deleteData)
                Text(settings.t(.uninstallDeleteDataNote, model.dataDirectory.path)).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if running { ProgressRing(size: 14) }
                    Spacer()
                    Button(settings.t(.buttonCancel)) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(running)
                    Button(settings.t(.uninstallAction), role: .destructive) {
                        running = true
                        Task {
                            let steps = await model.uninstall(deleteData: deleteData, moveToTrash: true)
                            // Boş rapor: kilitliyken reddedildi; sayfa açık kalır.
                            report = steps.isEmpty ? nil : steps
                            running = false
                        }
                    }
                    .disabled(running || !model.canEdit)
                }
                if !model.canEdit {
                    Label(settings.t(.securityLockedTitle), systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(24)
        .frame(width: 520)
        .interactiveDismissDisabled(running || report != nil)
    }
}
