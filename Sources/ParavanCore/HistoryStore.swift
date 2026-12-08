// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Security

/// İzleyicinin kalıcı geçmişi: bağlantı kayıtları, trafik örnekleri ve süreç başına toplamlar.
public struct HistorySnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var savedAt: Date
    public var records: [ConnectionRecord]
    public var samples: [TrafficSample]
    /// Dakikalık trafik geçmişi (uzun süreli grafik).
    public var minuteSamples: [TrafficSample]
    /// Saatlik trafik geçmişi (bir yıla kadar; eski dosyalarda yok).
    public var hourSamples: [TrafficSample]
    public var processBytes: [String: [Int64]]
    /// Saatlik geçmiş geçmiş günü sınırından bağımsız olarak bir yıl tutulur.
    public static let hourHistoryDays = 366

    public init(savedAt: Date = Date(), records: [ConnectionRecord], samples: [TrafficSample], minuteSamples: [TrafficSample] = [], hourSamples: [TrafficSample] = [], processBytes: [String: [Int64]] = [:]) {
        self.hourSamples = hourSamples
        version = Self.currentVersion
        self.savedAt = PreciseDate.rounded(savedAt)
        self.records = records
        self.samples = samples
        self.minuteSamples = minuteSamples
        self.processBytes = processBytes
    }

    private enum CodingKeys: String, CodingKey { case version, savedAt, records, samples, minuteSamples, hourSamples, processBytes }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        savedAt = try container.decodeIfPresent(Date.self, forKey: .savedAt) ?? Date()
        records = try container.decodeIfPresent([ConnectionRecord].self, forKey: .records) ?? []
        samples = try container.decodeIfPresent([TrafficSample].self, forKey: .samples) ?? []
        minuteSamples = try container.decodeIfPresent([TrafficSample].self, forKey: .minuteSamples) ?? []
        hourSamples = try container.decodeIfPresent([TrafficSample].self, forKey: .hourSamples) ?? []
        processBytes = (try container.decodeIfPresent([String: [Int64]].self, forKey: .processBytes) ?? [:]).mapValues { $0.map(Counter.stored) }
    }

    /// Süreç toplamları tablosunun en çok girdisi; aşılırsa en az trafiği olanlar düşer (tablo sınırsız büyümesin).
    public static let processBytesLimit = 5_000

    /// Saklama sınırları: `days` günden eski kayıtlar ve `limit`i aşan en eski kayıtlar düşer. Açık kalmış bağlantılar
    /// kaydedildiği anda kapanmış sayılır (yeniden açılışta aynı yuva artık yoktur).
    public func bounded(days: Int, limit: Int, now: Date = Date()) -> HistorySnapshot {
        let cutoff = now.addingTimeInterval(-Double(max(1, days)) * 24 * 3600)
        var kept = records.filter { ($0.endedAt ?? $0.startedAt) >= cutoff }
        if kept.count > limit { kept.removeFirst(kept.count - limit) }
        for index in kept.indices where kept[index].endedAt == nil && kept[index].outcome != .denied {
            kept[index].endedAt = savedAt
        }
        // Bekleyen (yanıtlanmamış) uyarılar yeniden açılışta geçerli değildir.
        kept.removeAll { $0.outcome == .pending }
        var snapshot = self
        snapshot.records = kept
        snapshot.samples = samples.filter { $0.date >= cutoff }
        snapshot.minuteSamples = minuteSamples.filter { $0.date >= cutoff }
        let hourCutoff = now.addingTimeInterval(-Double(Self.hourHistoryDays) * 24 * 3600)
        snapshot.hourSamples = hourSamples.filter { $0.date >= hourCutoff }
        if processBytes.count > Self.processBytesLimit {
            let total: ([Int64]) -> Int64 = { $0.reduce(0, Counter.sum) }
            snapshot.processBytes = Dictionary(uniqueKeysWithValues: processBytes.sorted { total($0.value) > total($1.value) }.prefix(Self.processBytesLimit).map { ($0.key, $0.value) })
        }
        return snapshot
    }
}

/// Şifreleme anahtarını sağlayan kaynak (Anahtar Zinciri; testlerde bellek içi).
public protocol HistoryKeyProvider: Sendable {
    /// Anahtar yoksa `create` true iken oluşturur; false iken nil döndürür.
    func key(create: Bool) throws -> SymmetricKey?
    func deleteKey() throws
}

/// Geçmişi AES-GCM ile şifreleyip (önce LZFSE ile sıkıştırarak) tek dosyada tutar. Biçim: "PRVH" + sürüm baytı +
/// AES-GCM birleşik kutusu (nonce ‖ şifreli metin ‖ etiket). Anahtar dosyanın yanında değil, Anahtar Zinciri'ndedir.
public struct HistoryStore: Sendable {
    public static let magic = Data("PRVH".utf8)
    public static let formatVersion: UInt8 = 1

    public let fileURL: URL
    public let keyProvider: any HistoryKeyProvider

    public init(fileURL: URL, keyProvider: any HistoryKeyProvider) {
        self.fileURL = fileURL
        self.keyProvider = keyProvider
    }

    public enum StoreError: Error, Equatable {
        case badHeader
        case unsupportedVersion(UInt8)
        case noKey
        /// Dosya ya da anahtar şu an okunamıyor (Anahtar Zinciri kilitli ya da erişimi reddetti, dosya açılamadı). Geçicidir:
        /// dosya yana alınmaz ve üzerine yazılmaz, okuma sonra yeniden denenir.
        case unavailable(String)

        /// Dosya var olan anahtarla bir daha okunamaz mı (anahtar yok ya da dosya çözülemiyor)? Yalnızca o zaman yana
        /// alınır.
        public var isPermanent: Bool {
            if case .unavailable = self { return false }
            return true
        }
    }

    /// Okuma hatası kalıcı mı: anahtar yok, dosya bozuk ya da var olan anahtarla çözülemiyor. Geçici hatalar
    /// (`StoreError.unavailable`) dışındaki her hata kalıcıdır.
    public static func isPermanentLoadFailure(_ error: any Error) -> Bool {
        (error as? StoreError)?.isPermanent ?? true
    }

    public func save(_ snapshot: HistorySnapshot) throws {
        // Anahtar yokken (ör. Anahtar Zinciri'nden silinmiş) var olan dosya eski anahtarla şifrelidir: yeni anahtarla
        // üzerine yazılmaz, önce yana alınır (anahtar geri gelirse okunabilir). Yana alınamazsa yazılmaz.
        if try keyProvider.key(create: false) == nil, FileManager.default.fileExists(atPath: fileURL.path) {
            guard setAside() != nil else { throw StoreError.noKey }
        }
        guard let key = try keyProvider.key(create: true) else { throw StoreError.noKey }
        let json = try Self.encoder.encode(snapshot)
        let compressed = try (json as NSData).compressed(using: .lzfse) as Data
        let sealed = try AES.GCM.seal(compressed, using: key)
        guard let combined = sealed.combined else { throw StoreError.badHeader }
        var data = Self.magic
        data.append(Self.formatVersion)
        data.append(combined)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: fileURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// Dosya yoksa nil. Anahtar yoksa ya da dosya çözülemiyorsa hata fırlatır (çağıran günlüğe yazar ve boş başlar).
    /// Dosya açılamıyorsa ya da Anahtar Zinciri anahtarı şu an vermiyorsa `StoreError.unavailable` (geçici).
    public func load() throws -> HistorySnapshot? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data: Data
        do { data = try Data(contentsOf: fileURL) } catch { throw StoreError.unavailable(String(describing: error)) }
        guard data.count > Self.magic.count + 1, data.prefix(Self.magic.count) == Self.magic else { throw StoreError.badHeader }
        let version = data[data.startIndex + Self.magic.count]
        guard version == Self.formatVersion else { throw StoreError.unsupportedVersion(version) }
        let stored: SymmetricKey?
        do { stored = try keyProvider.key(create: false) } catch { throw StoreError.unavailable(String(describing: error)) }
        guard let key = stored else { throw StoreError.noKey }
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(Self.magic.count + 1))
        let compressed = try AES.GCM.open(box, using: key)
        let json = try (compressed as NSData).decompressed(using: .lzfse) as Data
        return try Self.decoder.decode(HistorySnapshot.self, from: json)
    }

    /// Okunamayan geçmiş dosyasını `<ad>.unreadable-<zaman damgası>` adıyla yana alır (hiçbir dosyanın üzerine yazmadan);
    /// sonraki kayıt onun üzerine yazmaz. Dosya yoksa ya da taşınamazsa nil.
    @discardableResult
    public func setAside(now: Date = Date()) -> URL? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let stamp = Self.setAsideSuffix + formatter.string(from: now)
        for attempt in 1...100 {
            let target = fileURL.appendingPathExtension(attempt == 1 ? stamp : "\(stamp)-\(attempt)")
            guard !FileManager.default.fileExists(atPath: target.path) else { continue }
            do {
                try FileManager.default.moveItem(at: fileURL, to: target)
                return target
            } catch {
                return nil
            }
        }
        return nil
    }

    static let setAsideSuffix = "unreadable-"

    /// Yana alınmış dosyalar.
    func setAsideCopies() -> [URL] {
        let folder = fileURL.deletingLastPathComponent(), prefix = fileURL.lastPathComponent + "." + Self.setAsideSuffix
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) }.map { folder.appendingPathComponent($0) }
    }

    /// Dosyayı, yana alınmış eski dosyaları ve anahtarı siler (geçmişi temizle).
    public func erase() {
        try? FileManager.default.removeItem(at: fileURL)
        for url in setAsideCopies() { try? FileManager.default.removeItem(at: url) }
        try? keyProvider.deleteKey()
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

/// Anahtarı oturum Anahtar Zinciri'nde genel parola olarak tutar (yalnızca bu Mac, kilit açıkken erişilebilir).
public struct KeychainHistoryKeyProvider: HistoryKeyProvider {
    public let service: String
    public let account: String

    public init(service: String = "com.babadogantech.paravan.history", account: String = "history-key") {
        self.service = service
        self.account = account
    }

    public enum KeychainError: Error, Equatable {
        case status(OSStatus)
    }

    public func key(create: Bool) throws -> SymmetricKey? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account, kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, data.count == 32 { return SymmetricKey(data: data) }
        guard status == errSecItemNotFound else { throw KeychainError.status(status) }
        guard create else { return nil }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let attributes: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account, kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly, kSecAttrLabel: "Paravan traffic history",
        ]
        let added = SecItemAdd(attributes as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError.status(added) }
        return key
    }

    public func deleteKey() throws {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError.status(status) }
    }
}

/// Testler ve Anahtar Zinciri'ne erişilemeyen ortamlar için bellek içi anahtar.
public final class InMemoryHistoryKeyProvider: HistoryKeyProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SymmetricKey?

    public init(key: SymmetricKey? = nil) {
        stored = key
    }

    public func key(create: Bool) throws -> SymmetricKey? {
        lock.withLock {
            if stored == nil, create { stored = SymmetricKey(size: .bits256) }
            return stored
        }
    }

    public func deleteKey() throws {
        lock.withLock { stored = nil }
    }
}
