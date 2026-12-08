// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Sağ bölme: seçili kuralın ayrıntıları ve notları; seçim yoksa bölümün açıklaması ve süzgeç durumu.
struct RuleInspectorView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var notes = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                let selected = selectedRules
                if selected.count == 1, let rule = selected.first {
                    ruleDetails(rule)
                } else if selected.count > 1 {
                    Label(settings.t(.inspectorMultiple, selected.count), systemImage: "square.stack.3d.up")
                        .font(.headline)
                    multiActions
                } else {
                    information
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .onChange(of: selectedRules.first?.id, initial: true) { _, _ in
            notes = selectedRules.first?.notes ?? ""
        }
    }

    @ViewBuilder
    private func ruleDetails(_ rule: Rule) -> some View {
        HStack(spacing: 10) {
            ProcessIcon(process: rule.process, size: 36)
            VStack(alignment: .leading) {
                Text(model.processName(rule.process)).font(.headline)
                Text(model.ruleSummary(rule)).font(.caption).foregroundStyle(.secondary)
            }
        }
        if !rule.isApproved {
            Label(settings.t(.ruleUnapprovedHelp), systemImage: "circle.inset.filled")
                .font(.caption)
                .foregroundStyle(Color.accentColor)
        }
        if rule.origin == .identityCheck {
            VStack(alignment: .leading, spacing: 6) {
                Label(settings.t(.ruleIdentityDenialHelp), systemImage: "exclamationmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.deny)
                    .fixedSize(horizontal: false, vertical: true)
                Button(settings.t(.ruleRevokeDenial)) { model.requestRevokeDenial(rule) }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        }
        if model.selectedSection == .redundant, let findings = model.redundancyFindings[rule.id] {
            ForEach(findings, id: \.self) { finding in
                Label(model.findingText(finding), systemImage: "square.on.square.dashed")
                    .font(.caption)
                    .foregroundStyle(Theme.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                detailRow(settings.t(.inspectorAction), settings.t(rule.action.titleKey))
                detailRow(settings.t(.inspectorDirection), settings.t(rule.direction == .outgoing ? .directionOutgoing : rule.direction == .incoming ? .directionIncoming : .directionAny))
                detailRow(settings.t(.inspectorRemote), model.remotesDescription(rule))
                detailRow(settings.t(.inspectorPorts), rule.ports == .any ? settings.t(.portAny) : rule.ports.text)
                if rule.localPorts != .any { detailRow(settings.t(.inspectorLocalPorts), rule.localPorts.text) }
                if let via = rule.via { detailRow(settings.t(.inspectorVia), model.processName(via)) }
                if let user = rule.user { detailRow(settings.t(.inspectorUser), user == UserScope.systemToken ? settings.t(.ownerSystem) : user) }
                if rule.identityLevel != .signature { detailRow(settings.t(.identityLevelTitle), model.identityLevelTitle(rule.identityLevel)) }
                if rule.includesChildren { detailRow(settings.t(.inspectorProcessScope), settings.t(.ruleIncludesChildren)) }
                detailRow(settings.t(.inspectorProtocol), rule.ipProtocol == .any ? settings.t(.protocolAny) : rule.ipProtocol.shortName)
                detailRow(settings.t(.inspectorLifetime), model.lifetimeTitle(rule.lifetime))
                if let expires = rule.expiresAt { detailRow(settings.t(.inspectorExpires), settings.date(expires)) }
                detailRow(settings.t(.inspectorProfile), model.profiles.first { $0.id == rule.profileID }?.name ?? settings.t(.profileAll))
                detailRow(settings.t(.inspectorOrigin), model.originTitle(rule.origin))
                if rule.notifiesOnMatch || rule.playsSoundOnMatch {
                    detailRow(settings.t(.inspectorOnMatch), [rule.notifiesOnMatch ? settings.t(.onMatchNotification) : nil, rule.playsSoundOnMatch ? settings.t(.onMatchSound) : nil].compactMap { $0 }.joined(separator: ", "))
                }
                detailRow(settings.t(.inspectorCreated), settings.date(rule.createdAt))
                if let modified = rule.modifiedAt { detailRow(settings.t(.inspectorModified), settings.date(modified)) }
                detailRow(settings.t(.inspectorLastUsed), rule.lastUsedAt.map { settings.date($0) } ?? settings.t(.inspectorNeverUsed))
                detailRow(settings.t(.inspectorUseCount), settings.integer(rule.useCount))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(settings.t(.inspectorRuleSection))
        }
        if !rule.process.isAnyProcess, !rule.process.isAnyAppleProcess {
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    detailRow(settings.t(.inspectorPath), rule.process.path)
                    if let bundle = rule.process.bundleIdentifier { detailRow(settings.t(.inspectorBundleID), bundle) }
                    if let codeID = rule.process.codeID { detailRow(settings.t(.inspectorCodeID), codeID) }
                    if let team = rule.process.teamIdentifier { detailRow(settings.t(.inspectorTeam), team) }
                    if rule.process.signingIdentifier == nil {
                        Label(settings.t(rule.identityLevel == .folder ? .editorFolderNote : .inspectorPathOnlyWarning), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text(settings.t(.inspectorProcessSection))
            }
        }
        if let policy = model.accessPolicy(for: rule.process) {
            GroupBox(settings.t(.iapTitle)) {
                AccessPolicyView(policy: policy)
            }
        }
        GroupBox {
            TextEditor(text: $notes)
                .font(.callout)
                .frame(minHeight: 70)
                .onChange(of: notes) { _, value in model.updateNotes(value, for: rule.id) }
                .disabled(!model.canEdit)
                .accessibilityLabel(settings.t(.inspectorNotes))
        } label: {
            Text(settings.t(.inspectorNotes))
        }
        HStack {
            Button(settings.t(.menuEditRule)) { model.beginEditing(rule) }
                .disabled(rule.isLocked)
            Button(settings.t(.buttonDelete), role: .destructive) { model.requestDelete([rule.id]) }
                .disabled(rule.isLocked)
        }
        .buttonStyle(.glass)
        .controlSize(.small)
    }

    /// Toplu işlemler seçimin ekranda görünen bölümüne uygulanır (görünmeyen bir kural sessizce değişmesin).
    private var visibleSelection: Set<UUID> {
        Set(selectedRules.map(\.id))
    }

    /// Seçimin kural listesinde görünen kuralları: ayrıntı, sayı ve toplu işlemler menü komutlarıyla aynı hedefi kullanır.
    private var selectedRules: [Rule] {
        model.selectedRuleIDs.isEmpty ? [] : RuleSelection.visibleItems(model.selectedRuleIDs, in: model.visibleRules)
    }

    private var multiActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(settings.t(.ruleEnable)) { model.setEnabled(true, for: visibleSelection) }
            Button(settings.t(.ruleDisable)) { model.setEnabled(false, for: visibleSelection) }
            Button(settings.t(.ruleApprove)) { model.approve(visibleSelection) }
            Button(settings.t(.buttonDelete), role: .destructive) { model.requestDelete(visibleSelection) }
        }
        .buttonStyle(.glass)
        .controlSize(.small)
    }

    @ViewBuilder
    private var information: some View {
        Label(settings.t(.inspectorInformation), systemImage: "info.circle")
            .font(.title3.weight(.semibold))
        Text(settings.t(scopeDescription))
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if case .blocklist(let id) = model.selectedSection, let blocklist = model.blocklists.first(where: { $0.id == id }) {
            BlocklistDetails(blocklist: blocklist)
        }
        if case .profile(let id) = model.selectedSection, let profile = model.profiles.first(where: { $0.id == id }) {
            ProfileDetails(profile: profile)
        }
        if case .folder(let id) = model.selectedSection, let folder = model.folders.first(where: { $0.id == id }) {
            FolderDetails(folder: folder)
        }
        Divider()
        WelcomeCard()
    }

    private var scopeDescription: LKey {
        switch model.selectedSection {
        case .allRules: .scopeAllRulesDescription
        case .active: .scopeActiveDescription
        case .deny: .scopeDenyDescription
        case .recentChanges: .scopeRecentChangesDescription
        case .recentlyUsed: .scopeRecentlyUsedDescription
        case .temporary: .scopeTemporaryDescription
        case .unapproved: .scopeUnapprovedDescription
        case .redundant: .scopeRedundantDescription
        case .unused: .scopeUnusedDescription
        case .noIdentityCheck: .scopeNoIdentityCheckDescription
        case .identityMismatch: .scopeIdentityMismatchDescription
        case .factory: .scopeFactoryDescription
        case .monitor: .navMonitor
        case .suggestions: .scopeSuggestionsDescription
        case .networks: .networksDescription
        case .overview: .navOverview
        case .profile: .scopeProfileDescription
        case .folder: .scopeFolderDescription
        case .blocklist, .adBlocker: .scopeBlocklistDescription
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
            Text(value).font(.caption).textSelection(.enabled).lineLimit(3).truncationMode(.middle)
        }
    }
}

/// Engel listesinin durumu ve güncelleme seçenekleri.
struct BlocklistDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let blocklist: Blocklist

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text(blocklist.url.absoluteString).font(.caption).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                LabeledContent(settings.t(.blocklistEntries), value: settings.integer(blocklist.entryCount))
                let counts = model.blocklistCounts(blocklist.id)
                LabeledContent(settings.t(.blocklistDisabledCount), value: settings.integer(counts.disabled))
                LabeledContent(settings.t(.blocklistUnapprovedCount), value: settings.integer(counts.unapproved))
                LabeledContent(settings.t(.blocklistUsedCount), value: settings.integer(counts.used))
                if blocklist.isRuleGroup {
                    Toggle(settings.t(.groupNewRulesDisabled), isOn: Binding(get: { blocklist.addsNewRulesDisabled }, set: { model.setGroupOptions(blocklist.id, newDisabled: $0) }))
                    Toggle(settings.t(.groupRejectAllow), isOn: Binding(get: { blocklist.rejectsAllowRules }, set: { model.setGroupOptions(blocklist.id, rejectAllow: $0) }))
                }
                LabeledContent(settings.t(.blocklistLastUpdated), value: blocklist.lastUpdated.map { settings.date($0) } ?? settings.t(.blocklistNeverUpdated))
                if let error = blocklist.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(settings.t(.blocklistWatchOnly), isOn: Binding(get: { blocklist.isWatchlist }, set: { model.setBlocklistWatch($0, blocklist.id) }))
                    Text(settings.t(.blocklistWatchNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Picker(settings.t(.blocklistInterval), selection: Binding(get: { blocklist.updateInterval }, set: { model.setBlocklistInterval($0, blocklist.id) })) {
                    ForEach(Blocklist.UpdateInterval.allCases, id: \.self) { interval in
                        Text(settings.t(interval.titleKey)).tag(interval)
                    }
                }
                HStack {
                    Button(settings.t(.blocklistUpdateNow)) { Task { await model.updateBlocklist(blocklist.id) } }
                        .disabled(model.blocklistUpdating.contains(blocklist.id))
                    Button(settings.t(.blocklistRemove), role: .destructive) { model.removeBlocklist(blocklist.id) }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(blocklist.name)
        }
    }
}

/// Profilin özeti: kural sayısı ve atanan ağlar.
struct ProfileDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let profile: Profile

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent(settings.t(.ruleCountLabel), value: settings.integer(model.rules.filter { $0.profileID == profile.id }.count))
                Picker(settings.t(.profileOperationMode), selection: Binding(
                    get: { profile.operationMode }, set: { model.setProfileOperationMode($0, for: profile.id) }
                )) {
                    Text(settings.t(.profileModeUnchanged)).tag(OperationMode?.none)
                    Text(settings.t(.modeAlert)).tag(OperationMode?.some(.alert))
                    Text(settings.t(.modeSilentAllow)).tag(OperationMode?.some(.silentAllow))
                    Text(settings.t(.modeSilentDeny)).tag(OperationMode?.some(.silentDeny))
                }
                .font(.caption)
                let networks = model.profileSwitching.assignments.filter { $0.profileID == profile.id }
                Text(settings.t(.profileNetworks))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if networks.isEmpty {
                    Text(settings.t(.profileNoNetworks)).font(.caption).foregroundStyle(.tertiary)
                }
                ForEach(networks) { network in
                    HStack {
                        Label(network.displayName, systemImage: network.id.hasPrefix("wifi") ? "wifi" : "cable.connector")
                            .font(.caption)
                        Spacer()
                        Button {
                            model.removeNetworkAssignment(network.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(settings.t(.networkForget))
                    }
                }
                if let id = model.currentNetworkID, let name = model.currentNetworkName, !networks.contains(where: { $0.id == id }) {
                    Button(settings.t(.profileAssignCurrentNetwork, name)) { model.assignNetwork(id, name: name, to: profile.id) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
                Button(settings.t(model.activeProfileID == profile.id ? .profileDeactivate : .profileActivate)) {
                    model.activateProfile(model.activeProfileID == profile.id ? nil : profile.id)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(profile.name, systemImage: profile.systemImage)
        }
    }
}

extension Blocklist.UpdateInterval {
    var titleKey: LKey {
        switch self {
        case .daily: .intervalDaily
        case .weekly: .intervalWeekly
        case .monthly: .intervalMonthly
        case .never: .intervalNever
        }
    }
}

/// Yerel grubun açıklaması ve sayıları.
struct FolderDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let folder: RuleFolder
    @State private var notes = ""

    var body: some View {
        let members = model.rules.filter { $0.folderID == folder.id }
        VStack(alignment: .leading, spacing: 6) {
            Text(folder.name).font(.headline)
            Text(settings.t(.folderCounts, members.count, members.filter(\.isEnabled).count)).font(.caption).foregroundStyle(.secondary)
            TextField(settings.t(.folderNotes), text: $notes, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...6)
                .onSubmit { model.setFolderNotes(folder.id, notes) }
                .onChange(of: notes) { _, value in model.setFolderNotes(folder.id, value) }
            Text(settings.t(.folderCopyHint)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { notes = folder.notes }
        .onChange(of: folder.id) { _, _ in notes = folder.notes }
    }
}
