// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Test modeli: ayarlar, kural belgesi ve kilit işareti geçici konumlarda. `prepare`, model kurulmadan önce kural
/// dosyasını hazırlar.
@MainActor
private func makeStoreModel(
    folder: URL? = nil, keys: InMemoryHistoryKeyProvider = InMemoryHistoryKeyProvider(), prepare: (RuleStore) throws -> Void = { _ in }
) throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanStore2")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = folder ?? FileManager.default.temporaryDirectory.appendingPathComponent("ParavanStore2-\(UUID().uuidString)")
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    try prepare(store)
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem(), historyKeys: keys)
    // Gerçek /Library yoluna hiç bakılmaz.
    model.lockMarker = EditingLockMarker(fileURL: folder.appendingPathComponent("no-marker"))
    return (model, defaults, folder)
}

private func app(_ name: String) -> ProcessIdentity {
    ProcessIdentity(
        path: "/Applications/\(name).app/Contents/MacOS/\(name)", bundleIdentifier: "test.\(name.lowercased())",
        signingIdentifier: "test.\(name.lowercased())", teamIdentifier: "TEAM", displayName: name
    )
}

@MainActor
@Suite struct StoreRoundTwoTests {
    // MARK: M-12

    /// Korumalı kilitte kural dosyasına elle eklenen "yeniden başlatılana dek, her programa izin" açılışta atılır.
    @Test func forgedSessionAllowRuleIsDroppedUnderTheProtectedLock() throws {
        let forged = Rule(process: .anyProcess, action: .allow, lifetime: .untilRestart, origin: .alert, createdAt: Date())
        let sessionDeny = Rule(process: app("Tracker"), action: .deny, lifetime: .untilRestart, origin: .alert, createdAt: Date())
        let permanent = Rule(process: app("Mail"), action: .allow, remote: .host("mail.example"))
        let (model, defaults, folder) = try makeStoreModel { store in
            try store.save(RuleDocument(rules: [forged, sessionDeny, permanent]))
        }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        // İşaret yokken oturum kuralları olduğu gibi kalır (önceki davranış).
        #expect(model.rule(forged.id) != nil)
        model.enforceLockSnapshot()
        #expect(model.rule(forged.id) != nil)
        // İşaret varken (açılıştaki gibi): izin atılır, ret ve kalıcı kurallar kalır, belge yazılır.
        model.lockMarkerPresent = true
        model.editingLock = .locked
        model.enforceLockSnapshot()
        #expect(model.rule(forged.id) == nil)
        #expect(model.rule(sessionDeny.id) != nil && model.rule(permanent.id) != nil)
        model.saveNow()
        #expect(model.store.load()?.rules.contains { $0.id == forged.id } == false)
    }

    /// Olağan akış: kilitliyken uyarıdan oluşturulan oturum kuralı bu süreç boyunca kalır ve yazılır; uygulama
    /// yeniden açılınca (dosyadan okunduğu için) atılır ve program yeniden sorulur.
    @Test func sessionRuleFromAnAlertWorksWhileLockedAndIsAskedAgainAfterRelaunch() throws {
        let (model, defaults, folder) = try makeStoreModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.lockMarkerPresent = true
        model.editingLock = .locked
        let flow = FlowDescriptor(process: app("Editor"), pid: 7, direction: .outgoing, ipProtocol: .tcp, remoteHost: "api.example.com", remoteAddress: "203.0.113.4", remotePort: 443)
        model.pendingFlows = [flow]
        model.decide(flow, action: .allow, template: RuleTemplate(remoteScope: .domain, lifetime: .untilRestart), once: false)
        let created = try #require(model.rules.last)
        #expect(created.process.displayName == "Editor" && created.lifetime.isSession && created.action == .allow)
        model.saveNow()
        #expect(model.store.load()?.rules.contains { $0.id == created.id } == true)

        let relaunched = AppModel(settings: model.settings, store: model.store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
        relaunched.lockMarker = model.lockMarker
        #expect(relaunched.rule(created.id) != nil)
        relaunched.lockMarkerPresent = true
        relaunched.enforceLockSnapshot()
        #expect(relaunched.rule(created.id) == nil)
    }

    // MARK: L-9

    @Test func protectingTheLockWaitsForTheUnreadableFileDecision() async throws {
        let (model, defaults, folder) = try makeStoreModel { store in
            try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("garbage".utf8).write(to: store.fileURL)
        }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.holdsUnreadableDocument)
        #expect(await model.protectLock() == false)
        #expect(model.alert?.message == model.t(.securityLockWaitsForRuleFile))
    }

    // MARK: L-10

    @Test func relaunchingWithAnUnreadableFileKeepsOneCopy() throws {
        let (model, defaults, folder) = try makeStoreModel { store in
            try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("garbage".utf8).write(to: store.fileURL)
        }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        for _ in 0..<3 {
            let again = AppModel(settings: model.settings, store: model.store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
            #expect(again.holdsUnreadableDocument && again.unreadableCopies == model.unreadableCopies)
        }
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".unreadable-") }
        #expect(copies.count == 1)
    }

    // MARK: L-12

    /// Kısmen okunan dosyanın kopyası saklanamazsa ilk kayıt okunamayan kuralları silerdi: beklenir.
    @Test func partlyReadFileWithoutACopyIsHeld() throws {
        let deny = Rule(process: app("Tracker"), action: .deny, remote: .domain("ads.example"))
        var original = Data()
        let (model, defaults, folder) = try makeStoreModel { store in
            var object = try #require(JSONSerialization.jsonObject(with: RuleDocument(rules: [deny]).encoded()) as? [String: Any])
            var rules = try #require(object["rules"] as? [[String: Any]])
            var unknown = rules[0]
            unknown["id"] = UUID().uuidString
            unknown["lifetime"] = "untilTheNextEclipse"
            rules.append(unknown)
            object["rules"] = rules
            original = try JSONSerialization.data(withJSONObject: object)
            let directory = store.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try original.write(to: store.fileURL)
            // Klasör yazılamaz: kopya saklanamaz.
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        }
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.rule(deny.id) != nil)
        #expect(model.holdsUnreadableDocument)
        model.documentChanged()
        model.saveNow()
        #expect(try Data(contentsOf: model.store.fileURL) == original)
        // Kullanıcıya söylenir; kopya yine saklanamıyorsa beklemeye devam edilir.
        model.presentDocumentLoadProblemIfNeeded()
        #expect(model.alert?.message.contains(model.t(.rulesCopyFailedHold)) == true)
        #expect(model.holdsUnreadableDocument)
        // Kopya saklanabilince bekleme kalkar ve ancak o zaman yazılır.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        model.continueWithoutUnreadableDocument()
        #expect(!model.holdsUnreadableDocument)
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".unreadable-") }
        #expect(try kept.contains { try Data(contentsOf: folder.appendingPathComponent($0)) == original })
    }

    // MARK: L-13

    @Test func folderRulePathsDoNotFollowLinksIntoBroadFolders() throws {
        let (model, defaults, folder) = try makeStoreModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let link = folder.appendingPathComponent("tools")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/private/var/tmp")
        let real = folder.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let fine = folder.appendingPathComponent("fine")
        try FileManager.default.createSymbolicLink(atPath: fine.path, withDestinationPath: real.path)
        var broad = Rule(process: ProcessIdentity(path: link.path, displayName: "tools"), action: .allow, identityLevel: .folder)
        broad.process.path = link.path
        var narrow = Rule(process: ProcessIdentity(path: fine.path, displayName: "fine"), action: .allow, identityLevel: .folder)
        narrow.process.path = fine.path
        model.rules += [broad, narrow]
        #expect(model.canonicaliseFolderRulePaths() == 1)
        #expect(model.rule(broad.id)?.process.path == link.path)
        #expect(model.rule(narrow.id)?.process.path == AppModel.canonicalPath(real.path))
        // Bağlı bölüm kökleri ve /private/var/tmp de fazla geniştir.
        guard case .failure(.tooBroad) = AppModel.folderRulePath(for: "/private/var/tmp") else {
            Issue.record("/private/var/tmp should be too broad")
            return
        }
        #expect(AppModel.isTooBroad("/Volumes/Backup", homePath: "/Users/someone"))
        #expect(!AppModel.isTooBroad("/Volumes/Backup/Tools", homePath: "/Users/someone"))
    }

    // MARK: L-14

    @Test func nothingIsWrittenAfterDeletingAllData() async throws {
        let (model, defaults, folder) = try makeStoreModel { store in try store.save(RuleDocument(rules: FactoryRules.all)) }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.pruneTask = Task { try? await Task.sleep(for: .seconds(3600)) }
        let pruning = try #require(model.pruneTask)
        _ = await model.uninstall(deleteData: true, moveToTrash: false)
        #expect(pruning.isCancelled && model.pruneTask == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        // Oturum kapanırken oturum kuralı silinir: silinen klasör yeniden yazılmaz.
        model.rules.append(Rule(process: app("Editor"), action: .allow, lifetime: .untilLogout))
        model.endSession()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: L-25

    /// Okunamayan geçmiş (başka anahtarla şifreli ya da anahtar silinmiş) ilk kayıtta üzerine yazılmaz, yana alınır.
    @Test func unreadableHistoryIsKeptAsideBeforeTheFirstSave() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanStore2-\(UUID().uuidString)")
        let file = folder.appendingPathComponent("history.paravanhistory")
        let otherKeys = InMemoryHistoryKeyProvider(key: SymmetricKey(size: .bits256))
        try HistoryStore(fileURL: file, keyProvider: otherKeys).save(HistorySnapshot(records: [], samples: [TrafficSample(date: Date(), bytesIn: 9, bytesOut: 9)]))
        let original = try Data(contentsOf: file)
        let (model, defaults, _) = try makeStoreModel(folder: folder, keys: InMemoryHistoryKeyProvider(key: SymmetricKey(size: .bits256)))
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        await model.loadHistory().value
        #expect(model.historyLoad == .failed)
        model.traffic.append(TrafficSample(date: Date(), bytesIn: 1, bytesOut: 1))
        model.saveHistoryNow()
        let aside = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("history.paravanhistory.unreadable-") }
        #expect(aside.count == 1)
        #expect(try Data(contentsOf: folder.appendingPathComponent(try #require(aside.first))) == original)
        #expect(try model.historyStore.load()?.samples.count == 1)
        #expect(model.historyLoad == .ready)
    }

    /// Okuma sürerken (ör. Anahtar Zinciri erişim soruyor) kapanış kaydı okunmamış geçmişin üzerine yazmaz.
    @Test func historyIsNotSavedWhileItIsBeingRead() throws {
        let (model, defaults, folder) = try makeStoreModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        try model.historyStore.save(HistorySnapshot(records: [], samples: [TrafficSample(date: Date(), bytesIn: 5, bytesOut: 5)]))
        let original = try Data(contentsOf: model.historyStore.fileURL)
        model.historyLoad = .loading
        model.saveHistoryNow()
        #expect(try Data(contentsOf: model.historyStore.fileURL) == original)
    }
}
