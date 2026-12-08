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
    /// Okunurken çözülemediği için atlanan kural sayısı (ör. daha yeni bir sürümün yazdığı bilinmeyen alan değeri).
    /// Belgeye yazılmaz; yalnızca okuyan tarafı bilgilendirir.
    public var skippedRules = 0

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
        // Kurallar tek tek çözülür: çözülemeyen bir kural belgenin tamamını okunmaz yapmaz, atlanır ve sayılır.
        let lossy = try container.decodeIfPresent(LossyRules.self, forKey: .rules) ?? LossyRules()
        rules = lossy.rules
        skippedRules = lossy.skipped
        profiles = try container.decodeIfPresent([Profile].self, forKey: .profiles) ?? []
        blocklists = try container.decodeIfPresent([Blocklist].self, forKey: .blocklists) ?? []
        activeProfileID = try container.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        profileSwitching = try container.decodeIfPresent(ProfileSwitching.self, forKey: .profileSwitching) ?? ProfileSwitching()
        expiredRules = try container.decodeIfPresent(LossyRules.self, forKey: .expiredRules)?.rules ?? []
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
        // Yalnızca kural dizisi içeren dışa aktarımlar da kabul edilir. Hiçbir öğesi kural olmayan dizi kural dosyası
        // sayılmaz (hata olarak bildirilir).
        if let lossy = try? decoder().decode(LossyRules.self, from: data), !lossy.rules.isEmpty || lossy.skipped == 0 {
            var document = RuleDocument(rules: lossy.rules)
            document.skippedRules = lossy.skipped
            return document
        }
        return try decoder().decode(RuleDocument.self, from: data)
    }
}

/// Tek tek çözülen kural dizisi: çözülemeyen öğe atlanır ve sayılır, ötekiler okunur. Böylece tek bir kural (ör. bu
/// sürümün tanımadığı bir süre türü) kullanıcının bütün kurallarını okunmaz kılmaz.
struct LossyRules: Decodable {
    var rules: [Rule] = []
    var skipped = 0

    /// Çözülemeyen öğeyi tüketir (içeriğine bakmadan); dizinin sonraki öğesine geçilir.
    private struct Ignored: Decodable {
        init(from decoder: any Decoder) throws {}
    }

    init() {}

    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        while !container.isAtEnd {
            if let rule = try? container.decode(Rule.self) {
                rules.append(rule)
            } else {
                _ = try container.decode(Ignored.self)
                skipped += 1
            }
        }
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

    /// Yalnızca bütünüyle okunan belge (komut satırı aracı okuduğunu geri yazar: çözülemeyen kuralları atlanmış bir
    /// belgeyi yazsaydı o kurallar sessizce silinirdi). Kısmen okunan belge için `loadResult()`.
    public func load() -> RuleDocument? {
        if case .loaded(let document, _) = loadResult(), document.skippedRules == 0 { return document }
        return nil
    }

    /// Okuma sonucu: dosyanın hiç olmaması ile var olup okunamaması ayrı durumlardır (ikincisinde kullanıcının kuralları
    /// dosyadadır ve üzerine yazılmamalıdır).
    public enum LoadResult: Equatable, Sendable {
        /// Ne kural dosyası ne de önceki kopyası var (ilk açılış).
        case missing
        /// Belge okundu; `fromPreviousCopy`: asıl dosya okunamadı, önceki kopya (`.bak`) kullanıldı.
        case loaded(RuleDocument, fromPreviousCopy: Bool)
        /// Dosya (ya da önceki kopyası) var ama hiçbiri okunamıyor.
        case unreadable
    }

    public func loadResult() -> LoadResult {
        var found = false
        for (index, url) in [fileURL, fileURL.appendingPathExtension("bak")].enumerated() {
            // Var olup okunamayan dosya (ör. izinleri değiştirilmiş) yok sayılmaz: kullanıcının kuralları oradadır ve ilk
            // kayıt önceki kopyayı silip dosyanın yerine yenisini yazardı.
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                if FileManager.default.fileExists(atPath: url.path) {
                    found = true
                    AppLog.shared.warning(.rules, "Rule file exists but could not be opened", detail: url.lastPathComponent)
                }
                continue
            }
            guard !data.isEmpty else { continue }
            found = true
            if let document = try? RuleDocument.decode(data) { return .loaded(document, fromPreviousCopy: index > 0) }
            AppLog.shared.warning(.rules, "Rule file could not be read; trying the previous copy", detail: url.lastPathComponent)
        }
        return found ? .unreadable : .missing
    }

    /// Okunamayan kural dosyasının (ve istenirse önceki kopyasının) zaman damgalı bir kopyasını saklar. Özgün dosyalar
    /// yerinde kalır: kullanıcı karar vermeden uygulama kapanırsa bir sonraki açılışta yine okunamaz olarak bulunur
    /// (yerinden taşınsaydı "dosya yok" sayılıp sessizce fabrika kurallarıyla açılırdı). Dönen değer saklanan kopyalardır.
    @discardableResult
    public func keepCopiesOfUnreadable(includingPreviousCopy: Bool, now: Date = Date()) -> [URL] {
        let sources = includingPreviousCopy ? [fileURL, fileURL.appendingPathExtension("bak")] : [fileURL]
        return sources.compactMap { keepCopy(of: $0, suffix: "unreadable", now: now) }
    }

    /// Okunan belgede atlanan kurallar varsa özgün dosyanın kopyasını saklar (atlanan kurallar ilk kayıtta dosyadan
    /// silineceği için). Kopyalanamazsa nil.
    @discardableResult
    public func keepCopyOfPartlyReadFile(fromPreviousCopy: Bool, now: Date = Date()) -> URL? {
        keepCopy(of: fromPreviousCopy ? fileURL.appendingPathExtension("bak") : fileURL, suffix: "partly-read", now: now)
    }

    /// `kaynak.<ek>-<zaman damgası>` adıyla, var olan hiçbir dosyanın üzerine yazmadan kopyalar (0600). Aynı içerikli
    /// bir kopya zaten varsa yenisi yazılmaz, o döner: okunamayan dosya her açılışta yeniden kopyalanıp klasörü
    /// doldurmaz. Kopyalar hiç silinmez (her biri kullanıcının kurallarının tek kopyası olabilir); yalnızca içerik
    /// değiştiğinde yeni kopya eklenir.
    private func keepCopy(of source: URL, suffix: String, now: Date) -> URL? {
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        if let existing = existingCopy(of: source, suffix: suffix) { return existing }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let stamp = suffix + "-" + formatter.string(from: now)
        var target = source.appendingPathExtension(stamp)
        var attempt = 1
        while FileManager.default.fileExists(atPath: target.path) {
            attempt += 1
            target = source.appendingPathExtension("\(stamp)-\(attempt)")
        }
        do {
            try FileManager.default.copyItem(at: source, to: target)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            return target
        } catch {
            AppLog.shared.error(.rules, "A copy of the rule file could not be kept", detail: error.localizedDescription)
            return nil
        }
    }

    /// Kaynakla bayt bayt aynı, daha önce saklanmış kopya (`kaynak.<ek>-…`).
    private func existingCopy(of source: URL, suffix: String) -> URL? {
        let prefix = source.lastPathComponent + "." + suffix + "-"
        let folder = source.deletingLastPathComponent()
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
              let content = try? Data(contentsOf: source) else { return nil }
        for name in names.sorted() where name.hasPrefix(prefix) {
            let candidate = folder.appendingPathComponent(name)
            if let data = try? Data(contentsOf: candidate), data == content { return candidate }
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
    public static func pruneSessionRules(_ rules: [Rule], bootTime: Date? = SystemClock.bootTime(), now: Date = Date()) -> [Rule] {
        rules.compactMap { rule in
            guard rule.lifetime.isSession else { return rule }
            guard let bootTime, rule.createdAt >= bootTime else { return nil }
            // Bir dakikalık pay saat kayması ve yuvarlama içindir.
            if rule.createdAt <= now.addingTimeInterval(60) { return rule }
            // Saat geri alındıysa (ör. ağ saatiyle düzeltme) bu oturumun kuralı "gelecekte" görünür: `sessionClockStepLimit`
            // içindeyse kalır ve oluşturulma anı şimdiye çekilir (sonraki budamalarda yine geleceğe düşmez, bir sonraki
            // açılışta gider). Daha ilerideki oturum kuralı bu oturumdan olamaz (elle yazılmış dosya): her açılıştan sağ
            // çıkmasın diye gider.
            guard rule.createdAt <= now.addingTimeInterval(sessionClockStepLimit) else { return nil }
            var copy = rule
            copy.createdAt = PreciseDate.rounded(now)
            return copy
        }
    }

    /// Saatin geri alınmasına oturum kurallarında tanınan pay (saniye): bir gün.
    static let sessionClockStepLimit: TimeInterval = 24 * 60 * 60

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
        /// Süreç kimliği güvenle eşlenemediği için alınmayan kurallar (`importedIdentity`).
        public var skipped = 0
    }

    static func conflictKey(_ rule: Rule) -> String {
        let s = rule.signature
        return [s.processKey, s.direction.rawValue, String(s.ipProtocol.rawValue), s.ports.text, s.localPorts.text, String(describing: s.remote),
                s.extraRemotes.map { String(describing: $0) }.joined(separator: ","), s.profileID?.uuidString ?? "", s.codeHash ?? "", s.viaKey ?? "", s.user ?? ""].joined(separator: "|")
    }

    /// İçe aktarılan kural dosyadaki kökenine, grubuna ve sayaçlarına güvenilmeden eklenir: her zaman kullanıcı kuralıdır
    /// (kural listelerinde görünür, engel listesi girdisi gibi gizlenemez ve kimlik denetimi önceliğini alamaz), hiçbir
    /// listeye ya da kural grubuna bağlı değildir, kullanım bilgisi sıfırdır ve gelecekte oluşturulmuş olamaz. Süreç
    /// kimliği (ve aracı süreç), kimlik düzeyi ve klasör kuralının genişliği `importedScope` ile denetlenir. Kimlik
    /// güvenle eşlenemiyorsa ya da klasör fazla genişse nil (kural alınmaz).
    static func imported(_ rule: Rule, approved: Bool, now: Date = Date()) -> Rule? {
        guard var rule = importedScope(rule) else { return nil }
        rule.id = UUID()
        rule.isApproved = approved
        rule.origin = .user
        rule.groupID = nil
        rule.useCount = 0
        rule.lastUsedAt = nil
        if rule.createdAt > now { rule.createdAt = PreciseDate.rounded(now) }
        return rule
    }

    /// İçe aktarılan süreç kimliği. Takımsız imza tanımlayıcısı tek başına kimlik değildir: ad-hoc imzayla herkes kendine
    /// her tanımlayıcıyı verebilir. Bu yüzden takımsız, Apple dışı ve kod sağlaması olmayan kimlik:
    /// - "com.apple." tanımlayıcısıysa Apple kodu sayılır (`RuleGroupFile.process` gibi): yalnızca gerçek Apple koduna uyar;
    /// - değilse yola döner (tanımlayıcı ve paket kimliği atılır; ikisi de programın kendi beyanıdır);
    /// - yol da yoksa eşlenemez: nil (aksi hâlde "herhangi bir süreç" kuralına dönüşürdü).
    /// Kod sağlaması olan ad-hoc kimlik aynı derlemeye uyar ve olduğu gibi kalır. Boş takım alanı takımsız sayılır.
    /// İmza tanımlayıcısı olmayan kimlik imzasız program kimliğidir: Apple işareti atılır (imzasız kural yalnızca yola ve
    /// paket kimliğine bakar, işaret bir şey denetlemez); dosya özeti yoksa paket kimliği de atılır (programın kendi
    /// beyanıdır, aynı kimliği bildiren her imzasız programa uyardı) ve yol gerekir. "Herhangi bir süreç" ve "herhangi
    /// bir Apple süreci" olduğu gibi kalır.
    static func importedIdentity(_ identity: ProcessIdentity) -> ProcessIdentity? {
        var identity = identity
        if identity.teamIdentifier?.isEmpty == true { identity.teamIdentifier = nil }
        if identity.isAnyProcess || identity.isAnyAppleProcess { return identity }
        if (identity.signingIdentifier ?? "").isEmpty {
            identity.isAppleSystem = false
            if (identity.fileHash ?? "").isEmpty { identity.bundleIdentifier = nil }
            return identity.path.isEmpty ? nil : identity
        }
        guard let signing = identity.signingIdentifier, identity.teamIdentifier == nil, !identity.isAppleSystem,
              (identity.codeHash ?? "").isEmpty else { return identity }
        if signing.lowercased().hasPrefix("com.apple.") {
            identity.isAppleSystem = true
            return identity
        }
        guard !identity.path.isEmpty else { return nil }
        identity.signingIdentifier = nil
        identity.bundleIdentifier = nil
        return identity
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
        for candidate in imported {
            guard let rule = Self.imported(candidate, approved: approved) else {
                report.skipped += 1
                continue
            }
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
        for candidate in imported {
            guard let rule = Self.imported(candidate, approved: approved), signatures.insert(rule.signature).inserted else { continue }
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
        // Doygun toplama: dosyadan gelen en büyük sayaç değeri uygulamayı çökertemez.
        if rules[index].useCount < Int.max { rules[index].useCount += 1 }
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

    /// DHCP: istemci yayın adresine (255.255.255.255) sorar, yenilemeleri yerel ağdaki sunucuya gönderir. Kural bu iki
    /// hedefle sınırlıdır; "her yer" olsaydı herhangi bir süreç UDP 67-68 üzerinden internete veri çıkarabilirdi.
    static let dhcp: Rule = {
        var rule = Rule(id: id("dhcp"), process: .anyProcess, action: .allow, direction: .any, ipProtocol: .udp, ports: .range(67...68), origin: .factory, createdAt: .distantPast)
        rule.setRemotes([.localNetwork, .broadcast])
        return rule
    }()

    public static let all: [Rule] = [
        Rule(id: id("local-out"), process: .anyProcess, action: .allow, direction: .outgoing, remote: .localNetwork, origin: .factory, createdAt: .distantPast),
        Rule(id: id("local-in"), process: .anyProcess, action: .allow, direction: .incoming, remote: .localNetwork, origin: .factory, createdAt: .distantPast),
        Rule(id: id("icmp"), process: .anyProcess, action: .allow, direction: .any, ipProtocol: .icmp, origin: .factory, createdAt: .distantPast),
        Rule(id: id("icmp6"), process: .anyProcess, action: .allow, direction: .any, ipProtocol: .icmpv6, origin: .factory, createdAt: .distantPast),
        Rule(id: id("mdns"), process: .anyProcess, action: .allow, direction: .any, ipProtocol: .udp, ports: .single(5353), remote: .broadcastMulticast, origin: .factory, createdAt: .distantPast),
        dhcp,
        Rule(id: id("dns-local"), process: .anyProcess, action: .allow, direction: .outgoing, ports: .single(53), remote: .localNetwork, origin: .factory, createdAt: .distantPast),
        Rule(id: id("apple-system"), process: .anyAppleProcess, action: .allow, direction: .outgoing, remote: .domain("apple.com"), origin: .factory, createdAt: .distantPast),
        Rule(id: id("icloud"), process: .anyAppleProcess, action: .allow, direction: .outgoing, remote: .domain("icloud.com"), origin: .factory, createdAt: .distantPast),
    ]

    /// Saklanan fabrika kuralını güncel tanımıyla döndürür: kapsam alanları (süreç, karar, yön, protokol, bağlantı
    /// noktaları, karşı uçlar, koşullar, öncelik) tanımdan gelir; açık/kapalı durumu, onay, sayaçlar ve not saklanan
    /// kuraldan. Fabrika kuralı değilse ya da tanımı yoksa kural aynen döner. Kural çözülürken uygulanır: eski
    /// belgelerdeki (ve kilit kopyasındaki) fabrika kuralları böylece aynı biçimde yeni tanıma (ör. yerel ağ ve yayınla
    /// sınırlı DHCP) taşınır.
    public static func canonical(_ rule: Rule) -> Rule {
        guard rule.origin == .factory, let definition = all.first(where: { $0.id == rule.id }) else { return rule }
        var copy = rule
        copy.process = definition.process
        copy.action = definition.action
        copy.direction = definition.direction
        copy.ipProtocol = definition.ipProtocol
        copy.ports = definition.ports
        copy.localPorts = definition.localPorts
        copy.remote = definition.remote
        copy.extraRemotes = definition.extraRemotes
        copy.isPriority = definition.isPriority
        copy.via = definition.via
        copy.user = definition.user
        copy.identityLevel = definition.identityLevel
        copy.includesChildren = definition.includesChildren
        copy.profileID = definition.profileID
        return copy
    }

    /// Fabrika kökenli ama kimliği hiçbir fabrika tanımında olmayan kural (elle yazılmış dosya ya da artık olmayan bir
    /// tanım) kullanıcı kuralına iner: kilitli değildir, silinebilir, onaysız işaretlenir ve imzasız kod ile ağ araçları
    /// istisnalarına tabidir. Tanımlı fabrika kuralı ve fabrika kökenli olmayan kural aynen döner. Kural çözülürken
    /// uygulanır; belge dışından gelen kurallar için de çağrılabilir.
    public static func demotedIfUnknown(_ rule: Rule) -> Rule {
        guard rule.origin == .factory, !all.contains(where: { $0.id == rule.id }) else { return rule }
        var copy = rule
        copy.origin = .user
        copy.isApproved = false
        return copy
    }

    /// Var olan listeye eksik fabrika kurallarını ekler; kullanıcının kapattıkları korunur. Bir fabrika kimliğini taşıyan
    /// ama fabrika kökenli olmayan kural (bu tanımı bilmeyen eski bir sürüm onu kullanıcı kuralına indirmişti: sürüm
    /// düşürülüp yeniden yükseltildi) fabrika kuralının yerini tutmaz: tanımla aynı şeyi söylüyorsa yeniden fabrika
    /// kuralı olur (açık/kapalı durumu, sayaçları ve notu kalır), değiştirilmişse yeni bir kimlikle kullanıcı kuralı
    /// olarak kalır ve fabrika kuralı ayrıca eklenir.
    public static func ensure(in rules: inout [Rule]) {
        var restoredIDs = Set(rules.filter { $0.origin == .factory }.map(\.id))
        for index in rules.indices where rules[index].origin != .factory {
            guard let definition = all.first(where: { $0.id == rules[index].id }) else { continue }
            let rule = rules[index]
            if rule.origin == .user, rule.signature == definition.signature, rule.isPriority == definition.isPriority,
               rule.lifetime == definition.lifetime, rule.expiresAt == nil, restoredIDs.insert(rule.id).inserted {
                var restored = rule
                restored.origin = .factory
                restored.isApproved = definition.isApproved
                rules[index] = canonical(restored)
            } else {
                rules[index].id = UUID()
            }
        }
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
