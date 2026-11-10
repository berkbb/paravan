// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Kural belgesinin otomatik yedekleri: günde bir ve her geri yüklemeden önce. Yedekler okunur JSON
/// (`.paravanbackup`); en yeni `keep` tanesi saklanır.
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

    /// Son yedek `interval`dan eskiyse (ya da hiç yoksa) yeni bir günlük yedek yazar.
    @discardableResult
    public func backupIfDue(_ document: RuleDocument, interval: TimeInterval = 24 * 3600, now: Date = Date()) throws -> URL? {
        if let latest = backups().first, now.timeIntervalSince(modified(latest)) < interval { return nil }
        return try write(document, prefix: "daily", now: now)
    }

    /// Belirtilen önekle yedek yazar (ör. geri yüklemeden önce) ve eski yedekleri budar.
    @discardableResult
    public func write(_ document: RuleDocument, prefix: String, now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let url = directory.appendingPathComponent("\(prefix)-\(formatter.string(from: now)).\(RuleDocument.backupExtension)")
        try document.encoded().write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        prune()
        return url
    }

    private func prune() {
        for url in backups().dropFirst(keep) { try? FileManager.default.removeItem(at: url) }
    }
}
