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

    /// Yalnızca https kaynakları kabul edilir; düz http ile gelen liste yolda değiştirilebilir. Yerel dosya adresi
    /// kabul edilmez (güncelleme onu hiç indiremezdi). Kullanıcı adı ya da parola taşıyan adresler, bu Mac
    /// (`localhost`), yerel ağ adları (`.local`) ve geri döngü, özel, bağlantı-yerel gibi ayrılmış adresler de
    /// reddedilir: abonelik, uygulamaya yerel ağdaki aygıtlara istek yaptıramaz. Yönlendirmeler de aynı denetimden
    /// geçer (`CappedDownload`).
    public static func isAcceptableSource(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              var host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasSuffix(".") { host.removeLast() }
        // Boş etiketli ad ("localhost..", ".example", "a..b") geçerli bir alan adı değildir; sonundaki noktalar
        // atılarak "localhost" olarak çözülebilirdi.
        guard !host.isEmpty, !host.hasPrefix("."), !host.hasSuffix("."), !host.contains(".."),
              host != "localhost", !host.hasSuffix(".localhost"), !host.hasSuffix(".local") else { return false }
        // `inet_aton` "127.1", "2130706433" ve "0x7f.1" gibi kısa ve sayısal IPv4 yazımlarını da çözer (sistem çözücüsü
        // de bunları adres sayar).
        var v4 = in_addr()
        if inet_aton(host, &v4) != 0 {
            return !ReservedAddresses.contains(IPAddress.Value(bytes: withUnsafeBytes(of: v4.s_addr) { Array($0) }))
        }
        if let value = IPAddress.parse(host) { return !ReservedAddresses.contains(value) && !embedsReservedIPv4(value) }
        return true
    }

    /// IPv4 gömen eski IPv6 biçimleri: IPv4 uyumlu adres (`::/96`, kullanımdan kaldırıldı; "::127.0.0.1") her zaman
    /// reddedilir; 6to4 adresi (`2002::/16`, "2002:7f00:1::") gömdüğü IPv4 adresi ayrılmışsa reddedilir.
    static func embedsReservedIPv4(_ value: IPAddress.Value) -> Bool {
        guard value.isIPv6 else { return false }
        if value.bytes[0..<12].allSatisfy({ $0 == 0 }) { return true }
        if value.bytes[0] == 0x20, value.bytes[1] == 0x02 { return ReservedAddresses.contains(IPAddress.Value(bytes: Array(value.bytes[2..<6]))) }
        return false
    }
}

/// Engel listelerinin hiçbir zaman engellemediği adres aralıkları: geri döngü, belirsiz adres, bağlantı-yerel, özel ağlar
/// (RFC 1918, CGNAT, ULA), çoğa gönderim ve yayın. Bir liste ya da bir DNS yanıtı bunları gösterse bile kural üretilmez.
enum ReservedAddresses {
    static let ranges: [IPAddress.Range] = [
        "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16",
        "224.0.0.0/4", "255.255.255.255/32", "::/128", "::1/128", "fc00::/7", "fe80::/10", "ff00::/8",
        // Yerel kullanım için NAT64 öneki (RFC 8215).
        "64:ff9b:1::/48",
    ].compactMap(IPAddress.parseCIDR)

    /// İyi bilinen NAT64 öneki (RFC 6052): son 32 bit bir IPv4 adresidir ("64:ff9b::7f00:1" = 127.0.0.1).
    static let nat64 = IPAddress.parseCIDR("64:ff9b::/96")!

    static func contains(_ value: IPAddress.Value) -> Bool {
        if nat64.contains(value) { return contains(IPAddress.Value(bytes: Array(value.bytes[12..<16]))) }
        return ranges.contains { $0.contains(value) }
    }

    /// Aralık ayrılmış bir aralıkla kesişiyor mu? (İki CIDR aralığı, biri ötekinin ağ adresini içeriyorsa kesişir.)
    /// NAT64 önekindeki aralık, gömülü IPv4 aralığına göre denetlenir; öneki bütünüyle kapsayan aralık ayrılmış
    /// adresleri de kapsar.
    static func overlaps(_ range: IPAddress.Range) -> Bool {
        if range.network.isIPv6, range.prefix < 96, range.contains(nat64.network) { return true }
        if range.network.isIPv6, range.prefix >= 96, nat64.contains(range.network) {
            return overlaps(IPAddress.Range(network: IPAddress.Value(bytes: Array(range.network.bytes[12..<16])), prefix: range.prefix - 96))
        }
        return ranges.contains { $0.contains(range.network) || range.contains($0.network) }
    }
}

/// Engel listesi metnini kurallara çevirir.
public enum BlocklistParser {
    /// Bir listeden alınan en çok girdi. Her girdi bir kural olduğundan sınırsız liste belleği tüketir; fazlası alınmaz
    /// ve sonuç `isTruncated` ile işaretlenir.
    public static let maxEntries = 500_000

    public struct Result: Equatable, Sendable {
        public var format: Blocklist.Format
        /// Adlar: hosts biçiminde tam ana makine adları, öteki biçimlerde alan adları (alt alan adlarıyla).
        public var domains: [String]
        /// IP adresleri ve CIDR aralıkları.
        public var addresses: [String] = []
        /// `paravanRules` biçiminde hazır kurallar.
        public var rules: [Rule]
        public var skippedLines: Int
        /// Liste `maxEntries` sınırını aştı; sınırdan sonraki girdiler alınmadı.
        public var isTruncated = false
    }

    public static func parse(_ text: String, format: Blocklist.Format, maxEntries: Int = BlocklistParser.maxEntries) -> Result {
        let resolved = format == .automatic ? detect(text) : format
        switch resolved {
        case .paravanRules:
            // Başka güvenlik duvarlarının kural grubu biçimi (süreçler yol olarak; imza okunmaz).
            if let group = RuleGroupFile.parse(Data(text.utf8)) {
                return Result(format: .paravanRules, domains: [], rules: Array(group.rules.prefix(maxEntries)), skippedLines: group.skipped,
                              isTruncated: group.rules.count > maxEntries)
            }
            let rules = (try? RuleDocument.decode(Data(text.utf8)))?.rules ?? []
            return Result(format: .paravanRules, domains: [], rules: Array(rules.prefix(maxEntries)), skippedLines: rules.isEmpty ? 1 : 0,
                          isTruncated: rules.count > maxEntries)
        case .hosts, .domains, .adblock, .automatic:
            var seen: Set<String> = []
            var ordered: [String] = []
            var addresses: [String] = []
            var exceptions: Set<String> = []
            var skipped = 0
            var truncated = false
            // Sınıra varılınca okuma durur; adblock listesinde ise kalan satırlardan yalnızca istisnalar okunur. Sınırdan
            // sonra gelen bir istisna kaybolursa izin verilmesi gereken alan adı engellenirdi.
            lines: for rawLine in text.split(whereSeparator: \.isNewline) {
                let line = String(rawLine)
                if resolved == .adblock, let exempt = exception(fromLine: line) {
                    exceptions.insert(exempt)
                    continue
                }
                if truncated { continue }
                if resolved != .adblock, let address = address(fromLine: line) {
                    guard !seen.contains(address) else { continue }
                    guard ordered.count + addresses.count < maxEntries else {
                        truncated = true
                        break lines
                    }
                    seen.insert(address)
                    addresses.append(address)
                    continue
                }
                let names = domains(fromLine: line, format: resolved)
                if names.isEmpty {
                    if !rawLine.trimmingCharacters(in: .whitespaces).isEmpty, !isComment(rawLine) { skipped += 1 }
                    continue
                }
                for name in names where !seen.contains(name) {
                    guard ordered.count + addresses.count < maxEntries else {
                        truncated = true
                        if resolved == .adblock { continue lines }
                        break lines
                    }
                    seen.insert(name)
                    ordered.append(name)
                }
            }
            // Listenin kendi istisnaları ("@@||alan.adi^"): o alan adı için engel üretilmez.
            if !exceptions.isEmpty { ordered.removeAll(where: exceptions.contains) }
            return Result(format: resolved, domains: ordered, addresses: addresses, rules: [], skippedLines: skipped, isTruncated: truncated)
        }
    }

    /// İlk anlamlı satırlardan biçimi sezer.
    public static func detect(_ text: String) -> Blocklist.Format {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return .paravanRules }
        for line in trimmed.split(whereSeparator: \.isNewline).prefix(200) where !isComment(line) {
            let content = line.trimmingCharacters(in: .whitespaces)
            if content.isEmpty { continue }
            if content.hasPrefix("||") || content.hasPrefix("@@||") { return .adblock }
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

    /// Satırın yorumsuz içeriği. `#` yalnızca boşluktan sonra satır içi yorum başlatır ("alan.adi # açıklama"); sözcüğün
    /// içindeki `#` (ör. görsel süzgeç kuralları: "alan.adi##.reklam", "alan.adi#@#.reklam") satırı geçersiz kılar, çünkü
    /// öyle bir satır alan adı engeli değildir.
    static func content(ofLine line: String) -> String? {
        guard !isComment(line) else { return nil }
        var content = Substring(line)
        var previous: Character?
        for index in content.indices {
            if content[index] == "#", let previous, previous.isWhitespace {
                content = content[..<index]
                break
            }
            previous = content[index]
        }
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed.contains("#") ? nil : trimmed
    }

    /// Tek başına IP adresi ya da CIDR aralığı içeren satır (adres listeleri); hosts satırlarındaki hedef adres değil.
    /// Aşırı geniş aralıklar (IPv4'te /8'den, IPv6'da /16'dan kısa ön ek) ve yerel, geri döngü, çoğa gönderim gibi
    /// ayrılmış aralıklarla kesişenler kabul edilmez: bir liste ağın tamamını ya da yerel ağı kesemez.
    static func address(fromLine line: String) -> String? {
        guard let content = content(ofLine: line) else { return nil }
        let fields = content.split(whereSeparator: \.isWhitespace)
        guard fields.count == 1 else { return nil }
        let candidate = String(fields[0]).lowercased()
        let range: IPAddress.Range
        if candidate.contains("/") {
            guard let parsed = IPAddress.parseCIDR(candidate) else { return nil }
            range = parsed
        } else {
            guard let value = IPAddress.parse(candidate) else { return nil }
            range = IPAddress.Range(network: value, prefix: value.bytes.count * 8)
        }
        guard range.prefix >= (range.network.isIPv4 ? 8 : 16), !ReservedAddresses.overlaps(range) else { return nil }
        return candidate
    }

    /// Anlamı değiştiren adblock seçenekleri: böyle bir kural düz alan adı engeli değildir (engeli kaldırır, yanıtı
    /// değiştirir ya da yalnızca belirli sitelerde/istemcilerde geçerlidir).
    static let meaningChangingOptions: Set<String> = [
        "badfilter", "dnsrewrite", "denyallow", "redirect", "redirect-rule", "rewrite", "removeparam", "removeheader", "csp", "replace",
        "cookie", "header", "domain", "from", "to", "app", "client", "ctag", "dnstype", "urltransform", "permissions", "jsonprune", "hls",
        "stealth", "generichide", "elemhide", "genericblock", "specifichide", "content", "extension", "jsinject", "urlblock", "empty", "mp4",
    ]

    static func optionsKeepMeaning<S: StringProtocol>(_ options: S) -> Bool {
        for option in options.split(separator: ",") {
            var name = option.split(separator: "=", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
            if name.hasPrefix("~") { name.removeFirst() }
            if meaningChangingOptions.contains(name) { return false }
        }
        return true
    }

    /// Adblock istisna satırının alan adı ("@@||alan.adi^…"); istisna değilse nil.
    static func exception(fromLine line: String) -> String? {
        guard let content = content(ofLine: line), content.hasPrefix("@@||") else { return nil }
        let body = content.dropFirst(4)
        let name = body.prefix { $0 != "^" && $0 != "$" && $0 != "/" }
        return validName(String(name))
    }

    /// Geçerli, engellenebilir ad (küçük harfle); yerel ana makine adları, adresler ve geçersiz adlar nil.
    static func validName(_ candidate: String) -> String? {
        let name = candidate.lowercased()
        let ignored: Set<String> = ["localhost", "localhost.localdomain", "local", "broadcasthost", "ip6-localhost", "ip6-loopback", "0.0.0.0"]
        guard !ignored.contains(name), IPAddress.parse(name) == nil, DomainName.isValid(name), name.contains(".") else { return nil }
        return name
    }

    /// Satırdaki alan adları; yorumlar, yerel ana makine adları ve geçersiz adlar atlanır. hosts biçiminde bir satır
    /// birden çok ad taşıyabilir ("0.0.0.0 a.example b.example"); öteki biçimlerde en çok bir ad döner.
    static func domains(fromLine line: String, format: Blocklist.Format) -> [String] {
        guard let content = content(ofLine: line) else { return [] }
        switch format {
        case .hosts:
            let fields = content.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 2, IPAddress.parse(String(fields[0])) != nil else { return [] }
            return fields.dropFirst().compactMap { validName(String($0)) }
        case .adblock:
            guard content.hasPrefix("||") else { return [] }
            var body = content.dropFirst(2)
            var rest: Substring = ""
            if let caret = body.firstIndex(of: "^") {
                rest = body[body.index(after: caret)...]
                body = body[..<caret]
            }
            // `$` seçenekli ya da yol içeren kurallar alan adı engeli değildir.
            guard !body.contains("/"), !body.contains("$"), !body.contains("*") else { return [] }
            // "^" ardından yalnızca satır sonu imi ya da anlamı değiştirmeyen seçenekler gelebilir ("^$third-party").
            if rest == "|" { rest = "" }
            if !rest.isEmpty {
                guard rest.hasPrefix("$"), optionsKeepMeaning(rest.dropFirst()) else { return [] }
            }
            return validName(String(body)).map { [$0] } ?? []
        case .domains, .automatic, .paravanRules:
            let fields = content.split(whereSeparator: \.isWhitespace)
            guard fields.count == 1 else { return [] }
            return validName(String(fields[0])).map { [$0] } ?? []
        }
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
