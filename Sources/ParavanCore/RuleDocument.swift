// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os

/// Diske yazılan ve dışa aktarılan kural belgesi (`.paravanrules`). Şema sürümlüdür: yeni alanlar varsayılanla eklenir,
/// eski anahtarlar silinmez (geriye dönük uyumluluk kilidi).
public struct RuleDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let fileExtension = "paravanrules"
    public static let backupExtension = "paravanbackup"
    public static let contentType = "com.babadogantech.paravan.rules"
    public static let backupContentType = "com.babadogantech.paravan.backup"

    public var version: Int
    public var exportedAt: Date
    public var rules: [Rule]
    public var profiles: [Profile]
    public var blocklists: [Blocklist]
    public var activeProfileID: UUID?
    public var profileSwitching: ProfileSwitching
    /// Süresi dolan geçici kurallar (öneri olarak; kalıcı yapılabilir). En çok `expiredLimit`.
    public var expiredRules: [Rule]
    public static let expiredLimit = 100
    /// Kullanıcının yerel kural grupları (eski belgelerde yok: boş).
    public var folders: [RuleFolder]

    public init(
        rules: [Rule] = [], profiles: [Profile] = [], blocklists: [Blocklist] = [], activeProfileID: UUID? = nil,
        profileSwitching: ProfileSwitching = ProfileSwitching(), expiredRules: [Rule] = [], folders: [RuleFolder] = [], exportedAt: Date = Date()
    ) {
        self.folders = folders
        version = Self.currentVersion
        self.exportedAt = exportedAt
        self.rules = rules
        self.profiles = profiles
        self.blocklists = blocklists
        self.activeProfileID = activeProfileID
        self.profileSwitching = profileSwitching
        self.expiredRules = expiredRules
    }

    private enum CodingKeys: String, CodingKey { case version, exportedAt, rules, profiles, blocklists, activeProfileID, profileSwitching, expiredRules, folders }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        exportedAt = try container.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
        rules = try container.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        profiles = try container.decodeIfPresent([Profile].self, forKey: .profiles) ?? []
        blocklists = try container.decodeIfPresent([Blocklist].self, forKey: .blocklists) ?? []
        activeProfileID = try container.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        profileSwitching = try container.decodeIfPresent(ProfileSwitching.self, forKey: .profileSwitching) ?? ProfileSwitching()
        expiredRules = try container.decodeIfPresent([Rule].self, forKey: .expiredRules) ?? []
        folders = try container.decodeIfPresent([RuleFolder].self, forKey: .folders) ?? []
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = PreciseDate.encoding
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = PreciseDate.decoding
        return decoder
    }

    public func encoded() throws -> Data { try Self.encoder().encode(self) }

    public static func decode(_ data: Data) throws -> RuleDocument {
        // Yalnızca kural dizisi içeren dışa aktarımlar da kabul edilir.
        if let rules = try? decoder().decode([Rule].self, from: data) { return RuleDocument(rules: rules) }
        return try decoder().decode(RuleDocument.self, from: data)
    }
}

/// Kural belgesini diskte tutar: atomik yazma, bozuk dosyada yedekten okuma.
public struct RuleStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// `~/Library/Application Support/Paravan/rules.paravanrules`
    public static var defaultURL: URL {
        defaultDirectory.appendingPathComponent("rules." + RuleDocument.fileExtension)
    }

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("Paravan", isDirectory: true)
    }

    public func load() -> RuleDocument? {
        for url in [fileURL, fileURL.appendingPathExtension("bak")] {
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { continue }
            if let document = try? RuleDocument.decode(data) { return document }
            AppLog.shared.warning(.rules, "Rule file could not be read; trying the previous copy", detail: url.lastPathComponent)
        }
        return nil
    }

    public func save(_ document: RuleDocument) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try document.encoded()
        // Önceki dosya bir kez yedeklenir; atomik yazma yarım dosya bırakmaz.
        let backup = fileURL.appendingPathExtension("bak")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            _ = try? FileManager.default.removeItem(at: backup)
            _ = try? FileManager.default.copyItem(at: fileURL, to: backup)
        }
        try data.write(to: fileURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

/// Kural listesi üzerinde yapılan toplu işlemler (saf fonksiyonlar; test edilebilir).
public enum RuleOperations {
    /// Süresi dolan ve "süreç kapanınca" biten kuralları kaldırır. Çalışan süreçler eşleme anahtarıyla
    /// (`runningProcessKeys`) ya da yürütülebilir dosya yoluyla (`runningPaths`) verilebilir; ikisi de nil ise
    /// "süreç kapanınca" kurallarına dokunulmaz.
    public static func pruneExpired(_ rules: [Rule], now: Date = Date(), runningProcessKeys: Set<String>? = nil, runningPaths: Set<String>? = nil) -> [Rule] {
        rules.filter { rule in
            if rule.isExpired(at: now) { return false }
            guard rule.lifetime == .untilQuit else { return true }
            if let running = runningProcessKeys, !running.contains(rule.process.matchKey) { return false }
            if let paths = runningPaths, !rule.process.path.isEmpty, !paths.contains(rule.process.path) { return false }
            return true
        }
    }

    /// Oturum kuralları ("yeniden başlatılana dek", "süreç kapanınca"): Mac son açıldığından önce oluşturulanlar gider.
    /// Açılış anı bilinmiyorsa (ya da `bootTime` verilmezse) hepsi gider. Uygulamanın ya da uzantının yeniden
    /// başlaması bu kuralları silmez.
    public static func pruneSessionRules(_ rules: [Rule], bootTime: Date? = SystemClock.bootTime()) -> [Rule] {
        rules.filter { rule in
            guard rule.lifetime.isSession else { return true }
            guard let bootTime else { return false }
            return rule.createdAt >= bootTime
        }
    }

    /// Oturum kapanıyor: "oturum kapanana dek" ve "süreç kapanınca" kuralları gider; "yeniden başlatılana dek"
    /// kuralları Mac yeniden başlayana dek kalır.
    public static func pruneAtLogout(_ rules: [Rule]) -> [Rule] {
        rules.filter { $0.lifetime != .untilLogout && $0.lifetime != .untilQuit }
    }

    /// Aynı şeyi söyleyen kuralların ikincileri (kural eşitliği denetimi).
    public static func duplicates(in rules: [Rule]) -> [Rule] {
        var seen: Set<Rule.Signature> = []
        return rules.filter { !seen.insert($0.signature).inserted }
    }

    /// İçe aktarılan kuralları var olanlarla birleştirir; aynı imzalı kurallar yinelenmez. Döndürülen sayı eklenen kuraldır.
    /// İçe aktarırken çakışmaların çözümü. Çakışma: aynı süreç, yön, protokol, bağlantı noktaları, karşı uç ve profil
    /// (karar farklı olabilir).
    public enum MergeStrategy: String, CaseIterable, Sendable {
        /// Çakışan içe aktarılan kural atlanır (varsayılan).
        case keepExisting
        /// Çakışan mevcut kural içe aktarılanla değiştirilir.
        case preferImported
        /// Kullanıcı kuralları (fabrika, engel listesi ve kimlik denetimi dışındakiler) tümüyle içe aktarılanlarla değişir.
        case replace
    }

    public struct MergeReport: Equatable, Sendable {
        public var added = 0
        public var replaced = 0
        public var removed = 0
    }

    static func conflictKey(_ rule: Rule) -> String {
        let s = rule.signature
        return [s.processKey, s.direction.rawValue, String(s.ipProtocol.rawValue), s.ports.text, s.localPorts.text, String(describing: s.remote),
                s.extraRemotes.map { String(describing: $0) }.joined(separator: ","), s.profileID?.uuidString ?? "", s.codeHash ?? "", s.viaKey ?? "", s.user ?? ""].joined(separator: "|")
    }

    public static func merge(_ imported: [Rule], into rules: inout [Rule], approved: Bool, strategy: MergeStrategy) -> MergeReport {
        var report = MergeReport()
        let replaceable: (Rule) -> Bool = { $0.origin != .factory && $0.origin != .blocklist && $0.origin != .identityCheck }
        if strategy == .replace {
            report.removed = rules.filter(replaceable).count
            rules.removeAll(where: replaceable)
        }
        var existing: [String: Int] = [:]
        for (index, rule) in rules.enumerated() where existing[conflictKey(rule)] == nil { existing[conflictKey(rule)] = index }
        var removals: Set<UUID> = []
        for var rule in imported {
            rule.id = UUID()
            rule.isApproved = approved
            if rule.origin == .factory { rule.origin = .user }
            let key = conflictKey(rule)
            if let index = existing[key] {
                guard strategy == .preferImported, replaceable(rules[index]), rules[index].signature != rule.signature else { continue }
                removals.insert(rules[index].id)
                report.replaced += 1
            } else {
                report.added += 1
            }
            existing[key] = rules.count
            rules.append(rule)
        }
        rules.removeAll { removals.contains($0.id) }
        return report
    }

    public static func merge(_ imported: [Rule], into rules: inout [Rule], approved: Bool) -> Int {
        var signatures = Set(rules.map(\.signature))
        var added = 0
        for var rule in imported where signatures.insert(rule.signature).inserted {
            rule.id = UUID()
            rule.isApproved = approved
            if rule.origin == .factory { rule.origin = .user }
            rules.append(rule)
            added += 1
        }
        return added
    }

    /// Bir engel listesinin kurallarını yeniden yazar: eskiler silinir, yeniler eklenir. Listede kalan girdilerin
    /// kimliği, onayı, oluşturulma anı, kullanım sayacı, son kullanımı ve notu korunur (açık/kapalı durumunu yeni
    /// kurallar getirir: liste durumu ve kullanıcının kapattığı girdiler).
    public static func replaceGroup(_ groupID: UUID, with fresh: [Rule], in rules: inout [Rule]) {
        var previous: [Rule.Signature: Rule] = [:]
        for rule in rules where rule.groupID == groupID { previous[rule.signature] = rule }
        rules.removeAll { $0.groupID == groupID }
        rules.append(contentsOf: fresh.map { rule in
            var rule = rule
            guard let old = previous[rule.signature] else { return rule }
            rule.id = old.id
            rule.isApproved = rule.isApproved || old.isApproved
            rule.createdAt = old.createdAt
            rule.useCount = old.useCount
            rule.lastUsedAt = old.lastUsedAt
            if rule.notes.isEmpty { rule.notes = old.notes }
            return rule
        })
    }

    /// Kural grubu seçenekleri: `rejectAllow` izin kurallarını atar; `newDisabled` daha önce grupta olmayan (imzası
    /// yeni) kuralları kapalı ekler.
    public static func applyGroupPolicy(_ fresh: [Rule], previous: [Rule], newDisabled: Bool, rejectAllow: Bool) -> [Rule] {
        let known = Set(previous.map(\.signature))
        return fresh.compactMap { rule in
            if rejectAllow, rule.action == .allow { return nil }
            var rule = rule
            if newDisabled, !previous.isEmpty, !known.contains(rule.signature) { rule.isEnabled = false }
            return rule
        }
    }

    /// Kullanım bilgisini günceller.
    public static func recordUse(of ruleID: UUID, in rules: inout [Rule], at date: Date = Date()) {
        guard let index = rules.firstIndex(where: { $0.id == ruleID }) else { return }
        rules[index].lastUsedAt = PreciseDate.rounded(date)
        rules[index].useCount += 1
    }
}

/// Paravan ile gelen fabrika kuralları: macOS'un çalışması için gerekli yerel trafik ve Apple hizmetleri. Kilitlidir;
/// kullanıcı kapatabilir ama silemez.
public enum FactoryRules {
    /// Sabit kimlikler: her açılışta aynı kural aynı kimliği taşır (kullanıcı kapatmışsa kapalı kalır).
    static func id(_ seed: String) -> UUID {
        // Belirleyici UUID: ad alanı sabit, seed'den türetilir.
        var hash: UInt64 = 1469598103934665603
        for byte in seed.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let high = hash, low = hash &* 6364136223846793005 &+ 1442695040888963407
        var bytes = withUnsafeBytes(of: high.bigEndian) { Array($0) } + withUnsafeBytes(of: low.bigEndian) { Array($0) }
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    public static let all: [Rule] = [
        Rule(id: id("local-out"), process: .anyProcess, action: .allow, direction: .outgoing, remote: .localNetwork, origin: .factory, createdAt: .distantPast),
        Rule(id: id("local-in"), process: .anyProcess, action: .allow, direction: .incoming, remote: .localNetwork, origin: .factory, createdAt: .distantPast),
        Rule(id: id("icmp"), process: .anyProcess, action: .allow, direction: .any, ipProtocol: .icmp, origin: .factory, createdAt: .distantPast),
        Rule(id: id("icmp6"), process: .anyProcess, action: .allow, direction: .any, ipProtocol: .icmpv6, origin: .factory, createdAt: .distantPast),
        Rule(id: id("mdns"), process: .anyProcess, action: .allow, direction: .any, ipProtocol: .udp, ports: .single(5353), remote: .broadcastMulticast, origin: .factory, createdAt: .distantPast),
        Rule(id: id("dhcp"), process: .anyProcess, action: .allow, direction: .any, ipProtocol: .udp, ports: .range(67...68), origin: .factory, createdAt: .distantPast),
        Rule(id: id("dns-local"), process: .anyProcess, action: .allow, direction: .outgoing, ports: .single(53), remote: .localNetwork, origin: .factory, createdAt: .distantPast),
        Rule(id: id("apple-system"), process: .anyAppleProcess, action: .allow, direction: .outgoing, remote: .domain("apple.com"), origin: .factory, createdAt: .distantPast),
        Rule(id: id("icloud"), process: .anyAppleProcess, action: .allow, direction: .outgoing, remote: .domain("icloud.com"), origin: .factory, createdAt: .distantPast),
    ]

    /// Var olan listeye eksik fabrika kurallarını ekler; kullanıcının kapattıkları korunur.
    public static func ensure(in rules: inout [Rule]) {
        let existing = Set(rules.map(\.id))
        for rule in all where !existing.contains(rule.id) { rules.append(rule) }
    }
}

/// Tarihler milisaniye hassasiyetinde saklanır: `Rule` tarihleri oluşturulurken milisaniyeye yuvarlanır, belge ve XPC
/// yükleri Unix milisaniyesi (tam sayı) yazar; böylece kodlama-çözme kayıpsızdır. ISO 8601 metinleri de okunur.
public enum PreciseDate {
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// Milisaniyeye yuvarlanmış tarih.
    public static func rounded(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }

    /// Geçerli tarih aralığı: `Date.distantPast` … `Date.distantFuture`. Dışındaki (bozuk) değerler sınıra çekilir;
    /// sonlu olmayan değerler `distantPast` olur.
    public static func clamped(seconds: Double) -> Double {
        let low = Date.distantPast.timeIntervalSince1970, high = Date.distantFuture.timeIntervalSince1970
        guard seconds.isFinite else { return low }
        return min(max(seconds, low), high)
    }

    /// Tarihin Unix milisaniyesi; aralık dışı değerlerde çökmez (sınıra çekilir).
    public static func milliseconds(_ date: Date) -> Int64 {
        Int64((clamped(seconds: date.timeIntervalSince1970) * 1000).rounded())
    }

    public static let encoding = JSONEncoder.DateEncodingStrategy.custom { date, encoder in
        var container = encoder.singleValueContainer()
        try container.encode(milliseconds(date))
    }

    /// Sayı → tarih. Mutlak değeri 1e11'den büyük sayılar milisaniyedir, küçükler eski saniye değerleri. İşaretten
    /// bağımsızdır: 1970 öncesi tarihler (ör. fabrika kurallarındaki `distantPast`) eskiden saniye sanılıp her
    /// kaydetmede 1000 katına çıkıyordu; böyle bozulmuş değerler de aralığa çekilerek onarılır.
    public static func date(fromNumber number: Double) -> Date {
        Date(timeIntervalSince1970: clamped(seconds: abs(number) > 1e11 ? number / 1000 : number))
    }

    public static let decoding = JSONDecoder.DateDecodingStrategy.custom { decoder in
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            return date(fromNumber: number)
        }
        let text = try container.decode(String.self)
        if let date = fractional.date(from: text) ?? plain.date(from: text) { return date }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date: \(text)")
    }
}

/// Kullanıcının kurallarını düzenlediği yerel grup ("İş", "Oyunlar"). Kurallar `Rule.folderID` ile bağlanır; grup
/// açılıp kapatılınca üyelerinin hepsi birlikte açılır ya da kapanır.
public struct RuleFolder: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Kullanıcının açıklaması (eski belgelerde yok: boş).
    public var notes: String
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, notes: String = "", createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.notes = notes
        self.createdAt = PreciseDate.rounded(createdAt)
    }

    private enum CodingKeys: String, CodingKey { case id, name, notes, createdAt }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

/// Kural dosyasının yazma sırası. Belge (engel listesi girdileriyle birlikte) tek dosyaya yazılır ve büyük listelerde
/// uzun sürer (150 000 kuralda 2,6 sn, 112 MB); bu yüzden ana iş parçacığının dışında yazılır ve art arda gelen
/// kayıtlardan yalnızca en yenisi diske gider. Bütün yazmalar tek sırada yapılır: eski bir kayıt yenisinin üzerine
/// yazamaz.
public final class RuleSaveQueue: Sendable {
    private let write: @Sendable (RuleDocument) throws -> Void
    private let queue = DispatchQueue(label: "com.babadogantech.paravan.rule-save", qos: .userInitiated)
    /// En son istenen kaydın numarası; sıradaki daha eski kayıtlar yazılmaz.
    private let latest = OSAllocatedUnfairLock(initialState: 0)

    public init(write: @escaping @Sendable (RuleDocument) throws -> Void) {
        self.write = write
    }

    public convenience init(store: RuleStore) {
        self.init(write: { try store.save($0) })
    }

    /// Şimdiye dek istenen kayıt sayısı (testler sıradaki kaydı bekler).
    var requestedSaves: Int { latest.withLock { $0 } }

    private func nextTicket() -> Int {
        latest.withLock { value -> Int in
            value += 1
            return value
        }
    }

    /// Arka planda yazar ve yazma bitince (ya da daha yeni bir kayıt istendiği için atlanınca) döner.
    public func save(_ document: RuleDocument) async throws {
        let ticket = nextTicket()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                guard latest.withLock({ $0 }) == ticket else {
                    continuation.resume()
                    return
                }
                do {
                    try write(document)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Hemen yazar ve bitene kadar bekler (çıkış). Sıradaki eski kayıtlar atlanır; süren yazma önce biter.
    public func saveNow(_ document: RuleDocument) throws {
        _ = nextTicket()
        try queue.sync { try write(document) }
    }

    /// Sıradaki kayıtları atlar ve süren yazma bitene kadar bekler (veri klasörü silinmeden önce).
    public func discardPending() {
        _ = nextTicket()
        queue.sync {}
    }
}
