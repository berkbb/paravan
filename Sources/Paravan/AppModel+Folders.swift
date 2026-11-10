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
        folders.removeAll { $0.id == id }
        if deleteRules {
            rules.removeAll { $0.folderID == id && !$0.isLocked }
        }
        for index in rules.indices where rules[index].folderID == id { rules[index].folderID = nil }
        if case .folder(let selected) = selectedSection, selected == id { selectedSection = .allRules }
        documentChanged()
        log.info(.rules, "Rule group removed (rules \(deleteRules ? "deleted" : "kept"))")
    }

    /// Kuralları bir gruba taşır (nil: gruptan çıkarır). Fabrika kuralları gruplanmaz.
    func setFolder(_ folderID: UUID?, for ids: Set<UUID>) {
        guard requireEditing() else { return }
        for index in rules.indices where ids.contains(rules[index].id) && !rules[index].isLocked { rules[index].folderID = folderID }
        documentChanged()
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
