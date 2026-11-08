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

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selectedSection) {
            Section(settings.t(.sidebarRules)) {
                ForEach(SidebarSection.ruleScopes) { scope in
                    Label(settings.t(scope.titleKey), systemImage: scope.systemImage)
                        .badge(scope == .unapproved ? model.unapprovedCount : 0)
                        .tag(scope)
                }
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
                                Image(systemName: blocklist.lastError == nil ? "shield.lefthalf.filled" : "exclamationmark.shield.fill")
                                    .foregroundStyle(blocklist.lastError == nil ? Color.accentColor : .orange)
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
                Text(settings.t(.sidebarBlocklists))
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            FilterStatusFooter()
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
    }
}

/// Kenar çubuğunun altında süzgecin durumu: çalışıyor, gözlem kipi ya da kurulum gerekiyor.
struct FilterStatusFooter: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(title).font(.caption.weight(.semibold))
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if case .notInstalled = model.extensionStatus {
                Button(settings.t(.extensionInstall)) { Task { await model.installExtension() } }
                    .controlSize(.small)
                    .buttonStyle(.glassProminent)
            }
            if case .needsApproval = model.extensionStatus {
                Button(settings.t(.extensionOpenSettings)) { model.openLoginItemSettings() }
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
        .padding(8)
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
        case .running: settings.t(.filterStatusOnDetail, model.rules.count)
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
