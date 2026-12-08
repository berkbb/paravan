// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Sürece göre gruplanmış kural listesi.
struct RulesListView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Group {
            if model.selectedSection == .suggestions {
                SuggestionsView()
            } else if model.selectedSection == .unused {
                VStack(spacing: 0) {
                    unusedBar
                    Divider()
                    rulesList
                }
            } else if model.selectedSection == .redundant {
                VStack(spacing: 0) {
                    redundancyBar
                    Divider()
                    rulesList
                }
            } else {
                VStack(spacing: 0) {
                    orderBar
                    Divider()
                    rulesList
                }
            }
        }
        // Bölüm, arama, süzgeç ya da odak değişince artık görünmeyen kurallar seçimden çıkar: görünmeyen bir kurala
        // (ör. bir engel listesi girdisine) sağ tık menüsünden işlem uygulanmasın.
        .onAppear { pruneSelection() }
        .onChange(of: model.selectedSection) { _, _ in pruneSelection() }
        .onChange(of: model.searchText) { _, _ in pruneSelection() }
        .onChange(of: model.ruleFilters) { _, _ in pruneSelection() }
        .onChange(of: model.focusProcess?.matchKey) { _, _ in pruneSelection() }
    }

    /// Seçimi görünen kurallarla sınırlar.
    private func pruneSelection() {
        guard !model.selectedRuleIDs.isEmpty else { return }
        let pruned = RuleSelection.visible(model.selectedRuleIDs, in: model.visibleRules.map(\.id))
        if pruned != model.selectedRuleIDs { model.selectedRuleIDs = pruned }
    }

    /// Öncelik sıralaması anahtarı ve odak kipi bandı.
    private var orderBar: some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            if let focus = model.focusProcess {
                Image(systemName: "scope").foregroundStyle(Theme.outbound).accessibilityHidden(true)
                Text(settings.t(.rulesFocusBanner, model.processName(focus))).font(.caption).lineLimit(2)
                Spacer()
                Toggle(settings.t(.rulesFocusIncludeAny), isOn: $model.focusIncludesAnyProcess).toggleStyle(.checkbox).font(.caption)
                Button(settings.t(.rulesFocusExit)) { model.focusProcess = nil }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            } else {
                // Birleştirilebilir süzgeçler: seçilenlerin hepsi uygulanır.
                Menu {
                    ForEach(RuleFilter.allCases) { filter in
                        Toggle(settings.t(filter.titleKey).capitalized(with: settings.locale), isOn: Binding(
                            get: { model.ruleFilters.contains(filter) }, set: { _ in model.toggleRuleFilter(filter) }
                        ))
                    }
                    if !model.ruleFilters.isEmpty {
                        Divider()
                        Button(settings.t(.filterReset)) { model.ruleFilters = [] }
                    }
                } label: {
                    Label(settings.t(.ruleFiltersMenu), systemImage: model.ruleFilters.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .menuStyle(.button)
                .buttonStyle(.glass)
                .controlSize(.small)
                .fixedSize()
                SearchScopeMenu(text: $model.searchText, scopes: SearchScopeMenu.ruleScopes)
                ForEach(Array(model.ruleFilters).sorted { $0.rawValue < $1.rawValue }) { filter in
                    Chip(text: settings.t(filter.titleKey).capitalized(with: settings.locale), tint: Theme.outbound)
                }
                Spacer()
                if model.selectedSection == .redundant {
                    Toggle(settings.t(.redundancyIncludeCovering), isOn: $model.redundancyIncludesCovering).toggleStyle(.checkbox).font(.caption)
                }
                Toggle(settings.t(.rulesSortPrecedence), isOn: $model.rulesSortByPrecedence).toggleStyle(.checkbox).font(.caption)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .accessibilityIdentifier("paravan.rules.order")
    }

    /// Öncelik sırasında düz liste: yukarıdan ilk uyan kural karar verir.
    private var precedenceList: some View {
        let rules = model.visibleRules
        let visibleSelection = RuleSelection.visible(model.selectedRuleIDs, in: rules.map(\.id))
        return List(selection: Binding(get: { model.selectedRuleIDs }, set: { model.selectionChanged($0) })) {
            ForEach(rules) { rule in
                let ids = RuleSelection.targets(clicked: rule.id, visibleSelection: visibleSelection)
                RuleRow(rule: rule, showsProcess: true)
                    .tag(rule.id)
                    .contextMenu { contextMenu(for: rule, ids: ids) }
                    .draggable(dragPayload(ids))
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .onDeleteCommand { model.requestDelete(visibleSelection) }
    }

    /// Kullanılmayan kurallar: süre seçimi ve toplu silme.
    private var unusedBar: some View {
        @Bindable var model = model
        return HStack(spacing: 8) {
            Picker(settings.t(.unusedPeriod), selection: $model.unusedPeriodMonths) {
                ForEach([1, 3, 6, 12], id: \.self) { Text(settings.t(.unusedMonthsFormat, $0)).tag($0) }
            }
            .fixedSize()
            Button {
                model.deleteUnusedRules()
            } label: {
                Label(settings.t(.unusedDeleteAll), systemImage: "trash")
            }
            .buttonStyle(.glass)
            .disabled(model.unusedRules.isEmpty || !model.canEdit)
            Spacer()
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// Gereksiz kurallar bölümünün toplu işlemleri.
    private var redundancyBar: some View {
        let findings = model.redundancyFindings
        let covered = findings.values.filter { $0.contains { if case .coveredBy = $0 { true } else { false } } }.count
        let priorities = findings.values.filter { $0.contains(.unnecessaryPriority) }.count
        return HStack(spacing: 8) {
            Button {
                model.deleteCoveredRules()
            } label: {
                Label(settings.t(.redundantDeleteCovered), systemImage: "trash")
            }
            .disabled(covered == 0 || !model.canEdit)
            Button {
                model.removeUnnecessaryPriorities()
            } label: {
                Label(settings.t(.redundantRemovePriorities), systemImage: "exclamationmark.2")
            }
            .disabled(priorities == 0 || !model.canEdit)
            Spacer()
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityIdentifier("paravan.rules.redundancy")
    }

    @ViewBuilder
    private var rulesList: some View {
        if model.showsRulesInPrecedenceOrder { precedenceList } else { groupedList }
    }

    private var groupedList: some View {
        let groups = model.groupedRules
        let visibleSelection = RuleSelection.visible(model.selectedRuleIDs, in: groups.flatMap { $0.rules.map(\.id) })
        return List(selection: Binding(get: { model.selectedRuleIDs }, set: { model.selectionChanged($0) })) {
            ForEach(groups, id: \.process.matchKey) { group in
                Section {
                    ForEach(group.rules) { rule in
                        let ids = RuleSelection.targets(clicked: rule.id, visibleSelection: visibleSelection)
                        RuleRow(rule: rule)
                            .tag(rule.id)
                            .contextMenu { contextMenu(for: rule, ids: ids) }
                            .draggable(dragPayload(ids))
                    }
                } header: {
                    ProcessHeader(process: group.process, count: group.rules.count)
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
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
        .onDeleteCommand { model.requestDelete(visibleSelection) }
        .accessibilityIdentifier("paravan.rules.list")
    }

    /// Sürüklenen kural kimlikleri (seçiliyse görünen bütün seçim), virgülle; kenar çubuğundaki gruba bırakılır.
    private func dragPayload(_ ids: Set<UUID>) -> String {
        ids.map(\.uuidString).sorted().joined(separator: ",")
    }

    /// `ids`: işlemin uygulanacağı kurallar; tıklanan satır ve (o da seçiliyse) seçimin ekranda görünen bölümü.
    @ViewBuilder
    private func contextMenu(for rule: Rule, ids: Set<UUID>) -> some View {
        Button(settings.t(.menuEditRule)) { model.beginEditing(rule) }
            .disabled(rule.isLocked)
        if ids.count > 1 {
            Button(settings.t(.bulkEditMenu, ids.count)) { model.bulkEditIDs = ids }
        }
        Button(settings.t(.ccShowInMonitor)) { model.showRuleInMonitor(rule) }
        if !rule.process.isAnyProcess, !rule.process.isAnyAppleProcess {
            Button(settings.t(.rulesFocusOn, model.processName(rule.process))) { model.focus(on: rule.process) }
        }
        if rule.origin == .identityCheck {
            Button(settings.t(.ruleRevokeDenial)) { model.requestRevokeDenial(rule) }
        }
        Button(settings.t(rule.isEnabled ? .ruleDisable : .ruleEnable)) { model.setEnabled(!rule.isEnabled, for: ids) }
        if !rule.isApproved {
            Button(settings.t(.ruleApprove)) { model.approve(ids) }
        }
        Divider()
        Menu(settings.t(.ruleChangeAction)) {
            Button(settings.t(.ruleAllow)) { model.setAction(.allow, for: ids) }
            Button(settings.t(.ruleDeny)) { model.setAction(.deny, for: ids) }
            Button(settings.t(.ruleAsk)) { model.setAction(.ask, for: ids) }
        }
        .disabled(rule.isLocked)
        Button(settings.t(rule.isPriority ? .ruleRemovePriority : .ruleMakePriority)) { model.setPriority(!rule.isPriority, for: ids) }
            .disabled(rule.isLocked)
        if rule.lifetime.isTemporary {
            Button(settings.t(.ruleMakePermanent)) { model.makePermanent(ids) }
        }
        Menu(settings.t(.ruleFolderMenu)) {
            Button(settings.t(.folderNone)) { model.setFolder(nil, for: ids) }
            ForEach(model.folders) { folder in
                Button(folder.name) { model.setFolder(folder.id, for: ids) }
            }
            Divider()
            Button(settings.t(.folderNewWithSelection)) { model.newFolderRuleIDs = ids }
        }
        .disabled(rule.isLocked)
        Menu(settings.t(.ruleProfileMenu)) {
            Button(settings.t(.profileNone)) { model.setProfile(nil, for: ids) }
            ForEach(model.profiles) { profile in
                Button(profile.name) { model.setProfile(profile.id, for: ids) }
            }
        }
        .disabled(rule.isLocked)
        Divider()
        if !rule.process.path.isEmpty {
            Button(settings.t(.buttonShowInFinder)) { model.revealProcess(rule.process) }
        }
        if let value = rule.remote.valueText {
            Button(settings.t(.ruleCopyDestination, value)) { model.copyToPasteboard(value) }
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

/// Bölüm başlığı: süreç simgesi, adı, imza durumu ve kural sayısı; kart görünümlü.
struct ProcessHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let process: ProcessIdentity
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            ProcessIcon(process: process, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.processName(process))
                    .font(.system(.headline, design: .rounded))
                if !process.isAnyProcess, !process.isAnyAppleProcess {
                    Text(process.teamIdentifier.map { settings.t(.alertSignedBy, $0) } ?? (process.isAppleSystem ? settings.t(.alertSignedByApple) : settings.t(.alertUnsignedWarning)))
                        .font(.caption2)
                        .foregroundStyle(process.signingIdentifier == nil && !process.isAppleSystem ? Theme.caution : .secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Chip(text: settings.t(.ruleCount, count), tint: .secondary)
        }
        .textCase(nil)
        .padding(.vertical, 4)
    }
}

/// Tek kural satırı: solda karar şeridi, etkin kutusu, kapsüllerle yön/hedef/bağlantı noktası/süre ve etiketler.
struct RuleRow: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let rule: Rule
    /// Düz (öncelik sıralı) listede süreç başlığı yoktur; süreç satırda gösterilir.
    var showsProcess = false

    var body: some View {
        HStack(spacing: 10) {
            VerdictStripe(action: rule.action, isEnabled: rule.isEnabled)
            if showsProcess {
                ProcessIcon(process: rule.process, size: 16)
                Text(model.processName(rule.process)).font(.callout).lineLimit(1).frame(width: 120, alignment: .leading)
            }
            Toggle(isOn: Binding(get: { rule.isEnabled }, set: { model.setEnabled($0, for: [rule.id]) })) { EmptyView() }
                .toggleStyle(.checkbox)
                .accessibilityLabel(settings.t(.ruleEnable))
            Text(settings.t(rule.action.titleKey).capitalized(with: settings.locale))
                .font(.callout.weight(.semibold))
                .foregroundStyle(Theme.tint(for: rule.action).opacity(rule.isEnabled ? 1 : 0.5))
                .frame(width: 70, alignment: .leading)
            Image(systemName: rule.direction == .incoming ? "arrow.down.left" : rule.direction == .any ? "arrow.left.arrow.right" : "arrow.up.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .accessibilityLabel(settings.t(rule.direction == .incoming ? .directionIncoming : rule.direction == .any ? .directionAny : .directionOutgoing))
            Chip(text: model.remotesDescription(rule), systemImage: remoteSymbol, tint: rule.isEnabled ? Theme.inbound : .secondary)
            if rule.ports != .any {
                Chip(text: settings.t(.rulePort, rule.ports.text), systemImage: "number")
            }
            if rule.ipProtocol != .any {
                Chip(text: rule.ipProtocol.shortName)
            }
            Spacer()
            if !rule.isApproved {
                Chip(text: settings.t(.scopeUnapproved), systemImage: "circle.inset.filled", tint: .accentColor)
                    .help(settings.t(.ruleUnapprovedHelp))
            }
            if rule.isPriority {
                Image(systemName: "arrow.up.circle.fill")
                    .foregroundStyle(Theme.caution)
                    .help(settings.t(.ruleMakePriority))
                    .accessibilityLabel(settings.t(.ruleMakePriority))
            }
            if rule.lifetime.isTemporary {
                Chip(text: model.lifetimeTitle(rule.lifetime), systemImage: "hourglass", tint: Theme.caution)
            }
            if let profile = model.profiles.first(where: { $0.id == rule.profileID }) {
                Chip(text: profile.name, systemImage: "person.crop.circle", tint: Theme.outbound)
            }
            if let blocklist = model.blocklists.first(where: { $0.id == rule.groupID }) {
                Chip(text: blocklist.name, systemImage: "shield.lefthalf.filled")
            }
            if model.redundancyFindings[rule.id]?.contains(where: { if case .coveredBy = $0 { true } else { false } }) == true {
                statusIcon("square.on.square.dashed", .ruleCoveredHelp, tint: .secondary)
            }
            if model.isMissingExecutable(rule) {
                statusIcon("exclamationmark.triangle.fill", .ruleMissingProgramHelp, tint: Theme.caution)
            }
            if rule.identityLevel == .path || rule.identityLevel == .folder, !rule.process.isAnyProcess, !rule.process.isAnyAppleProcess {
                statusIcon("shield.slash", .ruleUncheckedHelp, tint: Theme.caution)
            }
            if rule.isLocked {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.tertiary)
                    .help(settings.t(.ruleLockedHelp))
                    .accessibilityLabel(settings.t(.ruleLockedHelp))
            }
        }
        .padding(.vertical, 3)
        .opacity(rule.isEnabled ? 1 : 0.7)
    }

    private func statusIcon(_ symbol: String, _ key: LKey, tint: Color) -> some View {
        Image(systemName: symbol)
            .foregroundStyle(tint)
            .help(settings.t(key))
            .accessibilityLabel(settings.t(key))
    }

    private var remoteSymbol: String {
        switch rule.remote {
        case .any: "globe"
        case .localNetwork: "house"
        case .broadcastMulticast, .broadcast, .multicast: "dot.radiowaves.left.and.right"
        case .bonjour: "bonjour"
        case .domain, .host, .pattern: "network"
        case .address, .addressRange, .addressSpan: "number.square"
        }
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
        // Sistem simgeleri 1024 piksellik temsiller taşır; her çizimde yeniden küçültülmesinler diye bir kez 32 pt (2×)
        // bitmap'e çizilir. Listeler her güncellemede simgeleri yeniden çizer; bu, liste kipinde en büyük kalemdi.
        let image = Self.rasterized(NSWorkspace.shared.icon(forFile: url.path), points: 32)
        cache[process.path] = image
        return image
    }

    static func rasterized(_ image: NSImage, points: CGFloat) -> NSImage {
        let pixels = Int(points * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return image }
        rep.size = NSSize(width: points, height: points)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: points, height: points), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: NSSize(width: points, height: points))
        result.addRepresentation(rep)
        return result
    }
}

/// Paravan'a özgü: izleyicide görülen ama kuralı olmayan süreçler için tek tıkla kural önerileri.
struct SuggestionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var byDomain = false

    var body: some View {
        let suggestions = model.suggestions
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text(settings.t(.suggestionsIntro))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !suggestions.isEmpty {
                    Picker(settings.t(.suggestionsGroupBy), selection: $byDomain) {
                        Text(settings.t(.suggestionsByProcess)).tag(false)
                        Text(settings.t(.suggestionsByDomain)).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                if byDomain {
                    ForEach(Insights.groupByDomain(suggestions), id: \.domain) { group in
                        DomainSuggestionCard(domain: group.domain, suggestions: group.suggestions)
                    }
                } else {
                    ForEach(suggestions) { suggestion in
                        SuggestionCard(suggestion: suggestion)
                    }
                }
                // Süresi dolan geçici kurallar: kalıcı yapılabilir.
                if !model.expiredRules.isEmpty {
                    Text(settings.t(.expiredRulesTitle)).font(.headline).padding(.top, 8)
                    ForEach(model.expiredRules.reversed()) { rule in
                        HStack(spacing: 10) {
                            ProcessIcon(process: rule.process, size: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.processName(rule.process)).font(.callout.weight(.medium))
                                Text(model.ruleSummary(rule) + " · " + model.lifetimeTitle(rule.lifetime)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(settings.t(.ruleMakePermanent)) { model.restoreExpiredRule(rule.id) }
                            Button(settings.t(.signatureDismiss)) { model.dismissExpiredRule(rule.id) }
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            if suggestions.isEmpty, model.expiredRules.isEmpty {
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

/// Alan adına göre öneri kartı: o alan adına bağlanan süreçler ve hepsi için izin / ret.
struct DomainSuggestionCard: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let domain: String
    let suggestions: [Insights.Suggestion]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "globe").foregroundStyle(.secondary)
                Text(domain).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(settings.t(.suggestionsProcessCount, suggestions.count)).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                ForEach(suggestions.prefix(8)) { suggestion in
                    ProcessIcon(process: suggestion.process, size: 20).help(suggestion.process.displayName)
                }
            }
            HStack(spacing: 8) {
                Button(settings.t(.ruleAllow), systemImage: "checkmark.circle") { model.applyDomainSuggestion(domain, suggestions: suggestions, action: .allow) }
                Button(settings.t(.ruleDeny), systemImage: "xmark.circle.fill") { model.applyDomainSuggestion(domain, suggestions: suggestions, action: .deny) }
                    .tint(.red)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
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
