// SPDX-License-Identifier: GPL-3.0-only
import MapKit
import ParavanCore
import SwiftUI

/// Bilinen ağlar: ad, tür, son görülme, atanmış profil (değiştirilebilir), yeniden adlandırma ve silme. Şu anki ağ
/// işaretlidir. Türe ve eyleme göre süzülür, aranır; birden çok ağ seçilip birlikte silinebilir; seçili ağın
/// ayrıntıları altta gösterilir.
struct NetworksView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var renaming: NetworkAssignment?
    @State private var newName = ""
    @State private var search = ""
    @State private var kind: NetworkKindFilter = .all
    @State private var action: NetworkActionFilter = .all
    @State private var selection: Set<String> = []
    @State private var showMap = false

    var body: some View {
        let networks = NetworkFilter.apply(model.profileSwitching.assignments, search: search, kind: kind, action: action)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField(settings.t(.networksSearch), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)
                Picker(settings.t(.networksKind), selection: $kind) {
                    Text(settings.t(.networksKindAll)).tag(NetworkKindFilter.all)
                    Text(settings.t(.networksKindWiFi)).tag(NetworkKindFilter.wifi)
                    Text(settings.t(.networksKindWired)).tag(NetworkKindFilter.wired)
                }
                .labelsHidden()
                .fixedSize()
                Picker(settings.t(.networksAction), selection: $action) {
                    Text(settings.t(.networksActionAll)).tag(NetworkActionFilter.all)
                    Text(settings.t(.networksActionProfile)).tag(NetworkActionFilter.profile)
                    Text(settings.t(.networkNoProfile)).tag(NetworkActionFilter.noProfile)
                    Text(settings.t(.networkKeepCurrent)).tag(NetworkActionFilter.keep)
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
                Toggle(settings.t(.networksShowMap), systemImage: "map", isOn: $showMap).toggleStyle(.button)
                Button(selection.isEmpty ? settings.t(.networkForget) : settings.t(.networksForgetSelected, selection.count), role: .destructive) { forget(selection) }
                    .disabled(selection.isEmpty)
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            List(networks, selection: $selection) { network in
                row(network).tag(network.id)
                    .contextMenu {
                        Button(settings.t(.buttonRename)) {
                            newName = network.displayName
                            renaming = network
                        }
                        Button(settings.t(.networkForget), role: .destructive) {
                            forget(selection.contains(network.id) ? selection : [network.id])
                        }
                    }
            }
            .onDeleteCommand { forget(selection) }
            .overlay {
                if networks.isEmpty {
                    ContentUnavailableView {
                        Label(settings.t(.navNetworks), systemImage: "wifi")
                    } description: {
                        Text(settings.t(model.profileSwitching.assignments.isEmpty ? .networksEmpty : .rulesEmptySearch))
                    }
                }
            }
            if showMap {
                Divider()
                networkMap
            }
            if selection.count == 1, let id = selection.first, let network = model.profileSwitching.assignments.first(where: { $0.id == id }) {
                Divider()
                details(network)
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

    private func forget(_ ids: Set<String>) {
        for id in ids { model.removeNetworkAssignment(id) }
        selection.subtract(ids)
    }

    private func row(_ network: NetworkAssignment) -> some View {
        HStack(spacing: 10) {
            Image(systemName: NetworkFilter.isWiFi(network) ? "wifi" : "cable.connector")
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
    }

    /// Konumu bilinen ağların haritası (Konum Servisleri açıkken ağa katılınca kaydedilir); seçili ağ vurgulanır.
    private var networkMap: some View {
        let located = model.profileSwitching.assignments.filter { $0.latitude != nil && $0.longitude != nil }
        return Group {
            if located.isEmpty {
                Text(settings.t(.networksNoLocations)).font(.caption).foregroundStyle(.secondary).padding(12).frame(maxWidth: .infinity)
            } else {
                Map {
                    ForEach(located) { network in
                        Annotation(network.displayName, coordinate: CLLocationCoordinate2D(latitude: network.latitude ?? 0, longitude: network.longitude ?? 0)) {
                            Image(systemName: NetworkFilter.isWiFi(network) ? "wifi.circle.fill" : "cable.connector")
                                .font(.title3)
                                .foregroundStyle(selection.contains(network.id) ? Color.accentColor : (network.id == model.currentNetworkID ? Theme.allow : Color.secondary))
                                .onTapGesture { selection = [network.id] }
                        }
                    }
                }
                .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                .frame(height: 220)
            }
        }
    }

    /// Seçili ağın ayrıntıları: kimlik, tür, son görülme ve atanmış profilin kural sayısı.
    private func details(_ network: NetworkAssignment) -> some View {
        let profile = model.profiles.first { $0.id == network.profileID }
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(settings.t(.networksIdentifier), value: network.id)
            LabeledContent(settings.t(.networksKind), value: settings.t(NetworkFilter.isWiFi(network) ? .networksKindWiFi : .networksKindWired))
            LabeledContent(settings.t(.networksLastSeenLabel), value: settings.date(network.lastSeen))
            if let latitude = network.latitude, let longitude = network.longitude {
                LabeledContent(settings.t(.networksLocation), value: String(format: "%.3f, %.3f", latitude, longitude))
            }
            if let profile {
                LabeledContent(settings.t(.inspectorProfile), value: profile.name + " · " + settings.t(.folderCounts, model.rules.filter { $0.profileID == profile.id }.count, model.rules.filter { $0.profileID == profile.id && $0.isEnabled }.count))
            }
        }
        .font(.caption)
        .textSelection(.enabled)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum NetworkKindFilter: Hashable { case all, wifi, wired }
enum NetworkActionFilter: Hashable { case all, profile, noProfile, keep }

/// Ağ listesinin süzgeci (görünümden ayrı: test edilebilir).
enum NetworkFilter {
    static func isWiFi(_ network: NetworkAssignment) -> Bool { network.id.hasPrefix("wifi") }

    static func apply(_ networks: [NetworkAssignment], search: String, kind: NetworkKindFilter, action: NetworkActionFilter) -> [NetworkAssignment] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return networks.filter { network in
            switch kind {
            case .all: break
            case .wifi: guard isWiFi(network) else { return false }
            case .wired: guard !isWiFi(network) else { return false }
            }
            let keeps = network.keepsCurrentProfile == true
            switch action {
            case .all: break
            case .profile: guard !keeps, network.profileID != nil else { return false }
            case .noProfile: guard !keeps, network.profileID == nil else { return false }
            case .keep: guard keeps else { return false }
            }
            return query.isEmpty || network.displayName.lowercased().contains(query) || network.id.lowercased().contains(query)
        }
        .sorted { $0.lastSeen > $1.lastSeen }
    }
}
