// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Engel listesi ve kural grubu güncellemesinin ortak adımları: uygulama ve `paravan-cli update-rule-groups` aynı
/// kuralları uygular (onay durumu, kullanıcının kapattığı girdiler, grup politikası, biçimin sabitlenmesi).
public enum BlocklistUpdate {
    /// İndirilen metinden çıkan kurallar.
    public struct Parsed: Sendable {
        public var format: Blocklist.Format
        public var rules: [Rule]
        public var skippedLines: Int
        /// Liste girdi sınırını aştı; sınırdan sonraki girdiler alınmadı.
        public var isTruncated = false
    }

    /// Liste bu adresten indirilebilir mi? Kaynak her indirmede yeniden denetlenir (geri yüklenen ya da elle
    /// düzenlenen belgedeki adres `addBlocklist` denetiminden geçmemiştir). Yerel dosya adresleri indirilemez.
    public static func isFetchable(_ url: URL) -> Bool {
        Blocklist.isAcceptableSource(url) && url.scheme?.lowercased() == "https"
    }

    /// İndirilen metni ayrıştırır ve listenin kurallarını üretir. İndirilen dosyadaki onay durumu, köken, grup kimliği
    /// ve kullanıcı dikkate alınmaz: onay `approved` ile, köken ve grup listeyle belirlenir; grup kuralları her zaman
    /// herkes içindir (dosya bir hesabı ya da sistem hesaplarını seçemez, kapı da onları herkes kuralı olarak denetler).
    /// Kural grubunun kuralları içe aktarılan kurallar gibi denetlenir (`RuleOperations.importedScope`: kimlik, kimlik
    /// düzeyi, klasör genişliği); güvenle eşlenemeyenler alınmaz ve atlanan satırlara sayılır.
    /// Ağır iştir (yüz binlerce girdi); ana iş parçacığının dışında çağrılmalıdır.
    public static func parse(_ data: Data, blocklist: Blocklist, approved: Bool) throws -> Parsed {
        let result = BlocklistParser.parse(String(decoding: data, as: UTF8.self), format: blocklist.format)
        let rules: [Rule]
        var unsafeRules = 0
        if result.format == .paravanRules {
            rules = result.rules.compactMap { rule in
                guard var rule = RuleOperations.importedScope(rule) else {
                    unsafeRules += 1
                    return nil
                }
                rule.id = UUID()
                rule.groupID = blocklist.id
                rule.origin = .blocklist
                rule.user = nil
                rule.isApproved = approved
                return rule
            }
        } else {
            rules = BlocklistParser.rules(for: result, blocklist: blocklist, approved: approved)
        }
        var parsed = Parsed(format: result.format, rules: rules, skippedLines: result.skippedLines + unsafeRules, isTruncated: result.isTruncated)
        refreshEnabled(&parsed.rules, blocklist: blocklist)
        return parsed
    }

    /// Kuralların açık/kapalı durumu listeden yeniden türetilir: liste engellemiyorsa hepsi kapalıdır; kullanıcının
    /// kapattığı girdiler güncellemeden sonra da kapalı kalır.
    public static func refreshEnabled(_ rules: inout [Rule], blocklist: Blocklist) {
        // Alan adı anahtarları küçük harfle, kural grubu anahtarları yazıldığı gibi saklanır; ikisine de bakılır.
        let exact = Set(blocklist.disabledEntries)
        let lowered = Set(blocklist.disabledEntries.map { $0.lowercased() })
        let blocks = blocklist.blocks
        for index in rules.indices {
            let key = Blocklist.entryKey(of: rules[index]) ?? ""
            rules[index].isEnabled = blocks && !exact.contains(key) && !lowered.contains(key)
        }
    }

    /// Kural gruplarında grup politikası uygulanır (yeni kurallar kapalı gelsin, izin kuralları reddedilsin); düz
    /// listelerde kurallar olduğu gibi kalır.
    public static func applied(_ parsed: Parsed, blocklist: Blocklist, previous: [Rule]) -> [Rule] {
        guard blocklist.isRuleGroup || parsed.format == .paravanRules else { return parsed.rules }
        return RuleOperations.applyGroupPolicy(parsed.rules, previous: previous, newDisabled: blocklist.addsNewRulesDisabled, rejectAllow: blocklist.rejectsAllowRules)
    }

    /// Başarılı güncelleme listeye işlenir; kendiliğinden algılanan biçim sabitlenir (sonraki güncellemede içerik
    /// başka bir biçim gibi görünse de liste türü değişmez).
    public static func record(_ parsed: Parsed, on blocklist: inout Blocklist, now: Date = Date()) {
        blocklist.lastUpdated = now
        blocklist.lastError = nil
        blocklist.entryCount = parsed.rules.count
        if blocklist.format == .automatic { blocklist.format = parsed.format }
        blocklist.isRuleGroup = parsed.format == .paravanRules
    }
}
