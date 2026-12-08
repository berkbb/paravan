// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Birden çok kuralı birlikte düzenleme: yalnızca değiştirilmek istenen alanlar seçilir, ötekiler olduğu gibi kalır.
struct BulkRuleEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    let ids: Set<UUID>
    @State private var change = BulkRuleChange()

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker(settings.t(.inspectorAction), selection: $change.action) {
                        Text(settings.t(.bulkUnchanged)).tag(RuleAction?.none)
                        Text(settings.t(.ruleAllow)).tag(RuleAction?.some(.allow))
                        Text(settings.t(.ruleDeny)).tag(RuleAction?.some(.deny))
                        Text(settings.t(.ruleAsk)).tag(RuleAction?.some(.ask))
                    }
                    Picker(settings.t(.inspectorDirection), selection: $change.direction) {
                        Text(settings.t(.bulkUnchanged)).tag(ConnectionDirection?.none)
                        Text(settings.t(.directionOutgoing)).tag(ConnectionDirection?.some(.outgoing))
                        Text(settings.t(.directionIncoming)).tag(ConnectionDirection?.some(.incoming))
                        Text(settings.t(.directionAny)).tag(ConnectionDirection?.some(.any))
                    }
                    Picker(settings.t(.inspectorLifetime), selection: $change.lifetime) {
                        Text(settings.t(.bulkUnchanged)).tag(RuleLifetime?.none)
                        ForEach(RuleLifetime.allCases, id: \.self) { Text(model.lifetimeTitle($0)).tag(RuleLifetime?.some($0)) }
                    }
                    Picker(settings.t(.inspectorProfile), selection: $change.profile) {
                        Text(settings.t(.bulkUnchanged)).tag(BulkRuleChange.ProfileChoice?.none)
                        Text(settings.t(.profileAll)).tag(BulkRuleChange.ProfileChoice?.some(.all))
                        ForEach(model.profiles) { profile in Text(profile.name).tag(BulkRuleChange.ProfileChoice?.some(.profile(profile.id))) }
                    }
                    Picker(settings.t(.identityLevelTitle), selection: $change.identityLevel) {
                        Text(settings.t(.bulkUnchanged)).tag(IdentityLevel?.none)
                        ForEach(IdentityLevel.programLevels, id: \.self) { Text(model.identityLevelTitle($0)).tag(IdentityLevel?.some($0)) }
                    }
                }
                Section {
                    tristate(settings.t(.bulkEnabled), $change.enabled)
                    tristate(settings.t(.ruleMakePriority), $change.priority)
                    tristate(settings.t(.ruleNotifyOnMatch), $change.notifies)
                    tristate(settings.t(.rulePlaySoundOnMatch), $change.sound)
                    TextField(settings.t(.bulkAppendNote), text: $change.appendNote, axis: .vertical).lineLimit(1...3)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Text(settings.t(.bulkCount, ids.count)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(settings.t(.buttonCancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(settings.t(.buttonSave)) {
                    model.applyBulkChange(change, to: ids)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .disabled(change.isEmpty)
            }
            .padding(14)
        }
        .frame(width: 480, height: 560)
    }

    private func tristate(_ title: String, _ binding: Binding<Bool?>) -> some View {
        Picker(title, selection: binding) {
            Text(settings.t(.bulkUnchanged)).tag(Bool?.none)
            Text(settings.t(.bulkOn)).tag(Bool?.some(true))
            Text(settings.t(.bulkOff)).tag(Bool?.some(false))
        }
    }
}
