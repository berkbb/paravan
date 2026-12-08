// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore

/// Korumanın sıkılık sırası: büyük değer daha sıkıdır. Düzenleme kilitliyken korumayı azaltan (sırada aşağı inen)
/// değişiklik reddedilir; artıran ya da aynı bırakan değişikliğe izin verilir (sahibin kararı, 2026-12-08).
protocol ProtectionRanked {
    var protectionRank: Int { get }
}

/// Açık / kapalı korumalar (süzgeç, imzasız süreçleri reddet, sunucu adı doğrulama…): açık olan daha sıkıdır.
extension Bool: ProtectionRanked {
    var protectionRank: Int { self ? 1 : 0 }
}

/// Çalışma kipi: Sessiz İzin < Uyarı < Sessiz Ret. Uyarı kipinde kural yoksa kullanıcı (ya da zaman aşımı) karar verir;
/// Sessiz Ret kuralsız her bağlantıyı reddeder.
extension OperationMode: ProtectionRanked {
    var protectionRank: Int {
        switch self {
        case .silentAllow: 0
        case .alert: 1
        case .silentDeny: 2
        }
    }
}

/// İmza değişikliğine yanıt: Yalnızca bildir < Sor < Reddet.
extension SignatureChangeResponse: ProtectionRanked {
    var protectionRank: Int {
        switch self {
        case .report: 0
        case .ask: 1
        case .deny: 2
        }
    }
}

enum LockPolicy {
    /// `old` değerinden `new` değerine geçiş korumayı azaltır mı?
    static func lowers<Value: ProtectionRanked>(from old: Value, to new: Value) -> Bool {
        new.protectionRank < old.protectionRank
    }

    /// Seçicide sunulan değerler (görünüş sırası korunur): kilit açıkken hepsi, kilitliyken yalnızca o anki değer ve
    /// ondan sıkı olanlar.
    static func offered<Value: ProtectionRanked & CaseIterable>(current: Value, canEdit: Bool) -> [Value] {
        Array(Value.allCases).filter { canEdit || !lowers(from: current, to: $0) }
    }

    /// Kilitliyken bu denetim kapalı mı gösterilir: değer açıkken tek olası değişiklik kapatmaktır.
    static func locksSwitch(_ isOn: Bool, canEdit: Bool) -> Bool {
        !canEdit && isOn
    }
}

/// Uyarının otomatik onayı (açık mı, eylemi, süresi). Kendiliğinden izin veren otomatik onay korumayı azaltır.
struct AlertAutoConfirmState: Equatable {
    var isOn: Bool
    var action: RuleAction
    var seconds: Int
}

extension LockPolicy {
    /// Otomatik onay korumayı azaltır mı? Eylemi "İzin Ver"e çevirmek (otomatik onay kapalıyken de: açılınca izin
    /// verir), "İzin Ver" eylemiyle açmak ya da "İzin Ver" eylemindeyken süresini kısaltmak azaltır.
    static func lowers(from old: AlertAutoConfirmState, to new: AlertAutoConfirmState) -> Bool {
        if new.action == .allow, old.action != .allow { return true }
        guard new.isOn, new.action == .allow else { return false }
        return !old.isOn || new.seconds < old.seconds
    }

    /// Kilidin kapsamını daraltır mı? Ayarları ve komut satırını kapsaması ile kilitliyken profil geçişine izin
    /// vermemesi daha sıkıdır.
    static func narrowsLockScope(_ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>, from old: Bool, to new: Bool) -> Bool {
        keyPath == \AppSettings.lockAllowsProfileSwitching ? lowers(from: !old, to: !new) : lowers(from: old, to: new)
    }

    /// Ek yerel aralıklar: önceki aralıkların kapsamadığı her yeni aralık yerel ağ izin kurallarını genişletir (korumayı
    /// azaltır); aralık kaldırmak korumayı artırır.
    static func widens(localRanges old: [IPAddress.Range], to new: [IPAddress.Range]) -> Bool {
        new.contains { range in !old.contains { ExtraLocalRanges.covers($0, range) } }
    }
}

/// Ayarlar › Gelişmiş'teki ek yerel aralıklar: yalnızca yerel adres alanının (özel ağlar, bağlantı-yerel, paylaşılan
/// CGNAT alanı, benzersiz-yerel; `IPAddress.localRanges`) içindeki aralıklar kabul edilir. Daha geniş bir aralık
/// (ör. 0.0.0.0/0) yerel ağ izin kurallarını her adrese genişletirdi.
enum ExtraLocalRanges {
    /// `outer` aralığı `inner` aralığını bütünüyle kapsıyor mu (aynı aile, en az aynı uzunlukta ön ek)?
    static func covers(_ outer: IPAddress.Range, _ inner: IPAddress.Range) -> Bool {
        outer.network.bytes.count == inner.network.bytes.count && outer.prefix <= inner.prefix && outer.contains(inner.network)
    }

    static func isAcceptable(_ range: IPAddress.Range) -> Bool {
        IPAddress.localRanges.contains { covers($0, range) }
    }

    /// Kabul edilmeyen aralıklar atılır (elle ya da önceki bir sürümle yazılmış geniş değer okunurken).
    static func sanitized(_ ranges: [IPAddress.Range]) -> [IPAddress.Range] {
        ranges.filter(isAcceptable)
    }
}
