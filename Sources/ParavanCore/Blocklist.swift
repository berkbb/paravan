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

    public init(
        id: UUID = UUID(), name: String, url: URL, format: Format = .automatic, updateInterval: UpdateInterval = .weekly,
        isEnabled: Bool = true, lastUpdated: Date? = nil, lastError: String? = nil, entryCount: Int = 0, isRuleGroup: Bool = false,
        isBuiltin: Bool = false
    ) {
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
        public var domains: [String]
        /// `paravanRules` biçiminde hazır kurallar.
        public var rules: [Rule]
        public var skippedLines: Int
    }

    public static func parse(_ text: String, format: Blocklist.Format) -> Result {
        let resolved = format == .automatic ? detect(text) : format
        switch resolved {
        case .paravanRules:
            let rules = (try? RuleDocument.decode(Data(text.utf8)))?.rules ?? []
            return Result(format: .paravanRules, domains: [], rules: rules, skippedLines: rules.isEmpty ? 1 : 0)
        case .hosts, .domains, .adblock, .automatic:
            var domains: Set<String> = []
            var ordered: [String] = []
            var skipped = 0
            for rawLine in text.split(whereSeparator: \.isNewline) {
                guard let domain = domain(fromLine: String(rawLine), format: resolved) else {
                    if !rawLine.trimmingCharacters(in: .whitespaces).isEmpty, !isComment(rawLine) { skipped += 1 }
                    continue
                }
                if domains.insert(domain).inserted { ordered.append(domain) }
            }
            return Result(format: resolved, domains: ordered, rules: [], skippedLines: skipped)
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
        guard !ignored.contains(candidate), DomainName.isValid(candidate), candidate.contains(".") else { return nil }
        return candidate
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
