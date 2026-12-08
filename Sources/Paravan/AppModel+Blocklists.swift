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
        // Kural grubu herkes için izin kuralı getirebilir: yönetici kimliği gerekiyorsa liste izin kurallarını
        // reddederek eklenir. İzin kurallarını kabul etmek (`setGroupOptions`) yönetici kimliği ister.
        if requiresAdministratorForGlobalRules { fresh.rejectsAllowRules = true }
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
            // Kapatılmış bir yönetilen liste yeniden açılıyorsa girdileri de açılır (tek tek kapatılanlar hariç).
            let reopened = lists.filter { list in list.isManaged && list.isEnabled && blocklists.first { $0.id == list.id }?.isEnabled == false }.map(\.id)
            blocklists = lists
            rules.removeAll { $0.groupID.map(result.removed.contains) == true }
            for id in reopened { applyBlocklistEnabled(true, id) }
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
        // Listenin kuralları herkes içindir: silinmeleri yönetici kimliği isteyebilir.
        withGlobalRuleAuthorization(affecting: rules.filter { $0.groupID == id }) { [self] in
            guard blocklists.contains(where: { $0.id == id }) else { return }
            blocklists.removeAll { $0.id == id }
            rules.removeAll { $0.groupID == id }
            if case .blocklist(let selected) = selectedSection, selected == id { selectedSection = .allRules }
            documentChanged()
            log.info(.rules, "Blocklist removed")
        }
    }

    func setBlocklistEnabled(_ enabled: Bool, _ id: UUID) {
        guard requireEditing(), let list = blocklists.first(where: { $0.id == id }) else { return }
        guard !list.isManaged else {
            showToast(t(.managedSettingToast), systemImage: "building.2")
            return
        }
        withGlobalRuleAuthorization(affecting: blocklistRulesChanging(id, toBlocking: enabled && !list.isWatchlist)) { [self] in
            applyBlocklistEnabled(enabled, id)
            documentChanged()
        }
    }

    /// Liste açılıp kapanınca (ya da işaretleme kipi değişince) durumu değişen kurallardan kapının denetledikleri:
    /// kapanacak her açık kural (herkes için ret kuralının kalkması korumayı zayıflatır) ve açılabilecek izin kuralları
    /// (kural grubundan herkes için izin). Açılan ret kuralları korumayı artırır, denetlenmez.
    func blocklistRulesChanging(_ id: UUID, toBlocking blocks: Bool) -> [Rule] {
        rules.filter { $0.groupID == id && (blocks ? !$0.isEnabled && $0.action == .allow : $0.isEnabled) }
    }

    /// Listenin açık/kapalı durumu ve kurallarının durumu (belge değişikliği çağıranındır).
    private func applyBlocklistEnabled(_ enabled: Bool, _ id: UUID) {
        guard let index = blocklists.firstIndex(where: { $0.id == id }) else { return }
        blocklists[index].isEnabled = enabled
        // Kullanıcının kapattığı girdiler liste açılınca da kapalı kalır; işaretleme listeleri hiç engellemez.
        let disabled = Set(blocklists[index].disabledEntries), blocks = blocklists[index].blocks
        for ruleIndex in rules.indices where rules[ruleIndex].groupID == id {
            rules[ruleIndex].isEnabled = blocks && !disabled.contains(Blocklist.entryKey(of: rules[ruleIndex]) ?? "")
        }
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

    /// Listeyi indirir, ayrıştırır ve kurallarını yeniler. İndirme boyutu ve toplam süresi sınırlıdır; ayrıştırma ana
    /// iş parçacığının dışında yapılır. İndirme ya da ayrıştırma sürerken liste silinmişse (kaldırma, fabrika
    /// ayarları, yedekten geri yükleme) sonuç atılır: sahipsiz kural bırakılmaz.
    func updateBlocklist(_ id: UUID, session: URLSession = .shared) async {
        guard !uninstallDeletedData, let blocklist = blocklists.first(where: { $0.id == id }), !blocklistUpdating.contains(id) else { return }
        blocklistUpdating.insert(id)
        defer { blocklistUpdating.remove(id) }
        do {
            // Kaynak her indirmede yeniden denetlenir: geri yüklenen ya da elle düzenlenen belgedeki adres eklenirken
            // denetlenmemiştir; yerel dosya adresleri de indirilemez.
            guard BlocklistUpdate.isFetchable(blocklist.url) else { throw BlocklistSourceError(message: t(.errorBlocklistHTTPS)) }
            var request = URLRequest(url: blocklist.url, timeoutInterval: 60)
            request.setValue("text/plain, application/json", forHTTPHeaderField: "Accept")
            let data = try await CappedDownload.data(for: request, session: session, limit: CappedDownload.blocklistLimit, deadline: CappedDownload.blocklistDeadline)
            guard let index = blocklists.firstIndex(where: { $0.id == id }) else {
                log.info(.rules, "Blocklist was removed during its download; the result is discarded")
                return
            }
            // Önceki sürümlerde liste açıkken tek tek kapatılmış girdiler de kapatılanlar listesine geçer.
            // Kural gruplarında durum önceki kurallardan türetilir; "yeni kurallar kapalı" ile gelenler buraya yazılmaz.
            if blocklists[index].isEnabled, !blocklists[index].isRuleGroup {
                let legacy = rules.filter { $0.groupID == id && !$0.isEnabled }.compactMap(Blocklist.entryKey(of:))
                blocklists[index].disabledEntries = Set(blocklists[index].disabledEntries).union(legacy).sorted()
            }
            let snapshot = blocklists[index]
            let approved = !settings.markBlocklistEntriesUnapproved
            // Yüz binlerce girdinin ayrıştırılması saniyeler sürebilir; arayüz donmasın.
            var parsed = try await Task.detached(priority: .utility) {
                try BlocklistUpdate.parse(data, blocklist: snapshot, approved: approved)
            }.value
            guard let index = blocklists.firstIndex(where: { $0.id == id }) else {
                log.info(.rules, "Blocklist was removed during its update; the result is discarded")
                return
            }
            let current = blocklists[index]
            // Ayrıştırma sürerken liste ya da bir girdisi kapatıldıysa kurallar güncel duruma göre işaretlenir.
            if current.blocks != snapshot.blocks || current.disabledEntries != snapshot.disabledEntries {
                BlocklistUpdate.refreshEnabled(&parsed.rules, blocklist: current)
            }
            let previousRules = rules.filter { $0.groupID == id }
            let previousCount = previousRules.count
            let applied = BlocklistUpdate.applied(parsed, blocklist: current, previous: previousRules)
            // Yönetici korumalı kilit açıkken grubun izin kuralları değişmez (kopyayla uyuşmayan belge açılışta geri yüklenir);
            // yönetici kimliği gerekirken yöneticinin kabul etmediği grubunkiler de (`gateFreezesAllowRules`).
            let freezesAllowRules = (lockMarkerPresent && !canEdit) || gateFreezesAllowRules(of: current)
            if gateFreezesAllowRules(of: current) {
                log.info(.rules, "Rule group update kept its allow rules: rules for everyone need an administrator")
            }
            RuleOperations.replaceGroup(id, with: freezesAllowRules ? LockSnapshot.lockedGroupUpdate(applied, previous: previousRules) : applied, in: &rules)
            BlocklistUpdate.record(parsed, on: &blocklists[index])
            if parsed.isTruncated {
                // Kırpılan liste yüklenir ama eksik olduğu kullanıcıdan saklanmaz (listenin "son hata" alanında görünür).
                blocklists[index].lastError = t(.errorBlocklistTruncated, BlocklistParser.maxEntries)
                log.warning(.rules, "Blocklist exceeds the entry limit; only the first \(BlocklistParser.maxEntries) entries were loaded")
            }
            documentChanged()
            let count = parsed.rules.count
            log.info(.rules, "Blocklist updated: \(count) entries (was \(previousCount)), \(parsed.skippedLines) lines skipped")
            if settings.notifyBlocklistUpdates, count != previousCount {
                notify(title: t(.notifyBlocklistUpdatedTitle), body: t(.notifyBlocklistUpdatedBody, current.name, count))
            }
        } catch {
            // Liste bu arada silindiyse bildirilecek bir hata da yoktur.
            guard let index = blocklists.firstIndex(where: { $0.id == id }) else { return }
            blocklists[index].lastError = error.localizedDescription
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

/// İndirilemeyen kaynak (https olmayan adres): hata metni listenin "son hata" alanında gösterilir.
struct BlocklistSourceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension AppModel {
    // MARK: - Reklam Engelleyici sayfası

    /// Bütün listeleri birden açar ya da kapatır (yönetilen listeler değişmez).
    func setAllBlocklistsEnabled(_ enabled: Bool) {
        guard requireEditing() else { return }
        let ids = blocklists.filter { !$0.isManaged && $0.isEnabled != enabled }.map(\.id)
        guard !ids.isEmpty else { return }
        // Tek kimlik sorusu: ya bütün listeler değişir ya hiçbiri.
        let affected = blocklists.filter { ids.contains($0.id) }.flatMap { blocklistRulesChanging($0.id, toBlocking: enabled && !$0.isWatchlist) }
        withGlobalRuleAuthorization(affecting: affected) { [self] in
            for id in ids { applyBlocklistEnabled(enabled, id) }
            documentChanged()
        }
    }

    /// Son 24 saatte engel listelerinin reddettiği (gözlemde: reddedeceği) alan adları, en sık önce.
    func recentlyBlockedDomains(limit: Int = 12, now: Date = Date()) -> [(domain: String, count: Int, list: String)] {
        let lists = Dictionary(uniqueKeysWithValues: blocklists.map { ($0.id, $0.name) })
        let blocklistRules = Dictionary(rules.filter { $0.origin == .blocklist }.map { ($0.id, $0.groupID) }, uniquingKeysWith: { first, _ in first })
        guard !blocklistRules.isEmpty else { return [] }
        let engine = settings.ruleEngine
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
        guard requireEditing(), let list = blocklists.first(where: { $0.id == id }) else { return }
        // Yönetici kimliği gerekebilecek durumlar: izin kurallarını kabul etmek (grup herkes için izin kuralı getirir),
        // izin kabul eden grupta yeni kuralların açık gelmesi ve izin kurallarını reddederken grubun izin kurallarını silmek.
        let acceptsAllow = rejectAllow == false && list.rejectsAllowRules
        let enablesNewRules = newDisabled == false && list.addsNewRulesDisabled && !(rejectAllow ?? list.rejectsAllowRules)
        let removed = rejectAllow == true ? rules.filter { $0.groupID == id && $0.action == .allow } : []
        withAdministratorAuthorization(if: acceptsAllow || enablesNewRules || removed.contains(where: ruleNeedsAdministrator)) { [self] in
            guard let index = blocklists.firstIndex(where: { $0.id == id }) else { return }
            if let newDisabled { blocklists[index].addsNewRulesDisabled = newDisabled }
            if let rejectAllow {
                blocklists[index].rejectsAllowRules = rejectAllow
                if rejectAllow { rules.removeAll { $0.groupID == id && $0.action == .allow } }
                // Kabul (kapı gerektirdiyse yönetici kimliğiyle) bu oturumun güncellemelerinde geçerlidir.
                if rejectAllow { groupsAcceptedByAdministrator.remove(id) } else if acceptsAllow { groupsAcceptedByAdministrator.insert(id) }
            }
            documentChanged()
        }
    }

    // MARK: - Kapı ve kural grupları

    /// Yönetici kimliği gerekirken (ayar açık, kullanıcı yönetici değil) izin kuralı kabul eden yönetilmeyen bir kural
    /// grubunun güncellemesi izin (ve sor) kurallarını değiştirmez, yalnızca ret kurallarını yeniler: grup ayar açılmadan
    /// önce eklenmiş ya da ayar Paravan dışından (komut satırı, yapılandırma profili) açılmış olabilir. Yönetici grubun
    /// izin kurallarını bu oturumda kabul ettiyse (`setGroupOptions`, geri yükleme) ya da oturum bir yöneticininse
    /// güncelleme olduğu gibi uygulanır. Yönetilen gruplar kuruluşun dağıttığı gruplardır, kapıdan muaftır.
    func gateFreezesAllowRules(of list: Blocklist) -> Bool {
        requiresAdministratorForGlobalRules && !list.isManaged && !list.rejectsAllowRules && !groupsAcceptedByAdministrator.contains(list.id)
    }

    /// "Herkesi etkileyen kurallar için yönetici iste" açıldı: yönetilmeyen ve izin kuralı kabul eden her liste izin
    /// kurallarını reddeder, var olan izin kuralları kaldırılır (`setGroupOptions` gibi). Yönetici bir grubu yeniden kabul
    /// edebilir (kimlik ister). Yönetici korumalı kilit kilitliyken listeler değişmez (kopyayla uyuşmayan belge açılışta
    /// geri yüklenirdi); o sürede güncellemeler grubun izin kurallarını zaten değiştirmez.
    func rejectGroupAllowRulesForGate() {
        let ids = Set(blocklists.filter { !$0.isManaged && !$0.rejectsAllowRules }.map(\.id))
        guard !ids.isEmpty, !(lockMarkerPresent && !canEdit) else { return }
        for index in blocklists.indices where ids.contains(blocklists[index].id) { blocklists[index].rejectsAllowRules = true }
        groupsAcceptedByAdministrator.subtract(ids)
        let before = rules.count
        rules.removeAll { rule in rule.action == .allow && rule.groupID.map(ids.contains) == true }
        documentChanged()
        log.info(.rules, "\(ids.count) rule group(s) now reject allow rules; removed \(before - rules.count) allow rule(s)")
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

/// Yöneticinin bu oturumda izin kurallarını kabul ettiği kural grupları (`gateFreezesAllowRules`); uygulama ömrü boyunca.
nonisolated(unsafe) private var groupsAcceptedByAdministratorStorage: Set<UUID> = []

extension AppModel {
    var groupsAcceptedByAdministrator: Set<UUID> {
        get { groupsAcceptedByAdministratorStorage }
        set { groupsAcceptedByAdministratorStorage = newValue }
    }
}
