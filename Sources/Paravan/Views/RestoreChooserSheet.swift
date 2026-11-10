// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Yedekten geri yükleme: bulunan yedekler (günlük, geri yüklemeden önce, içe aktarmadan önce, komut satırı) en yeni
/// önce; ya da Gözat… ile başka bir dosya.
struct RestoreChooserSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var selection: URL?

    var body: some View {
        let store = model.backupStore
        let backups = store.backups()
        VStack(alignment: .leading, spacing: 12) {
            Text(settings.t(.restoreChooserTitle)).font(.title3.weight(.semibold))
            Text(settings.t(.restoreChooserMessage)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List(backups, id: \.self, selection: $selection) { url in
                HStack {
                    Image(systemName: symbol(BackupStore.kind(of: url))).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(settings.t(title(BackupStore.kind(of: url))))
                        Text(settings.date(store.modifiedDate(url))).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .tag(url)
            }
            .frame(minHeight: 220)
            .overlay {
                if backups.isEmpty { ContentUnavailableView(settings.t(.restoreChooserEmpty), systemImage: "clock.arrow.circlepath") }
            }
            HStack {
                Button(settings.t(.restoreChooserBrowse)) {
                    dismiss()
                    model.presentImportPanel()
                }
                Button(settings.t(.backupsShow)) { model.revealBackups() }
                Spacer()
                Button(settings.t(.buttonCancel), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(settings.t(.restoreBackupAction)) {
                    if let selection {
                        dismiss()
                        model.importDocument(at: selection)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func title(_ kind: BackupStore.Kind) -> LKey {
        switch kind {
        case .daily: .backupKindDaily
        case .beforeRestore: .backupKindBeforeRestore
        case .beforeImport: .backupKindBeforeImport
        case .commandLine: .backupKindCommandLine
        case .other: .backupKindOther
        }
    }

    private func symbol(_ kind: BackupStore.Kind) -> String {
        switch kind {
        case .daily: "calendar"
        case .beforeRestore: "arrow.uturn.backward"
        case .beforeImport: "square.and.arrow.down"
        case .commandLine: "terminal"
        case .other: "doc"
        }
    }
}
