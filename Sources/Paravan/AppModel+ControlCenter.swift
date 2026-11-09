// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Control Center (menü çubuğu paneli)

    /// Paneldeki son etkinlik penceresi.
    static let controlCenterWindow: TimeInterval = 5 * 60

    /// Son 5 dakikada en çok trafik yapan süreçler.
    func topProcesses(limit: Int = 5, now: Date = Date()) -> [(process: ProcessIdentity, bytes: Int64)] {
        let cutoff = now.addingTimeInterval(-Self.controlCenterWindow)
        var table: [String: (process: ProcessIdentity, bytes: Int64)] = [:]
        for record in monitoredRecords where (record.endedAt ?? now) >= cutoff {
            let current = table[record.process.matchKey] ?? (record.process, 0)
            table[record.process.matchKey] = (current.process, current.bytes + record.totalBytes)
        }
        return table.values.sorted { $0.bytes > $1.bytes }.prefix(limit).map { $0 }
    }

    /// Son 5 dakikada reddedilen (gözlem kipinde: kurallar uygulansaydı reddedilecek) bağlantılar, sürece göre; her
    /// süreçte karşı uç başına bir kayıt (en yenisi).
    struct DeniedGroup: Identifiable {
        var id: String { process.matchKey }
        let process: ProcessIdentity
        var records: [ConnectionRecord]
    }

    func recentlyDeniedGroups(now: Date = Date()) -> [DeniedGroup] {
        let cutoff = now.addingTimeInterval(-Self.controlCenterWindow)
        var groups: [String: DeniedGroup] = [:]
        var order: [String] = []
        for record in monitoredRecords.reversed() where record.startedAt >= cutoff {
            let denied = record.outcome == .denied || (monitorMode == .sampling && record.shadowOutcome == .denied)
            guard denied else { continue }
            let key = record.process.matchKey
            if groups[key] == nil {
                groups[key] = DeniedGroup(process: record.process, records: [])
                order.append(key)
            }
            if !(groups[key]?.records.contains { $0.remoteDisplay == record.remoteDisplay } ?? true) { groups[key]?.records.append(record) }
        }
        return order.compactMap { groups[$0] }
    }

    /// Sürecin etkin 5 dakikalık geçici kuralı (geri sayım rozeti için).
    func temporaryRule(for process: ProcessIdentity, action: RuleAction, remote: RemoteSpec? = nil) -> Rule? {
        rules.first { rule in
            rule.lifetime == .fiveMinutes && rule.action == action && rule.process.matchKey == process.matchKey
                && (remote.map { rule.remote == $0 } ?? true) && !rule.isExpired()
        }
    }

    /// "5 dakika reddet": sürecin bütün bağlantıları öncelikli bir geçici kuralla reddedilir.
    func denyForFiveMinutes(_ process: ProcessIdentity) {
        guard requireEditing() else { return }
        if let existing = temporaryRule(for: process, action: .deny) { rules.removeAll { $0.id == existing.id } }
        rules.append(Rule(process: process, action: .deny, direction: .any, remote: .any, lifetime: .fiveMinutes, isPriority: true, origin: .monitor))
        documentChanged()
        showToast(t(.ccTemporaryDenied, processName(process)), systemImage: "timer")
        log.info(.rules, "Temporary 5-minute deny for a process")
    }

    /// "5 dakika izin ver": reddedilen bağlantının karşı ucuna (ad varsa ana makine, yoksa adres) öncelikli geçici izin.
    func allowForFiveMinutes(_ record: ConnectionRecord) {
        guard requireEditing() else { return }
        let remote: RemoteSpec = record.remoteHost.map { .host($0) } ?? .address(record.remoteAddress)
        if let existing = temporaryRule(for: record.process, action: .allow, remote: remote) { rules.removeAll { $0.id == existing.id } }
        rules.append(Rule(process: record.process, action: .allow, direction: record.direction, remote: remote, lifetime: .fiveMinutes, isPriority: true, origin: .monitor))
        documentChanged()
        showToast(t(.ccTemporaryAllowed, processName(record.process), record.remoteDisplay), systemImage: "timer")
        log.info(.rules, "Temporary 5-minute allow for a denied connection")
    }

    /// "Zamanlayıcıyı iptal et": geçici kural hemen kalkar.
    func cancelTimer(_ ruleID: UUID) {
        guard requireEditing() else { return }
        rules.removeAll { $0.id == ruleID }
        documentChanged()
    }

    /// Bu bağlantıya uyan kurallar kurallar penceresinde seçilir.
    func showRules(for record: ConnectionRecord) {
        let ids = Set(matchingRules(for: record).map(\.id))
        selectedSection = .allRules
        searchText = ""
        selectedRuleIDs = ids
        presentMainWindow()
    }

    /// Bağlantıyı reddeden engel listesi girdisi listesinde gösterilir.
    func blocklistRule(for record: ConnectionRecord) -> Rule? {
        guard let id = record.ruleID, let rule = rules.first(where: { $0.id == id }), rule.origin == .blocklist, rule.groupID != nil else { return nil }
        return rule
    }

    func showInBlocklist(_ record: ConnectionRecord) {
        guard let rule = blocklistRule(for: record), let group = rule.groupID else { return }
        selectedSection = .blocklist(group)
        searchText = ""
        selectedRuleIDs = [rule.id]
        presentMainWindow()
    }

    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
