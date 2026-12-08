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
