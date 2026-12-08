// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore
import UniformTypeIdentifiers

extension AppModel {
    // MARK: - Görünen kurallar

    /// Seçili kenar çubuğu bölümü ve arama metnine göre süzülmüş kurallar.
    var visibleRules: [Rule] {
        let now = Date()
        let scoped: [Rule]
        // Engel listesi girdileri (binlerce alan adı) kural kapsamlarında gösterilmez; kendi listelerinde ve Reklam
        // Engelleyici'de görünür.
        let own = ownRules
        switch selectedSection {
        case .allRules: scoped = own
        case .active: scoped = own.filter { $0.isActive(at: now, profileID: activeProfileID) }
        case .deny: scoped = own.filter { $0.action == .deny }
        case .recentChanges: scoped = own.filter { $0.createdAt > now.addingTimeInterval(-7 * 24 * 3600) }
        case .recentlyUsed: scoped = own.filter { ($0.lastUsedAt ?? .distantPast) > now.addingTimeInterval(-30 * 60) }
        case .temporary: scoped = own.filter { $0.lifetime.isTemporary }
        case .unapproved: scoped = own.filter { !$0.isApproved }
        case .unused: scoped = unusedRules
        case .redundant:
            let findings = redundancyFindings
            var ids = Set(findings.keys)
            // İstenirse kapsayan kurallar da listelenir (ne silineceği yanındakiyle görülsün).
            if redundancyIncludesCovering {
                for list in findings.values { for finding in list { if case .coveredBy(let cover) = finding { ids.insert(cover) } } }
            }
            scoped = rules.filter { ids.contains($0.id) }
        case .noIdentityCheck:
            scoped = own.filter { ($0.identityLevel == .path || $0.identityLevel == .folder) && !$0.process.isAnyProcess && !$0.process.isAnyAppleProcess }
        case .identityMismatch:
            let mismatched = identityMismatchIDs
            scoped = own.filter { mismatched.contains($0.id) }
        case .factory: scoped = rules.filter { $0.origin == .factory }
        case .profile(let id): scoped = rules.filter { $0.profileID == id }
        case .blocklist(let id): scoped = rules.filter { $0.groupID == id }
        case .folder(let id): scoped = rules.filter { $0.folderID == id }
        case .adBlocker: scoped = rules.filter { $0.origin == .blocklist }
        case .monitor, .suggestions, .overview, .networks: scoped = []
        }
        // Görünüm › Kapalı Kuralları Göster kapalıysa kapalı kurallar gizlenir.
        var scopedRules = settings.rulesShowDisabled ? scoped : scoped.filter(\.isEnabled)
        if let focus = focusProcess {
            scopedRules = scopedRules.filter { rule in
                guard rule.process.matches(focus) else { return false }
                return focusIncludesAnyProcess || !(rule.process.isAnyProcess || rule.process.isAnyAppleProcess)
            }
        }
        if focusProcess != nil || rulesSortByPrecedence { scopedRules = sortedByPrecedence(scopedRules) }
        if !ruleFilters.isEmpty { scopedRules = scopedRules.filter { rule in ruleFilters.allSatisfy { $0.matches(rule) } } }
        let query = SearchQuery(searchText)
        guard !query.isEmpty else { return scopedRules }
        return scopedRules.filter { query.matches(searchFields(for: $0)) }
    }

    /// Kural araması alanları: süreç (ad), sunucu (karşı uç), klasör (yol), paket kimliği, notlar.
    func searchFields(for rule: Rule) -> [String: [String]] {
        [
            "app": [processName(rule.process), rule.process.signingIdentifier ?? ""],
            "host": rule.remotes.compactMap(\.valueText) + [ruleSummary(rule)],
            "ip": rule.remotes.compactMap(\.valueText),
            "port": [rule.ports.text, rule.localPorts.text],
            "path": [rule.process.path],
            "bundle": [rule.process.bundleIdentifier ?? ""],
            "notes": [rule.notes],
            "via": [rule.via.map(processName) ?? "", rule.via?.path ?? ""],
            "user": [rule.user ?? ""],
        ]
    }

    func toggleRuleFilter(_ filter: RuleFilter) {
        if ruleFilters.contains(filter) {
            ruleFilters.remove(filter)
        } else {
            ruleFilters.insert(filter)
            if let other = filter.exclusiveWith { ruleFilters.remove(other) }
        }
    }

    /// Öncelik sırası: değerlendirmede yukarıdan ilk uyan kural karar verir (eşitlikte ret önce).
    func sortedByPrecedence(_ list: [Rule]) -> [Rule] {
        let engine = settings.ruleEngine
        return list.sorted { lhs, rhs in
            let (a, b) = (engine.specificity(of: lhs), engine.specificity(of: rhs))
            return a != b ? a > b : (lhs.action == .deny && rhs.action == .allow)
        }
    }

    /// Kurallar öncelik sırasıyla düz mü gösteriliyor (odak kipi ya da öncelik sıralaması)?
    var showsRulesInPrecedenceOrder: Bool { focusProcess != nil || rulesSortByPrecedence }

    func focus(on process: ProcessIdentity) {
        focusProcess = process
        selectedSection = .allRules
        searchText = ""
    }

    /// Sürece göre gruplanmış görünür kurallar (tablo bölümleri), süreç adına göre sıralı; "herhangi bir süreç" en üstte.
    var groupedRules: [(process: ProcessIdentity, rules: [Rule])] {
        var groups: [String: (ProcessIdentity, [Rule])] = [:]
        for rule in visibleRules {
            groups[rule.process.matchKey, default: (rule.process, [])].1.append(rule)
        }
        return groups.values.map { ($0.0, $0.1.sorted { $0.createdAt > $1.createdAt }) }.sorted { lhs, rhs in
            if lhs.0.isAnyProcess != rhs.0.isAnyProcess { return lhs.0.isAnyProcess }
            if lhs.0.isAnyAppleProcess != rhs.0.isAnyAppleProcess { return lhs.0.isAnyAppleProcess }
            return lhs.0.displayName.localizedCaseInsensitiveCompare(rhs.0.displayName) == .orderedAscending
        }
    }

    /// Kuralların ada göre dizini (kurallar değişince yeniden kurulur): büyük engel listelerinde hızlı değerlendirme.
    var ruleIndex: RuleIndex {
        if let cache = ruleIndexCache, cache.revision == rulesRevision { return cache.index }
        let index = RuleIndex(rules)
        ruleIndexCache = (rulesRevision, index)
        return index
    }

    var unapprovedCount: Int { ownRules.filter { !$0.isApproved }.count }

    /// Kullanıcının, fabrikanın ve kimlik denetiminin kuralları (engel listesi girdileri hariç).
    var ownRules: [Rule] { rules.filter { $0.origin != .blocklist } }

    /// Engel listelerinin girdi sayısı (açık listelerde açık girdiler).
    var activeBlocklistEntryCount: Int { rules.filter { $0.origin == .blocklist && $0.isEnabled }.count }

    var selectedRules: [Rule] { rules.filter { selectedRuleIDs.contains($0.id) } }

    func rule(_ id: UUID) -> Rule? { rules.first { $0.id == id } }

    // MARK: - Kural metni

    /// Süreç adı: "herhangi bir süreç" ve "herhangi bir macOS süreci" yerelleştirilir.
    func processName(_ identity: ProcessIdentity) -> String {
        if identity.isAnyProcess { return t(.processAny) }
        if identity.isAnyAppleProcess { return t(.processAnyApple) }
        return identity.displayName
    }

    /// "allow outgoing connections to domain apple.com, port 443 (TCP)" gibi tek satırlık özet.
    func ruleSummary(_ rule: Rule) -> String {
        var parts: [String] = []
        parts.append(t(rule.action.titleKey))
        switch rule.direction {
        case .outgoing: parts.append(t(.ruleOutgoing))
        case .incoming: parts.append(t(.ruleIncoming))
        case .any: parts.append(t(.ruleAnyDirection))
        }
        parts.append(remotesDescription(rule))
        var qualifiers: [String] = []
        if rule.ports != .any { qualifiers.append(t(.rulePort, rule.ports.text)) }
        if rule.localPorts != .any { qualifiers.append(t(.ruleLocalPort, rule.localPorts.text)) }
        if rule.ipProtocol != .any { qualifiers.append(rule.ipProtocol.shortName) }
        if let via = rule.via { qualifiers.append(t(.ruleVia, processName(via))) }
        if let user = rule.user { qualifiers.append(user == UserScope.systemToken ? t(.ownerSystem) : t(.ruleUser, user)) }
        if rule.identityLevel == .folder { qualifiers.append(t(.ruleFolderScope)) }
        if rule.includesChildren { qualifiers.append(t(.ruleIncludesChildren)) }
        if !qualifiers.isEmpty { parts.append("(" + qualifiers.joined(separator: ", ") + ")") }
        return parts.joined(separator: " ")
    }

    /// Kuralın bütün karşı uçları; aynı türdekiler tek önekle ("alan adı a.com, b.com").
    func remotesDescription(_ rule: Rule) -> String {
        let remotes = rule.remotes
        guard remotes.count > 1, let first = remotes.first else { return remotes.map(remoteDescription).joined(separator: ", ") }
        let values = remotes.compactMap(\.valueText).joined(separator: ", ")
        switch first {
        case .domain: if remotes.allSatisfy({ if case .domain = $0 { true } else { false } }) { return t(.remoteDomain, values) }
        case .host: if remotes.allSatisfy({ if case .host = $0 { true } else { false } }) { return t(.remoteHost, values) }
        case .address: if remotes.allSatisfy({ if case .address = $0 { true } else { false } }) { return t(.remoteAddress, values) }
        case .addressRange, .addressSpan:
            if remotes.allSatisfy({ if case .addressRange = $0 { true } else if case .addressSpan = $0 { true } else { false } }) { return t(.remoteAddressRange, values) }
        case .pattern: if remotes.allSatisfy({ if case .pattern = $0 { true } else { false } }) { return t(.remotePattern, values) }
        default: break
        }
        return remotes.map(remoteDescription).joined(separator: ", ")
    }

    func remoteDescription(_ remote: RemoteSpec) -> String {
        switch remote {
        case .any: t(.remoteAny)
        case .localNetwork: t(.remoteLocalNetwork)
        case .broadcastMulticast: t(.remoteBroadcastMulticast)
        case .broadcast: t(.remoteBroadcast)
        case .multicast: t(.remoteMulticast)
        case .bonjour: t(.remoteBonjour)
        case .domain(let value): t(.remoteDomain, value)
        case .host(let value): t(.remoteHost, value)
        case .address(let value): t(.remoteAddress, value)
        case .addressRange(let value), .addressSpan(let value): t(.remoteAddressRange, value)
        case .pattern(let value): t(.remotePattern, value)
        }
    }

    func lifetimeTitle(_ lifetime: RuleLifetime) -> String {
        switch lifetime {
        case .forever: t(.lifetimeForever)
        case .untilQuit: t(.lifetimeUntilQuit)
        case .untilRestart: t(.lifetimeUntilRestart)
        case .untilLogout: t(.lifetimeUntilLogout)
        case .oneMinute: t(.lifetimeOneMinute)
        case .fiveMinutes: t(.lifetimeFiveMinutes)
        case .tenMinutes: t(.lifetimeTenMinutes)
        case .fifteenMinutes: t(.lifetimeFifteenMinutes)
        case .thirtyMinutes: t(.lifetimeThirtyMinutes)
        case .oneHour: t(.lifetimeOneHour)
        case .twoHours: t(.lifetimeTwoHours)
        case .oneDay: t(.lifetimeOneDay)
        case .sevenDays: t(.lifetimeSevenDays)
        case .thirtyDays: t(.lifetimeThirtyDays)
        case .custom: t(.lifetimeCustom)
        }
    }

    func originTitle(_ origin: RuleOrigin) -> String {
        switch origin {
        case .user: t(.originUser)
        case .alert: t(.originAlert)
        case .monitor: t(.originMonitor)
        case .factory: t(.originFactory)
        case .blocklist: t(.originBlocklist)
        case .identityCheck: t(.originIdentityCheck)
        }
    }

    // MARK: - Düzenleme

    func beginNewRule(for process: ProcessIdentity? = nil) {
        guard requireEditing() else { return }
        var rule = Rule(process: process ?? .anyProcess, action: .allow)
        if case .profile(let id) = selectedSection { rule.profileID = id }
        if case .folder(let id) = selectedSection { rule.folderID = id }
        editingRule = rule
        isNewRule = true
    }

    /// Kayıttaki yardımcı süreç ("via") ve kullanıcı koşullarıyla yeni kural taslağı (düzenleyicide açılır).
    func beginHelperRule(from record: ConnectionRecord) {
        guard requireEditing() else { return }
        let base = RuleTemplate(remoteScope: .domain, portScope: .any, lifetime: .forever, profileID: nil)
            .rule(for: Insights.flow(for: record), action: .allow, origin: .monitor, approved: true)
        var rule = base
        rule.via = Rule(process: .anyProcess, action: .allow, via: record.via).via
        rule.user = record.user
        editingRule = rule
        isNewRule = true
        presentMainWindow()
    }

    func beginEditing(_ rule: Rule) {
        guard requireEditing() else { return }
        guard !rule.isLocked else {
            alert = AlertItem(title: t(.ruleLockedTitle), message: t(.ruleLockedMessage))
            return
        }
        editingRule = rule
        isNewRule = false
    }

    /// Düzenleyiciden gelen kuralı kaydeder; aynı imzalı başka bir kural varsa birleştirmeyi önerir.
    func commitEditing(_ rule: Rule) {
        var rule = rule
        if !isNewRule { rule.modifiedAt = PreciseDate.rounded(Date()) }
        // Süre yeni kuralda ya da süre değiştirildiğinde şimdiden sayılır (eski bir kural "1 saat" yapılınca hemen dolmasın).
        let previous = rules.first { $0.id == rule.id }
        // Özel sürenin bitiş anını düzenleyici yazar (`Rule.setCustomLifetime`); burada yeniden hesaplanmaz.
        if rule.lifetime != .custom {
            if !isNewRule, let previous, previous.lifetime == rule.lifetime {
                // Süre değişmedi: bitiş anı olduğu gibi kalır (oluşturma anından yeniden hesaplanmaz; süre sonradan
                // değiştirilmiş bir kural başka bir alanı düzenlenince hemen dolmasın).
                rule.expiresAt = previous.expiresAt ?? rule.lifetime.expiry(from: rule.createdAt)
            } else {
                let now = Date()
                rule.expiresAt = rule.lifetime.expiry(from: now)
                // Oturum süresi bu andan sayılır: Mac açılmadan önce oluşturulmuş kural bir sonraki açılışta silinmesin.
                if !isNewRule, rule.lifetime.isSession { rule.createdAt = PreciseDate.rounded(now) }
            }
        }
        if let duplicate = rules.first(where: { $0.id != rule.id && $0.signature == rule.signature }) {
            alert = AlertItem(
                title: t(.ruleDuplicateTitle), message: t(.ruleDuplicateMessage, processName(duplicate.process), ruleSummary(duplicate)),
                actionTitle: t(.ruleMerge),
                action: { [weak self] in
                    guard let self else { return }
                    rules.removeAll { $0.id == rule.id }
                    selectedRuleIDs = [duplicate.id]
                    documentChanged()
                }
            )
            editingRule = nil
            return
        }
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[index] = rule
            log.info(.rules, "Rule edited (\(rule.action.rawValue))")
        } else {
            rule.origin = .user
            rule.isApproved = true
            rules.append(rule)
            log.info(.rules, "Rule created manually (\(rule.action.rawValue))")
        }
        selectedRuleIDs = [rule.id]
        editingRule = nil
        // Düzenleyici, herkesi etkileyen kural için yönetici kimliğini kendisi ister.
        globalChangeAuthorized = true
        documentChanged()
    }

    func cancelEditing() {
        editingRule = nil
    }

    func setEnabled(_ enabled: Bool, for ids: Set<UUID>) {
        guard requireEditing() else { return }
        withGlobalRuleAuthorization(for: ids) { [self] in
            for index in rules.indices where ids.contains(rules[index].id) { rules[index].isEnabled = enabled }
            // Engel listesi girdileri: bütün listelerde aynı duruma gelir ve güncellemeden sonra da öyle kalır.
            let entryKeys = Set(rules.filter { ids.contains($0.id) && $0.origin == .blocklist }.compactMap(Blocklist.entryKey(of:)))
            setBlocklistEntries(entryKeys, enabled: enabled)
            documentChanged()
        }
    }

    func approve(_ ids: Set<UUID>) {
        var changed = false
        for index in rules.indices where ids.contains(rules[index].id) && !rules[index].isApproved {
            rules[index].isApproved = true
            changed = true
        }
        if changed { documentChanged() }
    }

    func approveAllVisible() {
        approve(Set(visibleRules.map(\.id)))
    }

    /// Ayar açıksa seçilen onaysız kural onaylanmış sayılır.
    func selectionChanged(_ ids: Set<UUID>) {
        selectedRuleIDs = ids
        if settings.approveOnSelection { approve(ids) }
    }

    func requestDelete(_ ids: Set<UUID>) {
        guard requireEditing() else { return }
        let deletable = rules.filter { ids.contains($0.id) && !$0.isLocked }
        guard !deletable.isEmpty else {
            alert = AlertItem(title: t(.ruleLockedTitle), message: t(.ruleLockedMessage))
            return
        }
        alert = AlertItem(
            title: t(.deleteRulesTitle, deletable.count), message: t(.deleteRulesMessage), actionTitle: t(.buttonDelete),
            action: { [weak self] in self?.delete(Set(deletable.map(\.id))) }, isDestructive: true
        )
    }

    func delete(_ ids: Set<UUID>) {
        withGlobalRuleAuthorization(for: ids) { [self] in
            rules.removeAll { ids.contains($0.id) && !$0.isLocked }
            selectedRuleIDs.subtract(ids)
            log.info(.rules, "Deleted \(ids.count) rule(s)")
            documentChanged()
        }
    }

    /// Fabrika kuralları yalnızca kapatılabilir: süre, öncelik, karar ve profil değişiklikleri onlara uygulanmaz.
    func makePermanent(_ ids: Set<UUID>) {
        guard requireEditing() else { return }
        withGlobalRuleAuthorization(for: ids) { [self] in
            for index in rules.indices where ids.contains(rules[index].id) && !rules[index].isLocked {
                rules[index].lifetime = .forever
                rules[index].expiresAt = nil
            }
            documentChanged()
        }
    }

    func setPriority(_ priority: Bool, for ids: Set<UUID>) {
        guard requireEditing() else { return }
        withGlobalRuleAuthorization(for: ids) { [self] in
            for index in rules.indices where ids.contains(rules[index].id) && !rules[index].isLocked { rules[index].isPriority = priority }
            documentChanged()
        }
    }

    func setAction(_ action: RuleAction, for ids: Set<UUID>) {
        guard requireEditing() else { return }
        withGlobalRuleAuthorization(for: ids) { [self] in
            for index in rules.indices where ids.contains(rules[index].id) && !rules[index].isLocked { rules[index].action = action }
            documentChanged()
        }
    }

    func setProfile(_ profileID: UUID?, for ids: Set<UUID>) {
        guard requireEditing() else { return }
        withGlobalRuleAuthorization(for: ids) { [self] in
            for index in rules.indices where ids.contains(rules[index].id) && !rules[index].isLocked { rules[index].profileID = profileID }
            documentChanged()
        }
    }

    // MARK: - Herkesi etkileyen kurallar

    /// "Herkesi etkileyen kurallar için yönetici iste" ayarı açık ve oturumdaki kullanıcı yönetici değil: herkes için
    /// (ya da sistem hesapları için) geçerli bir kuralı oluşturmak ya da değiştirmek yönetici kimliği ister.
    var requiresAdministratorForGlobalRules: Bool {
        settings.securityAdminForGlobalRules && !currentUserIsAdministrator()
    }

    /// Kapının bildiği kurallar yenilenir (engel listesi girdileri hariç: onlar hiç daraltılmaz).
    func rememberKnownRules() {
        knownRuleIDs = Set(rules.lazy.filter { $0.origin != .blocklist }.map(\.id))
    }

    /// Kullanıcının (düzenleyici dışında) oluşturduğu, herkesi etkileyen kural mı?
    static func isNarrowable(_ rule: Rule) -> Bool {
        rule.user == nil && (rule.origin == .user || rule.origin == .alert || rule.origin == .monitor)
    }

    /// Kural oluşturan her yolun geçtiği tek kapı (`documentChanged`): yönetici kimliği gerekiyorsa ve verilmediyse,
    /// son değişiklikten beri eklenen "herkes" kuralları oturumdaki kullanıcıya daraltılır (uyarı, izleyici, öneri,
    /// sürükle-bırak ve gelen bağlantı kuralları dahil). Düzenleyici ve aşağıdaki yetkili değişiklikler kimliği kendisi
    /// ister ve `globalChangeAuthorized` ile geçer.
    func enforceGlobalRuleGate() {
        defer {
            globalChangeAuthorized = false
            rememberKnownRules()
        }
        guard !globalChangeAuthorized, requiresAdministratorForGlobalRules else { return }
        let fresh = rules.indices.filter { Self.isNarrowable(rules[$0]) && !knownRuleIDs.contains(rules[$0].id) }
        guard !fresh.isEmpty else { return }
        var signatures = Set(rules.lazy.filter { $0.origin != .blocklist }.map(\.signature))
        var duplicates: Set<UUID> = []
        for index in fresh {
            var rule = rules[index]
            rule.user = currentUserName
            // Aynı kural bu kullanıcı için zaten varsa yenisi eklenmez.
            if signatures.insert(rule.signature).inserted { rules[index] = rule } else { duplicates.insert(rule.id) }
        }
        if !duplicates.isEmpty { rules.removeAll { duplicates.contains($0.id) } }
        showToast(t(.ownerNarrowedToast), systemImage: "person.crop.circle.badge.exclamationmark")
        log.info(.rules, "Limited \(fresh.count) new rule(s) to the current user; rules for everyone need an administrator")
    }

    /// Var olan kuralları değiştiren işlemler: herkesi etkileyen bir kurala dokunuluyorsa ve yönetici kimliği
    /// gerekiyorsa önce kimlik istenir (düzenleyicideki denetimin aynısı); verilmezse değişiklik yapılmaz. Gerekmiyorsa
    /// değişiklik hemen (eşzamanlı) uygulanır.
    func withGlobalRuleAuthorization(for ids: Set<UUID>, _ change: @escaping () -> Void) {
        withGlobalRuleAuthorization(affecting: rules.filter { ids.contains($0.id) }, change)
    }

    func withGlobalRuleAuthorization(affecting affected: [Rule], _ change: @escaping () -> Void) {
        guard requiresAdministratorForGlobalRules, affected.contains(where: { UserScope.isGlobal($0.user) }) else {
            change()
            return
        }
        Task { [weak self] in
            guard let self, await authenticateAdministrator(t(.ownerGlobalReason)) else { return }
            globalChangeAuthorized = true
            change()
            globalChangeAuthorized = false
        }
    }

    /// Kuralın bağlantılarını izleyicide gösterir: süreç seçilir, karşı uç aramaya yazılır.
    func showRuleInMonitor(_ rule: Rule) {
        resetMonitorFilters()
        if let value = rule.remote.valueText {
            monitorSearchText = (rule.remote == .domain(value) || rule.remote == .host(value) ? "host:" : "ip:") + value
        } else {
            monitorSearchText = ""
        }
        if !rule.process.isAnyProcess, !rule.process.isAnyAppleProcess { selectProcess(rule.process) }
        openWindow(WindowID.monitor)
    }

    func updateNotes(_ notes: String, for id: UUID) {
        guard let index = rules.firstIndex(where: { $0.id == id }), rules[index].notes != notes else { return }
        // Not da kuralın korunan parçasıdır: kilitliyken değişirse açılışta "dışarıdan değiştirildi" diye geri alınırdı.
        guard requireEditing() else { return }
        rules[index].notes = notes
        rules[index].modifiedAt = PreciseDate.rounded(Date())
        documentChanged()
    }

    /// Bir uygulama paketi ya da ikili dosya için hızlı kural (Finder servisi, sürükle-bırak).
    func createRule(forApplicationAt url: URL, action: RuleAction) {
        guard requireEditing() else { return }
        let executable = Bundle(url: url)?.executableURL?.path ?? url.path
        let identity = CodeSignature.identity(from: CodeSignature.info(path: executable), fallbackPath: executable)
        let rule = Rule(process: identity, action: action, direction: .outgoing, remote: .any, origin: .user)
        if rules.contains(where: { $0.signature == rule.signature }) {
            showToast(t(.toastRuleExists), systemImage: "info.circle")
            return
        }
        rules.append(rule)
        selectedSection = .allRules
        selectedRuleIDs = [rule.id]
        documentChanged()
        showToast(t(.toastRuleCreated, identity.displayName))
    }

    /// Düzenleyicideki "Uygulama Seç…" paneli.
    func chooseApplication() -> ProcessIdentity? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.applicationBundle, .unixExecutable, .executable]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let executable = Bundle(url: url)?.executableURL?.path ?? url.path
        return CodeSignature.identity(from: CodeSignature.info(path: executable), fallbackPath: executable)
    }

    /// Klasör kuralı için klasör seçtirir: kural, klasörün içindeki her programa (imzası denetlenmeden) uyar.
    func chooseFolder() -> ProcessIdentity? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        switch Self.folderRulePath(for: url.path) {
        case .success(let path):
            return ProcessIdentity(path: path, displayName: URL(fileURLWithPath: path).lastPathComponent)
        case .failure(.tooBroad(let path)):
            // Düzenleyici sayfası açıkken pencereye bağlı uyarı görünmez: uygulama kipinde gösterilir.
            let notice = NSAlert()
            notice.alertStyle = .warning
            notice.messageText = t(.editorFolderTooBroadTitle)
            notice.informativeText = t(.editorFolderTooBroadMessage, path)
            notice.addButton(withTitle: t(.buttonOK))
            notice.runModal()
            return nil
        case .failure(.unresolved):
            return nil
        }
    }

    enum FolderRuleProblem: Error, Equatable {
        /// Klasör bir kural için fazla geniş (kök, üst düzey sistem klasörleri, kullanıcı klasörünün kendisi).
        case tooBroad(String)
        /// Yol çözülemedi (klasör yok).
        case unresolved
    }

    /// Klasör kuralının saklanacak yolu. Çekirdeğin süreçler için bildirdiği biçime getirilir (`realpath`: simgesel
    /// bağlar çözülür ve `/private` öneki korunur; `/tmp/x` → `/private/tmp/x`), yoksa kural hiçbir sürece uymazdı.
    /// Fazla geniş klasörler reddedilir: klasör kuralı içindeki her programa imzası denetlenmeden uyar.
    static func folderRulePath(for path: String, home: String = NSHomeDirectory()) -> Result<String, FolderRuleProblem> {
        guard let resolved = canonicalPath(path), resolved.hasPrefix("/") else { return .failure(.unresolved) }
        let components = resolved.split(separator: "/")
        let homePath = canonicalPath(home) ?? home
        // Kök, tek bileşenli üst düzey klasörler ("/Applications", "/Users", "/private" …) ve kullanıcı klasörleri.
        if components.count <= 1 || resolved == homePath { return .failure(.tooBroad(resolved)) }
        if components.count == 2, components[0] == "Users" { return .failure(.tooBroad(resolved)) }
        if broadFolders.contains(resolved) || broadHomeFolders.contains(where: { resolved == homePath + $0 }) { return .failure(.tooBroad(resolved)) }
        return .success(resolved)
    }

    /// Üst düzey olmasa da bir kural için fazla geniş sistem klasörleri.
    static let broadFolders: Set<String> = [
        "/private/var", "/private/tmp", "/private/etc", "/private/var/folders",
        "/usr/bin", "/usr/sbin", "/usr/libexec", "/usr/local",
        "/System/Applications", "/System/Library", "/System/Volumes", "/System/Volumes/Data",
    ]

    /// Kullanıcı klasörünün içinde fazla geniş olanlar.
    static let broadHomeFolders = ["/Applications", "/Library"]

    /// `realpath` ile çözülmüş yol; dosya yoksa nil. Veri bölümü üzerinden seçilen yol (`/System/Volumes/Data/Users/…`)
    /// kök bölümdeki adına çevrilir: ikisi aynı klasördür ve süreçler o adla bildirilir.
    static func canonicalPath(_ path: String) -> String? {
        guard let pointer = realpath(path, nil) else { return nil }
        defer { free(pointer) }
        let resolved = String(cString: pointer)
        let dataVolume = "/System/Volumes/Data"
        if resolved.hasPrefix(dataVolume + "/") {
            let short = String(resolved.dropFirst(dataVolume.count))
            if let pointer = realpath(short, nil) {
                defer { free(pointer) }
                if String(cString: pointer) == short, isSameFile(short, resolved) { return short }
            }
        }
        return resolved
    }

    private static func isSameFile(_ first: String, _ second: String) -> Bool {
        var a = stat(), b = stat()
        guard stat(first, &a) == 0, stat(second, &b) == 0 else { return false }
        return a.st_dev == b.st_dev && a.st_ino == b.st_ino
    }

    /// Eski sürümlerin `/private` öneki olmadan sakladığı klasör kuralları (`/tmp/x`) çekirdeğin bildirdiği biçime
    /// getirilir; klasör artık yoksa yol olduğu gibi kalır. Değişen kural sayısını döndürür.
    @discardableResult
    func canonicaliseFolderRulePaths() -> Int {
        var changed = 0
        for index in rules.indices where rules[index].identityLevel == .folder {
            let path = rules[index].process.path
            guard path.hasPrefix("/"), let resolved = Self.canonicalPath(path), resolved != path else { continue }
            rules[index].process.path = resolved
            changed += 1
        }
        return changed
    }

    // MARK: - İçe ve dışa aktarma

    func exportRules(_ selection: [Rule]? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(exportedAs: RuleDocument.contentType)]
        panel.nameFieldStringValue = t(.exportDefaultName) + "." + RuleDocument.fileExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let exported = exportableRules(selection)
        do {
            try RuleDocument(rules: exported, profiles: profiles).encoded().write(to: url, options: .atomic)
            showToast(t(.toastExported, exported.count))
            log.info(.rules, "Exported \(exported.count) rules")
        } catch {
            showError(t(.errorExportFailed), detail: error.localizedDescription)
        }
    }

    /// "Kuralları Dışa Aktar"a giren kurallar. Fabrika kuralları her kurulumda vardır; engel listesi girdileri ve kimlik
    /// denetimi retleri ise bu Mac'in aboneliklerine ve gözlemlerine aittir (başka yerde içe aktarılınca hiçbir listede
    /// görünmeyen kurallar olurlardı). Tam kopya için yedek (`exportBackup`) kullanılır.
    func exportableRules(_ selection: [Rule]? = nil) -> [Rule] {
        (selection ?? rules).filter { $0.origin != .factory && $0.origin != .blocklist && $0.origin != .identityCheck }
    }

    func exportBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(exportedAs: RuleDocument.backupContentType)]
        panel.nameFieldStringValue = t(.backupDefaultName) + "." + RuleDocument.backupExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try document.encoded().write(to: url, options: .atomic)
            showToast(t(.toastBackupSaved))
        } catch {
            showError(t(.errorExportFailed), detail: error.localizedDescription)
        }
    }

    func presentImportPanel() {
        guard requireEditing() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(exportedAs: RuleDocument.contentType), UTType(exportedAs: RuleDocument.backupContentType), .json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importDocument(at: url)
    }

    /// Dosyayı okur; yedekse tümünü geri yüklemeyi sorar, kural dosyasıysa birleştirir.
    func importDocument(at url: URL) {
        guard requireEditing() else { return }
        do {
            let data = try Data(contentsOf: url)
            // Başka güvenlik duvarlarının JSON kural grubu: süreç yollarının imzası bu Mac'te okunur.
            if let group = RuleGroupFile.parse(data, identify: { path in
                CodeSignature.identity(from: CodeSignature.info(path: path), fallbackPath: path)
            }) {
                // Birleştirme yolu sorulur (mevcutları koru / içe aktarılanı yeğle / değiştir).
                pendingImport = PendingImport(rules: group.rules, profiles: [], skipped: group.skipped, targetFolderID: selectedFolderID)
                return
            }
            let imported = try RuleDocument.decode(data)
            if url.pathExtension.lowercased() == RuleDocument.backupExtension {
                // Okunamayan kurallar atlanır; kullanıcı kaç kuralın dışarıda kalacağını geri yüklemeden önce görür.
                let skipped = imported.skippedRules > 0 ? "\n\n" + t(.importSkippedUnreadable, imported.skippedRules) : ""
                alert = AlertItem(
                    title: t(.restoreBackupTitle), message: t(.restoreBackupMessage, imported.rules.count, imported.profiles.count) + skipped,
                    actionTitle: t(.restoreBackupAction), action: { [weak self] in self?.restore(imported) }, isDestructive: true
                )
            } else {
                pendingImport = PendingImport(
                    rules: imported.rules, profiles: imported.profiles, folders: imported.folders, skipped: imported.skippedRules, targetFolderID: selectedFolderID
                )
            }
        } catch {
            showError(t(.errorImportFailed), detail: error.localizedDescription)
        }
    }

    /// Süreyi okunur biçimde verir ("5 dk", "6 sa", "7 gün"), arayüz diline göre.
    func durationTitle(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = [.minute, .hour, .day]
        var calendar = Calendar.current
        calendar.locale = settings.locale
        formatter.calendar = calendar
        return formatter.string(from: seconds) ?? String(Int(seconds))
    }

    /// Çoklu düzenleme: fabrika kuralları dışındaki seçili kurallara değişiklikler uygulanır.
    func applyBulkChange(_ change: BulkRuleChange, to ids: Set<UUID>) {
        guard requireEditing(), !change.isEmpty else { return }
        withGlobalRuleAuthorization(affecting: rules.filter { ids.contains($0.id) && !$0.isLocked }) { [self] in
            var count = 0
            for index in rules.indices where ids.contains(rules[index].id) && !rules[index].isLocked {
                change.apply(to: &rules[index])
                count += 1
            }
            guard count > 0 else { return }
            documentChanged()
            showToast(t(.bulkApplied, count))
            log.info(.rules, "Edited \(count) rules together")
        }
    }

    /// Seçilen birleştirme yoluyla içe aktarır; değiştirmeden önce yedek alınır. İçe aktarılan kurallar herkesi
    /// etkiliyorsa (ya da "değiştir" seçildiyse) ve ayar gerektiriyorsa önce yönetici kimliği istenir.
    func applyImport(_ strategy: RuleOperations.MergeStrategy) {
        guard let pending = pendingImport else { return }
        pendingImport = nil
        withGlobalRuleAuthorization(affecting: pending.rules + (strategy == .keepExisting ? [] : rules.filter { !$0.isLocked })) { [self] in
            mergeImport(pending, strategy: strategy)
        }
    }

    private func mergeImport(_ pending: PendingImport, strategy: RuleOperations.MergeStrategy) {
        if strategy == .replace { _ = try? backupStore.write(document, prefix: "before-import") }
        var merged = rules
        var incoming = pending.rules
        if let target = pending.targetFolderID, folders.contains(where: { $0.id == target }) {
            for index in incoming.indices where incoming[index].origin != .factory { incoming[index].folderID = target }
        }
        let report = RuleOperations.merge(incoming, into: &merged, approved: !settings.markNewRulesUnapproved, strategy: strategy)
        rules = merged
        for profile in pending.profiles where !profiles.contains(where: { $0.id == profile.id }) { profiles.append(profile) }
        for folder in pending.folders where !folders.contains(where: { $0.id == folder.id }) { folders.append(folder) }
        documentChanged()
        showToast(t(.toastImportReport, report.added, report.replaced, report.removed) + (pending.skipped > 0 ? " · " + t(.toastImportSkippedOnly, pending.skipped) : ""))
        log.info(.rules, "Imported rules (\(strategy.rawValue)): \(report.added) added, \(report.replaced) replaced, \(report.removed) removed, \(pending.skipped) not converted")
    }

    /// Otomatik yedeklerin klasörü (kural belgesinin yanında).
    var backupStore: BackupStore { BackupStore(directory: store.fileURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)) }

    /// Günde bir yedek (açılışta ve günlük olarak denetlenir).
    func backupIfDue() {
        // Okunamayan dosya yerine fabrika kurallarıyla açıldıysa günlük yedek yazılmaz: yeni yedek en eskiyi budar ve
        // kullanıcının geri yükleyebileceği iyi yedeklerden biri gider.
        guard !holdsUnreadableDocument else { return }
        do {
            if let url = try backupStore.backupIfDue(document) { log.info(.rules, "Daily backup written", detail: url.lastPathComponent) }
        } catch {
            log.warning(.rules, "Daily backup failed", detail: error.localizedDescription)
        }
    }

    func revealBackups() {
        try? FileManager.default.createDirectory(at: backupStore.directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(backupStore.directory)
    }

    /// Yedekten geri yükleme herkesin kurallarını değiştirir: ayar gerektiriyorsa önce yönetici kimliği istenir.
    func restore(_ imported: RuleDocument) {
        withGlobalRuleAuthorization(affecting: imported.rules + rules.filter { !$0.isLocked }) { [self] in
            applyRestore(imported)
        }
    }

    private func applyRestore(_ imported: RuleDocument) {
        // Geri yüklemeden önce şimdiki durum yedeklenir: geri yükleme geri alınabilir. Okunamayan dosya yerine açılan
        // fabrika kümesi yedeklenmez (yeni yedek en eski iyi yedeği budardı).
        if !holdsUnreadableDocument {
            do {
                let url = try backupStore.write(document, prefix: "before-restore")
                log.info(.rules, "Backup written before restore", detail: url.lastPathComponent)
            } catch {
                log.warning(.rules, "Backup before restore failed", detail: error.localizedDescription)
            }
        }
        // Kullanıcı yedekten geri yükledi: okunamayan dosyanın yerine artık bu belge geçerlidir.
        releaseUnreadableDocumentHold()
        rules = imported.rules
        profiles = imported.profiles
        blocklists = imported.blocklists
        folders = imported.folders
        activeProfileID = imported.activeProfileID
        profileSwitching = imported.profileSwitching
        FactoryRules.ensure(in: &rules)
        documentChanged()
        showToast(t(.toastBackupRestored))
        log.info(.rules, "Restored a backup with \(rules.count) rules")
    }

    func requestFactoryReset() {
        guard requireEditing() else { return }
        alert = AlertItem(
            title: t(.factoryResetTitle), message: t(.factoryResetMessage), actionTitle: t(.factoryResetAction),
            action: { [weak self] in
                guard let self else { return }
                withGlobalRuleAuthorization(affecting: rules.filter { !$0.isLocked }) { [self] in
                    releaseUnreadableDocumentHold()
                    rules = FactoryRules.all
                    blocklists.removeAll()
                    profiles.removeAll()
                    activeProfileID = nil
                    documentChanged()
                    log.warning(.rules, "Rules reset to factory defaults")
                }
            }, isDestructive: true
        )
    }

    // MARK: - Süreli kurallar

    /// Dakikada bir süresi dolan kurallar temizlenir; oturum kapanırken oturum kuralları da gider.
    func schedulePruning() {
        if sessionEndObserver == nil {
            sessionEndObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.endSession() }
            }
        }
        pruneTask?.cancel()
        pruneTask = Task { [weak self] in
            var minutes = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.pruneExpiredRules()
                minutes += 1
                if minutes % 60 == 0 { self?.backupIfDue() }
            }
        }
    }

    /// Oturum kapanıyor ya da Mac kapanıyor/yeniden başlıyor: oturum kuralları silinir, uzantıya ve belgeye hemen yazılır.
    func endSession() {
        let previous = rules
        let before = rules.count
        rules = RuleOperations.pruneAtLogout(rules)
        retireTemporaryRules(previous)
        guard rules.count != before else { return }
        log.info(.rules, "Session ends; removed \(before - rules.count) session rule(s)")
        pushConfiguration()
        saveNow()
    }

    func pruneExpiredRules() {
        let previous = rules
        defer { retireTemporaryRules(previous) }
        let before = rules.count
        // "Süreç kapanınca" kuralları: süzgeç kipinde de çalışan süreçlerin yollarına bakılır.
        let hasQuitRules = rules.contains { $0.lifetime == .untilQuit }
        rules = RuleOperations.pruneExpired(rules, runningPaths: hasQuitRules ? SystemClock.runningExecutablePaths() : nil)
        if rules.count != before {
            log.info(.rules, "Pruned \(before - rules.count) expired rule(s)")
            documentChanged()
        }
    }

    /// Uyarıdan gelen karar: kural oluşturulur (süre "yalnızca bu kez" değilse) ve uzantıya iletilir.
    /// `presentNext`: yanıttan sonra sıradaki uyarı gösterilsin mi ("Tümünü İptal Et" toplu yanıtlarken göstermez).
    func decide(_ flow: FlowDescriptor, action: RuleAction, template: RuleTemplate?, once: Bool, presentNext: Bool = true, note: String = "") {
        var created: Rule?
        if !once, var template, Self.canCreateRule(for: flow.process) {
            // Düzenleme kilitliyken uyarılar yalnızca oturum kuralı oluşturabilir (program kapanana dek): süreli
            // kurallar (ör. 30 gün) da korunan kısımdandır ve kilitliyken eklenemez.
            if !canEdit, !template.lifetime.isSession { template.lifetime = .untilQuit }
            var rule = template.rule(for: flow, action: action, origin: .alert, approved: !settings.markNewRulesUnapproved)
            rule.notes = note.trimmingCharacters(in: .whitespacesAndNewlines)
            // Herkesi etkileyen kural yönetici kimliği gerektiriyorsa uyarıdan gelen kural bu kullanıcıya daralır; akış
            // başka bir kullanıcınınsa (ya da sahibi bilinmiyorsa) kural oluşturulmaz, yanıt yalnızca bu kez geçerlidir.
            var allowed = true
            if requiresAdministratorForGlobalRules {
                if flow.user == currentUserName { rule.user = currentUserName } else { allowed = false }
            }
            if allowed, rules.contains(where: { $0.signature == rule.signature }) == false {
                rule.lastUsedAt = Date()
                rule.useCount = 1
                rules.append(rule)
                created = rule
                documentChanged()
            }
        }
        pendingFlows.removeAll { $0.id == flow.id }
        xpc?.resolve(FlowDecision(flowID: flow.id, action: action, rule: created))
        connections.update(id: flow.id) { record in
            record.outcome = action == .allow ? .allowed : .denied
            record.ruleID = created?.id
            record.decidedByRule = created != nil
        }
        if action == .deny { recentlyBlockedAt = Date() }
        log.info(.filter, "Alert answered: \(action.rawValue)\(created == nil ? "" : " with a new rule")", detail: flow.process.path + " → " + flow.remoteDisplay)
        alertWindows.dismiss(flow.id)
        guard presentNext else { return }
        showNextAlertIfNeeded()
        // Uyarıda yanıtlanmamış imza değişikliği kaldıysa artık ayrı panelde sorulur.
        showNextSignatureAlertIfNeeded()
    }

    /// Süreç kimliği okunamadıysa (yol ve tanımlayıcılar boş) ondan kural türetilemez: böyle bir kural "herhangi bir
    /// süreç" (ya da "herhangi bir macOS süreci") kuralı olur ve her programa uyardı. Yanıt yalnızca o bağlantıya uygulanır.
    static func canCreateRule(for process: ProcessIdentity) -> Bool {
        !process.isAnyProcess && !process.isAnyAppleProcess
    }
}
