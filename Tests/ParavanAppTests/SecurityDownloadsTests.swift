// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Ağ yerine sabit yanıtlar döndürür (gerçek ağ çağrısı yapılmaz); yanıt gecikmeli verilebilir.
final class ListStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var bodies: [URL: (body: Data, delay: TimeInterval)] = [:]

    static func set(_ body: String, delay: TimeInterval = 0, for url: URL) { lock.withLock { bodies[url] = (Data(body.utf8), delay) } }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ListStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let entry = Self.lock.withLock({ Self.bodies[url] }),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
            return
        }
        let finish = { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: entry.body)
            client?.urlProtocolDidFinishLoading(self)
        }
        if entry.delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + entry.delay, execute: finish) } else { finish() }
    }

    override func stopLoading() {}
}

@MainActor
private func makeModel() throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanSettings")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanRules-\(UUID().uuidString)")
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
    return (model, defaults, folder)
}

@MainActor
@Suite struct BlocklistDownloadTests {
    @Test func listRemovedDuringDownloadLeavesNoRules() async throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let url = URL(string: "https://lists.invalid/slow-\(UUID().uuidString)")!
        ListStub.set("ads.example\ntrack.example\n", delay: 0.3, for: url)
        let list = Blocklist(name: "Slow", url: url, format: .domains)
        model.blocklists = [list]
        let session = ListStub.session()
        let update = Task { await model.updateBlocklist(list.id, session: session) }
        try await Task.sleep(for: .milliseconds(100))
        model.blocklists.removeAll()
        await update.value
        #expect(model.blocklists.isEmpty)
        #expect(!model.rules.contains { $0.groupID == list.id })
    }

    @Test func updateAppliesRulesAndPinsTheFormat() async throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let url = URL(string: "https://lists.invalid/ads-\(UUID().uuidString)")!
        ListStub.set("ads.example\ntrack.example\n", for: url)
        let list = Blocklist(name: "Ads", url: url, format: .automatic)
        model.blocklists = [list]
        await model.updateBlocklist(list.id, session: ListStub.session())
        #expect(model.rules.filter { $0.groupID == list.id }.count == 2)
        #expect(model.blocklists.first?.format == .domains && model.blocklists.first?.lastError == nil)
        // Ayar açıkken indirilen girdiler onaysız gelir.
        let group = model.rules.filter { $0.groupID == list.id }
        #expect(group.allSatisfy { $0.isApproved == !model.settings.markBlocklistEntriesUnapproved })
    }

    @Test func localFileSourceIsRejectedAtFetchTime() async throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        // Belgeden geri yüklenen bir liste eklenirken denetlenmemiştir: indirme sırasında reddedilir.
        let list = Blocklist(name: "Local", url: URL(fileURLWithPath: "/tmp/paravan-test-list.txt"), format: .domains)
        model.blocklists = [list]
        await model.updateBlocklist(list.id, session: ListStub.session())
        #expect(model.blocklists.first?.lastError != nil)
        #expect(!model.rules.contains { $0.groupID == list.id })
    }
}

@MainActor
@Suite struct SettingsResetTests {
    @Test func resetKeepsForcedValuesAndTheEditingLock() throws {
        let defaults = try TestDefaults("ParavanSettings")
        defer { defaults.remove() }
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        settings.forcedOverride = { $0 == "operationMode" || $0 == "securityLockEditing" }
        settings.operationMode = .silentDeny
        settings.securityLockEditing = true
        settings.showMenuBarIcon = false
        settings.resetAll()
        #expect(settings.operationMode == .silentDeny)
        #expect(settings.securityLockEditing)
        #expect(settings.showMenuBarIcon)
        // Kilit anahtarı tercihlerden silinmez: yeniden açılışta da kilitli kalır.
        let reopened = AppSettings(defaults: defaults.defaults, bundle: .main)
        #expect(reopened.securityLockEditing)
    }
}

@MainActor
@Suite struct ProfileModeRestoreTests {
    @Test func leavingAProfileRestoresTheEarlierOperationMode() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.operationMode = .alert
        let quiet = Profile(name: "Presentation", operationMode: .silentAllow)
        model.profiles = [quiet]
        model.activateProfile(quiet.id)
        #expect(model.settings.operationMode == .silentAllow)
        model.activateProfile(nil)
        #expect(model.settings.operationMode == .alert && model.settings.operationModeBeforeProfile == nil)

        // Kullanıcı kipi profil etkinken elle değiştirdiyse onun seçimi korunur.
        model.activateProfile(quiet.id)
        model.setOperationMode(.silentDeny)
        model.activateProfile(nil)
        #expect(model.settings.operationMode == .silentDeny)
    }
}

@MainActor
@Suite struct UninstallSaverTests {
    @Test func historyIsNotWrittenAfterDataWasDeleted() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.uninstallDeletedData = true
        model.saveHistoryNow()
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        #expect(!leftovers.contains { $0.lowercased().contains("history") })
    }
}
