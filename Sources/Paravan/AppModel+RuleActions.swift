// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Kural eşleşme bildirimi ve sesi

    /// Bir kural bağlantıya uydu (süzgeçte gerçekten, gözlem kipinde gölge olarak). Kuralda bildirim ya da ses seçiliyse
    /// kural ve alan başına dakikada en çok bir kez haber verilir.
    func ruleMatched(_ ruleID: UUID, record: ConnectionRecord, allowed: Bool, observed: Bool, now: Date = Date()) {
        guard let rule = rules.first(where: { $0.id == ruleID }), rule.notifiesOnMatch || rule.playsSoundOnMatch else { return }
        // Bildirim yalnızca seçilen kararda (izin ya da ret) verilir.
        if let only = rule.notifyOn, only != (allowed ? .allow : .deny) { return }
        let key = ruleID.uuidString + "|" + record.domain
        if let last = ruleNotifiedAt[key], now.timeIntervalSince(last) < 60 { return }
        ruleNotifiedAt[key] = now
        if ruleNotifiedAt.count > 2_000 { ruleNotifiedAt = ruleNotifiedAt.filter { now.timeIntervalSince($0.value) < 60 } }
        if rule.playsSoundOnMatch, settings.soundRulesEnabled { Notifications.playSound(named: rule.soundName ?? (allowed ? "Pop" : "Basso")) }
        if rule.notifiesOnMatch, settings.notifyRuleMatches {
            let title = observed ? t(.notifyRuleObservedTitle) : t(allowed ? .notifyRuleAllowedTitle : .notifyRuleDeniedTitle)
            notify(title: title, body: t(.notifyRuleBody, processName(record.process), record.remoteDisplay, ruleSummary(rule)))
        }
    }

    // MARK: - Gereksiz kurallar

    /// Kural kimliği → bulgular (etkin profilden bağımsız; kapalı kurallar hariç).
    var redundancyFindings: [UUID: [RuleAnalysis.Finding]] {
        // `rules` gözlemlenir: değişince görünüm yeniden çizilir ve önbellek sürümü tutmaz.
        _ = rules.count
        if let cache = redundancyCache, cache.revision == rulesRevision { return cache.findings }
        let findings = RuleAnalysis.findings(in: rules, engine: settings.ruleEngine)
        redundancyCache = (rulesRevision, findings)
        return findings
    }

    var redundantRuleCount: Int { redundancyFindings.count }

    /// Bulgunun okunur metni ("Kapsayan kural: …" / "Öncelik hiçbir kararı değiştirmiyor").
    func findingText(_ finding: RuleAnalysis.Finding) -> String {
        switch finding {
        case .coveredBy(let id):
            guard let cover = rule(id) else { return t(.redundantCoveredBy, "–") }
            return t(.redundantCoveredBy, processName(cover.process) + ": " + ruleSummary(cover))
        case .unnecessaryPriority:
            return t(.redundantPriority)
        }
    }

    /// Kapsanan tüm kurallar (silme onayından geçer).
    func deleteCoveredRules() {
        let ids = redundancyFindings.filter { $0.value.contains { if case .coveredBy = $0 { true } else { false } } }.map(\.key)
        guard !ids.isEmpty else { return }
        requestDelete(Set(ids))
    }

    func removeUnnecessaryPriorities() {
        guard requireEditing() else { return }
        let ids = Set(redundancyFindings.filter { $0.value.contains(.unnecessaryPriority) }.map(\.key))
        guard !ids.isEmpty else { return }
        withGlobalRuleAuthorization(for: ids) { [self] in
            for index in rules.indices where ids.contains(rules[index].id) { rules[index].isPriority = false }
            documentChanged()
            showToast(t(.toastPrioritiesRemoved, ids.count))
            log.info(.rules, "Removed unnecessary priority from \(ids.count) rule(s)")
        }
    }

    // MARK: - Uyarı kuyruğu

    /// Uyarının sayacı durduruldu: uzantı bu akışın zaman aşımını uygulamaz.
    func holdAlert(_ flow: FlowDescriptor) {
        xpc?.hold(flowID: flow.id)
    }

    /// "Tümünü İptal Et": bekleyen her bağlantı kural oluşturmadan bir kez reddedilir (güvenli taraf); paneller arada
    /// tek tek açılmaz.
    func cancelAllAlerts() {
        let flows = pendingFlows
        for flow in flows { decide(flow, action: .deny, template: nil, once: true, presentNext: false) }
        alertWindows.dismissAll()
        showAlertQueue = false
        showNextSignatureAlertIfNeeded()
        log.info(.filter, "Cancelled \(flows.count) waiting alert(s) by denying them once")
    }

    /// Kuyruktan tek uyarı: bir kez izin ver / reddet.
    func answerQueued(_ flow: FlowDescriptor, action: RuleAction) {
        decide(flow, action: action, template: nil, once: true)
        if pendingFlows.count <= 1 { showAlertQueue = false }
    }

    /// Kuyruktaki bir uyarıyı öne alır: o akışın tam uyarısı gösterilir.
    func bringAlertToFront(_ flow: FlowDescriptor) {
        guard let index = pendingFlows.firstIndex(where: { $0.id == flow.id }) else { return }
        if let current = pendingFlows.first { alertWindows.dismiss(current.id) }
        pendingFlows.remove(at: index)
        pendingFlows.insert(flow, at: 0)
        showAlertQueue = false
        showNextAlertIfNeeded()
    }
}

extension AppModel {
    /// macOS'un sistem sesleri (kural sesi seçimi için).
    static var systemSounds: [String] {
        let folder = URL(fileURLWithPath: "/System/Library/Sounds")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { ($0 as NSString).deletingPathExtension }
        return names.isEmpty ? ["Basso", "Glass", "Hero", "Ping", "Pop", "Purr", "Submarine", "Tink"] : names.sorted()
    }
}

extension AppModel {
    /// Kuralın programı diskte yok mu (belirli bir yolu olan, herhangi bir süreç olmayan kurallar)?
    func isMissingExecutable(_ rule: Rule) -> Bool {
        let path = rule.process.path
        guard !path.isEmpty, path.hasPrefix("/"), !rule.process.isAnyProcess, !rule.process.isAnyAppleProcess else { return false }
        return !FileManager.default.fileExists(atPath: path)
    }
}

extension AppModel {
    /// Diskteki programı kuralın kimliğine uymayan (ya da diskte olmayan) kurallar; kural sürümüne göre önbellekli.
    /// Diskteki imza ana iş parçacığının dışında okunur (`SignatureLookups`): okunmamış programların kuralları sonuç
    /// gelene dek listede yoktur, liste sonuçlar geldikçe tamamlanır ve hepsi gelince önbelleğe alınır.
    var identityMismatchIDs: Set<UUID> {
        _ = rules.count
        if let cache = identityMismatchCache, cache.revision == rulesRevision { return cache.ids }
        var pending = false
        var ids: Set<UUID> = []
        for rule in rules where rule.origin != .factory && rule.origin != .blocklist && !rule.process.isAnyProcess && !rule.process.isAnyAppleProcess {
            let path = rule.process.path
            guard !path.isEmpty, path.hasPrefix("/") else { continue }
            if isMissingExecutable(rule) {
                ids.insert(rule.id)
                continue
            }
            // Klasör kuralının yolu bir programı değil klasörü gösterir; karşılaştırılacak tek bir kimlik yoktur.
            if rule.identityLevel == .folder { continue }
            guard let identity = SignatureLookups.shared.diskIdentity(path: path) else {
                pending = true
                continue
            }
            if !rule.process.matches(identity, level: rule.identityLevel) { ids.insert(rule.id) }
        }
        if !pending { identityMismatchCache = (rulesRevision, ids) }
        return ids
    }
}
