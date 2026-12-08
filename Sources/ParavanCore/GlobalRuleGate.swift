// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// "Herkesi etkileyen kurallar için yönetici iste" kapısının komut satırı karşılığı: iki belge arasındaki farkın herkes
/// için (ya da başka bir hesap için) geçerli bir kurala dokunup dokunmadığını saf biçimde belirler (dosyaya bakmaz).
public enum GlobalRuleGate {
    /// Kapının ilgilendiği kural: kullanıcısı olmayan (herkes), sistem ya da başka bir hesap için olan kural. Yalnızca
    /// kısıtlayan (ret / sor) engel listesi girdileri hariçtir: onlar hiç genişletmez; izin kuralı taşıyan listeler sayılır.
    public static func isRelevant(_ rule: Rule, currentUser: String) -> Bool {
        if rule.origin == .blocklist && rule.action != .allow { return false }
        return rule.user != currentUser
    }

    /// `new` belgesi, `old` belgesine göre ilgili bir kuralı ekliyor, değiştiriyor, siliyor ya da (etkinleştirme dahil)
    /// değiştiriyorsa doğru. `old` nil ise (okunamayan / olmayan dosya) tüm ilgili kurallar yeni sayılır.
    public static func touchesGlobalRules(from old: RuleDocument?, to new: RuleDocument, currentUser: String) -> Bool {
        let before = Dictionary((old?.rules ?? []).filter { isRelevant($0, currentUser: currentUser) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(new.rules.filter { isRelevant($0, currentUser: currentUser) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return before != after
    }
}
