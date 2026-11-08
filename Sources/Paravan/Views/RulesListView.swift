// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Sürece göre gruplanmış kural listesi.
struct RulesListView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if model.selectedSection == .suggestions {
            SuggestionsView()
        } else {
            rulesList
        }
    }

    private var rulesList: some View {
        let groups = model.groupedRules
        return List(selection: Binding(get: { model.selectedRuleIDs }, set: { model.selectionChanged($0) })) {
            ForEach(groups, id: \.process.matchKey) { group in
                Section {
                    ForEach(group.rules) { rule in
                        RuleRow(rule: rule)
                            .tag(rule.id)
                            .contextMenu { contextMenu(for: rule) }
                    }
                } header: {
                    ProcessHeader(process: group.process, count: group.rules.count)
                }
            }
        }
        .listStyle(.inset)
        .overlay {
            if groups.isEmpty {
                ContentUnavailableView {
                    Label(settings.t(.rulesEmptyTitle), systemImage: model.selectedSection.systemImage)
                } description: {
                    Text(settings.t(model.searchText.isEmpty ? .rulesEmptyMessage : .rulesEmptySearch))
                } actions: {
                    if model.searchText.isEmpty, model.selectedSection == .allRules || model.selectedSection == .active {
                        Button(settings.t(.menuNewRule)) { model.beginNewRule() }
                    }
                }
            }
        }
        .onDeleteCommand { model.requestDelete(model.selectedRuleIDs) }
        .accessibilityIdentifier("paravan.rules.list")
    }

    @ViewBuilder
    private func contextMenu(for rule: Rule) -> some View {
        let ids = model.selectedRuleIDs.contains(rule.id) ? model.selectedRuleIDs : [rule.id]
        Button(settings.t(.menuEditRule)) { model.beginEditing(rule) }
            .disabled(rule.isLocked)
        Button(settings.t(rule.isEnabled ? .ruleDisable : .ruleEnable)) { model.setEnabled(!rule.isEnabled, for: ids) }
        if !rule.isApproved {
            Button(settings.t(.ruleApprove)) { model.approve(ids) }
        }
        Divider()
        Menu(settings.t(.ruleChangeAction)) {
            Button(settings.t(.ruleAllow)) { model.setAction(.allow, for: ids) }
            Button(settings.t(.ruleDeny)) { model.setAction(.deny, for: ids) }
        }
        .disabled(rule.isLocked)
        Button(settings.t(rule.isPriority ? .ruleRemovePriority : .ruleMakePriority)) { model.setPriority(!rule.isPriority, for: ids) }
        if rule.lifetime.isTemporary {
            Button(settings.t(.ruleMakePermanent)) { model.makePermanent(ids) }
        }
        Menu(settings.t(.ruleProfileMenu)) {
            Button(settings.t(.profileNone)) { model.setProfile(nil, for: ids) }
            ForEach(model.profiles) { profile in
                Button(profile.name) { model.setProfile(profile.id, for: ids) }
            }
        }
        Divider()
        if !rule.process.path.isEmpty {
            Button(settings.t(.buttonShowInFinder)) { model.revealProcess(rule.process) }
        }
        Button(settings.t(.ruleCopySummary)) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(model.processName(rule.process) + ": " + model.ruleSummary(rule), forType: .string)
        }
        Divider()
        Button(settings.t(.buttonDelete), role: .destructive) { model.requestDelete(ids) }
            .disabled(rule.isLocked)
    }
}

/// Bölüm başlığı: süreç simgesi, adı ve kural sayısı.
struct ProcessHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let process: ProcessIdentity
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            ProcessIcon(process: process, size: 20)
            Text(model.processName(process))
                .font(.headline)
            if process.isAppleSystem, !process.isAnyAppleProcess {
                Image(systemName: "apple.logo")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(settings.t(.processAppleHelp))
                    .accessibilityLabel(settings.t(.processAppleHelp))
            }
            Spacer()
            Text(settings.t(.ruleCount, count))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .textCase(nil)
    }
}

/// Tek kural satırı: onay noktası, etkin kutusu, karar simgesi, özet ve etiketler.
struct RuleRow: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let rule: Rule

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(rule.isApproved ? Color.clear : Color.accentColor)
                .frame(width: 8, height: 8)
                .help(rule.isApproved ? "" : settings.t(.ruleUnapprovedHelp))
                .accessibilityHidden(rule.isApproved)
                .accessibilityLabel(settings.t(.ruleUnapprovedHelp))
            Toggle(isOn: Binding(get: { rule.isEnabled }, set: { model.setEnabled($0, for: [rule.id]) })) { EmptyView() }
                .toggleStyle(.checkbox)
                .accessibilityLabel(settings.t(.ruleEnable))
            Image(systemName: rule.action == .allow ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(rule.action == .allow ? Color.green : Color.red)
                .accessibilityLabel(settings.t(rule.action == .allow ? .ruleAllow : .ruleDeny))
            if rule.direction == .incoming {
                Image(systemName: "arrow.down.left.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(settings.t(.ruleIncoming))
            }
            Text(model.ruleSummary(rule))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(rule.isEnabled ? .primary : .secondary)
            Spacer()
            if rule.isPriority {
                Image(systemName: "arrow.up.circle")
                    .foregroundStyle(.orange)
                    .help(settings.t(.ruleMakePriority))
                    .accessibilityLabel(settings.t(.ruleMakePriority))
            }
            if rule.isLocked {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .help(settings.t(.ruleLockedHelp))
                    .accessibilityLabel(settings.t(.ruleLockedHelp))
            }
            if rule.lifetime.isTemporary {
                Label(model.lifetimeTitle(rule.lifetime), systemImage: "hourglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
            }
            if let profile = model.profiles.first(where: { $0.id == rule.profileID }) {
                Text(profile.name)
                    .font(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
            }
            if let blocklist = model.blocklists.first(where: { $0.id == rule.groupID }) {
                Text(blocklist.name)
                    .font(.caption)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
            }
        }
        .padding(.vertical, 2)
    }
}

/// Sürecin simgesi: uygulama simgesi, "herhangi bir süreç" için yıldız, Apple süreçleri için elma.
struct ProcessIcon: View {
    let process: ProcessIdentity
    var size: CGFloat = 24

    var body: some View {
        Group {
            if process.isAnyProcess {
                Image(systemName: "asterisk.circle.fill").resizable().foregroundStyle(.secondary)
            } else if process.isAnyAppleProcess {
                Image(systemName: "apple.logo").resizable().foregroundStyle(.secondary).padding(3)
            } else if let image = Self.icon(for: process) {
                Image(nsImage: image).resizable()
            } else {
                Image(systemName: "terminal.fill").resizable().foregroundStyle(.secondary).padding(3)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    nonisolated(unsafe) private static var cache: [String: NSImage] = [:]

    static func icon(for process: ProcessIdentity) -> NSImage? {
        guard !process.path.isEmpty else { return nil }
        if let cached = cache[process.path] { return cached }
        let url = CodeSignature.enclosingBundle(ofExecutable: process.path)?.url ?? URL(fileURLWithPath: process.path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[process.path] = image
        return image
    }
}

/// Paravan'a özgü: izleyicide görülen ama kuralı olmayan süreçler için tek tıkla kural önerileri.
struct SuggestionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let suggestions = model.suggestions
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text(settings.t(.suggestionsIntro))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(suggestions) { suggestion in
                    SuggestionCard(suggestion: suggestion)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            if suggestions.isEmpty {
                ContentUnavailableView {
                    Label(settings.t(.suggestionsEmptyTitle), systemImage: "lightbulb")
                } description: {
                    Text(settings.t(.suggestionsEmptyMessage))
                }
            }
        }
        .accessibilityIdentifier("paravan.suggestions")
    }
}

struct SuggestionCard: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let suggestion: Insights.Suggestion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProcessIcon(process: suggestion.process, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.process.displayName).font(.headline)
                    Text(settings.t(.suggestionDetail, suggestion.connectionCount, settings.bytes(suggestion.bytes), settings.relative(suggestion.lastSeen)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if suggestion.process.signingIdentifier == nil {
                    Label(settings.t(.alertUnsignedWarning), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .labelStyle(.iconOnly)
                        .help(settings.t(.alertUnsignedWarning))
                }
            }
            if !suggestion.domains.isEmpty {
                HStack(spacing: 6) {
                    ForEach(suggestion.domains, id: \.self) { domain in
                        Text(domain)
                            .font(.caption)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                    }
                }
            }
            HStack(spacing: 8) {
                Button(settings.t(.suggestionAllowDomains), systemImage: "checkmark.circle") { model.applySuggestion(suggestion, action: .allow, domainsOnly: true) }
                    .disabled(suggestion.domains.isEmpty)
                Button(settings.t(.suggestionAllowAll), systemImage: "checkmark.circle.fill") { model.applySuggestion(suggestion, action: .allow, domainsOnly: false) }
                Button(settings.t(.suggestionDenyAll), systemImage: "xmark.circle.fill") { model.applySuggestion(suggestion, action: .deny, domainsOnly: false) }
                    .tint(.red)
                Spacer()
                if !suggestion.process.path.isEmpty {
                    Button(settings.t(.buttonShowInFinder), systemImage: "folder") { model.revealProcess(suggestion.process) }
                        .labelStyle(.iconOnly)
                        .help(settings.t(.buttonShowInFinder))
                }
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}
