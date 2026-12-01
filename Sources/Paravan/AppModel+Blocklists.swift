// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    /// Liste kataloğu: kategori, açıklama, yaklaşık girdi sayısı ve yayımcının lisansı (2026-11 itibarıyla adresleri
    /// denetlendi). Liste içerikleri yayımcının sunucusundan, kullanıcı ekleyince indirilir.
    struct CatalogEntry: Identifiable {
        var id: URL { blocklist.url }
        let blocklist: Blocklist
        let category: BlocklistCategory
        let description: LKey
        let approximateEntries: Int
        let license: String
        var isLarge: Bool { approximateEntries > 100_000 }
    }

    enum BlocklistCategory: CaseIterable {
        case ads, security, addresses

        var titleKey: LKey {
            switch self {
            case .ads: .catalogAds
            case .security: .catalogSecurity
            case .addresses: .catalogAddresses
            }
        }
    }

    static let catalog: [CatalogEntry] = [
        CatalogEntry(blocklist: Blocklist(name: "Peter Lowe's Ad and Tracking Servers", url: URL(string: "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=hosts&showintro=0&mimetype=plaintext")!, format: .hosts, isBuiltin: true),
                     category: .ads, description: .catalogPeterLowe, approximateEntries: 3_500, license: "McRae GPL"),
        CatalogEntry(blocklist: Blocklist(name: "OISD Small", url: URL(string: "https://small.oisd.nl/domainswild2")!, format: .domains, isBuiltin: true),
                     category: .ads, description: .catalogOISD, approximateEntries: 60_000, license: "CC BY-NC-SA 4.0"),
        CatalogEntry(blocklist: Blocklist(name: "HaGeZi Light", url: URL(string: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/light-onlydomains.txt")!, format: .domains, isBuiltin: true),
                     category: .ads, description: .catalogHaGeZiLight, approximateEntries: 88_000, license: "GPL-3.0"),
        CatalogEntry(blocklist: Blocklist(name: "StevenBlack Unified Hosts", url: URL(string: "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts")!, format: .hosts, isBuiltin: true),
                     category: .ads, description: .catalogStevenBlack, approximateEntries: 78_000, license: "MIT"),
        CatalogEntry(blocklist: Blocklist(name: "AdGuard DNS Filter", url: URL(string: "https://adguardteam.github.io/AdGuardSDNSFilter/Filters/filter.txt")!, format: .adblock, isBuiltin: true),
                     category: .ads, description: .catalogAdGuard, approximateEntries: 188_000, license: "GPL-3.0"),
        CatalogEntry(blocklist: Blocklist(name: "Phishing Army", url: URL(string: "https://phishing.army/download/phishing_army_blocklist.txt")!, format: .domains, isBuiltin: true),
                     category: .security, description: .catalogPhishingArmy, approximateEntries: 144_000, license: "CC BY-NC 4.0"),
        CatalogEntry(blocklist: Blocklist(name: "HaGeZi Threat Intelligence (mini)", url: URL(string: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/tif.mini-onlydomains.txt")!, format: .domains, isBuiltin: true),
                     category: .security, description: .catalogHaGeZiTIF, approximateEntries: 187_000, license: "GPL-3.0"),
        CatalogEntry(blocklist: Blocklist(name: "FireHOL Level 1", url: URL(string: "https://iplists.firehol.org/files/firehol_level1.netset")!, format: .domains, isBuiltin: true),
                     category: .addresses, description: .catalogFireHOL, approximateEntries: 4_700, license: "FireHOL (sources vary)"),
    ]

    /// Yerleşik öneriler (katalogdaki listeler).
    static var suggestedBlocklists: [Blocklist] { catalog.map(\.blocklist) }

    func addBlocklist(_ blocklist: Blocklist) {
        guard requireEditing() else { return }
        guard Blocklist.isAcceptableSource(blocklist.url) else {
            showError(t(.errorBlocklistHTTPS))
            return
        }
        guard !blocklists.contains(where: { $0.url == blocklist.url }) else {
            showToast(t(.toastBlocklistExists), systemImage: "info.circle")
            return
        }
        var fresh = blocklist
        fresh.id = UUID()
        blocklists.append(fresh)
        documentChanged()
        Task { await updateBlocklist(fresh.id) }
    }

    /// Yapılandırma profilindeki kural gruplarını listeye uydurur (açılışta).
    func applyManagedConfiguration(_ configuration: ManagedConfiguration) {
        managed = configuration
        guard !configuration.isEmpty else { return }
        var lists = blocklists
        let result = configuration.reconcile(&lists)
        if result.added > 0 || !result.removed.isEmpty || lists != blocklists {
            blocklists = lists
            rules.removeAll { $0.groupID.map(result.removed.contains) == true }
            documentChanged()
        }
        log.info(.rules, "Managed configuration: \(configuration.forcedKeys.count) forced setting(s), \(configuration.ruleGroupURLs.count) rule group(s)")
    }

    func removeBlocklist(_ id: UUID) {
        guard requireEditing() else { return }
        guard blocklists.first(where: { $0.id == id })?.isManaged != true else {
            showToast(t(.managedSettingToast), systemImage: "building.2")
            return
        }
        blocklists.removeAll { $0.id == id }
        rules.removeAll { $0.groupID == id }
        if case .blocklist(let selected) = selectedSection, selected == id { selectedSection = .allRules }
        documentChanged()
        log.info(.rules, "Blocklist removed")
    }

    func setBlocklistEnabled(_ enabled: Bool, _ id: UUID) {
        guard requireEditing(), let index = blocklists.firstIndex(where: { $0.id == id }) else { return }
        guard !blocklists[index].isManaged else {
            showToast(t(.managedSettingToast), systemImage: "building.2")
            return
        }
        blocklists[index].isEnabled = enabled
        // Kullanıcının kapattığı girdiler liste açılınca da kapalı kalır; işaretleme listeleri hiç engellemez.
        let disabled = Set(blocklists[index].disabledEntries), blocks = blocklists[index].blocks
        for ruleIndex in rules.indices where rules[ruleIndex].groupID == id {
            rules[ruleIndex].isEnabled = blocks && !disabled.contains(Blocklist.entryKey(of: rules[ruleIndex]) ?? "")
        }
        documentChanged()
    }

    /// Engel listesi girdisi açıldı ya da kapatıldı (yanlış alarm): girdi, onu içeren bütün listelerde aynı duruma
    /// gelir ve listelerin kapatılanlar listesine yazılır; güncellemeler bunu bozmaz.
    func setBlocklistEntries(_ keys: Set<String>, enabled: Bool) {
        guard !keys.isEmpty else { return }
        for index in blocklists.indices {
            var disabled = Set(blocklists[index].disabledEntries)
            let owned = Set(rules.filter { $0.groupID == blocklists[index].id }.compactMap(Blocklist.entryKey(of:))).intersection(keys)
            guard !owned.isEmpty else { continue }
            if enabled { disabled.subtract(owned) } else { disabled.formUnion(owned) }
            blocklists[index].disabledEntries = disabled.sorted()
            let listEnabled = blocklists[index].blocks
            for ruleIndex in rules.indices where rules[ruleIndex].groupID == blocklists[index].id {
                guard let key = Blocklist.entryKey(of: rules[ruleIndex]), owned.contains(key) else { continue }
                rules[ruleIndex].isEnabled = enabled && listEnabled
            }
        }
    }

    func setBlocklistInterval(_ interval: Blocklist.UpdateInterval, _ id: UUID) {
        guard requireEditing(), let index = blocklists.firstIndex(where: { $0.id == id }) else { return }
        blocklists[index].updateInterval = interval
        documentChanged()
    }

    /// Listeyi indirir, ayrıştırır ve kurallarını yeniler.
    func updateBlocklist(_ id: UUID, session: URLSession = .shared) async {
        guard let blocklist = blocklists.first(where: { $0.id == id }), !blocklistUpdating.contains(id) else { return }
        blocklistUpdating.insert(id)
        defer { blocklistUpdating.remove(id) }
        do {
            var request = URLRequest(url: blocklist.url, timeoutInterval: 60)
            request.setValue("text/plain, application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
            guard data.count < 64 << 20 else { throw URLError(.dataLengthExceedsMaximum) }
            let result = BlocklistParser.parse(String(decoding: data, as: UTF8.self), format: blocklist.format)
            let approved = !settings.markBlocklistEntriesUnapproved
            // Önceki sürümlerde liste açıkken tek tek kapatılmış girdiler de kapatılanlar listesine geçer.
            if let index = blocklists.firstIndex(where: { $0.id == id }), blocklists[index].isEnabled {
                let legacy = rules.filter { $0.groupID == id && !$0.isEnabled }.compactMap(Blocklist.entryKey(of:))
                blocklists[index].disabledEntries = Set(blocklists[index].disabledEntries).union(legacy).sorted()
            }
            let blocklist = blocklists.first(where: { $0.id == id }) ?? blocklist
            let fresh: [Rule]
            if result.format == .paravanRules {
                fresh = result.rules.map { rule in
                    var rule = rule
                    rule.id = UUID()
                    rule.groupID = id
                    rule.origin = .blocklist
                    rule.isApproved = approved
                    // Kullanıcının kapattığı grup kuralları güncellemeden sonra da kapalı kalır.
                    rule.isEnabled = blocklist.blocks && !blocklist.disabledEntries.contains(Blocklist.entryKey(of: rule) ?? "")
                    return rule
                }
            } else {
                fresh = BlocklistParser.rules(for: result, blocklist: blocklist, approved: approved)
            }
            let previousRules = rules.filter { $0.groupID == id }
            let previousCount = previousRules.count
            let applied = blocklist.isRuleGroup || result.format == .paravanRules
                ? RuleOperations.applyGroupPolicy(fresh, previous: previousRules, newDisabled: blocklist.addsNewRulesDisabled, rejectAllow: blocklist.rejectsAllowRules)
                : fresh
            // Yönetici korumalı kilit açıkken grubun izin kuralları değişmez (kopyayla uyuşmayan belge açılışta geri yüklenir).
            RuleOperations.replaceGroup(id, with: lockMarkerPresent && !canEdit ? LockSnapshot.lockedGroupUpdate(applied, previous: previousRules) : applied, in: &rules)
            if let index = blocklists.firstIndex(where: { $0.id == id }) {
                blocklists[index].lastUpdated = Date()
                blocklists[index].lastError = nil
                blocklists[index].entryCount = fresh.count
                if blocklists[index].format == .automatic { blocklists[index].format = result.format }
                blocklists[index].isRuleGroup = result.format == .paravanRules
            }
            documentChanged()
            log.info(.rules, "Blocklist updated: \(fresh.count) entries (was \(previousCount)), \(result.skippedLines) lines skipped")
            if settings.notifyBlocklistUpdates, fresh.count != previousCount {
                notify(title: t(.notifyBlocklistUpdatedTitle), body: t(.notifyBlocklistUpdatedBody, blocklist.name, fresh.count))
            }
        } catch {
            if let index = blocklists.firstIndex(where: { $0.id == id }) { blocklists[index].lastError = error.localizedDescription }
            log.error(.rules, "Blocklist update failed", detail: blocklist.url.absoluteString + " — " + error.localizedDescription)
            if settings.notifyBlocklistFailures {
                notify(title: t(.notifyBlocklistFailedTitle), body: t(.notifyBlocklistFailedBody, blocklist.name))
            }
            documentChanged()
        }
    }

    func updateAllBlocklists() {
        for blocklist in blocklists where blocklist.isEnabled { Task { await updateBlocklist(blocklist.id) } }
    }

    /// Saatte bir süresi gelen listeler yenilenir; açılışta da bir kez bakılır.
    func scheduleBlocklistUpdates() {
        blocklistTask?.cancel()
        blocklistTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self {
                    for blocklist in blocklists where blocklist.needsUpdate() { await updateBlocklist(blocklist.id) }
                }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }
}

extension AppModel {
    // MARK: - Reklam Engelleyici sayfası

    /// Bütün listeleri birden açar ya da kapatır (yönetilen listeler değişmez).
    func setAllBlocklistsEnabled(_ enabled: Bool) {
        guard requireEditing() else { return }
        for list in blocklists where !list.isManaged && list.isEnabled != enabled {
            setBlocklistEnabled(enabled, list.id)
        }
    }

    /// Son 24 saatte engel listelerinin reddettiği (gözlemde: reddedeceği) alan adları, en sık önce.
    func recentlyBlockedDomains(limit: Int = 12, now: Date = Date()) -> [(domain: String, count: Int, list: String)] {
        let lists = Dictionary(uniqueKeysWithValues: blocklists.map { ($0.id, $0.name) })
        let blocklistRules = Dictionary(rules.filter { $0.origin == .blocklist }.map { ($0.id, $0.groupID) }, uniquingKeysWith: { first, _ in first })
        guard !blocklistRules.isEmpty else { return [] }
        let engine = RuleEngine(extraLocalRanges: settings.parsedExtraLocalRanges)
        var table: [String: (count: Int, list: String)] = [:]
        for record in deniedRecords(since: now.addingTimeInterval(-Self.widgetWindow)) {
            let ruleID = record.ruleID ?? engine.evaluate(Insights.flow(for: record), index: ruleIndex, activeProfile: activeProfileID).ruleID
            guard let ruleID, let group = blocklistRules[ruleID] else { continue }
            let key = record.domain.isEmpty ? record.remoteAddress : record.domain
            let current = table[key] ?? (0, group.flatMap { lists[$0] } ?? "")
            table[key] = (current.count + 1, current.list)
        }
        let entries: [(domain: String, count: Int, list: String)] = table.map { (domain: $0.key, count: $0.value.count, list: $0.value.list) }
        return Array(entries.sorted { $0.count > $1.count }.prefix(limit))
    }
}

extension AppModel {
    /// Kural grubu seçeneklerini değiştirir (bir sonraki güncellemede uygulanır; izin kuralları hemen kaldırılır).
    func setGroupOptions(_ id: UUID, newDisabled: Bool? = nil, rejectAllow: Bool? = nil) {
        guard requireEditing(), let index = blocklists.firstIndex(where: { $0.id == id }) else { return }
        if let newDisabled { blocklists[index].addsNewRulesDisabled = newDisabled }
        if let rejectAllow {
            blocklists[index].rejectsAllowRules = rejectAllow
            if rejectAllow { rules.removeAll { $0.groupID == id && $0.action == .allow } }
        }
        documentChanged()
    }

    /// Bir listenin kural sayıları: toplam, kapalı, onaysız ve en az bir kez kullanılmış.
    func blocklistCounts(_ id: UUID) -> (total: Int, disabled: Int, unapproved: Int, used: Int) {
        var counts = (total: 0, disabled: 0, unapproved: 0, used: 0)
        for rule in rules where rule.groupID == id {
            counts.total += 1
            if !rule.isEnabled { counts.disabled += 1 }
            if !rule.isApproved { counts.unapproved += 1 }
            if rule.useCount > 0 { counts.used += 1 }
        }
        return counts
    }
}
