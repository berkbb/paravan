// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Kural grubu indirmesi yerine sabit yanıt (gerçek ağ çağrısı yapılmaz).
final class GateGroupStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var body = Data()

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GateGroupStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
private func makeGateModel(prepare: (RuleStore) throws -> Void = { _ in }) throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanGateTwo")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanGateTwo-\(UUID().uuidString)")
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    try prepare(store)
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
    return (model, defaults, folder)
}

private func gateProcess(_ name: String) -> ProcessIdentity {
    ProcessIdentity(
        path: "/Applications/\(name).app/Contents/MacOS/\(name)", bundleIdentifier: "test.\(name.lowercased())",
        signingIdentifier: "test.\(name.lowercased())", teamIdentifier: "TEAM", displayName: name
    )
}

/// Yönetici olmayan "tester" kullanıcısı, ayar açık; kimlik sorusu sayılır ve `grant` ile yanıtlanır.
@MainActor
private final class AdministratorPrompt {
    var asked = 0
    var grant = false

    init(_ model: AppModel) {
        model.settings.securityAdminForGlobalRules = true
        model.currentUserIsAdministrator = { false }
        model.currentUserName = "tester"
        model.authenticateAdministrator = { [weak self] _ in
            guard let self else { return false }
            asked += 1
            return grant
        }
    }
}

@MainActor
private func eventually(_ condition: () -> Bool) async throws {
    for _ in 0..<4_000 where !condition() { try await Task.sleep(for: .milliseconds(2)) }
    #expect(condition())
}

/// Bekleyen görevlerin (kimlik sorusu) çalışması için kısa bir bekleme.
@MainActor
private func settle() async throws {
    for _ in 0..<20 { await Task.yield() }
    try await Task.sleep(for: .milliseconds(20))
}

@MainActor
@Suite(.serialized) struct GateRoundTwoTests {
    // MARK: H-1 kural grubu

    @Test func ruleGroupsCannotBringAllowRulesForEveryoneWithoutAnAdministrator() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let prompt = AdministratorPrompt(model)
        // ".invalid" adı hiçbir zaman çözülmez (RFC 6761): eklemenin başlattığı indirme hata ile biter, sonraki
        // güncellemeler sahte oturumla yapılır. Eklenen liste izin kurallarını reddeder.
        model.addBlocklist(Blocklist(name: "Group", url: try #require(URL(string: "https://gate.invalid/group.json"))))
        let id = try #require(model.blocklists.first?.id)
        #expect(model.blocklists.first?.rejectsAllowRules == true && prompt.asked == 0)
        try await eventually { model.blocklists.first?.lastError != nil }
        var allowAll = Rule(process: .anyProcess, action: .allow, direction: .any, remote: .any)
        allowAll.isPriority = true
        var rootDeny = Rule(process: gateProcess("Tool"), action: .deny)
        rootDeny.user = "root"
        GateGroupStub.body = try RuleDocument(rules: [allowAll, rootDeny]).encoded()
        await model.updateBlocklist(id, session: GateGroupStub.session())
        var group = model.rules.filter { $0.groupID == id }
        #expect(group.count == 1 && group.allSatisfy { $0.action == .deny && $0.user == nil })
        // İzin kurallarını kabul etmek yönetici kimliği ister; verilmezse seçenek değişmez.
        model.setGroupOptions(id, rejectAllow: false)
        try await eventually { prompt.asked == 1 }
        try await settle()
        #expect(model.blocklists.first?.rejectsAllowRules == true)
        prompt.grant = true
        model.setGroupOptions(id, rejectAllow: false)
        try await eventually { model.blocklists.first?.rejectsAllowRules == false }
        await model.updateBlocklist(id, session: GateGroupStub.session())
        group = model.rules.filter { $0.groupID == id }
        #expect(group.contains { $0.action == .allow } && group.allSatisfy { $0.user == nil })
        // İzin kuralı taşıyan grubu kapatıp açmak da kapıdan geçer.
        prompt.grant = false
        let asked = prompt.asked
        model.setBlocklistEnabled(false, id)
        try await eventually { prompt.asked == asked + 1 }
        try await settle()
        #expect(model.blocklists.first?.isEnabled == true)
    }

    @Test func restoringABackupThatAcceptsGroupAllowRulesAsksForAnAdministrator() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let prompt = AdministratorPrompt(model)
        // Yedekte yalnızca bir abonelik var (kuralları henüz indirilmemiş), izin kurallarını kabul ediyor.
        let list = Blocklist(name: "Group", url: try #require(URL(string: "https://gate.invalid/group.json")), isEnabled: false)
        var own = Rule(process: gateProcess("Own"), action: .deny)
        own.user = "tester"
        var document = RuleDocument(rules: [own], blocklists: [list])
        model.rules.append(own)
        model.documentChanged()
        model.restore(document)
        try await eventually { prompt.asked == 1 }
        try await settle()
        #expect(model.blocklists.isEmpty)
        // İzin kurallarını reddeden abonelik sorulmadan geri yüklenir.
        document.blocklists[0].rejectsAllowRules = true
        model.restore(document)
        #expect(prompt.asked == 1 && model.blocklists.count == 1)
    }

    // MARK: M-7 yan yollar

    @Test func containersAndSidePathsAskBeforeChangingRulesForEveryone() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let group = RuleFolder(name: "g")
        var inFolder = Rule(process: gateProcess("A"), action: .deny)
        inFolder.folderID = group.id
        let profile = Profile(name: "p")
        var inProfile = Rule(process: gateProcess("B"), action: .deny)
        inProfile.profileID = profile.id
        var priority = Rule(process: gateProcess("C"), action: .deny, remote: .domain("c.example"))
        priority.isPriority = true
        let temporary = Rule(process: gateProcess("D"), action: .deny, direction: .any, remote: .any, lifetime: .fiveMinutes, isPriority: true, origin: .monitor)
        var system = Rule(process: gateProcess("E"), action: .allow)
        system.user = UserScope.systemToken
        let list = Blocklist(name: "Ads", url: try #require(URL(string: "https://gate.invalid/ads.txt")))
        let entry = Rule(process: .anyProcess, action: .deny, remote: .domain("ads.example"), groupID: list.id, origin: .blocklist)
        model.folders.append(group)
        model.profiles.append(profile)
        model.blocklists.append(list)
        model.rules += [inFolder, inProfile, priority, temporary, system, entry]
        model.documentChanged()
        let prompt = AdministratorPrompt(model)
        model.removeFolder(group.id, deleteRules: true)
        model.removeProfile(profile.id)
        model.removeBlocklist(list.id)
        model.setBlocklistWatch(true, list.id)
        model.setAllBlocklistsEnabled(false)
        model.denyForFiveMinutes(gateProcess("D"))
        model.cancelTimer(temporary.id)
        model.copyRules([system.id], toFolder: group.id)
        model.restoreExpiredRule(UUID())
        try await eventually { prompt.asked == 8 }
        try await settle()
        #expect(model.rule(inFolder.id) != nil && model.folders.count == 1)
        #expect(model.rule(inProfile.id)?.isEnabled == true && model.profiles.count == 1)
        #expect(model.rule(entry.id)?.isEnabled == true && model.blocklists.first?.isWatchlist == false && model.blocklists.first?.isEnabled == true)
        #expect(model.rule(temporary.id) != nil && model.rules.filter { $0.process.displayName == "E" }.count == 1)
        // Gereksiz öncelik: kapsayan bir kural yokken bulgu çıkmayabilir; varsa kapıdan geçer.
        if model.redundancyFindings.values.contains(where: { $0.contains(.unnecessaryPriority) }) {
            model.removeUnnecessaryPriorities()
            try await eventually { prompt.asked == 9 }
            #expect(model.rule(priority.id)?.isPriority == true)
        }
        // Kimlik verilince değişiklik tek soruyla, tamamen uygulanır.
        prompt.grant = true
        let asked = prompt.asked
        model.removeFolder(group.id, deleteRules: true)
        try await eventually { model.rule(inFolder.id) == nil }
        #expect(prompt.asked == asked + 1 && model.folders.isEmpty)
    }

    @Test func ownRulesChangeWithoutAPromptAndForeignAccountsAsk() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        var mine = Rule(process: gateProcess("Mine"), action: .deny)
        mine.user = "tester"
        var other = Rule(process: gateProcess("Other"), action: .deny)
        other.user = "someone"
        model.rules += [mine, other]
        model.documentChanged()
        let prompt = AdministratorPrompt(model)
        model.setAction(.allow, for: [mine.id])
        #expect(model.rule(mine.id)?.action == .allow && prompt.asked == 0)
        model.setAction(.allow, for: [other.id])
        try await eventually { prompt.asked == 1 }
        try await settle()
        #expect(model.rule(other.id)?.action == .deny)
    }

    // MARK: M-8 düzenleyici

    @Test func editorAsksWhenTheDraftOrTheOriginalIsNotTheUsersOwn() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let global = Rule(process: gateProcess("Global"), action: .deny)
        let twin = Rule(process: gateProcess("Twin"), action: .deny)
        model.rules += [global, twin]
        model.documentChanged()
        let prompt = AdministratorPrompt(model)
        // Herkesin kuralını kullanıcıya daraltmak da herkesin kuralını değiştirir.
        model.isNewRule = false
        var narrowed = global
        narrowed.user = "tester"
        #expect(model.editingNeedsAdministrator(narrowed))
        #expect(await model.authorizeEditing(narrowed) == false && prompt.asked == 1)
        // Başka bir hesap için yeni kural.
        model.isNewRule = true
        var forOther = Rule(process: gateProcess("New"), action: .allow)
        forOther.user = "someone"
        #expect(model.editingNeedsAdministrator(forOther))
        var mine = forOther
        mine.user = "tester"
        #expect(!model.editingNeedsAdministrator(mine))
        // Kimlik verildi ama bu arada kilitlendi: kaydedilmez.
        model.authenticateAdministrator = { [weak model] _ in
            model?.editingLock = .locked
            return true
        }
        #expect(await model.authorizeEditing(forOther) == false)
        model.editingLock = .unlocked
        // "Birleştir" herkesin kuralını siler: kimlik verilmezse kalır.
        let mergePrompt = AdministratorPrompt(model)
        model.isNewRule = false
        model.alert = nil
        var duplicate = global
        duplicate.process = twin.process
        model.commitEditing(duplicate)
        #expect(model.alert?.actionTitle == model.t(.ruleMerge))
        let merge = try #require(model.alert?.action)
        merge()
        try await eventually { mergePrompt.asked == 1 }
        try await settle()
        #expect(model.rule(global.id) != nil)
    }

    // MARK: M-9 tek seferlik yetki

    @Test func authorisationDoesNotLeakWhenTheMonitorRuleAlreadyExists() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let prompt = AdministratorPrompt(model)
        prompt.grant = true
        let flow = FlowDescriptor(process: gateProcess("Daemon"), pid: 7, direction: .outgoing, ipProtocol: .tcp, remoteHost: "api.example.com", remoteAddress: "203.0.113.4", remotePort: 443, user: "root")
        let record = ConnectionRecord(flow: flow, outcome: .allowed)
        model.createRule(from: record, action: .deny, scope: .domain)
        try await eventually { model.rules.contains { $0.process.displayName == "Daemon" } }
        model.createRule(from: record, action: .deny, scope: .domain)
        try await eventually { prompt.asked == 2 }
        try await settle()
        #expect(!model.globalChangeAuthorized)
        let later = Rule(process: gateProcess("Later"), action: .allow, origin: .monitor)
        model.rules.append(later)
        model.documentChanged()
        #expect(model.rule(later.id)?.user == "tester")
    }

    // MARK: M-10, L-7 imza değişiklikleri

    @Test func turningOffTheIdentityCheckForEveryoneAsks() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let old = gateProcess("Signed")
        let rule = Rule(process: old, action: .allow)
        model.rules.append(rule)
        model.documentChanged()
        let prompt = AdministratorPrompt(model)
        var current = old
        current.teamIdentifier = "OTHER"
        let change = SignatureTracker.Change(
            path: old.path, displayName: "Signed",
            previous: SignatureTracker.Seen(signingIdentifier: old.signingIdentifier, teamIdentifier: old.teamIdentifier, isAppleSystem: false, firstSeen: Date(), lastSeen: Date()),
            current: current, date: Date()
        )
        let flow = FlowDescriptor(process: current, pid: 9, direction: .outgoing, ipProtocol: .tcp, remoteHost: "a.example", remoteAddress: "203.0.113.9", remotePort: 443, user: "tester")
        model.signatureQueue = [change]
        model.pendingFlows = [flow]
        model.disableIdentityCheck(for: flow)
        try await eventually { prompt.asked == 1 }
        try await settle()
        #expect(model.rule(rule.id)?.identityLevel == .signature && model.rule(rule.id)?.process.teamIdentifier == "TEAM")
        prompt.grant = true
        model.disableIdentityCheck(for: flow)
        try await eventually { model.rule(rule.id)?.identityLevel == .path }
        // Tek soru: taşıma ve kimlik denetimini kapatma birlikte.
        #expect(prompt.asked == 2 && model.rule(rule.id)?.process.teamIdentifier == "OTHER")
    }

    @Test func trustingANewSignatureMovesRulesOfAnUnsignedBundle() throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let path = "/Applications/U.app/Contents/MacOS/U"
        let unsigned = ProcessIdentity(path: path, bundleIdentifier: "test.u", displayName: "U", fileHash: "aaaa")
        let rule = Rule(process: unsigned, action: .deny)
        let elsewhere = Rule(process: ProcessIdentity(path: "/Other/U", bundleIdentifier: "test.u", displayName: "U"), action: .deny)
        model.rules += [rule, elsewhere]
        model.documentChanged()
        let signed = ProcessIdentity(path: path, bundleIdentifier: "test.u", signingIdentifier: "test.u", teamIdentifier: "TEAM", displayName: "U")
        let change = SignatureTracker.Change(
            path: path, displayName: "U",
            previous: SignatureTracker.Seen(signingIdentifier: nil, teamIdentifier: nil, isAppleSystem: false, firstSeen: Date(), lastSeen: Date()),
            current: signed, date: Date()
        )
        model.trustSignatureChange(change)
        let moved = try #require(model.rule(rule.id))
        #expect(moved.process.signingIdentifier == "test.u" && moved.process.matches(signed))
        // Aynı paket kimliğinin başka yoldaki kuralı taşınmaz.
        #expect(model.rule(elsewhere.id)?.process.signingIdentifier == nil)
    }

    @Test func revokingAPrecautionaryDenialAndDismissingChangesFollowTheGateAndTheLock() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let denial = Rule(process: gateProcess("Changed"), action: .deny, direction: .any, remote: .any, isPriority: true, origin: .identityCheck)
        model.rules.append(denial)
        model.documentChanged()
        let prompt = AdministratorPrompt(model)
        model.revokeDenial(denial.id)
        try await eventually { prompt.asked == 1 }
        try await settle()
        #expect(model.rule(denial.id) != nil)
        // M-11: Ayarlar'daki imza değişikliği düğmeleri düzenleme kilidine uyar.
        let change = SignatureTracker.Change(
            path: "/Applications/X.app/Contents/MacOS/X", displayName: "X",
            previous: SignatureTracker.Seen(signingIdentifier: "x", teamIdentifier: "T", isAppleSystem: false, firstSeen: Date(), lastSeen: Date()),
            current: gateProcess("X"), date: Date()
        )
        model.signatureChanges = [change]
        model.editingLock = .locked
        model.dismissSignatureChange(change.id)
        model.clearSignatureChanges()
        #expect(model.signatureChanges.count == 1 && model.alert != nil)
    }

    // MARK: L-1, L-5, L-6, L-15

    @Test func restoredFactoryRulesWithUnknownIdentifiersAreOrdinaryRules() throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let forged = Rule(process: .anyProcess, action: .allow, direction: .any, remote: .any, origin: .factory)
        model.restore(RuleDocument(rules: FactoryRules.all + [forged]))
        let restored = try #require(model.rule(forged.id))
        #expect(restored.origin == .user && !restored.isLocked)
        #expect(model.rules.filter(\.isLocked).count == FactoryRules.all.count)
    }

    @Test func factoryResetAsksWhenItReenablesADisabledFactoryRule() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let icmp = try #require(model.rules.first { $0.origin == .factory && $0.ipProtocol == .icmp })
        if let index = model.rules.firstIndex(where: { $0.id == icmp.id }) { model.rules[index].isEnabled = false }
        model.documentChanged()
        let prompt = AdministratorPrompt(model)
        model.requestFactoryReset()
        model.alert?.action?()
        try await eventually { prompt.asked == 1 }
        try await settle()
        #expect(model.rule(icmp.id)?.isEnabled == false)
    }

    @Test func restoringAnExpiredRuleForSystemAccountsAsks() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        var rule = Rule(process: gateProcess("Svc"), action: .allow, lifetime: .oneHour)
        rule.user = UserScope.systemToken
        model.expiredRules = [rule]
        let prompt = AdministratorPrompt(model)
        model.restoreExpiredRule(rule.id)
        try await eventually { prompt.asked == 1 }
        try await settle()
        #expect(!model.rules.contains { $0.process.displayName == "Svc" } && model.expiredRules.count == 1)
        prompt.grant = true
        model.restoreExpiredRule(rule.id)
        try await eventually { model.rules.contains { $0.process.displayName == "Svc" } }
        #expect(model.rules.first { $0.process.displayName == "Svc" }?.user == UserScope.systemToken && model.expiredRules.isEmpty)
    }

    @Test func refusedOrLateAuthorisationsChangeNothing() async throws {
        let (model, defaults, folder) = try makeGateModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let global = Rule(process: gateProcess("Global"), action: .deny, isEnabled: false)
        model.rules.append(global)
        model.documentChanged()
        let prompt = AdministratorPrompt(model)
        // İçe aktarma: kimlik verilmezse seçim kaybolmaz.
        let pending = PendingImport(rules: [Rule(process: gateProcess("Incoming"), action: .allow)], profiles: [], skipped: 0, targetFolderID: nil)
        model.pendingImport = pending
        model.applyImport(.keepExisting)
        try await eventually { prompt.asked == 1 }
        try await eventually { model.pendingImport == pending }
        // İzleyicideki anahtar: kapalı kuralı açıp kararını değiştirmek tek soru, ya hepsi ya hiçbiri.
        model.enable(global.id, action: .allow)
        try await eventually { prompt.asked == 2 }
        try await settle()
        #expect(model.rule(global.id)?.isEnabled == false && model.rule(global.id)?.action == .deny)
        // Kimlik verildi ama bu arada düzenleme kilitlendi: değişiklik uygulanmaz.
        model.authenticateAdministrator = { [weak model] _ in
            model?.editingLock = .locked
            return true
        }
        model.enable(global.id, action: .allow)
        try await eventually { model.editingLock == .locked }
        try await settle()
        #expect(model.rule(global.id)?.isEnabled == false)
    }

    // MARK: L-8, L-11 okunamayan dosya beklemesi

    @Test func replaceImportDuringTheUnreadableHoldKeepsTheGoodBackups() throws {
        let good = Rule(process: gateProcess("Good"), action: .deny)
        let (model, defaults, folder) = try makeGateModel { store in
            let directory = store.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("garbage".utf8).write(to: store.fileURL)
            let backups = BackupStore(directory: directory.appendingPathComponent("Backups", isDirectory: true))
            for day in 0..<14 { try backups.write(RuleDocument(rules: [good]), prefix: "daily", now: Date().addingTimeInterval(Double(-86_400 * (20 - day)))) }
        }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.holdsUnreadableDocument)
        let before = model.backupStore.backups()
        model.pendingImport = PendingImport(rules: [Rule(process: gateProcess("Imp"), action: .allow)], profiles: [], skipped: 0, targetFolderID: nil)
        model.applyImport(.replace)
        #expect(model.backupStore.backups() == before)
    }

    @Test func restoreAndResetAreNotAppliedWhenTheUnreadableFileCannotBeKept() throws {
        let (model, defaults, folder) = try makeGateModel { store in
            try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("garbage".utf8).write(to: store.fileURL)
        }
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.holdsUnreadableDocument)
        // Saklanan kopyalar ve özgün dosya gitti: yeni kopya alınamaz, bekleme kalkamaz.
        for url in model.unreadableCopies { try? FileManager.default.removeItem(at: url) }
        try FileManager.default.removeItem(at: model.store.fileURL)
        let rule = Rule(process: gateProcess("Restored"), action: .deny)
        model.restore(RuleDocument(rules: [rule]))
        #expect(model.rule(rule.id) == nil && model.holdsUnreadableDocument && model.alert?.message == model.t(.rulesUnreadableNotCopied))
        model.alert = nil
        model.requestFactoryReset()
        model.alert?.action?()
        #expect(model.holdsUnreadableDocument && model.alert?.message == model.t(.rulesUnreadableNotCopied))
    }
}
