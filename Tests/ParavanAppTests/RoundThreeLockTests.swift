// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Üçüncü inceleme turu: hesap başına korumalı kilit (D-1), silinen liste girdileri (B-5) ve yapılandırma profilinin
/// listeleri (B-6), uygulama modelinde. İşaret ve kopya geçici klasördedir; dosyaların sahibi "root" sayılır.
@MainActor
@Suite struct RoundThreeLockTests {
    private func makeModel(_ document: RuleDocument) throws -> (AppModel, TestDefaults, URL) {
        let defaults = try TestDefaults("ParavanLock3")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanLock3-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        try store.save(document)
        let model = AppModel(settings: AppSettings(defaults: defaults.defaults, bundle: .main), store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
        model.lockMarker = marker(in: folder, uid: getuid())
        return (model, defaults, folder)
    }

    private func marker(in folder: URL, uid: uid_t) -> EditingLockMarker {
        var marker = EditingLockMarker(fileURL: folder.appendingPathComponent("editing-lock-\(uid)"), uid: uid)
        marker.trustedOwnerID = Int(getuid())
        return marker
    }

    /// Açılıştaki gibi: işaret ve kopya yazılır (kopyada `uid`), model kilitli açılmış sayılır.
    private func protect(_ marker: EditingLockMarker, _ document: RuleDocument, uid: uid_t? = nil) throws {
        try Data().write(to: marker.fileURL)
        var snapshot = LockSnapshot(document: document)
        snapshot.uid = uid ?? marker.uid
        try EditingLockMarker.encodeSnapshot(snapshot).write(to: marker.snapshotURL)
    }

    private func relaunch(_ model: AppModel) -> AppModel {
        let again = AppModel(settings: model.settings, store: model.store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
        again.lockMarker = model.lockMarker
        again.lockMarkerPresent = again.lockMarker.isPresent
        again.editingLock = again.lockMarkerPresent ? .locked : again.editingLock
        return again
    }

    private let mail = ProcessIdentity(path: "/Applications/Mail.app/Contents/MacOS/Mail", bundleIdentifier: "test.mail", signingIdentifier: "test.mail", teamIdentifier: "TEAM", displayName: "Mail")

    // MARK: D-1

    /// Başka bir hesabın işareti bu hesabı kilitlemez ve kopyası bu hesabın belgesine geri yüklenmez.
    @Test func anotherAccountsLockNeitherLocksNorRestores() throws {
        let mine = Rule(process: mail, action: .allow, remote: .host("mail.example"))
        let (model, defaults, folder) = try makeModel(RuleDocument(rules: [mine]))
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let other = marker(in: folder, uid: getuid() + 1)
        try protect(other, RuleDocument(rules: [Rule(process: .anyProcess, action: .deny)]))
        let again = relaunch(model)
        #expect(!again.lockMarkerPresent && again.canEdit)
        again.enforceLockSnapshot()
        #expect(again.rule(mine.id) != nil && !again.lockRestoreNotice && !again.lockSnapshotUnreadableNotice)
    }

    /// Bu hesabın işareti var ama kopyası başka bir hesabın (ya da okunamıyor): kilit kalır, hiçbir şey geri yüklenmez,
    /// kullanıcıya söylenir; kapanışta kopya yenilenmek istenir.
    @Test func unreadableSnapshotKeepsTheLockAndRestoresNothing() throws {
        let mine = Rule(process: mail, action: .allow, remote: .host("mail.example"))
        let (model, defaults, folder) = try makeModel(RuleDocument(rules: [mine]))
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        try protect(model.lockMarker, RuleDocument(rules: [Rule(process: .anyProcess, action: .deny)]), uid: getuid() + 1)
        let again = relaunch(model)
        #expect(again.lockMarkerPresent && !again.canEdit)
        again.enforceLockSnapshot()
        #expect(again.rule(mine.id) != nil && !again.rules.contains { $0.process.isAnyProcess && $0.action == .deny && $0.origin == .user })
        #expect(again.lockSnapshotUnreadableNotice && !again.lockRestoreNotice)
        #expect(!again.canEdit && again.lockSnapshotIsStale)
        // Kopya hiç yoksa da aynı.
        try FileManager.default.removeItem(at: again.lockMarker.snapshotURL)
        let third = relaunch(model)
        third.enforceLockSnapshot()
        #expect(third.lockSnapshotUnreadableNotice && third.rule(mine.id) != nil)
    }

    /// Kendi kopyası: dışarıdan eklenen kalıcı izin kuralı geri alınır (önceki davranış sürer).
    @Test func ownSnapshotStillRestores() throws {
        let deny = Rule(process: mail, action: .deny, remote: .host("ads.example"))
        let (model, defaults, folder) = try makeModel(RuleDocument(rules: [deny]))
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        try protect(model.lockMarker, model.document)
        var tampered = model.document
        let forged = Rule(process: .anyProcess, action: .allow)
        tampered.rules.append(forged)
        try model.store.save(tampered)
        let again = relaunch(model)
        again.enforceLockSnapshot()
        #expect(again.lockRestoreNotice && again.rule(forged.id) == nil && again.rule(deny.id) != nil)
    }

    // MARK: B-5

    /// Silinen liste girdileri ve ileri tarihli güncelleme anı açılışta fark edilir; liste yeniden indirilmek üzere işaretlenir.
    @Test func deletedEntriesAreNoticedAndTheListIsUpdatedAgain() throws {
        // Adres indirilemez (yerel ad): yeniden indirme ağa çıkmaz.
        let list = Blocklist(name: "L", url: URL(string: "https://localhost/l.txt")!, updateInterval: .daily, lastUpdated: Date().addingTimeInterval(-3600))
        let entries = ["a.example", "b.example"].map { Rule(process: .anyProcess, action: .deny, remote: .domain($0), groupID: list.id, origin: .blocklist) }
        let (model, defaults, folder) = try makeModel(RuleDocument(rules: entries, blocklists: [list]))
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        try protect(model.lockMarker, model.document)
        var tampered = model.document
        tampered.rules.removeAll { $0.origin == .blocklist }
        tampered.blocklists[0].lastUpdated = Date().addingTimeInterval(100 * 365 * 24 * 3600)
        try model.store.save(tampered)
        let again = relaunch(model)
        again.settings.notifyBlocklistFailures = false
        again.enforceLockSnapshot()
        #expect(again.lockRestoreNotice)
        #expect(again.blocklists.first?.lastUpdated == nil)
    }

    // MARK: B-6

    /// Korumalı kilitte yapılandırma profilinin kural grubu her açılışta "dışarıdan değiştirildi" sayılmaz ve aynı
    /// kimlikle kalır.
    @Test func managedConfigurationRaisesNoAlarmUnderTheProtectedLock() throws {
        let deny = Rule(process: mail, action: .deny, remote: .host("ads.example"))
        let (model, defaults, folder) = try makeModel(RuleDocument(rules: [deny]))
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        // Kilit, profil listeyi dağıtmadan önce korundu.
        try protect(model.lockMarker, model.document)
        let url = URL(string: "https://example.com/managed.json")!
        let configuration = ManagedConfiguration(forcedKeys: [ManagedConfiguration.ruleGroups], ruleGroupURLs: [url])
        var ids: [UUID] = []
        for _ in 0..<3 {
            let again = relaunch(model)
            again.enforceLockSnapshot()
            again.applyManagedConfiguration(configuration)
            #expect(!again.lockRestoreNotice)
            ids.append(try #require(again.blocklists.first { $0.url == url }).id)
            again.saveNow()
        }
        #expect(Set(ids).count == 1)
    }
}
