// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

/// Kayıtlı geçmişin okunma durumu.
enum HistoryLoadState: Equatable {
    /// Okundu ya da okunacak bir şey yok: yazılabilir.
    case ready
    /// Okunuyor (ör. Anahtar Zinciri erişim soruyor): yazılmaz, yoksa okunmamış geçmişin üzerine yazılırdı.
    case loading
    /// Okunamadı (anahtar yok, dosya bozuk ya da var olan anahtarla çözülemiyor): ilk kayıttan önce eski dosya yana alınır.
    case failed
    /// Şimdilik okunamadı (Anahtar Zinciri kilitli ya da erişimi reddetti, dosya açılamadı): dosya yana alınmaz, hiçbir
    /// şey yazılmaz; okuma sonraki kayıt denemesinde yeniden yapılır (en çok `historyLoadRetryLimit` kez). `attempts`:
    /// şimdiye dek başarısız okuma sayısı.
    case unavailable(attempts: Int)
}

extension AppModel {
    // MARK: - Kalıcı trafik geçmişi

    /// Saklama sınırı: izleyici kapasitesi ile ayardaki gün sayısı.
    var historyRecordLimit: Int { min(settings.monitorCapacity, 50_000) }

    /// Geçici olarak okunamayan geçmişin en çok kaç kez yeniden okunacağı (beş dakikalık kayıtla yaklaşık bir saat).
    static let historyLoadRetryLimit = 12

    /// Açılışta şifreli geçmiş arka planda okunur; çözülemezse (anahtar yok, bozuk dosya) boş başlanır ve günlüğe
    /// yazılır. Ana iş parçacığında yapılmaz: Anahtar Zinciri anahtara erişim sorarsa (imza değişince sorar) uygulama
    /// yanıtı beklerken donuyordu; artık açılış sürer, geçmiş yanıt gelince eklenir.
    @discardableResult
    func loadHistory(attempt: Int = 0) -> Task<Void, Never> {
        guard settings.monitorPersistHistory else { return Task {} }
        let store = historyStore
        let days = settings.monitorHistoryDays, limit = historyRecordLimit
        historyLoad = .loading
        return Task.detached(priority: .userInitiated) { [weak self] in
            let outcome: Result<HistorySnapshot?, any Error>
            do { outcome = .success(try store.load()) } catch { outcome = .failure(error) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                // Okuma sürerken geçmiş silindiyse (ya da kaydı kapatıldıysa) eski dosyanın korunacak bir şeyi kalmadı.
                let erased = self.historyLoad != .loading
                switch outcome {
                case .success(let snapshot?):
                    self.historyLoad = .ready
                    if !erased { self.applyHistory(snapshot.bounded(days: days, limit: limit)) }
                case .success(nil):
                    self.historyLoad = .ready
                case .failure(let error) where !HistoryStore.isPermanentLoadFailure(error):
                    self.historyLoad = erased ? .ready : .unavailable(attempts: attempt + 1)
                    self.log.warning(.monitor, "Saved traffic history is not available right now; it is not saved over and will be read again", detail: String(describing: error))
                case .failure(let error):
                    self.historyLoad = erased ? .ready : .failed
                    self.log.warning(.monitor, "Saved traffic history could not be read; starting empty, the file is kept", detail: String(describing: error))
                }
            }
        }
    }

    /// Yazmadan önce: okuma sürüyorsa yazılmaz; okunamadıysa eski dosya yana alınır (sessizce kaybolmaz, yeni anahtarla
    /// üzerine yazılmaz). Yana alınamazsa yazılmaz. Şimdilik okunamadıysa (Anahtar Zinciri) yazılmaz ve okuma yeniden
    /// denenir.
    func historyMayBeSaved() -> Bool {
        switch historyLoad {
        case .ready:
            return true
        case .loading:
            log.info(.monitor, "Traffic history was not saved: the saved history is still being read")
            return false
        case .unavailable(let attempts):
            log.info(.monitor, "Traffic history was not saved: the saved history could not be read yet")
            if attempts < Self.historyLoadRetryLimit { loadHistory(attempt: attempts) }
            return false
        case .failed:
            if FileManager.default.fileExists(atPath: historyStore.fileURL.path) {
                guard let kept = historyStore.setAside() else {
                    log.warning(.monitor, "Traffic history was not saved: the unreadable saved history could not be kept aside")
                    return false
                }
                log.warning(.monitor, "The unreadable saved traffic history was kept aside", detail: kept.lastPathComponent)
            }
            historyLoad = .ready
            return true
        }
    }

    /// Okunan geçmişi bu açılışta birikenlerle birleştirir.
    func applyHistory(_ bounded: HistorySnapshot) {
        // Bu açılışta gelen kayıtlar varsa (ör. uzantı erken bağlandı) onlar sonda kalır ve korunur.
        connections = ConnectionLog(records: bounded.records + connections.records, capacity: settings.monitorCapacity)
        var history = TrafficHistory(capacity: traffic.capacity)
        for sample in bounded.samples.suffix(traffic.capacity) + traffic.samples { history.append(sample) }
        traffic = history
        var minutes = TrafficHistory(capacity: trafficMinutes.capacity)
        for sample in bounded.minuteSamples + trafficMinutes.samples { minutes.append(sample) }
        trafficMinutes = minutes
        var hours = TrafficHistory(capacity: trafficHours.capacity)
        // Eski dosyalarda saatlik geçmiş yok: dakikalıktan türetilir.
        let savedHours = bounded.hourSamples.isEmpty ? Self.hourly(bounded.minuteSamples) : bounded.hourSamples
        for sample in savedHours + trafficHours.samples { hours.append(sample) }
        trafficHours = hours
        for (key, pair) in bounded.processBytes where pair.count == 2 {
            let current = processBytes[key] ?? (0, 0)
            processBytes[key] = (current.bytesIn + pair[0], current.bytesOut + pair[1])
        }
        log.info(.monitor, "Restored \(bounded.records.count) connections from the saved history")
    }

    var historySnapshot: HistorySnapshot {
        HistorySnapshot(
            // Grafik son `traffic.capacity` örneği gösterir; fazlası saklanmaz.
            records: connections.records, samples: Array(traffic.samples.suffix(traffic.capacity)), minuteSamples: trafficMinutes.samples, hourSamples: trafficHours.samples,
            processBytes: processBytes.mapValues { [$0.bytesIn, $0.bytesOut] }
        )
        .bounded(days: settings.monitorHistoryDays, limit: historyRecordLimit)
    }

    func saveHistoryNow() {
        // Kaldırma sırasında veri silindiyse hiçbir şey yeniden yazılmaz.
        guard settings.monitorPersistHistory, !uninstallDeletedData, historyMayBeSaved() else { return }
        do {
            try historyStore.save(historySnapshot)
        } catch {
            log.warning(.monitor, "Traffic history could not be saved", detail: String(describing: error))
        }
    }

    /// Beş dakikada bir arka planda yazılır (kapanışta ayrıca hemen yazılır).
    func scheduleHistorySaving() {
        historyTask?.cancel()
        historyTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled, let self else { return }
                guard !self.uninstallDeletedData else { return }
                guard self.settings.monitorPersistHistory, self.historyMayBeSaved() else { continue }
                let snapshot = self.historySnapshot
                let store = self.historyStore
                let failure = await Task.detached { () -> String? in
                    do {
                        try store.save(snapshot)
                        return nil
                    } catch {
                        return String(describing: error)
                    }
                }.value
                if let failure { self.log.warning(.monitor, "Traffic history could not be saved", detail: failure) }
            }
        }
    }

    /// Kullanıcı isteyince kayıtlı dosya ve anahtar silinir. Bellekteki geçmiş de boşaltılır: yoksa beş dakikalık
    /// kaydedici ya da kapanış, silinen geçmişin aynısını yeni bir anahtarla diske geri yazardı. Açık bağlantılar bir
    /// sonraki örneklemede yeniden listelenir.
    func eraseSavedHistory() {
        historyStore.erase()
        historyLoad = .ready
        // Bildirim geçmişi de program ve uzak sunucu adı taşır (şifresiz dosya): geçmişle birlikte silinir.
        clearNotificationLog()
        clearConnections()
        log.info(.monitor, "Saved traffic history deleted")
        showToast(t(.toastHistoryCleared))
    }

    func setHistoryPersistence(_ enabled: Bool) {
        settings.monitorPersistHistory = enabled
        if enabled {
            saveHistoryNow()
        } else {
            historyStore.erase()
            historyLoad = .ready
            log.info(.monitor, "Traffic history persistence turned off; saved history deleted")
        }
    }
}

extension AppModel {
    /// Dakikalık örneklerden saatlik örnekler (eski geçmiş dosyaları için).
    static func hourly(_ samples: [TrafficSample]) -> [TrafficSample] {
        var history = TrafficHistory(capacity: HistorySnapshot.hourHistoryDays * 24)
        for sample in samples { history.accumulate(sample, bucket: 3600) }
        return history.samples
    }
}
