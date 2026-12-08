// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation

/// Düzenleme kilidinin koruduğu kısım: kalıcı kurallar (engel listesi ve kimlik denetimi kökenli ret kuralları hariç),
/// profiller ve engel listesi abonelikleri. Kilitlenirken root'a ait bir kopyası alınır; açılışta kural dosyası bu
/// kopyayla uyuşmuyorsa (kullanıcı dosyayı elle değiştirmiş) korunan kısım kopyadan geri yüklenir. Kilitliyken
/// uyarılar yalnızca geçici kural oluşturur, sayaçlar ve liste güncellemeleri ise karşılaştırmaya girmez. Yapılandırma
/// profilinin (MDM) listeleri ve ret girdileri kopyaya girmez ve geri yüklenmez: onları açılışta profil uydurur.
public struct LockSnapshot: Codable, Equatable, Sendable {
    public var rules: [Rule]
    public var profiles: [Profile]
    public var blocklists: [Blocklist]
    /// Kopyanın ait olduğu hesap (kullanıcı kimliği). Önceki sürümlerin Mac başına tek kopyasında yok.
    public var uid: UInt32?
    /// Etkin profil, profil değişimi ve engel listesi girdilerinin açık/kapalı durumu. Önceki sürümlerin kopyalarında
    /// yok: yoksa bunlar karşılaştırılmaz (eski kopyalar doğrulanmaya devam eder).
    public var state: State?

    public struct State: Codable, Equatable, Sendable {
        public var activeProfileID: UUID?
        /// Ağa katılınca kendiliğinden değişen alanlar (son görülme, ad, konum) olmadan.
        public var profileSwitching: ProfileSwitching
        /// Kilitlenirken kapalı olan, ama ne listesinin engellememesiyle ne de kullanıcının kapattığı girdiler
        /// listesiyle açıklanan ret girdileri ("liste|anahtar"; ör. eski sürümlerde tek tek kapatılanlar).
        public var disabledEntries: [String]
        /// "Yeni kurallar kapalı eklensin" seçenekli kural gruplarının kilitlenirken açık olan ret girdileri
        /// ("grup|anahtar"): kilitliyken gelen güncellemede yalnızca bunların dışındakiler kapalı gelebilir.
        public var groupEntries: [String]
        /// Kilitlenme anı ve listelerin ret girdisi anahtar kümelerinin özeti (liste kimliği → SHA-256). Önceki
        /// kopyalarda yok: yoksa silinen girdiler denetlenmez.
        public var takenAt: Date?
        public var listEntries: [String: String]?
    }

    public init(document: RuleDocument, now: Date = Date()) {
        rules = document.rules.filter { Self.isProtected($0) && !$0.isExpired(at: now) }.map(Self.normalized).sorted { $0.id.uuidString < $1.id.uuidString }
        // Tarihler belgeye yazıldığı gibi (milisaniye) karşılaştırılır: bellekteki ve okunan kopya eşit kalır.
        profiles = document.profiles.map { profile in
            var copy = profile
            copy.createdAt = PreciseDate.rounded(profile.createdAt)
            return copy
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        blocklists = document.blocklists.filter { !$0.isManaged }.map(Self.normalized).sorted { $0.id.uuidString < $1.id.uuidString }
        let lists = Dictionary(document.blocklists.filter { !$0.isManaged }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var disabled: Set<String> = [], group: Set<String> = []
        for rule in document.rules where rule.origin == .blocklist && rule.action == .deny {
            guard let listID = rule.groupID, let list = lists[listID], let key = Blocklist.entryKey(of: rule) else { continue }
            let entry = listID.uuidString + "|" + key
            if !rule.isEnabled, !Self.listExplainsDisabled(key, list) { disabled.insert(entry) }
            if rule.isEnabled, list.addsNewRulesDisabled { group.insert(entry) }
        }
        state = State(
            activeProfileID: document.activeProfileID, profileSwitching: Self.normalized(document.profileSwitching),
            disabledEntries: disabled.sorted(), groupEntries: group.sorted(),
            takenAt: PreciseDate.rounded(now), listEntries: Self.entryDigests(document)
        )
    }

    /// Yönetilmeyen her listenin ret girdisi anahtar kümesinin özeti (sıralı anahtarların SHA-256'sı).
    static func entryDigests(_ document: RuleDocument) -> [String: String] {
        var keys: [UUID: Set<String>] = [:]
        for list in document.blocklists where !list.isManaged { keys[list.id] = [] }
        for rule in document.rules where rule.origin == .blocklist && rule.action == .deny {
            guard let listID = rule.groupID, keys[listID] != nil, let key = Blocklist.entryKey(of: rule) else { continue }
            keys[listID]?.insert(key)
        }
        return Dictionary(uniqueKeysWithValues: keys.map { id, set in
            (id.uuidString, SHA256.hash(data: Data(set.sorted().joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined())
        })
    }

    /// Ret girdileri kopyadakinden farklı (ör. silinmiş) olan, ama bunu kilitlenmeden sonraki ve şimdiden önceki bir
    /// güncellemeyle açıklamayan listeler; güncelleme anı ileride olan liste de (sonraki güncellemeyi engellerdi).
    /// Geri yükleme bu listelerin güncelleme anını siler: liste yeniden indirilir. Kalan açık: dosyayı düzenleyen,
    /// girdileri silip güncelleme anını bu aralıkta bir ana çekebilir; girdiler listenin sonraki güncellemesinde geri gelir.
    public func listsNeedingUpdate(_ document: RuleDocument, now: Date = Date()) -> Set<UUID> {
        listsNeedingUpdate(document, now: now, current: Self.entryDigests(document))
    }

    private func listsNeedingUpdate(_ document: RuleDocument, now: Date, current: [String: String]) -> Set<UUID> {
        guard let expected = state?.listEntries, let takenAt = state?.takenAt else { return [] }
        var result: Set<UUID> = []
        // Kilitlenirken yönetilmeyen liste belgede "yönetilen" diye işaretlenmişse de denetlenir.
        for list in document.blocklists {
            guard let digest = expected[list.id.uuidString] else { continue }
            if let updated = list.lastUpdated, updated > now {
                result.insert(list.id)
            } else if current[list.id.uuidString] != digest, !(list.lastUpdated.map { $0 > takenAt } ?? false) {
                result.insert(list.id)
            }
        }
        return result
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

    /// Yönetici korumalı kilitte açılışta kural dosyasında bulunan oturum izin ve sor kuralları güvenilmezdir: kopya
    /// oturum kurallarını izlemez, dosyaya elle eklenmiş olabilirler (ör. her programa yeniden başlatılana dek izin).
    /// Uygulama kural dosyasını yalnızca açılışta okur; bu kuralların hiçbiri o süreçte oluşturulmamıştır ve atılır.
    /// Oturum ret kuralları kalır (yalnızca kısıtlarlar).
    public static func isUntrustedAtLaunch(_ rule: Rule) -> Bool {
        rule.lifetime.isSession && rule.action != .deny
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

    /// Ağa katılınca kendiliğinden değişen alanlar (son görülme, görünen ad, konum) ve atamaların sırası
    /// karşılaştırma dışıdır.
    static func normalized(_ switching: ProfileSwitching) -> ProfileSwitching {
        var copy = switching
        copy.assignments = switching.assignments.map { assignment in
            NetworkAssignment(
                id: assignment.id, displayName: "", profileID: assignment.profileID, lastSeen: Date(timeIntervalSince1970: 0),
                keepsCurrentProfile: assignment.keepsCurrentProfile == true
            )
        }.sorted { $0.id < $1.id }
        return copy
    }

    /// Girdinin kapalı olması listeyle açıklanıyor mu (liste engellemiyor ya da kullanıcı girdiyi kapatmış)?
    static func listExplainsDisabled(_ key: String, _ list: Blocklist) -> Bool {
        !list.blocks || list.disabledEntries.contains(key) || list.disabledEntries.contains { $0.lowercased() == key }
    }

    /// Kopyadaki listesi engellerken kapalı olmaması gereken ret girdisi: kapalı olması ne listeyle ne kilitlenirkenki
    /// durumuyla açıklanır ve kilitliyken gelen kural grubu güncellemesinin yeni (kapalı eklenen) kuralı da değildir.
    func isWronglyDisabled(_ rule: Rule, lists: [UUID: Blocklist], disabled: Set<String>, group: Set<String>) -> Bool {
        guard !rule.isEnabled, rule.origin == .blocklist, rule.action == .deny, let listID = rule.groupID, let list = lists[listID],
              let key = Blocklist.entryKey(of: rule), !Self.listExplainsDisabled(key, list) else { return false }
        let entry = listID.uuidString + "|" + key
        if disabled.contains(entry) { return false }
        return !list.addsNewRulesDisabled || group.contains(entry)
    }

    /// Etkin profil kopyadakiyle aynı mı, ya da kilitliyken izin verilen bir geçişle mi geldi? Profil değişimi açıksa ağ
    /// atamalarının profilleri ("etkin profili koru" atamaları hariç) ve bilinmeyen ya da kimliği doğrulanamayan ağda
    /// yalnızca bilinmeyen ağ politikasının verdiği profil (sor ve kapat: profilsiz; etkinleştir: politikanın profili;
    /// koru: hiçbiri); `allowsProfileSwitching` (kilitliyken elle geçiş ayarı) ise kopyadaki her profil. Açılışta
    /// bağlı ağ henüz bilinmez: herhangi bir ağa atanmış profil kabul edilir (ağ bildirilince otomatik geçiş yeniden uygulanır).
    func allowsActiveProfile(_ id: UUID?, state: State, allowsProfileSwitching: Bool) -> Bool {
        if id == state.activeProfileID { return true }
        if let id, !profiles.contains(where: { $0.id == id }) { return false }
        if allowsProfileSwitching { return true }
        let switching = state.profileSwitching
        guard switching.isEnabled else { return false }
        if switching.assignments.contains(where: { $0.keepsCurrentProfile != true && $0.profileID == id }) { return true }
        switch switching.unknownNetworkPolicy {
        case .ask, .deactivateProfile: return id == nil
        case .activateProfile: return id == switching.unknownNetworkProfileID
        case .keepCurrent: return false
        }
    }

    /// Kopyadaki listeler (kimliğe göre) ve girdi kümeleri: girdi denetimi için bir kez kurulur.
    private func entryCheck(_ state: State) -> (lists: [UUID: Blocklist], disabled: Set<String>, group: Set<String>) {
        (Dictionary(blocklists.filter { !$0.isManaged }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }), Set(state.disabledEntries), Set(state.groupEntries))
    }

    /// Belge bu kopyayla uyuşuyor mu? `allowsProfileSwitching`: kilitliyken elle profil geçişine izin veren ayar.
    public func matches(_ document: RuleDocument, now: Date = Date(), allowsProfileSwitching: Bool = false) -> Bool {
        let current = LockSnapshot(document: document, now: now), expected = active(at: now)
        guard current.rules == expected.rules, current.profiles == expected.profiles, current.blocklists == expected.blocklists else { return false }
        guard let state else { return true }
        guard current.state?.profileSwitching == state.profileSwitching,
              allowsActiveProfile(document.activeProfileID, state: state, allowsProfileSwitching: allowsProfileSwitching) else { return false }
        let check = entryCheck(state)
        guard !document.rules.contains(where: { isWronglyDisabled($0, lists: check.lists, disabled: check.disabled, group: check.group) }) else { return false }
        return listsNeedingUpdate(document, now: now, current: current.state?.listEntries ?? [:]).isEmpty
    }

    /// Süresi dolan kurallar kopyadan da düşer (belgede artık yoklar). Önceki sürümlerin kopyasındaki yönetilen
    /// listeler de karşılaştırılmaz.
    func active(at now: Date) -> LockSnapshot {
        var copy = self
        copy.rules.removeAll { $0.isExpired(at: now) }
        copy.blocklists.removeAll { $0.isManaged }
        return copy
    }

    /// Korunan kısmı kopyadan geri yükler; geçici kurallar, liste girdileri, sayaçlar ve güncelleme durumları belgedeki
    /// hâliyle kalır.
    public func restore(into document: RuleDocument, now: Date = Date(), allowsProfileSwitching: Bool = false) -> RuleDocument {
        let active = active(at: now), rules = active.rules, stale = listsNeedingUpdate(document, now: now)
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
        let ownIDs = Set(active.blocklists.map(\.id))
        // Yapılandırma profilinin listeleri belgedeki hâliyle kalır (kopyadaki bir listenin kimliğini taşımıyorsa).
        let managed = document.blocklists.filter { $0.isManaged && !ownIDs.contains($0.id) }
        restored.blocklists = active.blocklists.map { list in
            var copy = list
            if let live = lists[list.id] {
                // Girdileri açıklanmadan değişen ya da güncelleme anı ileride olan liste yeniden indirilir.
                copy.lastUpdated = stale.contains(list.id) || (live.lastUpdated.map { $0 > now } ?? false) ? nil : live.lastUpdated
                copy.lastError = live.lastError
                copy.entryCount = live.entryCount
            }
            return copy
        } + managed
        // Kopyada olmayan listelerin girdileri de kaldırılır.
        let listIDs = ownIDs.union(managed.map(\.id))
        restored.rules.removeAll { rule in rule.origin == .blocklist && rule.groupID.map { !listIDs.contains($0) } == true }
        if let active = restored.activeProfileID, !profiles.contains(where: { $0.id == active }) { restored.activeProfileID = nil }
        guard let state else { return restored }
        // Profil değişimi ayarları kopyadan; ağa katılınca değişen alanlar belgedeki hâliyle kalır.
        if Self.normalized(restored.profileSwitching) != state.profileSwitching {
            let live = Dictionary(restored.profileSwitching.assignments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var switching = state.profileSwitching
            switching.assignments = switching.assignments.map { assignment in
                guard var copy = live[assignment.id] else { return assignment }
                copy.profileID = assignment.profileID
                copy.keepsCurrentProfile = assignment.keepsCurrentProfile
                return copy
            }
            restored.profileSwitching = switching
        }
        if !allowsActiveProfile(restored.activeProfileID, state: state, allowsProfileSwitching: allowsProfileSwitching) {
            restored.activeProfileID = state.activeProfileID
        }
        // Dışarıdan kapatılan ret girdileri (kopyada engelleyen listenin girdileri dahil) yeniden açılır.
        let check = entryCheck(state)
        for index in restored.rules.indices where isWronglyDisabled(restored.rules[index], lists: check.lists, disabled: check.disabled, group: check.group) {
            restored.rules[index].isEnabled = true
        }
        return restored
    }
}
