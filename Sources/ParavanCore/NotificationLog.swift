// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Paravan'ın gönderdiği bildirimlerin geçmişi (kaçırılan bildirimler sonradan okunabilsin diye) ve isteğe bağlı
/// uzak bildirim (webhook) yükü.
public struct LoggedNotification: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var title: String
    public var body: String

    public init(id: UUID = UUID(), date: Date = Date(), title: String, body: String) {
        self.id = id
        self.date = PreciseDate.rounded(date)
        self.title = title
        self.body = body
    }
}

public struct NotificationLogStore: Sendable {
    public static let limit = 500
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() -> [LoggedNotification] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? RuleDocument.decoder().decode([LoggedNotification].self, from: data)) ?? []
    }

    public func save(_ entries: [LoggedNotification]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try RuleDocument.encoder().encode(Array(entries.suffix(Self.limit))).write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

/// Uzak bildirim: kullanıcının verdiği https adresine JSON gönderilir (ntfy, Home Assistant, kendi sunucusu …).
public enum Webhook {
    /// Yalnızca https ve ana makinesi olan adresler kabul edilir.
    public static func isAcceptable(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        return url
    }

    public static func request(for notification: LoggedNotification, url: URL, version: String) throws -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Paravan/" + version, forHTTPHeaderField: "User-Agent")
        let payload: [String: String] = [
            "app": "Paravan", "title": notification.title, "message": notification.body,
            "date": ISO8601DateFormatter().string(from: notification.date),
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return request
    }
}
