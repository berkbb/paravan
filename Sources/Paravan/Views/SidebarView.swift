// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var newProfileName = ""
    @State private var showNewProfile = false
    @State private var renamingProfile: Profile?
    @State private var renameText = ""
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var renamingFolder: RuleFolder?
    @State private var deletingFolder: RuleFolder?

    var body: some View {
        @Bindable var model = model
        // Liste ve durum kartı düz bir dikey yığında: `safeAreaInset` kenar çubuğunda tüm pencereyi boş bırakıyordu.
        VStack(spacing: 0) {
            sidebarList
            Divider()
            FilterStatusFooter()
                .padding(8)
        }
        .alert(settings.t(.profileNew), isPresented: $showNewProfile) {
            TextField(settings.t(.profileNameField), text: $newProfileName)
            Button(settings.t(.buttonAdd)) {
                model.addProfile(named: newProfileName)
                newProfileName = ""
            }
            .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
            Button(settings.t(.buttonCancel), role: .cancel) { newProfileName = "" }
        } message: {
            Text(settings.t(.profileNewMessage))
        }
        .alert(settings.t(.profileRename), isPresented: Binding(get: { renamingProfile != nil }, set: { if !$0 { renamingProfile = nil } }), presenting: renamingProfile) { profile in
            TextField(settings.t(.profileNameField), text: $renameText)
            Button(settings.t(.buttonRename)) {
                model.renameProfile(profile.id, to: renameText)
                renamingProfile = nil
            }
            Button(settings.t(.buttonCancel), role: .cancel) { renamingProfile = nil }
        }
        .alert(settings.t(.folderNew), isPresented: $showNewFolder) {
            TextField(settings.t(.profileNameField), text: $newFolderName)
            Button(settings.t(.buttonAdd)) {
                model.addFolder(named: newFolderName)
                newFolderName = ""
            }
            .disabled(newFolderName.trimmingCharacters(in: .whitespaces).isEmpty)
            Button(settings.t(.buttonCancel), role: .cancel) { newFolderName = "" }
        } message: {
            Text(settings.t(.folderNewMessage))
        }
        .alert(settings.t(.folderRename), isPresented: Binding(get: { renamingFolder != nil }, set: { if !$0 { renamingFolder = nil } }), presenting: renamingFolder) { folder in
            TextField(settings.t(.profileNameField), text: $renameText)
            Button(settings.t(.buttonRename)) {
                model.renameFolder(folder.id, to: renameText)
                renamingFolder = nil
            }
            Button(settings.t(.buttonCancel), role: .cancel) { renamingFolder = nil }
        }
        .confirmationDialog(
            settings.t(.folderDeleteTitle, deletingFolder?.name ?? ""),
            isPresented: Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } }), presenting: deletingFolder
        ) { folder in
            Button(settings.t(.folderDeleteKeepRules)) { model.removeFolder(folder.id, deleteRules: false) }
            Button(settings.t(.folderDeleteWithRules, model.folderRuleIDs(folder.id).count), role: .destructive) { model.removeFolder(folder.id, deleteRules: true) }
            Button(settings.t(.buttonCancel), role: .cancel) {}
        } message: { _ in
            Text(settings.t(.folderDeleteMessage))
        }
    }

    private var sidebarList: some View {
        @Bindable var model = model
        return List(selection: $model.selectedSection) {
            Label(settings.t(.navOverview), systemImage: SidebarSection.overview.systemImage)
                .tag(SidebarSection.overview)
            Section(settings.t(.sidebarRules)) {
                ForEach(SidebarSection.ruleScopes) { scope in
                    Label(settings.t(scope.titleKey), systemImage: scope.systemImage)
                        .badge(scope == .unapproved ? model.unapprovedCount : 0)
                        .tag(scope)
                }
                Label(settings.t(.scopeSuggestions), systemImage: SidebarSection.suggestions.systemImage)
                    .badge(model.suggestions.count)
                    .tag(SidebarSection.suggestions)
                Label(settings.t(.navNetworks), systemImage: SidebarSection.networks.systemImage)
                    .tag(SidebarSection.networks)
            }

            Section {
                ForEach(model.profiles) { profile in
                    HStack {
                        Toggle(isOn: Binding(get: { model.activeProfileID == profile.id }, set: { model.activateProfile($0 ? profile.id : nil) })) {
                            EmptyView()
                        }
                        .toggleStyle(.checkbox)
                        .help(settings.t(.profileActivateHelp))
                        .accessibilityLabel(settings.t(.profileActivateHelp))
                        Label(profile.name, systemImage: profile.systemImage)
                    }
                    .tag(SidebarSection.profile(profile.id))
                    .contextMenu {
                        Button(settings.t(.profileEdit)) { model.beginEditingProfile(profile) }
                        Button(settings.t(.profileRename)) {
                            renameText = profile.name
                            renamingProfile = profile
                        }
                        Button(settings.t(.profileDelete), role: .destructive) { model.removeProfile(profile.id) }
                    }
                }
                if model.profiles.isEmpty {
                    Text(settings.t(.sidebarNoProfiles))
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
            } header: {
                HStack {
                    Text(settings.t(.sidebarProfiles))
                    Spacer()
                    Button {
                        showNewProfile = true
                    } label: {
                        Image(systemName: "plus").font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help(settings.t(.profileNew))
                    .accessibilityLabel(settings.t(.profileNew))
                    .accessibilityIdentifier("paravan.sidebar.newProfile")
                }
            }

            Section {
                ForEach(model.folders) { folder in
                    HStack {
                        Toggle(isOn: Binding(get: { model.folderEnabledState(folder.id) ?? false }, set: { model.setFolderEnabled($0, folder.id) })) {
                            EmptyView()
                        }
                        .toggleStyle(.checkbox)
                        .disabled(model.folderRuleIDs(folder.id).isEmpty)
                        .help(settings.t(.folderEnableHelp))
                        .accessibilityLabel(settings.t(.folderEnableHelp))
                        Label(folder.name, systemImage: "folder")
                    }
                    .badge(model.folderRuleIDs(folder.id).count)
                    .tag(SidebarSection.folder(folder.id))
                    // Kurallar listesinden sürüklenen kurallar bu gruba taşınır.
                    .dropDestination(for: String.self) { items, _ in
                        let ids = Set(items.flatMap { $0.split(separator: ",") }.compactMap { UUID(uuidString: String($0)) })
                        guard !ids.isEmpty else { return false }
                        // ⌥ basılıysa kopyalanır, değilse taşınır.
                        if NSEvent.modifierFlags.contains(.option) {
                            model.copyRules(ids, toFolder: folder.id)
                        } else {
                            model.setFolder(folder.id, for: ids)
                        }
                        return true
                    }
                    .contextMenu {
                        Button(settings.t(.folderRename)) {
                            renameText = folder.name
                            renamingFolder = folder
                        }
                        Button(settings.t(.folderDelete), role: .destructive) { deletingFolder = folder }
                    }
                }
                if model.folders.isEmpty {
                    Text(settings.t(.sidebarNoFolders))
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
            } header: {
                HStack {
                    Text(settings.t(.sidebarFolders))
                    Spacer()
                    Button {
                        showNewFolder = true
                    } label: {
                        Image(systemName: "plus").font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help(settings.t(.folderNew))
                    .accessibilityLabel(settings.t(.folderNew))
                }
            }

            Section {
                Label(settings.t(.navAdBlocker), systemImage: SidebarSection.adBlocker.systemImage)
                    .badge(model.activeBlocklistEntryCount)
                    .tag(SidebarSection.adBlocker)
                ForEach(model.blocklists) { blocklist in
                    HStack {
                        Toggle(isOn: Binding(get: { blocklist.isEnabled }, set: { model.setBlocklistEnabled($0, blocklist.id) })) {
                            EmptyView()
                        }
                        .toggleStyle(.checkbox)
                        .accessibilityLabel(settings.t(.blocklistEnabled))
                        Label {
                            Text(blocklist.name).lineLimit(1)
                        } icon: {
                            if model.blocklistUpdating.contains(blocklist.id) {
                                ProgressView().controlSize(.mini)
                            } else {
                                // Hata yalnızca uyarı rengiyle öne çıkar; olağan simge tek renktir.
                                Image(systemName: blocklist.lastError == nil ? "shield.lefthalf.filled" : "exclamationmark.shield.fill")
                                    .foregroundStyle(blocklist.lastError == nil ? Color.secondary : Theme.caution)
                            }
                        }
                    }
                    .tag(SidebarSection.blocklist(blocklist.id))
                    .help(blocklist.url.absoluteString)
                    .contextMenu {
                        Button(settings.t(.blocklistUpdateNow)) { Task { await model.updateBlocklist(blocklist.id) } }
                        Divider()
                        Button(settings.t(.blocklistRemove), role: .destructive) { model.removeBlocklist(blocklist.id) }
                    }
                }
                Button(settings.t(.menuAddBlocklist)) { model.presentBlocklistSheet = true }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            } header: {
                Text(settings.t(.navAdBlocker))
            }
        }
        .listStyle(.sidebar)
        .listItemTint(.monochrome)
    }
}

/// Kenar çubuğunun altında süzgecin durumu: çalışıyor, gözlem kipi ya da kurulum gerekiyor.
struct FilterStatusFooter: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(8)
            if case .notInstalled = model.extensionStatus {
                Button(settings.t(.extensionInstall)) { Task { await model.installExtension() } }
                    .controlSize(.small)
            }
            if case .needsApproval = model.extensionStatus {
                Button(settings.t(.extensionOpenSettings)) { model.openLoginItemSettings() }
                    .controlSize(.small)
            }
        }
        .padding(10)
        // İdeal genişlik sabit: uzun açıklama metni kartın ideal genişliğini 1000 pt'ye çıkarıyor, kenar çubuğu sütunu
        // en çok 320 pt olduğundan bölünmüş görünüm çözümsüz kalıp tüm pencereyi boş bırakıyordu.
        .frame(minWidth: 184, idealWidth: 200, maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("paravan.sidebar.filterStatus")
    }

    private var title: String {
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

    private var detail: String {
        switch model.extensionStatus {
        case .running: settings.t(.filterStatusOnDetail, model.ownRules.count)
        case .unavailable(let reason):
            switch reason {
            case .unsignedBuild: settings.t(.filterUnavailableUnsigned)
            case .notBundled: settings.t(.filterUnavailableNotBundled)
            case .notInApplications: settings.t(.filterUnavailableLocation)
            }
        case .notInstalled: settings.t(.filterStatusNotInstalledDetail)
        case .activating: settings.t(.filterStatusActivatingDetail)
        case .needsApproval: settings.t(.filterStatusNeedsApprovalDetail)
        case .installedDisabled: settings.t(.filterStatusOffDetail)
        case .failed(let message): message
        }
    }

    private var symbol: String {
        switch model.extensionStatus {
        case .running: settings.filterEnabled ? "shield.checkered" : "shield.slash"
        case .unavailable: "eye"
        case .notInstalled, .installedDisabled: "shield.slash"
        case .activating: "hourglass"
        case .needsApproval: "exclamationmark.shield"
        case .failed: "xmark.shield"
        }
    }

    private var tint: Color {
        switch model.extensionStatus {
        case .running: settings.filterEnabled ? .green : .orange
        case .unavailable, .needsApproval, .activating: .orange
        case .notInstalled, .installedDisabled: .secondary
        case .failed: .red
        }
    }
}
