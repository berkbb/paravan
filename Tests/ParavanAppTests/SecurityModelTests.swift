// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Test modeli: ayarlar ve kural belgesi geçici konumlarda. `prepare`, model kurulmadan önce kural dosyasını hazırlar.
@MainActor
private func makeSecurityModel(prepare: (RuleStore) throws -> Void = { _ in }) throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanSecurity")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanSecurity-\(UUID().uuidString)")
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    try prepare(store)
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
    return (model, defaults, folder)
}

private func process(_ name: String) -> ProcessIdentity {
    ProcessIdentity(
        path: "/Applications/\(name).app/Contents/MacOS/\(name)", bundleIdentifier: "test.\(name.lowercased())",
        signingIdentifier: "test.\(name.lowercased())", teamIdentifier: "TEAM", displayName: name
    )
}

private func flow(_ name: String, user: String? = nil) -> FlowDescriptor {
    FlowDescriptor(process: process(name), pid: 7, direction: .outgoing, ipProtocol: .tcp, remoteHost: "api.example.com", remoteAddress: "203.0.113.4", remotePort: 443, user: user)
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<4_000 where !condition() { try await Task.sleep(for: .milliseconds(2)) }
    #expect(condition())
}

@MainActor
@Suite struct SecurityModelTests {
    // MARK: Düzenleme kilidi

    @Test func lockedAlertCreatesOnlyASessionRuleEvenForTimedLifetimes() throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.lockEditing()
        for (index, lifetime) in [RuleLifetime.thirtyDays, .oneHour, .forever, .untilLogout].enumerated() {
            let flow = flow("App\(index)")
            model.pendingFlows = [flow]
            model.decide(flow, action: .allow, template: RuleTemplate(remoteScope: .domain, lifetime: lifetime), once: false)
            let rule = try #require(model.rules.last)
            #expect(rule.process.displayName == "App\(index)" && rule.lifetime.isSession)
            #expect(rule.lifetime == (lifetime == .untilLogout ? .untilLogout : .untilQuit))
            #expect(!LockSnapshot.isProtected(rule))
        }
    }

    @Test func lockAndFactoryRulesAreHonouredByQuickRuleActions() throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        var timed = Rule(process: process("Timed"), action: .allow, lifetime: .oneHour)
        timed.expiresAt = RuleLifetime.oneHour.expiry(from: Date())
        model.rules.append(timed)
        let profile = Profile(name: "Work")
        model.profiles = [profile]
        let factory = try #require(model.rules.first { $0.origin == .factory })
        let ids: Set<UUID> = [factory.id, timed.id]
        model.setPriority(true, for: ids)
        model.setProfile(profile.id, for: ids)
        model.makePermanent(ids)
        let factoryAfter = try #require(model.rule(factory.id))
        #expect(factoryAfter.isPriority == factory.isPriority && factoryAfter.profileID == factory.profileID && factoryAfter.lifetime == factory.lifetime)
        let timedAfter = try #require(model.rule(timed.id))
        #expect(timedAfter.isPriority && timedAfter.profileID == profile.id && timedAfter.lifetime == .forever && timedAfter.expiresAt == nil)
        // Fabrika kuralı yine de kapatılabilir.
        model.setEnabled(false, for: [factory.id])
        #expect(model.rule(factory.id)?.isEnabled == false)
        // Kilitliyken not da değişmez.
        model.lockEditing()
        model.updateNotes("changed while locked", for: timed.id)
        #expect(model.rule(timed.id)?.notes == "")
        model.alert = nil
    }

    // MARK: Kural dosyası

    @Test func unreadableRuleFileIsCopiedAndNotOverwrittenBeforeTheUserDecides() throws {
        let garbage = Data("{ not a rule document".utf8)
        let (model, defaults, folder) = try makeSecurityModel { store in
            try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try garbage.write(to: store.fileURL)
        }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.rules.allSatisfy { $0.origin == .factory } && !model.rules.isEmpty)
        #expect(model.holdsUnreadableDocument)
        guard case .unreadable(let keptAs) = model.documentLoadProblem else {
            Issue.record("the unreadable file should have been reported")
            return
        }
        let kept = folder.appendingPathComponent(try #require(keptAs))
        #expect(try Data(contentsOf: kept) == garbage)
        // Karar verilene dek ne günlük yedek ne de kural dosyası yazılır: özgün dosya yerinde ve olduğu gibi kalır.
        model.backupIfDue()
        #expect(model.backupStore.backups().isEmpty)
        model.documentChanged()
        model.saveNow()
        #expect(model.saveTask == nil)
        #expect(try Data(contentsOf: model.store.fileURL) == garbage)
        // Kullanıcıya bildirilir; yedek olmadığı için fabrika kurallarıyla sürülür ve ancak şimdi yazılır.
        model.presentDocumentLoadProblemIfNeeded()
        #expect(model.alert?.title == model.t(.rulesUnreadableTitle))
        #expect(model.alert?.message.contains(model.t(.rulesUnreadableNoBackups)) == true)
        #expect(!model.holdsUnreadableDocument && model.documentLoadProblem == nil)
        model.saveNow()
        #expect(try Data(contentsOf: kept) == garbage)
        #expect(model.store.load()?.rules.allSatisfy { $0.origin == .factory } == true)
    }

    @Test func quittingWithoutADecisionAsksAgainAtTheNextLaunch() throws {
        let garbage = Data("{ not a rule document".utf8)
        let (model, defaults, folder) = try makeSecurityModel { store in
            let directory = store.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try garbage.write(to: store.fileURL)
            try BackupStore(directory: directory.appendingPathComponent("Backups", isDirectory: true)).write(RuleDocument(), prefix: "daily")
        }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.holdsUnreadableDocument)
        // Kapanış: hiçbir şey yazılmaz.
        model.saveNow()
        let relaunched = AppModel(settings: model.settings, store: model.store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
        #expect(relaunched.holdsUnreadableDocument)
        guard case .unreadable = relaunched.documentLoadProblem else {
            Issue.record("the unreadable file should be reported again")
            return
        }
        #expect(try Data(contentsOf: model.store.fileURL) == garbage)
    }

    @Test func backingOutOfTheRestoreChooserAsksAgain() async throws {
        let (model, defaults, folder) = try makeSecurityModel { store in
            let directory = store.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("garbage".utf8).write(to: store.fileURL)
            try BackupStore(directory: directory.appendingPathComponent("Backups", isDirectory: true)).write(RuleDocument(), prefix: "daily")
        }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.presentDocumentLoadProblemIfNeeded()
        let first = try #require(model.alert)
        // "Yedekten Geri Yükle…": seçici açılır, kullanıcı vazgeçer.
        model.alert = nil
        first.action?()
        #expect(model.presentRestoreChooser)
        model.presentRestoreChooser = false
        try await waitUntil { model.alert != nil }
        #expect(model.alert?.title == model.t(.rulesUnreadableTitle) && model.alert?.id != first.id)
        // Başka bir uyarı onun yerini alırsa (ör. açılıştaki güncelleme izni) o yanıtlanınca yine sorulur.
        let second = try #require(model.alert)
        model.alert = AlertItem(title: "other", message: "")
        model.alert = nil
        try await waitUntil { model.alert != nil }
        #expect(model.alert?.title == model.t(.rulesUnreadableTitle) && model.alert?.id != second.id)
        // "Fabrika Kurallarıyla Sürdür" beklemeyi bitirir.
        model.alert?.cancelAction?()
        #expect(!model.holdsUnreadableDocument && model.unreadableDecisionTask == nil)
    }

    @Test func unreadableRuleFileWithBackupsWaitsForTheUsersDecision() throws {
        let saved = Rule(process: process("Saved"), action: .deny, remote: .domain("ads.example"))
        let (model, defaults, folder) = try makeSecurityModel { store in
            let directory = store.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("garbage".utf8).write(to: store.fileURL)
            try BackupStore(directory: directory.appendingPathComponent("Backups", isDirectory: true)).write(RuleDocument(rules: [saved]), prefix: "daily")
        }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.presentDocumentLoadProblemIfNeeded()
        #expect(model.holdsUnreadableDocument && model.alert?.actionTitle == model.t(.menuRestoreBackup))
        let backup = try #require(model.backupStore.backups().first)
        // Uyarı en yeni yedeğin tarihini söyler.
        #expect(model.alert?.message.contains(model.settings.date(model.backupStore.modifiedDate(backup))) == true)
        model.restore(try RuleDocument.decode(Data(contentsOf: backup)))
        #expect(!model.holdsUnreadableDocument)
        #expect(model.rules.contains { $0.id == saved.id })
        // Okunamayan dosya yerine açılan fabrika kümesi "geri yüklemeden önce" yedeği olarak yazılmadı.
        #expect(model.backupStore.backups().count == 1)
        // Geri yüklenen kurallar artık yazılır.
        model.saveNow()
        #expect(model.store.load()?.rules.contains { $0.id == saved.id } == true)
    }

    @Test func missingRuleFileStartsWithFactoryRulesSilently() throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(!model.holdsUnreadableDocument && model.documentLoadProblem == nil)
        #expect(model.rules.allSatisfy { $0.origin == .factory } && !model.rules.isEmpty)
    }

    @Test func oneUnreadableRuleDoesNotCostTheOthers() throws {
        let deny = Rule(process: process("Tracker"), action: .deny, remote: .domain("ads.example"))
        let allow = Rule(process: process("Mail"), action: .allow, remote: .host("mail.example"))
        var original = Data()
        let (model, defaults, folder) = try makeSecurityModel { store in
            var object = try #require(JSONSerialization.jsonObject(with: RuleDocument(rules: [deny, allow]).encoded()) as? [String: Any])
            var rules = try #require(object["rules"] as? [[String: Any]])
            var unknown = rules[0]
            unknown["id"] = UUID().uuidString
            unknown["lifetime"] = "untilTheNextEclipse"
            rules.append(unknown)
            object["rules"] = rules
            original = try JSONSerialization.data(withJSONObject: object)
            try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try original.write(to: store.fileURL)
        }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.rule(deny.id) != nil && model.rule(allow.id) != nil)
        #expect(!model.holdsUnreadableDocument)
        guard case .skippedRules(let count, let keptAs) = model.documentLoadProblem else {
            Issue.record("the skipped rule should have been reported")
            return
        }
        #expect(count == 1)
        // Atlanan kural ilk kayıtta dosyadan silinir; özgün dosyanın kopyası kalır.
        model.saveNow()
        #expect(try Data(contentsOf: folder.appendingPathComponent(try #require(keptAs))) == original)
        model.presentDocumentLoadProblemIfNeeded()
        #expect(model.alert?.title == model.t(.rulesSkippedTitle))
    }

    @Test func exportLeavesOutBlocklistAndIdentityCheckRules() throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let own = Rule(process: process("Own"), action: .allow)
        let entry = Rule(process: .anyProcess, action: .deny, remote: .domain("ads.example"), origin: .blocklist)
        let check = Rule(process: process("Changed"), action: .deny, origin: .identityCheck)
        model.rules += [own, entry, check]
        #expect(model.exportableRules().map(\.id) == [own.id])
        #expect(model.exportableRules([entry, own]).map(\.id) == [own.id])
        // Yedek tam kopyadır.
        #expect(Set(model.document.rules.map(\.id)).isSuperset(of: [own.id, entry.id, check.id]))
    }

    // MARK: Uyarı kararı

    @Test func alertNeverCreatesARuleFromAnUnreadableIdentity() throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let before = model.rules.count
        for unknown in [ProcessIdentity(path: "", displayName: ""), ProcessIdentity(path: "", displayName: "", isAppleSystem: true)] {
            let flow = FlowDescriptor(process: unknown, pid: 9, direction: .outgoing, ipProtocol: .tcp, remoteAddress: "203.0.113.9", remotePort: 443)
            model.pendingFlows = [flow]
            model.decide(flow, action: .allow, template: RuleTemplate(remoteScope: .any, lifetime: .forever), once: false)
            #expect(model.rules.count == before)
            #expect(model.pendingFlows.isEmpty)
        }
        #expect(!AppModel.canCreateRule(for: .anyProcess) && AppModel.canCreateRule(for: process("Known")))
    }

    // MARK: Kayıt

    @Test func counterSavesNeverPostponeAnEditSaveAndAreNotPostponedThemselves() async throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        // Bekleyen kullanıcı kaydı sayaç kaydıyla ertelenmez.
        model.documentChanged()
        let editDue = try #require(model.saveDueAt)
        model.scheduleSave(after: AppModel.counterSaveDelay)
        #expect(model.saveDueAt == editDue)
        try await waitUntil { model.saveDueAt == nil }
        try await waitUntil { FileManager.default.fileExists(atPath: model.store.fileURL.path) }
        // Art arda sayaç kayıtları ilk isteğin anını ileri atmaz; kullanıcı değişikliği ise onu öne çeker.
        model.scheduleSave(after: AppModel.counterSaveDelay)
        let counterDue = try #require(model.saveDueAt)
        model.scheduleSave(after: AppModel.counterSaveDelay)
        #expect(model.saveDueAt == counterDue)
        model.documentChanged()
        #expect(try #require(model.saveDueAt) < counterDue)
        model.saveNow()
        #expect(model.saveDueAt == nil && model.saveTask == nil)
    }

    // MARK: Herkesi etkileyen kurallar

    @Test func standardUsersGetRulesForThemselvesOutsideTheEditor() throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.securityAdminForGlobalRules = true
        model.currentUserIsAdministrator = { false }
        model.currentUserName = "tester"
        #expect(model.requiresAdministratorForGlobalRules)
        // Uyarı: kendi süreci için kural kullanıcıya daralır; başkasının süreci için kural oluşmaz.
        let mine = flow("Mine", user: "tester")
        model.pendingFlows = [mine]
        model.decide(mine, action: .allow, template: RuleTemplate(remoteScope: .domain, lifetime: .forever), once: false)
        #expect(model.rules.last?.process.displayName == "Mine" && model.rules.last?.user == "tester")
        let before = model.rules.count
        for other in [flow("Other", user: "someone"), flow("Unknown")] {
            model.pendingFlows = [other]
            model.decide(other, action: .allow, template: RuleTemplate(remoteScope: .domain, lifetime: .forever), once: false)
        }
        #expect(model.rules.count == before)
        // İzleyici, öneri, sürükle-bırak ve gelen bağlantı kuralları listeye eklenip `documentChanged` çağırır: tek kapı.
        let quick = Rule(process: process("Quick"), action: .allow, origin: .monitor)
        model.rules.append(quick)
        model.documentChanged()
        #expect(model.rule(quick.id)?.user == "tester")
        // Aynı kural bu kullanıcı için zaten varsa ikincisi eklenmez.
        let again = Rule(process: process("Quick"), action: .allow, origin: .monitor)
        model.rules.append(again)
        model.documentChanged()
        #expect(model.rule(again.id) == nil && model.rule(quick.id) != nil)
        // Düzenleyici kimliği kendisi ister: oradan gelen "herkes" kuralı daraltılmaz.
        model.isNewRule = true
        let edited = Rule(process: process("Edited"), action: .deny)
        model.commitEditing(edited)
        #expect(model.rule(edited.id) != nil && model.rule(edited.id)?.user == nil)
        // Kimlik denetimi retleri ve engel listesi girdileri koruyucudur: herkes için kalır.
        let check = Rule(process: process("Changed"), action: .deny, origin: .identityCheck)
        let entry = Rule(process: .anyProcess, action: .deny, remote: .domain("ads.example"), origin: .blocklist)
        model.rules += [check, entry]
        model.documentChanged()
        #expect(model.rule(check.id)?.user == nil && model.rule(entry.id)?.user == nil)
    }

    @Test func administratorsAndTheDefaultSettingKeepRulesForEveryone() throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.currentUserName = "tester"
        // Ayar kapalı (varsayılan): yönetici olmayan kullanıcıda da değişiklik yok.
        model.currentUserIsAdministrator = { false }
        let first = Rule(process: process("First"), action: .allow, origin: .monitor)
        model.rules.append(first)
        model.documentChanged()
        #expect(model.rule(first.id)?.user == nil)
        // Ayar açık ama kullanıcı yönetici.
        model.settings.securityAdminForGlobalRules = true
        model.currentUserIsAdministrator = { true }
        let flow = flow("Admin", user: "tester")
        model.pendingFlows = [flow]
        model.decide(flow, action: .allow, template: RuleTemplate(remoteScope: .domain, lifetime: .forever), once: false)
        #expect(model.rules.last?.process.displayName == "Admin" && model.rules.last?.user == nil)
        model.setAction(.deny, for: [first.id])
        #expect(model.rule(first.id)?.action == .deny)
    }

    @Test func changingARuleForEveryoneAsksForAnAdministrator() async throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let global = Rule(process: process("Global"), action: .deny)
        var own = Rule(process: process("Own"), action: .deny)
        own.user = "tester"
        model.rules += [global, own]
        model.documentChanged()
        model.settings.securityAdminForGlobalRules = true
        model.currentUserIsAdministrator = { false }
        model.currentUserName = "tester"
        var asked = 0
        model.authenticateAdministrator = { _ in
            asked += 1
            return false
        }
        // Kendi kuralı sorulmadan değişir.
        model.setAction(.allow, for: [own.id])
        #expect(model.rule(own.id)?.action == .allow && asked == 0)
        // Herkesin kuralı: kimlik verilmezse hiçbir şey değişmez.
        model.setAction(.allow, for: [global.id])
        model.setEnabled(false, for: [global.id])
        model.setPriority(true, for: [global.id])
        model.delete([global.id])
        model.applyBulkChange(BulkRuleChange(action: .allow), to: [global.id])
        try await waitUntil { asked == 5 }
        let untouched = try #require(model.rule(global.id))
        #expect(untouched.action == .deny && untouched.isEnabled && !untouched.isPriority)
        // İçe aktarma ve yedekten geri yükleme de aynı kapıdan geçer.
        let incoming = Rule(process: process("Incoming"), action: .allow)
        model.pendingImport = PendingImport(rules: [incoming], profiles: [], skipped: 0, targetFolderID: nil)
        model.applyImport(.keepExisting)
        model.restore(RuleDocument(rules: [incoming]))
        try await waitUntil { asked == 7 }
        #expect(!model.rules.contains { $0.process.displayName == "Incoming" } && model.rule(global.id) != nil)
        // Kimlik verilince değişiklik uygulanır ve içe aktarılan kural herkes için kalır.
        model.authenticateAdministrator = { _ in true }
        model.setAction(.allow, for: [global.id])
        try await waitUntil { model.rule(global.id)?.action == .allow }
        model.pendingImport = PendingImport(rules: [incoming], profiles: [], skipped: 0, targetFolderID: nil)
        model.applyImport(.keepExisting)
        try await waitUntil { model.rules.contains { $0.process.displayName == "Incoming" } }
        #expect(model.rules.first { $0.process.displayName == "Incoming" }?.user == nil)
    }

    @Test func monitorRulesForAnotherAccountNeedAnAdministrator() async throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.securityAdminForGlobalRules = true
        model.currentUserIsAdministrator = { false }
        model.currentUserName = "tester"
        var asked = 0
        model.authenticateAdministrator = { _ in
            asked += 1
            return false
        }
        // Kendi süreci: sorulmadan, kendi hesabına daraltılmış kural.
        model.createRule(from: ConnectionRecord(flow: flow("Mine", user: "tester"), outcome: .allowed), action: .allow, scope: .domain)
        #expect(asked == 0 && model.rules.last?.process.displayName == "Mine" && model.rules.last?.user == "tester")
        // Başka hesabın süreci: kimlik verilmezse kural oluşmaz (işe yaramayan daraltılmış kural da kalmaz).
        let other = ConnectionRecord(flow: flow("Daemon", user: "root"), outcome: .allowed)
        let before = model.rules.count
        model.createRule(from: other, action: .deny, scope: .domain)
        try await waitUntil { asked == 1 }
        #expect(model.rules.count == before)
        // Kimlik verilince kural o hesap için oluşur.
        model.authenticateAdministrator = { _ in true }
        model.createRule(from: other, action: .deny, scope: .domain)
        try await waitUntil { model.rules.contains { $0.process.displayName == "Daemon" } }
        #expect(model.rules.first { $0.process.displayName == "Daemon" }?.user == "root")
    }

    // MARK: Klasör kuralları

    @Test func folderRulePathsUseTheFormTheSystemReportsAndRefuseBroadFolders() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanFolder-\(UUID().uuidString)/Tools", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let home = folder.deletingLastPathComponent().path
        // Geçici klasör `/var/folders/…` altındadır; süreç yolları `/private/var/folders/…` biçimindedir.
        let resolved = try AppModel.folderRulePath(for: folder.path, home: home).get()
        #expect(resolved == AppModel.canonicalPath(folder.path) && resolved.hasPrefix("/private/") && resolved.hasSuffix("/Tools"))
        let identity = ProcessIdentity(path: resolved, displayName: "Tools")
        #expect(identity.matches(ProcessIdentity(path: resolved + "/bin/tool", displayName: "tool"), level: .folder))
        // Veri bölümü üzerinden seçilen aynı klasör de süreçlerin bildirdiği adla saklanır.
        let viaDataVolume = "/System/Volumes/Data" + resolved
        if FileManager.default.fileExists(atPath: viaDataVolume) {
            #expect(try AppModel.folderRulePath(for: viaDataVolume, home: home).get() == resolved)
        }
        for broad in ["/", "/tmp", "/var", "/etc", "/Applications", "/Users", "/Users/Shared", "/System", "/Library", "/usr", "/usr/bin", "/private", "/System/Library", home] {
            guard case .failure(.tooBroad) = AppModel.folderRulePath(for: broad, home: home) else {
                Issue.record("\(broad) should be refused as too broad")
                continue
            }
        }
        #expect(AppModel.folderRulePath(for: folder.path + "/missing", home: home) == .failure(.unresolved))
    }

    @Test func storedFolderRulePathsAreRewrittenAtLoad() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanFolder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let canonical = try #require(AppModel.canonicalPath(folder.path))
        // `/private` öneki olmadan saklanmış klasör kuralı (eski biçim).
        let stored = canonical.hasPrefix("/private/") ? String(canonical.dropFirst("/private".count)) : canonical
        var rule = Rule(process: ProcessIdentity(path: stored, displayName: "Folder"), action: .deny)
        rule.identityLevel = .folder
        var gone = Rule(process: ProcessIdentity(path: stored + "/removed", displayName: "Gone"), action: .deny)
        gone.identityLevel = .folder
        let (model, defaults, rules) = try makeSecurityModel { store in try store.save(RuleDocument(rules: [rule, gone])) }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: rules)
        }
        #expect(model.rule(rule.id)?.process.path == canonical)
        // Klasör artık yoksa yol olduğu gibi kalır.
        #expect(model.rule(gone.id)?.process.path == stored + "/removed")
    }

    // MARK: Düzenleme

    @Test func editingKeepsAnUnchangedExpiryAndRestartsSessionLifetimes() throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let now = Date()
        // İki saat önce oluşturulmuş, süresi sonradan "1 saat" yapılmış kural: bitişi yarım saat sonra.
        var timed = Rule(process: process("Timed"), action: .allow, lifetime: .oneHour, createdAt: now.addingTimeInterval(-2 * 3600))
        let expiry = PreciseDate.rounded(now.addingTimeInterval(1800))
        timed.expiresAt = expiry
        model.rules.append(timed)
        model.isNewRule = false
        var edited = timed
        edited.notes = "only the note changed"
        model.commitEditing(edited)
        let kept = try #require(model.rule(timed.id))
        #expect(kept.expiresAt == expiry && !kept.isExpired(at: now) && kept.notes == "only the note changed")
        // Eski bir kural oturum süresine çevrilince bu andan sayılır (açılıştaki budama onu silmez).
        model.isNewRule = false
        var session = kept
        session.lifetime = .untilRestart
        model.commitEditing(session)
        let restarted = try #require(model.rule(timed.id))
        #expect(restarted.createdAt >= PreciseDate.rounded(now) && restarted.expiresAt == nil)
        #expect(RuleOperations.pruneSessionRules([restarted], bootTime: now.addingTimeInterval(-3600)).count == 1)
        // Toplu düzenleme de aynı kuralı izler.
        var bulk = Rule(process: process("Bulk"), action: .allow, createdAt: now.addingTimeInterval(-2 * 3600))
        BulkRuleChange(lifetime: .untilQuit).apply(to: &bulk, now: now)
        #expect(bulk.createdAt == PreciseDate.rounded(now))
    }

    @Test func showRulesSelectsOnlyRulesVisibleInTheOpenedSection() throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = process("Browser")
        let own = Rule(process: app, action: .allow, remote: .domain("example.com"))
        let entry = Rule(process: .anyProcess, action: .deny, remote: .domain("example.com"), origin: .blocklist)
        model.rules += [own, entry]
        let record = ConnectionRecord(
            flow: FlowDescriptor(process: app, pid: 5, direction: .outgoing, ipProtocol: .tcp, remoteHost: "api.example.com", remoteAddress: "203.0.113.5", remotePort: 443),
            outcome: .allowed
        )
        #expect(Set(model.matchingRules(for: record).map(\.id)).isSuperset(of: [own.id, entry.id]))
        model.showRules(for: record)
        #expect(model.selectedRuleIDs == [own.id])
    }

    // MARK: Yerel aralıklar

    @Test func pushedLocalRangesMatchWhatTheAppUses() throws {
        let (model, defaults, folder) = try makeSecurityModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        // Yerel adres alanının dışındaki aralık (2001:db8::/32) gönderilmez (üçüncü inceleme turu, A-2).
        model.settings.extraLocalRanges = "10.9.0.0/16; 192.168.7.7\nfd00:db8::/32, not-an-address, 2001:db8::/32"
        let pushed = model.filterConfiguration.extraLocalRanges
        #expect(pushed == ["10.9.0.0/16", "192.168.7.7/32", "fd00:db8::/32"])
        // Uzantı her girdiyi CIDR olarak okur: uygulamadaki aralıklarla aynı küme çıkar.
        #expect(pushed.compactMap(IPAddress.parseCIDR) == model.settings.parsedExtraLocalRanges)
    }
}
