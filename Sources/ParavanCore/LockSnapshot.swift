// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Düzenleme kilidinin koruduğu kısım: kalıcı kurallar (engel listesi ve kimlik denetimi kökenli ret kuralları hariç),
/// profiller ve engel listesi abonelikleri. Kilitlenirken root'a ait bir kopyası alınır; açılışta kural dosyası bu
/// kopyayla uyuşmuyorsa (kullanıcı dosyayı elle değiştirmiş) korunan kısım kopyadan geri yüklenir. Kilitliyken
/// uyarılar yalnızca geçici kural oluşturur, sayaçlar ve liste güncellemeleri ise karşılaştırmaya girmez.
public struct LockSnapshot: Codable, Equatable, Sendable {
    public var rules: [Rule]
    public var profiles: [Profile]
    public var blocklists: [Blocklist]

    public init(document: RuleDocument, now: Date = Date()) {
        rules = document.rules.filter { Self.isProtected($0) && !$0.isExpired(at: now) }.map(Self.normalized).sorted { $0.id.uuidString < $1.id.uuidString }
        // Tarihler belgeye yazıldığı gibi (milisaniye) karşılaştırılır: bellekteki ve okunan kopya eşit kalır.
        profiles = document.profiles.map { profile in
            var copy = profile
            copy.createdAt = PreciseDate.rounded(profile.createdAt)
            return copy
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        blocklists = document.blocklists.map(Self.normalized).sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Korunan kurallar: kalıcı ve süreli kurallar. Kilitliyken uyarıların oluşturabildiği oturum kuralları (program ya da
    /// oturum kapanana dek), engel listesi girdileri ve kimlik denetimi retleri hariç. Bu iki kökenden yalnızca ret
    /// kuralları dışarıda kalır: izin (ya da sor) kuralı hangi kökeni taşırsa taşısın korunur; kural dosyasına elle
    /// "engel listesi" ya da "kimlik denetimi" kökeniyle yazılan izin kuralı kopyada olmadığından geri yüklemede atılır.
    public static func isProtected(_ rule: Rule) -> Bool {
        guard !rule.lifetime.isSession else { return false }
        return (rule.origin != .blocklist && rule.origin != .identityCheck) || rule.action != .deny
    }

    /// Kilitliyken güncellenen kural grubu: korunan kurallar (grubun izin kuralları) kopyadaki hâliyle kalır, yalnızca
    /// korunmayan ret kuralları indirilenle yenilenir. Yeni izin kuralları kilit açılınca (bir sonraki güncellemede) gelir.
    public static func lockedGroupUpdate(_ fresh: [Rule], previous: [Rule]) -> [Rule] {
        previous.filter(isProtected) + fresh.filter { !isProtected($0) }
    }

    /// Kilitliyken kendiliğinden değişen alanlar karşılaştırma dışıdır.
    static func normalized(_ rule: Rule) -> Rule {
        var copy = rule
        copy.useCount = 0
        copy.lastUsedAt = nil
        copy.isApproved = true
        return copy
    }

    static func normalized(_ list: Blocklist) -> Blocklist {
        var copy = list
        copy.lastUpdated = nil
        copy.lastError = nil
        copy.entryCount = 0
        return copy
    }

    /// Belge bu kopyayla uyuşuyor mu?
    public func matches(_ document: RuleDocument, now: Date = Date()) -> Bool {
        LockSnapshot(document: document, now: now) == active(at: now)
    }

    /// Süresi dolan kurallar kopyadan da düşer (belgede artık yoklar).
    func active(at now: Date) -> LockSnapshot {
        var copy = self
        copy.rules.removeAll { $0.isExpired(at: now) }
        return copy
    }

    /// Korunan kısmı kopyadan geri yükler; geçici kurallar, liste girdileri, sayaçlar ve güncelleme durumları belgedeki
    /// hâliyle kalır.
    public func restore(into document: RuleDocument, now: Date = Date()) -> RuleDocument {
        let rules = active(at: now).rules
        var restored = document
        let current = Dictionary(document.rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = document.rules.filter { !Self.isProtected($0) }
        let protected = rules.map { rule -> Rule in
            var copy = rule
            if let live = current[rule.id] {
                copy.useCount = live.useCount
                copy.lastUsedAt = live.lastUsedAt
                copy.isApproved = live.isApproved
            }
            return copy
        }
        restored.rules = protected + kept
        restored.profiles = profiles
        let lists = Dictionary(document.blocklists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        restored.blocklists = blocklists.map { list in
            var copy = list
            if let live = lists[list.id] {
                copy.lastUpdated = live.lastUpdated
                copy.lastError = live.lastError
                copy.entryCount = live.entryCount
            }
            return copy
        }
        // Kopyada olmayan listelerin girdileri de kaldırılır.
        let listIDs = Set(blocklists.map(\.id))
        restored.rules.removeAll { rule in rule.origin == .blocklist && rule.groupID.map { !listIDs.contains($0) } == true }
        if let active = restored.activeProfileID, !profiles.contains(where: { $0.id == active }) { restored.activeProfileID = nil }
        return restored
    }
}
