// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Bilinen ağlar: ad, tür, son görülme, atanmış profil (değiştirilebilir), yeniden adlandırma ve silme. Şu anki ağ
/// işaretlidir.
struct NetworksView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var renaming: NetworkAssignment?
    @State private var newName = ""

    var body: some View {
        let networks = model.profileSwitching.assignments.sorted { $0.lastSeen > $1.lastSeen }
        List(networks) { network in
            HStack(spacing: 10) {
                Image(systemName: network.id.hasPrefix("wifi") ? "wifi" : "cable.connector")
                    .foregroundStyle(network.id == model.currentNetworkID ? Theme.allow : .secondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(network.displayName).font(.callout.weight(.medium))
                        if network.id == model.currentNetworkID {
                            Chip(text: settings.t(.networksCurrent), tint: Theme.allow)
                        }
                    }
                    Text(settings.t(.networksLastSeen, settings.relative(network.lastSeen))).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                // Seçenekler: profili kapat, hiçbir şey yapma (etkin profil kalır) ya da bir profil.
                Picker(settings.t(.inspectorProfile), selection: Binding(
                    get: { network.keepsCurrentProfile == true ? "keep" : (network.profileID?.uuidString ?? "none") },
                    set: { choice in
                        if choice == "keep" {
                            model.assignNetwork(network.id, name: network.displayName, to: nil, keepCurrent: true)
                        } else {
                            model.assignNetwork(network.id, name: network.displayName, to: UUID(uuidString: choice))
                        }
                    }
                )) {
                    Text(settings.t(.networkNoProfile)).tag("none")
                    Text(settings.t(.networkKeepCurrent)).tag("keep")
                    ForEach(model.profiles) { profile in Text(profile.name).tag(profile.id.uuidString) }
                }
                .labelsHidden()
                .fixedSize()
            }
            .contextMenu {
                Button(settings.t(.buttonRename)) {
                    newName = network.displayName
                    renaming = network
                }
                Button(settings.t(.networkForget), role: .destructive) { model.removeNetworkAssignment(network.id) }
            }
        }
        .overlay {
            if networks.isEmpty {
                ContentUnavailableView {
                    Label(settings.t(.navNetworks), systemImage: "wifi")
                } description: {
                    Text(settings.t(.networksEmpty))
                }
            }
        }
        .alert(settings.t(.buttonRename), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(settings.t(.settingsNetworkName), text: $newName)
            Button(settings.t(.buttonSave)) {
                if let network = renaming { model.renameNetwork(network.id, to: newName) }
                renaming = nil
            }
            Button(settings.t(.buttonCancel), role: .cancel) { renaming = nil }
        }
        .accessibilityIdentifier("paravan.networks")
    }
}
