// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Kural grubu indirmesi yerine sabit yanıt (gerçek ağ çağrısı yapılmaz); öteki takımlarla paylaşılmaz.
final class RoundThreeGroupStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var body = Data()

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RoundThreeGroupStub.self]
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

/// Uzantının kaldırılıp kaldırılmadığını sayar.
final class CountingExtensionManager: ExtensionManager {
    nonisolated(unsafe) var deactivations = 0
    override func currentStatus() async -> ExtensionStatus { .unavailable(reason: .unsignedBuild) }
    override func activate() async throws {}
    override func deactivate() async throws { deactivations += 1 }
    override func enableFilter(description: String) async throws {}
    override func disableFilter() async throws {}
}

/// Yönetici olmayan "tester" kullanıcısı; kimlik sorusu sayılır ve `grant` ile yanıtlanır. Ayar `gate` ile açılır.
@MainActor
private final class Prompt {
    var asked = 0
    var grant = false

    init(_ model: AppModel, gate: Bool = true, administrator: Bool = false) {
        model.settings.securityAdminForGlobalRules = gate
        model.currentUserIsAdministrator = { administrator }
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

@MainActor
private func settle() async throws {
    for _ in 0..<20 { await Task.yield() }
    try await Task.sleep(for: .milliseconds(20))
}

private func process(_ name: String) -> ProcessIdentity {
    ProcessIdentity(
        path: "/Applications/R3\(name).app/Contents/MacOS/R3\(name)", bundleIdentifier: "test.r3.\(name.lowercased())",
        signingIdentifier: "test.r3.\(name.lowercased())", teamIdentifier: "TEAM", displayName: name
    )
}

@MainActor
@Suite(.serialized) struct RoundThreeGateTests {
    private func makeModel(extensionManager: ExtensionManager = FakeExtensionManager()) throws -> (AppModel, TestDefaults, URL) {
        let defaults = try TestDefaults("ParavanRoundThree")
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanRoundThree-\(UUID().uuidString)")
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        let model = AppModel(settings: settings, store: store, extensionManager: extensionManager, loginItem: FakeLoginItem())
        return (model, defaults, folder)
    }

    // MARK: A-2 (a), (b), (f)

    @Test func turningTheGateOffAsksAnAdministratorAndTurningItOnIsFree() async throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let prompt = Prompt(model)
        model.setProtection(\.securityAdminForGlobalRules, false)
        try await eventually { prompt.asked == 1 }
        try await settle()
        #expect(model.settings.securityAdminForGlobalRules)
        prompt.grant = true
        model.setProtection(\.securityAdminForGlobalRules, false)
        try await eventually { !model.settings.securityAdminForGlobalRules }
        model.setProtection(\.securityAdminForGlobalRules, true)
        #expect(model.settings.securityAdminForGlobalRules && prompt.asked == 2)
        // Yönetici kendisi kapatır, sorulmaz.
        model.currentUserIsAdministrator = { true }
        model.setProtection(\.securityAdminForGlobalRules, false)
        #expect(!model.settings.securityAdminForGlobalRules && prompt.asked == 2)
    }

    @Test func resetByAStandardUserKeepsTheGateOn() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let prompt = Prompt(model)
        model.resetSettings()
        #expect(model.settings.securityAdminForGlobalRules && prompt.asked == 0)
        model.currentUserIsAdministrator = { true }
        model.resetSettings()
        #expect(!model.settings.securityAdminForGlobalRules)
    }

    @Test func aForcedGateIsNotChangedByTheToggleOrTheReset() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        _ = Prompt(model, administrator: true)
        model.managed = ManagedConfiguration(forcedKeys: [ManagedConfiguration.adminForGlobalRules], ruleGroupURLs: [])
        model.settings.forcedOverride = { $0 == ManagedConfiguration.adminForGlobalRules }
        model.setProtection(\.securityAdminForGlobalRules, false)
        #expect(model.settings.securityAdminForGlobalRules)
        #expect(model.toast != nil)
        model.resetSettings()
        #expect(model.settings.securityAdminForGlobalRules)
    }

    // MARK: A-2 (d), A-3 ek yerel aralıklar

    @Test func extraLocalRangesStayInsideLocalAddressSpace() async throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.applyExtraLocalRanges("0.0.0.0/0, ::/0")
        #expect(model.settings.extraLocalRanges.isEmpty && model.alert != nil)
        model.alert = nil
        model.applyExtraLocalRanges("10.20.0.0/16\n::ffff:10.0.0.0/97")
        #expect(model.settings.extraLocalRanges.isEmpty && model.alert != nil)
        model.alert = nil
        // Elle ya da önceki bir sürümle yazılmış geniş değer okunurken atılır: süzgeç ve motor yalnızca yerel aralığı görür.
        model.settings.extraLocalRanges = "0.0.0.0/0, ::/0; 10.20.0.0/16"
        #expect(model.filterConfiguration.extraLocalRanges == ["10.20.0.0/16"])
        #expect(model.settings.decisionEngine.extraLocalRanges.count == 1)
        let flow = FlowDescriptor(
            process: process("Unknown"), pid: 1, direction: .outgoing, ipProtocol: .tcp, remoteHost: nil, remoteAddress: "93.184.216.34", remotePort: 443, user: "tester"
        )
        #expect(model.settings.decisionEngine.evaluate(flow, rules: FactoryRules.all, activeProfile: nil) == RuleEngine().evaluate(flow, rules: FactoryRules.all, activeProfile: nil))

        // Kilitliyken aralık eklenemez, kaldırılabilir.
        model.settings.extraLocalRanges = "10.20.0.0/16"
        model.editingLock = .locked
        model.applyExtraLocalRanges("10.20.0.0/16, 192.168.50.0/24")
        #expect(model.settings.extraLocalRanges == "10.20.0.0/16" && model.alert?.title == model.t(.securityLockedTitle))
        model.alert = nil
        model.applyExtraLocalRanges("10.20.5.0/24")
        #expect(model.settings.extraLocalRanges == "10.20.5.0/24" && model.alert == nil)
        model.editingLock = .unlocked

        // Kapı açıkken aralık eklemek yönetici ister; kaldırmak istemez.
        let prompt = Prompt(model)
        model.applyExtraLocalRanges("10.20.5.0/24, 192.168.50.0/24")
        try await eventually { prompt.asked == 1 }
        try await settle()
        #expect(model.settings.extraLocalRanges == "10.20.5.0/24")
        prompt.grant = true
        model.applyExtraLocalRanges("10.20.5.0/24, 192.168.50.0/24")
        try await eventually { model.settings.extraLocalRanges == "10.20.5.0/24, 192.168.50.0/24" }
        model.applyExtraLocalRanges("192.168.50.0/24")
        #expect(model.settings.extraLocalRanges == "192.168.50.0/24" && prompt.asked == 2)
    }

    // MARK: A-3 kilit, kapsamı ayarları kapsamasa da

    @Test func lockedResetKeepsEveryProtectionAtLeastAsStrict() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        _ = Prompt(model, administrator: true)
        let settings = model.settings
        settings.lockCoversSettings = false
        settings.operationMode = .silentDeny
        settings.signatureChangeResponse = .deny
        settings.securityAskNetworkTools = true
        settings.privacyHideFromOtherUsers = true
        settings.securityDenyUnsigned = false
        settings.alertAutoConfirm = true
        settings.alertAutoConfirmAction = .allow
        model.editingLock = .locked
        model.resetSettings()
        #expect(settings.operationMode == .silentDeny && settings.signatureChangeResponse == .deny)
        #expect(settings.securityAdminForGlobalRules && settings.securityAskNetworkTools && settings.privacyHideFromOtherUsers)
        // Sıfırlamanın sıkılaştırdıkları sıkı kalır.
        #expect(settings.securityDenyUnsigned && !settings.alertAutoConfirm && settings.lockCoversSettings)
        // Kilit açıkken sıfırlama varsayılanlara döner.
        model.editingLock = .unlocked
        model.resetSettings()
        #expect(settings.operationMode == .alert && settings.signatureChangeResponse == .ask && !settings.securityAskNetworkTools)
    }

    @Test func lockedModelRefusesUninstallingAndNarrowingTheLock() async throws {
        let manager = CountingExtensionManager()
        let (model, defaults, folder) = try makeModel(extensionManager: manager)
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.lockCoversSettings = false
        model.editingLock = .locked
        await model.uninstallExtension()
        #expect(manager.deactivations == 0 && model.alert != nil)
        model.alert = nil
        let steps = await model.uninstall(deleteData: true, moveToTrash: false)
        #expect(steps.isEmpty && model.alert != nil)
        model.alert = nil

        model.settings.lockCoversCommandLine = true
        model.setLockScope(\.lockCoversCommandLine, false)
        model.setLockScope(\.lockAllowsProfileSwitching, true)
        #expect(model.settings.lockCoversCommandLine && !model.settings.lockAllowsProfileSwitching && model.alert != nil)
        model.alert = nil
        // Kapsamı genişletmek kilitliyken de olur.
        model.setLockScope(\.lockCoversSettings, true)
        #expect(model.settings.lockCoversSettings && model.alert == nil)
        model.editingLock = .unlocked
        model.setLockScope(\.lockCoversCommandLine, false)
        #expect(!model.settings.lockCoversCommandLine)
        await model.uninstallExtension()
        #expect(manager.deactivations == 1)
    }

    @Test func autoConfirmWithAllowIsALoweringChange() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let settings = model.settings
        settings.alertAutoConfirm = false
        settings.alertAutoConfirmAction = .deny
        settings.alertAutoConfirmSeconds = 60
        model.editingLock = .locked
        model.setAlertAutoConfirm(isOn: true)
        #expect(settings.alertAutoConfirm)
        model.setAlertAutoConfirm(action: .allow)
        #expect(settings.alertAutoConfirmAction == .deny && model.alert != nil)
        model.alert = nil
        model.setAlertAutoConfirm(seconds: 10)
        #expect(settings.alertAutoConfirmSeconds == 10 && model.alert == nil)

        settings.alertAutoConfirm = false
        settings.alertAutoConfirmAction = .allow
        model.setAlertAutoConfirm(isOn: true)
        #expect(!settings.alertAutoConfirm && model.alert != nil)
        model.alert = nil
        settings.alertAutoConfirm = true
        model.setAlertAutoConfirm(seconds: 5)
        #expect(settings.alertAutoConfirmSeconds == 10 && model.alert != nil)
        model.alert = nil
        model.setAlertAutoConfirm(seconds: 120)
        model.setAlertAutoConfirm(action: .deny)
        model.setAlertAutoConfirm(isOn: false)
        #expect(settings.alertAutoConfirmSeconds == 120 && settings.alertAutoConfirmAction == .deny && !settings.alertAutoConfirm && model.alert == nil)
    }

    // MARK: A-5 kural grupları

    @Test func switchingTheGateOnMakesOldRuleGroupsRejectAllowRules() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let prompt = Prompt(model, gate: false)
        let group = Blocklist(name: "Old", url: try #require(URL(string: "https://gate.invalid/old.json")), isRuleGroup: true)
        let managed = Blocklist(name: "Managed", url: try #require(URL(string: "https://gate.invalid/managed.json")), isRuleGroup: true, isManaged: true)
        let allow = Rule(process: process("A"), action: .allow, groupID: group.id, origin: .blocklist)
        let deny = Rule(process: process("B"), action: .deny, groupID: group.id, origin: .blocklist)
        let managedAllow = Rule(process: process("C"), action: .allow, groupID: managed.id, origin: .blocklist)
        model.blocklists += [group, managed]
        model.rules += [allow, deny, managedAllow]
        model.documentChanged()
        model.setProtection(\.securityAdminForGlobalRules, true)
        #expect(model.settings.securityAdminForGlobalRules && prompt.asked == 0)
        #expect(model.blocklists.first { $0.id == group.id }?.rejectsAllowRules == true)
        #expect(model.rule(allow.id) == nil && model.rule(deny.id) != nil)
        #expect(model.blocklists.first { $0.id == managed.id }?.rejectsAllowRules == false && model.rule(managedAllow.id) != nil)
    }

    @Test func updatesOfAGroupNoAdministratorAcceptedKeepItsAllowRules() async throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        // Ayar uygulama dışından açıldı (komut satırı, yapılandırma profili): grup hâlâ izin kuralı kabul ediyor.
        let prompt = Prompt(model)
        let group = Blocklist(name: "Legacy", url: try #require(URL(string: "https://gate.invalid/legacy.json")), updateInterval: .never, isRuleGroup: true)
        let old = Rule(process: process("Old"), action: .allow, groupID: group.id, origin: .blocklist)
        model.blocklists.append(group)
        model.rules.append(old)
        model.documentChanged()
        let allowAll = Rule(process: .anyProcess, action: .allow, direction: .any, remote: .any)
        let fresh = Rule(process: process("Fresh"), action: .deny)
        RoundThreeGroupStub.body = try RuleDocument(rules: [allowAll, fresh]).encoded()
        await model.updateBlocklist(group.id, session: RoundThreeGroupStub.session())
        var rules = model.rules.filter { $0.groupID == group.id }
        #expect(rules.filter { $0.action == .allow }.map(\.id) == [old.id])
        #expect(rules.contains { $0.action == .deny && $0.process.displayName == "Fresh" })
        // Yönetici grubu yeniden kabul edince güncelleme izin kurallarını getirir.
        prompt.grant = true
        model.setGroupOptions(group.id, rejectAllow: true)
        try await eventually { model.blocklists.first?.rejectsAllowRules == true }
        model.setGroupOptions(group.id, rejectAllow: false)
        try await eventually { model.blocklists.first?.rejectsAllowRules == false }
        await model.updateBlocklist(group.id, session: RoundThreeGroupStub.session())
        rules = model.rules.filter { $0.groupID == group.id }
        #expect(rules.contains { $0.action == .allow && $0.process.isAnyProcess })
        #expect(prompt.asked == 2)
    }

    // MARK: A-7 önlem kuralları

    @Test func precautionaryDenialsOfTheUsersOwnFlowsAreTheUsers() async throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let prompt = Prompt(model)
        model.settings.signatureChangeResponse = .deny
        let old = process("Own")
        var updated = old
        updated.teamIdentifier = "OTHER"
        model.observeSignature(of: old, user: "tester")
        model.observeSignature(of: updated, user: "tester")
        let denial = try #require(model.rules.first { $0.origin == .identityCheck && $0.process.path == old.path })
        #expect(denial.user == "tester")
        let change = try #require(model.signatureChanges.first { $0.path == old.path })
        model.trustSignatureChange(change)
        #expect(prompt.asked == 0 && !model.rules.contains { $0.origin == .identityCheck && $0.process.path == old.path })

        // Başka bir hesabın akışında görülen değişikliğin kuralı herkes içindir: güvenmek yönetici ister.
        let foreign = process("Foreign")
        var foreignUpdated = foreign
        foreignUpdated.teamIdentifier = "OTHER"
        model.observeSignature(of: foreign, user: "bob")
        model.observeSignature(of: foreignUpdated, user: "bob")
        let shared = try #require(model.rules.first { $0.origin == .identityCheck && $0.process.path == foreign.path })
        #expect(shared.user == nil)
        model.revokeDenial(shared.id)
        try await eventually { prompt.asked == 1 }
        try await settle()
        #expect(model.rule(shared.id) != nil)
    }

    // MARK: A-8 izleyicinin izin/ret düğmeleri

    @Test func blanketRulesAreTheUsersOwnOrEveryones() {
        let app = process("Blanket")
        let everyone = Rule(process: app, action: .allow, direction: .outgoing, remote: .any)
        var mine = Rule(process: app, action: .deny, direction: .outgoing, remote: .any)
        mine.user = "tester"
        var other = Rule(process: app, action: .allow, direction: .outgoing, remote: .any)
        other.user = "bob"
        var system = Rule(process: app, action: .allow, direction: .outgoing, remote: .any)
        system.user = UserScope.systemToken
        let rules = [other, system, everyone, mine]
        let shown = ProcessRuleControl.blanketRules(in: rules, for: app, activeProfileID: nil, currentUser: "tester")
        #expect(shown.map(\.id) == [mine.id, everyone.id])
        #expect(ProcessRuleControl.blanketRules(in: rules, for: app, activeProfileID: nil, currentUser: "tester", ownOnly: true).map(\.id) == [mine.id])
        #expect(ProcessRuleControl.blanketRules(in: [other, everyone], for: app, activeProfileID: nil, currentUser: "tester").map(\.id) == [everyone.id])
    }

    @Test func lockPolicyOrdersAutoConfirmAndLocalRanges() throws {
        let off = AlertAutoConfirmState(isOn: false, action: .deny, seconds: 45)
        var allow = off
        allow.action = .allow
        #expect(LockPolicy.lowers(from: off, to: allow))
        #expect(!LockPolicy.lowers(from: allow, to: off))
        let ten = try #require(IPAddress.parseCIDR("10.0.0.0/8")), sub = try #require(IPAddress.parseCIDR("10.1.0.0/16"))
        #expect(LockPolicy.widens(localRanges: [sub], to: [ten]))
        #expect(!LockPolicy.widens(localRanges: [ten], to: [sub]))
        #expect(!ExtraLocalRanges.isAcceptable(try #require(IPAddress.parseCIDR("0.0.0.0/0"))))
        #expect(ExtraLocalRanges.isAcceptable(try #require(IPAddress.parseCIDR("fd00:1::/32"))))
        #expect(!ExtraLocalRanges.isAcceptable(try #require(IPAddress.parseCIDR("fc00::/6"))))
    }
}
