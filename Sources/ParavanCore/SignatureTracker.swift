// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Her yürütülebilir dosya yolu için görülen kod imzasını hatırlar. Aynı yoldaki programın imza kimliği ya da takımı
/// değişirse (ya da imza geçersizleşirse) bunu bildirir: uygulama güncellemeleri imzayı korur, değiştirilmiş ya da
/// başka biri tarafından yeniden imzalanmış bir ikili dosya korumaz.
public struct SignatureTracker: Codable, Equatable, Sendable {
    /// Bir yolda görülen imza.
    public struct Seen: Codable, Hashable, Sendable {
        public var signingIdentifier: String?
        public var teamIdentifier: String?
        public var isAppleSystem: Bool
        /// Ad-hoc programların kod sağlaması; takımı olmayan programlarda kimlik bununla denetlenir.
        public var codeHash: String?
        public var firstSeen: Date
        public var lastSeen: Date

        public init(signingIdentifier: String?, teamIdentifier: String?, isAppleSystem: Bool, codeHash: String? = nil, firstSeen: Date, lastSeen: Date) {
            self.signingIdentifier = signingIdentifier
            self.teamIdentifier = teamIdentifier
            self.isAppleSystem = isAppleSystem
            self.codeHash = codeHash
            self.firstSeen = PreciseDate.rounded(firstSeen)
            self.lastSeen = PreciseDate.rounded(lastSeen)
        }

        public var isSigned: Bool { !(signingIdentifier ?? "").isEmpty }

        /// "kimlik (takım)" ya da imzasızsa nil; arayüz kendi metniyle gösterir.
        public var summary: String? {
            guard let signingIdentifier, !signingIdentifier.isEmpty else { return nil }
            return teamIdentifier.map { signingIdentifier + " (" + $0 + ")" } ?? signingIdentifier
        }
    }

    /// Tespit edilen değişiklik.
    public struct Change: Codable, Hashable, Sendable, Identifiable {
        public var id: UUID
        public var path: String
        public var displayName: String
        public var previous: Seen
        public var current: ProcessIdentity
        public var date: Date

        public init(id: UUID = UUID(), path: String, displayName: String, previous: Seen, current: ProcessIdentity, date: Date) {
            self.id = id
            self.path = path
            self.displayName = displayName
            self.previous = previous
            self.current = current
            self.date = PreciseDate.rounded(date)
        }

        /// Önceden geçerli imzası olan program artık imzasız ya da geçersiz imzalı.
        public var lostSignature: Bool { current.signingIdentifier == nil }
    }

    public private(set) var entries: [String: Seen]
    /// Son değişiklikler (en yeni sonda), sınırlı.
    public private(set) var changes: [Change]
    public static let changeLimit = 200
    public static let entryLimit = 5_000

    public init(entries: [String: Seen] = [:], changes: [Change] = []) {
        self.entries = entries
        self.changes = changes
    }

    /// Süreç kimliğini kaydeder; aynı yolda imza değiştiyse değişikliği döndürür (ve yeni imzayı öğrenir).
    /// İmzasızken sonradan imzalanan program da değişikliktir: imzasız bir programın yerine konan imzalı (ad-hoc dahil)
    /// dosya başka bir programdır. Yolu olmayan ve imzası incelenemeyen (süreç bitti, dosya okunamıyor) kimlikler yok
    /// sayılır: bunlar programın imzalı ya da imzasız olduğunun kanıtı değildir.
    @discardableResult
    public mutating func observe(_ identity: ProcessIdentity, at date: Date = Date()) -> Change? {
        let path = identity.path
        guard !path.isEmpty, !identity.isAnyProcess, !identity.isAnyAppleProcess else { return nil }
        guard identity.signatureProblem != .processEnded, identity.signatureProblem != .unreadable else { return nil }
        let current = Seen(
            signingIdentifier: identity.signingIdentifier, teamIdentifier: identity.teamIdentifier, isAppleSystem: identity.isAppleSystem,
            codeHash: identity.codeHash, firstSeen: date, lastSeen: date
        )
        guard let previous = entries[path] else {
            insert(current, for: path)
            return nil
        }
        // Ad-hoc programda (takım yok) iki tarafta da sağlama varsa o da tutmalı: yeniden derlenen ya da değiştirilen ikili.
        let sameHash = previous.teamIdentifier != nil || previous.codeHash == nil || current.codeHash == nil || previous.codeHash == current.codeHash
        let sameSignature = previous.signingIdentifier == current.signingIdentifier && previous.teamIdentifier == current.teamIdentifier && sameHash
        if sameSignature {
            // Her bağlantıda yazmamak için son görülme anı dakikada bir güncellenir.
            if date.timeIntervalSince(previous.lastSeen) > 60 { entries[path]?.lastSeen = PreciseDate.rounded(date) }
            return nil
        }
        insert(current, for: path)
        let change = Change(path: path, displayName: identity.displayName, previous: previous, current: identity, date: date)
        changes.append(change)
        if changes.count > Self.changeLimit { changes.removeFirst(changes.count - Self.changeLimit) }
        return change
    }

    /// Kullanıcı yeni imzayı kabul etti ya da değişiklik listesini temizledi.
    public mutating func clearChanges() { changes.removeAll() }

    public mutating func dismissChange(_ id: UUID) { changes.removeAll { $0.id == id } }

    private mutating func insert(_ seen: Seen, for path: String) {
        entries[path] = seen
        guard entries.count > Self.entryLimit else { return }
        // En uzun süredir görülmeyen yollar düşer.
        let stale = entries.sorted { $0.value.lastSeen < $1.value.lastSeen }.prefix(entries.count - Self.entryLimit)
        for (key, _) in stale { entries.removeValue(forKey: key) }
    }

    /// İmza değişikliğine karşı oluşturulacak reddetme kuralı: yeni imzalı (ya da imzasız) süreç için, onaylanmamış.
    public static func denyRule(for change: Change, notes: String, now: Date = Date()) -> Rule {
        Rule(
            process: change.current, action: .deny, direction: .any, remote: .any, isApproved: false, isPriority: true, notes: notes,
            origin: .identityCheck, createdAt: now
        )
    }
}

/// İmza kayıtlarını diskte JSON olarak tutar (atomik yazma, 0600 izinler).
public struct SignatureStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() -> SignatureTracker {
        guard let data = try? Data(contentsOf: fileURL), let tracker = try? Self.decoder.decode(SignatureTracker.self, from: data) else {
            return SignatureTracker()
        }
        return tracker
    }

    public func save(_ tracker: SignatureTracker) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Self.encoder.encode(tracker).write(to: fileURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = PreciseDate.encoding
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = PreciseDate.decoding
        return decoder
    }()
}
