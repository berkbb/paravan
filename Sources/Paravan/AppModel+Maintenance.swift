// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Süresi dolan geçici kurallar

    /// `previous` içinde olup artık kurallarda olmayan geçici kullanıcı kuralları öneri listesine alınır (kimlik
    /// denetimi, engel listesi ve fabrika kuralları hariç; aynı imzalı olanlar tekrar eklenmez).
    func retireTemporaryRules(_ previous: [Rule]) {
        let remaining = Set(rules.map(\.id))
        let retired = previous.filter { rule in
            !remaining.contains(rule.id) && rule.lifetime.isTemporary
                && rule.origin != .identityCheck && rule.origin != .blocklist && rule.origin != .factory
        }
        guard !retired.isEmpty else { return }
        var known = Set(expiredRules.map(\.signature))
        for rule in retired where known.insert(rule.signature).inserted { expiredRules.append(rule) }
        if expiredRules.count > RuleDocument.expiredLimit { expiredRules.removeFirst(expiredRules.count - RuleDocument.expiredLimit) }
    }

    /// Önerideki süresi dolmuş kuralı kalıcı olarak geri ekler.
    /// Kural herkes, sistem hesapları ya da başka bir hesap içinse kalıcı yapmak yönetici kimliği ister (ayar açıksa);
    /// kimlik verilmezse kural öneri listesinde kalır.
    func restoreExpiredRule(_ id: UUID) {
        guard requireEditing(), let expired = expiredRules.first(where: { $0.id == id }) else { return }
        withGlobalRuleAuthorization(affecting: [expired]) { [self] in
            guard let index = expiredRules.firstIndex(where: { $0.id == id }) else { return }
            var rule = expiredRules.remove(at: index)
            rule.id = UUID()
            rule.lifetime = .forever
            rule.expiresAt = nil
            rule.isApproved = true
            if !rules.contains(where: { $0.signature == rule.signature }) { rules.append(rule) }
            documentChanged()
            showToast(t(.toastRuleCreated, processName(rule.process)))
        }
    }

    func dismissExpiredRule(_ id: UUID) {
        expiredRules.removeAll { $0.id == id }
        documentChanged()
    }

    // MARK: - Kullanılmayan kurallar

    /// Seçilen süredir hiç uymamış, açık kullanıcı kuralları (fabrika, engel listesi ve geçici kurallar hariç).
    var unusedRules: [Rule] {
        let cutoff = Calendar.current.date(byAdding: .month, value: -unusedPeriodMonths, to: Date()) ?? Date()
        return rules.filter { rule in
            rule.isEnabled && !rule.isLocked && rule.origin != .blocklist && !rule.lifetime.isTemporary
                && (rule.lastUsedAt ?? rule.createdAt) < cutoff
        }
    }

    func deleteUnusedRules() {
        let ids = Set(unusedRules.map(\.id))
        guard !ids.isEmpty else { return }
        requestDelete(ids)
    }
}
