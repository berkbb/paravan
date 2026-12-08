// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// "Herkesi etkileyen kurallar için yönetici iste" kapısının komut satırı karşılığı: iki belge arasındaki farkın herkes
/// için (ya da başka bir hesap için) geçerli bir kurala dokunup dokunmadığını saf biçimde belirler (dosyaya bakmaz).
public enum GlobalRuleGate {
    /// Kapının ilgilendiği kural: kullanıcısı olmayan (herkes), sistem ya da başka bir hesap için olan kural. Yalnızca
    /// kısıtlayan (ret / sor) engel listesi girdileri hariçtir: onlar hiç genişletmez; izin kuralı taşıyan listeler sayılır.
    /// Ret girdilerinin kapatılması ya da kaldırılması ayrıca denetlenir (`weakensDenyGroups`).
    public static func isRelevant(_ rule: Rule, currentUser: String) -> Bool {
        if rule.origin == .blocklist && rule.action != .allow { return false }
        return rule.user != currentUser
    }

    /// `new` belgesi, `old` belgesine göre ilgili bir kuralı ekliyor, değiştiriyor, siliyor ya da (etkinleştirme dahil)
    /// değiştiriyorsa ya da bir engel listesinin ret girdilerini zayıflatıyorsa doğru. `old` nil ise (okunamayan / olmayan
    /// dosya) tüm ilgili kurallar yeni sayılır. Aynı kimlikli iki kural taşıyan belge bütünüyle reddedilir: hangisinin
    /// geçerli olacağı belirsizdir ve karşılaştırma yalnızca birini görürdü. Kullanım sayaçları ve onay durumu kural
    /// politikası değildir, karşılaştırılmaz (`LockSnapshot.normalized`).
    public static func touchesGlobalRules(from old: RuleDocument?, to new: RuleDocument, currentUser: String) -> Bool {
        guard Set(new.rules.map(\.id)).count == new.rules.count else { return true }
        let before = relevantRules(old?.rules ?? [], currentUser: currentUser)
        let after = relevantRules(new.rules, currentUser: currentUser)
        return before != after || weakensDenyGroups(from: old, to: new)
    }

    static func relevantRules(_ rules: [Rule], currentUser: String) -> [UUID: Rule] {
        Dictionary(
            rules.filter { isRelevant($0, currentUser: currentUser) }.map { ($0.id, LockSnapshot.normalized($0)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Ret girdilerini (herkes için) zayıflatan liste değişikliği: liste kaldırıldı, kapatıldı, yalnızca işaretleyen
    /// oldu, izin kurallarını kabul etmeye başladı, adresi değişti ya da kullanıcının kapattığı girdileri arttı; ya da iki
    /// belgede de bulunan açık bir ret girdisi kapatıldı ya da liste güncellenmeden (son güncelleme anı aynıyken)
    /// kaldırıldı. Liste eklemek, açmak ve girdi açmak korumayı artırır, sayılmaz; güncellemenin getirdiği girdi
    /// değişiklikleri de sayılmaz (`update-rule-groups`).
    static func weakensDenyGroups(from old: RuleDocument?, to new: RuleDocument) -> Bool {
        guard let old else { return false }
        let lists = Dictionary(new.blocklists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for list in old.blocklists {
            guard let now = lists[list.id] else { return true }
            if (list.isEnabled && !now.isEnabled) || (!list.isWatchlist && now.isWatchlist) || (list.rejectsAllowRules && !now.rejectsAllowRules)
                || list.url != now.url || !Set(now.disabledEntries).isSubset(of: Set(list.disabledEntries)) { return true }
        }
        let entries = denyEntries(of: new)
        let oldLists = Dictionary(old.blocklists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (entry, enabled) in denyEntries(of: old) where enabled {
            if let now = entries[entry] {
                if !now { return true }
            } else if let list = oldLists[entry.group], lists[entry.group]?.lastUpdated == list.lastUpdated {
                return true
            }
        }
        return false
    }

    struct DenyEntry: Hashable {
        let group: UUID
        let key: String
    }

    /// Belgedeki engel listesi ret girdileri ve açık olup olmadıkları (aynı girdi birden çok kez varsa biri açıksa açık).
    static func denyEntries(of document: RuleDocument) -> [DenyEntry: Bool] {
        var entries: [DenyEntry: Bool] = [:]
        for rule in document.rules where rule.origin == .blocklist && rule.action == .deny {
            guard let group = rule.groupID, let key = Blocklist.entryKey(of: rule) else { continue }
            let entry = DenyEntry(group: group, key: key)
            entries[entry] = (entries[entry] ?? false) || rule.isEnabled
        }
        return entries
    }
}
