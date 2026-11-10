// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Profil düzenleyici (Dosya › Yeni Profil…, profilin menüsünden Düzenle…): ad, simge, çalışma kipi ve profili
/// etkinleştiren ağlar.
struct ProfileEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Profile
    @State private var networks: Set<String>
    let isNew: Bool

    static let symbols = ["person.crop.circle", "house", "briefcase", "cup.and.saucer", "airplane", "building.2", "graduationcap", "gamecontroller", "moon", "lock.shield"]

    init(profile: Profile, networks: Set<String>, isNew: Bool) {
        _draft = State(initialValue: profile)
        _networks = State(initialValue: networks)
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField(settings.t(.profileNameField), text: $draft.name)
                Picker(settings.t(.profileIcon), selection: $draft.systemImage) {
                    ForEach(Self.symbols, id: \.self) { symbol in Image(systemName: symbol).tag(symbol) }
                }
                .pickerStyle(.segmented)
                Picker(settings.t(.profileOperationMode), selection: $draft.operationMode) {
                    Text(settings.t(.profileModeUnchanged)).tag(OperationMode?.none)
                    Text(settings.t(.modeAlert)).tag(OperationMode?.some(.alert))
                    Text(settings.t(.modeSilentAllow)).tag(OperationMode?.some(.silentAllow))
                    Text(settings.t(.modeSilentDeny)).tag(OperationMode?.some(.silentDeny))
                }
                Section(settings.t(.profileNetworks)) {
                    if model.profileSwitching.assignments.isEmpty {
                        Text(settings.t(.profileNoNetworks)).foregroundStyle(.secondary)
                    }
                    ForEach(model.profileSwitching.assignments) { network in
                        Toggle(network.displayName, isOn: Binding(
                            get: { networks.contains(network.id) },
                            set: { on in if on { networks.insert(network.id) } else { networks.remove(network.id) } }
                        ))
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button(settings.t(.buttonCancel), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(settings.t(isNew ? .buttonAdd : .buttonSave)) {
                    model.saveProfile(draft, networks: networks)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 460, height: 480)
    }
}
