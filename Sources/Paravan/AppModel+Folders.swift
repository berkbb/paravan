// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Yerel kural grupları

    func addFolder(named name: String, with ids: Set<UUID> = []) {
        guard requireEditing() else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let folder = RuleFolder(name: trimmed)
        folders.append(folder)
        for index in rules.indices where ids.contains(rules[index].id) && !rules[index].isLocked { rules[index].folderID = folder.id }
        selectedSection = .folder(folder.id)
        documentChanged()
        log.info(.rules, "Rule group created")
    }

    func renameFolder(_ id: UUID, to name: String) {
        guard requireEditing(), let index = folders.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        folders[index].name = trimmed
        documentChanged()
    }

    /// Grubu siler; `deleteRules` ise üyeleri de silinir (fabrika kuralları hiçbir zaman), değilse grupsuz kalır.
    func removeFolder(_ id: UUID, deleteRules: Bool) {
        guard requireEditing() else { return }
        // Üyeleri silinecekse herkesin (ya da başka bir hesabın) kuralları kapıdan geçer.
        withGlobalRuleAuthorization(affecting: deleteRules ? rules.filter { $0.folderID == id && !$0.isLocked } : []) { [self] in
            folders.removeAll { $0.id == id }
            if deleteRules {
                rules.removeAll { $0.folderID == id && !$0.isLocked }
            }
            for index in rules.indices where rules[index].folderID == id { rules[index].folderID = nil }
            if case .folder(let selected) = selectedSection, selected == id { selectedSection = .allRules }
            documentChanged()
            log.info(.rules, "Rule group removed (rules \(deleteRules ? "deleted" : "kept"))")
        }
    }

    /// Kuralları bir gruba taşır (nil: gruptan çıkarır). Fabrika kuralları gruplanmaz.
    func setFolder(_ folderID: UUID?, for ids: Set<UUID>) {
        guard requireEditing() else { return }
        for index in rules.indices where ids.contains(rules[index].id) && !rules[index].isLocked { rules[index].folderID = folderID }
        documentChanged()
    }

    func setFolderNotes(_ id: UUID, _ notes: String) {
        guard requireEditing(), let index = folders.firstIndex(where: { $0.id == id }), folders[index].notes != notes else { return }
        folders[index].notes = notes
        documentChanged()
    }

    /// ⌥ ile bırakılınca: kuralların kopyaları gruba eklenir (özgünler yerinde kalır).
    func copyRules(_ ids: Set<UUID>, toFolder folderID: UUID) {
        guard requireEditing() else { return }
        let copies = rules.filter { ids.contains($0.id) && !$0.isLocked && $0.origin != .blocklist }.map { rule -> Rule in
            var copy = rule
            copy.id = UUID()
            copy.folderID = folderID
            copy.useCount = 0
            copy.lastUsedAt = nil
            copy.modifiedAt = Date()
            return copy
        }
        guard !copies.isEmpty else { return }
        // Kopya yeni bir kuraldır: herkes, sistem hesapları ya da başka bir hesap için kopya kapıdan geçer.
        withGlobalRuleAuthorization(affecting: copies) { [self] in
            rules += copies
            documentChanged()
        }
    }

    func folderRuleIDs(_ id: UUID) -> Set<UUID> { Set(rules.filter { $0.folderID == id }.map(\.id)) }

    /// Grubun durumu: hepsi açık true, hepsi kapalı false, karışık ya da boşsa nil.
    func folderEnabledState(_ id: UUID) -> Bool? {
        let members = rules.filter { $0.folderID == id }
        guard !members.isEmpty else { return nil }
        if members.allSatisfy(\.isEnabled) { return true }
        if members.allSatisfy({ !$0.isEnabled }) { return false }
        return nil
    }

    /// Gruptaki bütün kuralları birlikte açar ya da kapatır.
    func setFolderEnabled(_ enabled: Bool, _ id: UUID) {
        setEnabled(enabled, for: folderRuleIDs(id))
    }
}

extension AppModel {
    /// Kenar çubuğunda seçili yerel grup (yoksa nil).
    var selectedFolderID: UUID? {
        if case .folder(let id) = selectedSection { return id }
        return nil
    }
}
