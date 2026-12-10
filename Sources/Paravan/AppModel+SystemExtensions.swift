// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

/// Sistem uzantısı satırı: metin uzantıyı kuran uygulamayı söyler (bilinmiyorsa "bilinmiyor"), ipucu uygulamanın yoludur.
struct SystemExtensionRow {
    let text: String
    let help: String
}

/// Sistem uzantıları kayıt dosyasının yenileme durumu. `databaseURL` nil ise gerçek uygulamada sistemin dosyası, testlerde
/// (geçici kural belgesi) hiçbir dosya okunmaz; testler dosyayı, saati ve aralığı burada verir.
struct SystemExtensionWatch {
    var databaseURL: URL?
    var interval: TimeInterval = 5
    var now: () -> Date = { Date() }
    var checkedAt: Date?
    /// Son okumadaki dosya değişiklik zamanı (nanosaniye; dosya yoksa ya da okunamıyorsa nil).
    var stamp: Int64??
    var task: Task<Void, Never>?
}

extension AppModel {
    // MARK: - Sistem uzantıları

    /// Süreç bir sistem uzantısıysa satırı; değilse nil. Yalnızca yola bakar; uygulama kayıt dosyasından okunur ve
    /// bulunamazsa (dosya yok, okunamıyor, eşleşme yok) satır yine gösterilir, "uygulama bilinmiyor" metniyle. Görünüm
    /// yalnızca önbellekte arar; dosya gerekirse arka planda yeniden okunur, sonuç gelince görünüm yenilenir.
    func systemExtensionRow(for process: ProcessIdentity) -> SystemExtensionRow? {
        guard SystemExtensions.bundlePath(containing: process.path) != nil else { return nil }
        refreshSystemExtensionsIfDue()
        let identifiers = [process.bundleIdentifier, process.signingIdentifier]
        guard let owner = SystemExtensions.owner(ofProcessAt: process.path, identifiers: identifiers, in: systemExtensionEntries) else {
            return SystemExtensionRow(text: t(.systemExtensionAppUnknown), help: "")
        }
        return SystemExtensionRow(
            text: t(.systemExtensionOfApp, owner.appName), help: CodeSignature.sanitizedText(owner.appPath, limit: SystemExtensions.maxFieldLength)
        )
    }

    /// En çok `interval` saniyede bir kayıt dosyasının değişiklik zamanına bakar; değiştiyse dosyayı yeniden okur.
    /// Okuma ana aktörün dışında yapılır. Başlatılan görevi döndürür (testler bekler).
    @discardableResult
    func refreshSystemExtensionsIfDue() -> Task<Void, Never>? {
        guard systemExtensionWatch.task == nil else { return nil }
        let now = systemExtensionWatch.now()
        if let checked = systemExtensionWatch.checkedAt, abs(now.timeIntervalSince(checked)) < systemExtensionWatch.interval { return nil }
        systemExtensionWatch.checkedAt = now
        // Testlerde (geçici kural belgesi) dosya verilmemişse hiçbir dosya okunmaz.
        guard let url = systemExtensionWatch.databaseURL ?? (store.fileURL == RuleStore.defaultURL ? SystemExtensions.defaultDatabaseURL : nil) else {
            return nil
        }
        let previous = systemExtensionWatch.stamp
        let task = Task.detached(priority: .utility) {
            let stamp = Self.modificationStamp(of: url)
            let entries = previous == .some(stamp) ? nil : SystemExtensions.load(databaseURL: url)
            await MainActor.run {
                if let entries {
                    self.systemExtensionEntries = entries
                    self.systemExtensionWatch.stamp = .some(stamp)
                }
                self.systemExtensionWatch.task = nil
            }
        }
        systemExtensionWatch.task = task
        return task
    }

    /// Dosyanın değişiklik zamanı (nanosaniye); dosya yoksa nil.
    nonisolated static func modificationStamp(of url: URL) -> Int64? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
    }
}
