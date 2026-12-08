// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Kural belgesinin otomatik yedekleri: günde bir ve her geri yüklemeden önce. Yedekler okunur JSON
/// (`.paravanbackup`); her türün (günlük, geri yüklemeden önce, içe aktarmadan önce, komut satırı, diğer) en yeni
/// `keep` tanesi saklanır: bir türün sık yazılması (ör. komut satırı) ötekilerin yedeklerini budamaz.
public struct BackupStore: Sendable {
    public let directory: URL
    public let keep: Int

    public init(directory: URL, keep: Int = 14) {
        self.directory = directory
        self.keep = max(1, keep)
    }

    /// Yedekler, en yeni önce.
    public func backups() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == RuleDocument.backupExtension }
            .sorted { modified($0) > modified($1) }
    }

    /// Yedeğin türü, dosya adının önekinden.
    public enum Kind: String, Sendable {
        case daily, beforeRestore, beforeImport, commandLine, other
    }

    public static func kind(of url: URL) -> Kind {
        let name = url.lastPathComponent
        if name.hasPrefix("daily-") { return .daily }
        if name.hasPrefix("before-restore-") { return .beforeRestore }
        if name.hasPrefix("before-import-") { return .beforeImport }
        if name.hasPrefix("cli-") { return .commandLine }
        return .other
    }

    public func modifiedDate(_ url: URL) -> Date { modified(url) }

    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// Son günlük yedek `interval`dan eskiyse (ya da hiç yoksa) yeni bir günlük yedek yazar. Öteki türler (ör. komut
    /// satırı yedekleri) günlük yedeği ertelemez.
    @discardableResult
    public func backupIfDue(_ document: RuleDocument, interval: TimeInterval = 24 * 3600, now: Date = Date()) throws -> URL? {
        if let latest = backups().first(where: { Self.kind(of: $0) == .daily }), now.timeIntervalSince(modified(latest)) < interval { return nil }
        return try write(document, prefix: "daily", now: now)
    }

    /// Belirtilen önekle yedek yazar (ör. geri yüklemeden önce) ve aynı türün eski yedeklerini budar. Ad milisaniyeyi
    /// taşır; aynı ad varsa (aynı anda iki yedek, ya da başka bir süreç) sıra numarası eklenir: hiçbir yedeğin üzerine
    /// yazılmaz. İçerik önce geçici dosyaya yazılır, sonra adına bağlanır (bağlama, ad doluysa başarısız olur).
    @discardableResult
    public func write(_ document: RuleDocument, prefix: String, now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
        let stamp = "\(prefix)-\(formatter.string(from: now))"
        let staged = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: staged) }
        try document.encoded().write(to: staged, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
        var attempt = 1
        while true {
            let url = directory.appendingPathComponent((attempt == 1 ? stamp : "\(stamp)-\(attempt)") + "." + RuleDocument.backupExtension)
            do {
                try FileManager.default.linkItem(at: staged, to: url)
                prune(Self.kind(of: url))
                return url
            } catch CocoaError.fileWriteFileExists where attempt < 1_000 {
                attempt += 1
            }
        }
    }

    private func prune(_ kind: Kind) {
        for url in backups().filter({ Self.kind(of: $0) == kind }).dropFirst(keep) { try? FileManager.default.removeItem(at: url) }
    }
}
