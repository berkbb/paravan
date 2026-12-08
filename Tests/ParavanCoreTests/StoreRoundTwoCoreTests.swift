// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Testing
@testable import ParavanCore

/// İkinci inceleme turu: korunan kopya, kural dosyası kopyaları, yedekler ve geçmiş.
@Suite struct StoreRoundTwoCoreTests {
    let app = identity("Editor", signing: "test.editor", team: "TEAM")

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-store2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: M-12 oturum kuralları

    /// Kopya oturum kurallarını izlemez; dosyaya eklenen oturum izni kopyayla uyuşur ama açılışta güvenilmez sayılır.
    @Test func forgedSessionAllowRuleIsUntrustedAtLaunch() throws {
        let locked = RuleDocument(rules: [Rule(process: app, action: .deny, remote: .domain("ads.example"))])
        let snapshot = try RuleDocument.decoder().decode(LockSnapshot.self, from: EditingLockMarker.encodeSnapshot(LockSnapshot(document: locked)))
        let forged = Rule(process: .anyProcess, action: .allow, lifetime: .untilRestart, origin: .alert, createdAt: Date())
        var tampered = locked
        tampered.rules.append(forged)
        #expect(snapshot.matches(tampered))
        #expect(LockSnapshot.isUntrustedAtLaunch(forged))
        #expect(LockSnapshot.isUntrustedAtLaunch(Rule(process: app, action: .ask, lifetime: .untilLogout)))
        #expect(!LockSnapshot.isUntrustedAtLaunch(Rule(process: app, action: .deny, lifetime: .untilQuit)))
        #expect(!LockSnapshot.isUntrustedAtLaunch(Rule(process: app, action: .allow)))
    }

    // MARK: L-23 kopyanın yeni alanları

    @Test func snapshotsWithoutTheNewFieldsStillVerify() throws {
        let profile = Profile(name: "Work")
        let document = RuleDocument(rules: [Rule(process: app, action: .deny)], profiles: [profile])
        var object = try #require(JSONSerialization.jsonObject(with: EditingLockMarker.encodeSnapshot(LockSnapshot(document: document))) as? [String: Any])
        #expect(object["state"] != nil)
        object.removeValue(forKey: "state")
        let old = try RuleDocument.decoder().decode(LockSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.state == nil)
        // Eski kopyada etkin profil ve profil değişimi yoktur: karşılaştırılmaz.
        var changed = document
        changed.activeProfileID = profile.id
        changed.profileSwitching.isEnabled = true
        #expect(old.matches(document) && old.matches(changed))
        #expect(old.restore(into: changed).activeProfileID == profile.id)
    }

    @Test func disabledBlocklistEntriesAreDetectedAndReenabled() {
        let now = Date()
        var list = Blocklist(name: "L", url: URL(string: "https://example.com/l")!, disabledEntries: ["false.example"])
        let entries = ["a.example", "b.example", "false.example"].map {
            Rule(process: .anyProcess, action: .deny, remote: .domain($0), isEnabled: $0 != "false.example", groupID: list.id, origin: .blocklist)
        }
        let original = RuleDocument(rules: entries, blocklists: [list])
        let snapshot = LockSnapshot(document: original, now: now)
        #expect(snapshot.matches(original, now: now))

        // Kilitliyken olağan: liste güncellemesi girdileri yeni kimliklerle, listeye göre açık/kapalı yeniden üretir.
        let updated = BlocklistParser.rules(for: BlocklistParser.parse("a.example\nc.example\nfalse.example", format: .domains), blocklist: list, approved: true)
        #expect(updated.count == 3 && updated.contains { !$0.isEnabled })
        var recorded = list
        recorded.lastUpdated = now.addingTimeInterval(60) // güncelleme anını işler (`BlocklistUpdate.record`)
        #expect(snapshot.matches(RuleDocument(rules: updated, blocklists: [recorded]), now: now.addingTimeInterval(120)))

        // Dışarıdan: girdi kapatıldı.
        var tampered = original
        tampered.rules[0].isEnabled = false
        #expect(!snapshot.matches(tampered, now: now))
        let restored = snapshot.restore(into: tampered, now: now)
        #expect(restored.rules[0].isEnabled && !restored.rules[2].isEnabled)
        #expect(snapshot.matches(restored, now: now))

        // Dışarıdan: liste ve girdileri kapatıldı; geri yükleme listeyle birlikte girdileri de açar.
        var off = original
        off.blocklists[0].isEnabled = false
        for index in off.rules.indices { off.rules[index].isEnabled = false }
        #expect(!snapshot.matches(off, now: now))
        let reopened = snapshot.restore(into: off, now: now)
        #expect(reopened.blocklists[0].isEnabled && reopened.rules[0].isEnabled && reopened.rules[1].isEnabled && !reopened.rules[2].isEnabled)
        #expect(snapshot.matches(reopened, now: now))

        // Kilitlenirken kapalı olan liste: girdileri kapalı kalabilir.
        list.isEnabled = false
        let closed = RuleDocument(rules: entries.map { var rule = $0; rule.isEnabled = false; return rule }, blocklists: [list])
        #expect(LockSnapshot(document: closed, now: now).matches(closed, now: now))
    }

    /// "Yeni kurallar kapalı eklensin" seçenekli kural grubu: kilitliyken gelen yeni kural kapalı gelebilir, kilitlenirken
    /// açık olan kural kapatılamaz.
    @Test func ruleGroupNewRulesMayArriveDisabledButKnownOnesStayOn() {
        let now = Date()
        var group = Blocklist(name: "G", url: URL(string: "https://example.com/g")!, isRuleGroup: true)
        group.format = .paravanRules
        group.addsNewRulesDisabled = true
        let known = Rule(process: app, action: .deny, remote: .domain("bad.example"), groupID: group.id, origin: .blocklist)
        let original = RuleDocument(rules: [known], blocklists: [group])
        let snapshot = LockSnapshot(document: original, now: now)

        let fresh = Rule(process: app, action: .deny, remote: .domain("new.example"), groupID: group.id, origin: .blocklist)
        let policy = RuleOperations.applyGroupPolicy([known, fresh], previous: [known], newDisabled: true, rejectAllow: false)
        #expect(policy.contains { !$0.isEnabled })
        var recorded = group
        recorded.lastUpdated = now.addingTimeInterval(60) // güncelleme anını işler (`BlocklistUpdate.record`)
        #expect(snapshot.matches(RuleDocument(rules: policy, blocklists: [recorded]), now: now.addingTimeInterval(120)))

        var tampered = original
        tampered.rules[0].isEnabled = false
        #expect(!snapshot.matches(tampered, now: now))
        #expect(snapshot.restore(into: tampered, now: now).rules[0].isEnabled)
    }

    @Test func activeProfileAndProfileSwitchingAreProtected() {
        let now = Date()
        let home = Profile(name: "Home"), open = Profile(name: "Open"), cafe = Profile(name: "Cafe")
        var switching = ProfileSwitching(isEnabled: false, assignments: [NetworkAssignment(id: "iface@aa:bb:cc:dd:ee:ff", displayName: "Office", profileID: cafe.id)])
        let original = RuleDocument(profiles: [home, open, cafe], activeProfileID: home.id, profileSwitching: switching)
        let snapshot = LockSnapshot(document: original, now: now)

        // Dışarıdan: izin veren profil etkinleştirildi (profil değişimi kapalıyken açıklanamaz).
        var tampered = original
        tampered.activeProfileID = open.id
        #expect(!snapshot.matches(tampered, now: now))
        #expect(snapshot.restore(into: tampered, now: now).activeProfileID == home.id)
        // Kilitliyken elle geçiş ayarı açıksa her profil olağandır.
        #expect(snapshot.matches(tampered, now: now, allowsProfileSwitching: true))

        // Dışarıdan: profil değişimi açıldı.
        var enabled = original
        enabled.profileSwitching.isEnabled = true
        #expect(!snapshot.matches(enabled, now: now))
        #expect(!snapshot.restore(into: enabled, now: now).profileSwitching.isEnabled)

        // Ağa katılınca değişenler (son görülme, ad, konum) olağandır; atanan profil değildir.
        var seen = original
        seen.profileSwitching.assignments[0].lastSeen = now.addingTimeInterval(3600)
        seen.profileSwitching.assignments[0].displayName = "Office 2"
        seen.profileSwitching.assignments[0].latitude = 44.43
        #expect(snapshot.matches(seen, now: now))
        var reassigned = seen
        reassigned.profileSwitching.assignments[0].profileID = open.id
        #expect(!snapshot.matches(reassigned, now: now))
        let back = snapshot.restore(into: reassigned, now: now)
        #expect(back.profileSwitching.assignments[0].profileID == cafe.id && back.profileSwitching.assignments[0].displayName == "Office 2")

        // Profil değişimi açıkken atamanın profiline (ya da profilsiz) geçiş olağandır.
        switching.isEnabled = true
        let automatic = RuleDocument(profiles: [home, open, cafe], activeProfileID: home.id, profileSwitching: switching)
        let autoSnapshot = LockSnapshot(document: automatic, now: now)
        var moved = automatic
        moved.activeProfileID = cafe.id
        #expect(autoSnapshot.matches(moved, now: now))
        moved.activeProfileID = nil
        #expect(autoSnapshot.matches(moved, now: now))
        moved.activeProfileID = open.id
        #expect(!autoSnapshot.matches(moved, now: now))
    }

    // MARK: L-10 kural dosyası kopyaları

    @Test func unreadableCopiesAreNotDuplicatedForTheSameContent() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        try Data("garbage".utf8).write(to: store.fileURL)
        try Data("older garbage".utf8).write(to: store.fileURL.appendingPathExtension("bak"))
        let start = Date()
        var kept: [[URL]] = []
        for launch in 0..<4 { kept.append(store.keepCopiesOfUnreadable(includingPreviousCopy: true, now: start.addingTimeInterval(Double(launch)))) }
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("unreadable") }
        #expect(copies.count == 2)
        #expect(kept.allSatisfy { $0 == kept[0] })
        #expect(try Data(contentsOf: kept[0][0]) == Data("garbage".utf8))
        // İçerik değişirse eskisi silinmez, yenisi eklenir.
        try Data("other garbage".utf8).write(to: store.fileURL)
        let changed = store.keepCopiesOfUnreadable(includingPreviousCopy: false, now: start.addingTimeInterval(10))
        #expect(changed.first != kept[0][0])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("unreadable") }.count == 3)
        // Kısmen okunan dosyanın kopyası da yinelenmez.
        let first = store.keepCopyOfPartlyReadFile(fromPreviousCopy: false, now: start)
        let second = store.keepCopyOfPartlyReadFile(fromPreviousCopy: false, now: start.addingTimeInterval(5))
        #expect(first != nil && first == second)
    }

    // MARK: L-28 yedekler

    @Test func commandLineBackupsDoNotEvictDailyBackups() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = BackupStore(directory: folder)
        let document = RuleDocument(rules: FactoryRules.all)
        let daily = try #require(try store.backupIfDue(document))
        for _ in 0..<20 { try store.write(document, prefix: "cli") }
        let backups = store.backups()
        #expect(backups.map(\.lastPathComponent).contains(daily.lastPathComponent))
        #expect(backups.filter { BackupStore.kind(of: $0) == .commandLine }.count == store.keep)
        // Komut satırı yedekleri günlük yedeği ertelemez (yalnızca günlük yedeğin yaşı sayılır).
        #expect(try store.backupIfDue(document, now: Date().addingTimeInterval(25 * 3600)) != nil)
    }

    @Test func backupsInTheSameInstantDoNotOverwriteEachOther() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = BackupStore(directory: folder)
        let now = Date()
        let first = try store.write(RuleDocument(rules: [Rule(process: app, action: .allow)]), prefix: "before-restore", now: now)
        let second = try store.write(RuleDocument(rules: [Rule(process: app, action: .deny)]), prefix: "before-restore", now: now)
        #expect(first != second)
        #expect(try RuleDocument.decode(Data(contentsOf: first)).rules.first?.action == .allow)
        #expect(try RuleDocument.decode(Data(contentsOf: second)).rules.first?.action == .deny)
        // Geçici dosya kalmaz; eski adlı yedekler listelenir ve türü tanınır.
        let legacy = folder.appendingPathComponent("daily-2026-01-02-030405." + RuleDocument.backupExtension)
        try RuleDocument().encoded().write(to: legacy)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)).count == 3)
        #expect(store.backups().map(\.lastPathComponent).contains(legacy.lastPathComponent) && BackupStore.kind(of: legacy) == .daily)
    }

    // MARK: L-25 geçmiş

    @Test func historyWithADeletedKeyIsKeptAsideNotOverwritten() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let keys = InMemoryHistoryKeyProvider()
        let store = HistoryStore(fileURL: folder.appendingPathComponent("history.paravanhistory"), keyProvider: keys)
        try store.save(HistorySnapshot(records: [], samples: [TrafficSample(date: Date(), bytesIn: 1, bytesOut: 2)]))
        let original = try Data(contentsOf: store.fileURL)
        let oldKey = try #require(try keys.key(create: false))
        try keys.deleteKey()
        #expect(throws: HistoryStore.StoreError.noKey) { try store.load() }
        try store.save(HistorySnapshot(records: [], samples: []))
        let aside = try #require(store.setAsideCopies().first)
        #expect(try Data(contentsOf: aside) == original)
        // Eski anahtar geri gelirse yana alınan dosya okunabilir.
        let recovered = HistoryStore(fileURL: aside, keyProvider: InMemoryHistoryKeyProvider(key: oldKey))
        #expect(try recovered.load()?.samples.count == 1)
        // "Geçmişi sil" yana alınanları da siler.
        store.erase()
        #expect(store.setAsideCopies().isEmpty && !FileManager.default.fileExists(atPath: store.fileURL.path))
    }
}
