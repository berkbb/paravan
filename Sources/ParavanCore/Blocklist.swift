// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Abone olunan engel listesi ya da kural grubu. İndirilen metin `BlocklistParser` ile kurallara çevrilir; kurallar
/// `groupID`siyle bu listeye bağlanır ve liste kapatılınca birlikte devre dışı kalır.
public struct Blocklist: Codable, Identifiable, Hashable, Sendable {
    public enum Format: String, Codable, CaseIterable, Sendable {
        /// Dosyadan sezilir.
        case automatic
        /// `0.0.0.0 alan.adi` / `127.0.0.1 alan.adi` satırları.
        case hosts
        /// Satır başına bir alan adı.
        case domains
        /// `||alan.adi^` biçimi (Adblock Plus / uBlock listeleri; yalnızca alan adı kuralları alınır).
        case adblock
        /// Paravan'ın kendi kural dışa aktarımı (JSON).
        case paravanRules
    }

    public enum UpdateInterval: String, Codable, CaseIterable, Sendable {
        case daily, weekly, monthly, never

        public var seconds: TimeInterval? {
            switch self {
            case .daily: 24 * 3600
            case .weekly: 7 * 24 * 3600
            case .monthly: 30 * 24 * 3600
            case .never: nil
            }
        }
    }

    public var id: UUID
    public var name: String
    public var url: URL
    public var format: Format
    public var updateInterval: UpdateInterval
    public var isEnabled: Bool
    public var lastUpdated: Date?
    public var lastError: String?
    public var entryCount: Int
    /// Liste "herhangi bir süreç" için mi (engel listesi) yoksa kendi süreçlerini mi tanımlıyor (kural grubu)?
    public var isRuleGroup: Bool
    /// Yerleşik (Paravan ile gelen) öneri; URL'si değiştirilemez.
    public var isBuiltin: Bool
    /// Kullanıcının kapattığı girdiler (alan adı, ana makine ya da adres; yanlış alarmlar). Güncellemede ve liste
    /// açılıp kapanınca kapalı kalırlar.
    public var disabledEntries: [String]
    /// Kuruluşun yapılandırma profiliyle (MDM) dağıttığı liste: kullanıcı kaldıramaz ve kapatamaz.
    public var isManaged: Bool
    /// Yalnızca işaretleyen liste: girdileri engellemez, eşleşen bağlantılar izleyicide işaretlenir (ve bildirilir).
    public var isWatchlist: Bool
    /// Listenin kuralları süzgece katılıyor mu?
    public var blocks: Bool { isEnabled && !isWatchlist }
    /// Kural grubu seçeneği: güncellemeyle gelen yeni kurallar kapalı eklenir (kullanıcı inceleyip açar).
    public var addsNewRulesDisabled: Bool
    /// Kural grubu seçeneği: gruptan gelen izin kuralları hiç eklenmez (yalnızca ret kuralları).
    public var rejectsAllowRules: Bool

    public init(
        id: UUID = UUID(), name: String, url: URL, format: Format = .automatic, updateInterval: UpdateInterval = .weekly,
        isEnabled: Bool = true, lastUpdated: Date? = nil, lastError: String? = nil, entryCount: Int = 0, isRuleGroup: Bool = false,
        isBuiltin: Bool = false, disabledEntries: [String] = [], isManaged: Bool = false, isWatchlist: Bool = false
    ) {
        self.isWatchlist = isWatchlist
        self.isManaged = isManaged
        addsNewRulesDisabled = false
        rejectsAllowRules = false
        self.id = id
        self.name = name
        self.url = url
        self.format = format
        self.updateInterval = updateInterval
        self.isEnabled = isEnabled
        self.lastUpdated = lastUpdated
        self.lastError = lastError
        self.entryCount = entryCount
        self.isRuleGroup = isRuleGroup
        self.isBuiltin = isBuiltin
        self.disabledEntries = disabledEntries
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, url, format, updateInterval, isEnabled, lastUpdated, lastError, entryCount, isRuleGroup, isBuiltin, disabledEntries, isManaged, isWatchlist
        case addsNewRulesDisabled, rejectsAllowRules
    }

    /// Eski belgelerde bulunmayan alanlar varsayılanlarını alır.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        url = try container.decode(URL.self, forKey: .url)
        format = try container.decodeIfPresent(Format.self, forKey: .format) ?? .automatic
        updateInterval = try container.decodeIfPresent(UpdateInterval.self, forKey: .updateInterval) ?? .weekly
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        lastUpdated = try container.decodeIfPresent(Date.self, forKey: .lastUpdated)
        lastError = try container.decodeIfPresent(String.self, forKey: .lastError)
        entryCount = try container.decodeIfPresent(Int.self, forKey: .entryCount) ?? 0
        isRuleGroup = try container.decodeIfPresent(Bool.self, forKey: .isRuleGroup) ?? false
        isBuiltin = try container.decodeIfPresent(Bool.self, forKey: .isBuiltin) ?? false
        disabledEntries = try container.decodeIfPresent([String].self, forKey: .disabledEntries) ?? []
        isManaged = try container.decodeIfPresent(Bool.self, forKey: .isManaged) ?? false
        isWatchlist = try container.decodeIfPresent(Bool.self, forKey: .isWatchlist) ?? false
        addsNewRulesDisabled = try container.decodeIfPresent(Bool.self, forKey: .addsNewRulesDisabled) ?? false
        rejectsAllowRules = try container.decodeIfPresent(Bool.self, forKey: .rejectsAllowRules) ?? false
    }

    /// Engel listesi kuralının girdisi (kapatma listesindeki anahtar): alan adı, ana makine ya da adres.
    /// Kural grubu kurallarında (karşı ucu "her yer" olanlar dahil) anahtar kuralın imzasından türer.
    public static func entryKey(of rule: Rule) -> String? {
        if rule.process.isAnyProcess, rule.action == .deny, let value = rule.remote.valueText { return value.lowercased() }
        let s = rule.signature
        return ["rule", s.processKey, s.action.rawValue, s.direction.rawValue, String(s.ipProtocol.rawValue), s.ports.text,
                s.localPorts.text, String(describing: s.remote)].joined(separator: "|")
    }

    public func needsUpdate(now: Date = Date()) -> Bool {
        guard isEnabled, let seconds = updateInterval.seconds else { return false }
        guard let lastUpdated else { return true }
        return now.timeIntervalSince(lastUpdated) >= seconds
    }

    /// Yalnızca https (ve yerel dosya) kaynakları kabul edilir; düz http ile gelen liste yolda değiştirilebilir.
    public static func isAcceptableSource(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return scheme == "https" || (scheme == "file" && url.isFileURL)
    }
}

/// Engel listesi metnini kurallara çevirir.
public enum BlocklistParser {
    public struct Result: Equatable, Sendable {
        public var format: Blocklist.Format
        /// Adlar: hosts biçiminde tam ana makine adları, öteki biçimlerde alan adları (alt alan adlarıyla).
        public var domains: [String]
        /// IP adresleri ve CIDR aralıkları.
        public var addresses: [String] = []
        /// `paravanRules` biçiminde hazır kurallar.
        public var rules: [Rule]
        public var skippedLines: Int
    }

    public static func parse(_ text: String, format: Blocklist.Format) -> Result {
        let resolved = format == .automatic ? detect(text) : format
        switch resolved {
        case .paravanRules:
            // Başka güvenlik duvarlarının kural grubu biçimi (süreçler yol olarak; imza okunmaz).
            if let group = RuleGroupFile.parse(Data(text.utf8)) {
                return Result(format: .paravanRules, domains: [], rules: group.rules, skippedLines: group.skipped)
            }
            let rules = (try? RuleDocument.decode(Data(text.utf8)))?.rules ?? []
            return Result(format: .paravanRules, domains: [], rules: rules, skippedLines: rules.isEmpty ? 1 : 0)
        case .hosts, .domains, .adblock, .automatic:
            var seen: Set<String> = []
            var ordered: [String] = []
            var addresses: [String] = []
            var skipped = 0
            for rawLine in text.split(whereSeparator: \.isNewline) {
                let line = String(rawLine)
                if resolved != .adblock, let address = address(fromLine: line) {
                    if seen.insert(address).inserted { addresses.append(address) }
                    continue
                }
                guard let domain = domain(fromLine: line, format: resolved) else {
                    if !rawLine.trimmingCharacters(in: .whitespaces).isEmpty, !isComment(rawLine) { skipped += 1 }
                    continue
                }
                if seen.insert(domain).inserted { ordered.append(domain) }
            }
            return Result(format: resolved, domains: ordered, addresses: addresses, rules: [], skippedLines: skipped)
        }
    }

    /// İlk anlamlı satırlardan biçimi sezer.
    public static func detect(_ text: String) -> Blocklist.Format {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return .paravanRules }
        for line in trimmed.split(whereSeparator: \.isNewline).prefix(200) where !isComment(line) {
            let content = line.trimmingCharacters(in: .whitespaces)
            if content.isEmpty { continue }
            if content.hasPrefix("||") { return .adblock }
            if content.hasPrefix("0.0.0.0") || content.hasPrefix("127.0.0.1") || content.hasPrefix("::1") || content.hasPrefix("::") {
                return .hosts
            }
            if DomainName.isValid(content) { return .domains }
        }
        return .domains
    }

    static func isComment<S: StringProtocol>(_ line: S) -> Bool {
        let content = line.trimmingCharacters(in: .whitespaces)
        return content.hasPrefix("#") || content.hasPrefix("!") || content.hasPrefix("//") || content.hasPrefix("[")
    }

    /// Tek başına IP adresi ya da CIDR aralığı içeren satır (adres listeleri); hosts satırlarındaki hedef adres değil.
    static func address(fromLine line: String) -> String? {
        guard !isComment(line) else { return nil }
        let content = line.split(separator: "#", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let fields = content.split(whereSeparator: \.isWhitespace)
        guard fields.count == 1 else { return nil }
        let candidate = String(fields[0]).lowercased()
        if candidate.contains("/") { return IPAddress.parseCIDR(candidate) != nil ? candidate : nil }
        guard let value = IPAddress.parse(candidate) else { return nil }
        // Hiçbir yere işaret etmeyen adresler (0.0.0.0, ::) engellenmez.
        return value.bytes.allSatisfy { $0 == 0 } ? nil : candidate
    }

    /// Satırdan alan adı; yorumlar, yerel ana makine adları ve geçersiz adlar nil.
    static func domain(fromLine line: String, format: Blocklist.Format) -> String? {
        guard !isComment(line) else { return nil }
        // Satır içi yorumlar ("alan.adi # açıklama").
        let content = line.split(separator: "#", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard !content.isEmpty else { return nil }
        var candidate: String
        switch format {
        case .hosts:
            let fields = content.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 2, IPAddress.parse(String(fields[0])) != nil else { return nil }
            candidate = String(fields[1])
        case .adblock:
            guard content.hasPrefix("||") else { return nil }
            var body = content.dropFirst(2)
            if let caret = body.firstIndex(of: "^") { body = body[..<caret] }
            // `$` seçenekli ya da yol içeren kurallar alan adı engeli değildir.
            guard !body.contains("/"), !body.contains("$"), !body.contains("*") else { return nil }
            candidate = String(body)
        case .domains, .automatic, .paravanRules:
            let fields = content.split(whereSeparator: \.isWhitespace)
            guard fields.count == 1 else { return nil }
            candidate = String(fields[0])
        }
        candidate = candidate.lowercased()
        let ignored: Set<String> = ["localhost", "localhost.localdomain", "local", "broadcasthost", "ip6-localhost", "ip6-loopback", "0.0.0.0"]
        guard !ignored.contains(candidate), IPAddress.parse(candidate) == nil, DomainName.isValid(candidate), candidate.contains(".") else { return nil }
        return candidate
    }

    /// Ayrıştırma sonucunu kurallara çevirir: hosts biçiminde tam ana makine (alt alan adları engellenmez), öteki
    /// biçimlerde alan adı; adresler ve aralıklar adres kuralı olur. Kullanıcının kapattığı girdiler kapalı gelir.
    public static func rules(for result: Result, blocklist: Blocklist, approved: Bool, now: Date = Date()) -> [Rule] {
        let disabled = Set(blocklist.disabledEntries.map { $0.lowercased() })
        let names: [RemoteSpec] = result.domains.map { result.format == .hosts ? .host($0) : .domain($0) }
        let addresses: [RemoteSpec] = result.addresses.map { $0.contains("/") ? .addressRange($0) : .address($0) }
        return (names + addresses).map { remote in
            var rule = Rule(
                process: .anyProcess, action: .deny, direction: .outgoing, remote: remote, isApproved: approved,
                groupID: blocklist.id, origin: .blocklist, createdAt: now
            )
            rule.isEnabled = blocklist.blocks && !disabled.contains(Blocklist.entryKey(of: rule) ?? "")
            return rule
        }
    }

    /// Alan adlarını "herhangi bir süreç, giden, reddet" kurallarına çevirir.
    public static func rules(for domains: [String], blocklist: Blocklist, approved: Bool, now: Date = Date()) -> [Rule] {
        domains.map { domain in
            Rule(
                process: .anyProcess, action: .deny, direction: .outgoing, remote: .domain(domain), isApproved: approved,
                groupID: blocklist.id, origin: .blocklist, createdAt: now
            )
        }
    }
}
