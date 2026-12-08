// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Sık kullanılanlar

    static func favoriteKey(process: ProcessIdentity) -> String { "p:" + process.matchKey }
    static func favoriteKey(domain: String) -> String { "d:" + domain.lowercased() }

    func isFavorite(_ record: ConnectionRecord) -> Bool {
        let favorites = Set(settings.monitorFavorites)
        return favorites.contains(Self.favoriteKey(process: record.process)) || favorites.contains(Self.favoriteKey(domain: record.domain))
    }

    func isFavorite(process: ProcessIdentity) -> Bool { settings.monitorFavorites.contains(Self.favoriteKey(process: process)) }
    func isFavorite(domain: String) -> Bool { settings.monitorFavorites.contains(Self.favoriteKey(domain: domain)) }

    func toggleFavorite(_ key: String) {
        if let index = settings.monitorFavorites.firstIndex(of: key) {
            settings.monitorFavorites.remove(at: index)
        } else {
            settings.monitorFavorites.append(key)
        }
    }

    // MARK: - Yalnızca işaretleyen listeler

    /// Açık işaretleme listelerinin eşleştiricisi (kurallar ya da listeler değişince yeniden kurulur).
    var watchlist: Watchlist {
        var hasher = Hasher()
        hasher.combine(rulesRevision)
        for list in blocklists where list.isWatchlist && list.isEnabled {
            hasher.combine(list.id)
            hasher.combine(list.disabledEntries)
        }
        let key = hasher.finalize()
        if let cache = watchlistCache, cache.key == key { return cache.list }
        let list = Watchlist(blocklists: blocklists, rules: rules)
        watchlistCache = (key, list)
        return list
    }

    /// Bağlantının eşleştiği işaretleme listesi.
    func flaggingList(for record: ConnectionRecord) -> Blocklist? {
        let list = watchlist
        guard !list.isEmpty, let id = list.match(host: record.remoteHost, address: record.remoteAddress) else { return nil }
        return blocklists.first { $0.id == id }
    }

    /// Listenin işaretleme kipi değişir; kuralları buna göre süzgece katılır ya da çıkar.
    func setBlocklistWatch(_ watch: Bool, _ id: UUID) {
        guard requireEditing(), let list = blocklists.first(where: { $0.id == id }) else { return }
        guard !list.isManaged else {
            showToast(t(.managedSettingToast), systemImage: "building.2")
            return
        }
        // İşaretleme kipi listenin kurallarını süzgeçten çıkarır (herkes için ret kuralları kalkar): kapı denetler.
        withGlobalRuleAuthorization(affecting: blocklistRulesChanging(id, toBlocking: list.isEnabled && !watch)) { [self] in
            guard let index = blocklists.firstIndex(where: { $0.id == id }) else { return }
            blocklists[index].isWatchlist = watch
            let disabled = Set(blocklists[index].disabledEntries), blocks = blocklists[index].blocks
            for ruleIndex in rules.indices where rules[ruleIndex].groupID == id {
                rules[ruleIndex].isEnabled = blocks && !disabled.contains(Blocklist.entryKey(of: rules[ruleIndex]) ?? "")
            }
            documentChanged()
            log.info(.rules, "Blocklist \(watch ? "only flags" : "blocks") connections")
        }
    }

    // MARK: - Bağlantı bildirimleri: işaretli, sık kullanılan, eşikler

    /// Yeni görülen bağlantı: işaretli listede ya da sık kullanılanlardaysa (ayara göre) saatte bir bildirilir.
    func connectionObserved(_ record: ConnectionRecord, now: Date = Date()) {
        if settings.notifyFlagged, let list = flaggingList(for: record) {
            notifyOnce("flag|" + list.id.uuidString + "|" + record.domain, now: now) {
                notify(title: t(.notifyFlaggedTitle), body: t(.notifyFlaggedBody, processName(record.process), record.remoteDisplay, list.name))
            }
        }
        if settings.notifyFavorites, isFavorite(record) {
            notifyOnce("fav|" + record.process.matchKey + "|" + record.domain, now: now) {
                notify(title: t(.notifyFavoriteTitle), body: t(.notifyFavoriteBody, processName(record.process), record.remoteDisplay))
            }
        }
    }

    private func notifyOnce(_ key: String, interval: TimeInterval = 3600, now: Date, _ post: () -> Void) {
        if let last = watchNotifiedAt[key], now.timeIntervalSince(last) < interval { return }
        watchNotifiedAt[key] = now
        if watchNotifiedAt.count > 2_000 { watchNotifiedAt = watchNotifiedAt.filter { now.timeIntervalSince($0.value) < interval } }
        post()
    }

    static let processThresholdWindow: TimeInterval = 10 * 60

    /// Her trafik örneğinde: toplam hız eşiği (art arda 5 örnek) ve dakikada bir süreç başına 10 dakikalık hacim eşiği.
    func checkTrafficThresholds(now: Date = Date()) {
        let rateLimit = Double(settings.notifyRateMBps) * 1_000_000
        if rateLimit > 0 {
            let rate = currentRates.inbound + currentRates.outbound
            rateOverCount = rate >= rateLimit ? rateOverCount + 1 : 0
            if rateOverCount >= 5 {
                notifyOnce("rate", interval: 15 * 60, now: now) {
                    notify(title: t(.notifyRateTitle), body: t(.notifyRateBody, settings.rate(rate), settings.rate(rateLimit)))
                }
            }
        }
        let volumeLimit = Int64(settings.notifyProcessTrafficMB) * 1_000_000
        guard volumeLimit > 0 else {
            trafficSnapshots.removeAll()
            return
        }
        guard trafficSnapshots.last.map({ now.timeIntervalSince($0.date) >= 60 }) ?? true else { return }
        let totals = processBytes.mapValues { $0.bytesIn + $0.bytesOut }
        trafficSnapshots.append((now, totals))
        trafficSnapshots.removeAll { now.timeIntervalSince($0.date) > Self.processThresholdWindow + 90 }
        guard let base = trafficSnapshots.first(where: { now.timeIntervalSince($0.date) >= Self.processThresholdWindow - 30 }) ?? trafficSnapshots.first,
              base.date < now else { return }
        for (key, total) in totals {
            let used = total - (base.totals[key] ?? 0)
            guard used >= volumeLimit else { continue }
            let name = connections.records.last(where: { $0.process.matchKey == key }).map { processName($0.process) } ?? key
            notifyOnce("volume|" + key, now: now) {
                notify(title: t(.notifyVolumeTitle), body: t(.notifyVolumeBody, name, settings.bytes(used), settings.bytes(volumeLimit)))
            }
        }
    }
}
