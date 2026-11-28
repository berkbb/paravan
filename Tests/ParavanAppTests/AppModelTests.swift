// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ServiceManagement
import SwiftUI
import Testing
@testable import Paravan
@testable import ParavanCore

/// Sahte giriş öğesi kaydı.
final class FakeLoginItem: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    func register() throws { status = .enabled }
    func unregister() throws { status = .notRegistered }
}

/// Uzantı olmadan çalışan sahte yönetici (testler gözlem kipinde kalır).
final class FakeExtensionManager: ExtensionManager {
    var status: ExtensionStatus = .unavailable(reason: .unsignedBuild)
    override func currentStatus() async -> ExtensionStatus { status }
    override func activate() async throws {}
    override func deactivate() async throws {}
    override func enableFilter(description: String) async throws {}
    override func disableFilter() async throws {}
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
@Suite struct AppSettingsTests {
    @Test func defaultsAndPersistence() throws {
        let defaults = try TestDefaults("ParavanSettings")
        defer { defaults.remove() }
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        #expect(settings.language == .tr)
        #expect(settings.operationMode == .alert && settings.filterEnabled && settings.showMenuBarIcon)
        #expect(settings.alertAutoConfirmSeconds == 45 && settings.monitorCapacity == 50_000)
        settings.operationMode = .silentDeny
        settings.language = .ro
        settings.dnsEncryption.isEnabled = true
        settings.setShortcut(KeyboardShortcutData(key: "Q", command: true, shift: true), for: .newRule)
        let reopened = AppSettings(defaults: defaults.defaults, bundle: .main)
        #expect(reopened.operationMode == .silentDeny && reopened.language == .ro && reopened.dnsEncryption.isEnabled)
        #expect(reopened.shortcut(for: .newRule).key == "Q")
        #expect(defaults.defaults.persistentDomain(forName: defaults.suite)?["AppleLanguages"] as? [String] == ["ro"])
        reopened.resetAll()
        #expect(reopened.language == .tr && reopened.customShortcuts.isEmpty)
        // Alanın kendi değeri silinmiş olmalı (genel alandaki sistem dilleri okumaya karışır).
        #expect(defaults.defaults.persistentDomain(forName: defaults.suite)?["AppleLanguages"] == nil)
    }

    @Test func localizedTextAndFormatting() throws {
        let defaults = try TestDefaults("ParavanSettings")
        defer { defaults.remove() }
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        settings.language = .en
        #expect(settings.t(.appName) == "Paravan")
        #expect(settings.t(.ruleCount, 3) == "3 rules")
        #expect(settings.rate(2048).hasSuffix("/s"))
        settings.trafficUnit = .bits
        #expect(settings.rate(1000).contains("kbit"))
        settings.extraLocalRanges = "100.64.0.0/10\nbad"
        #expect(settings.parsedExtraLocalRanges.count == 1)
    }
}

@MainActor
@Suite struct AppModelTests {
    @Test func failedUpdateVerificationIsReportedAndNothingIsOpened() async throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let page = URL(string: "https://github.com/berkbb/paravan-mac-universal/releases/tag/v9.9.0")!
        let release = AppRelease(version: "9.9.0", pageURL: page, downloadURL: page, signatureURL: page)

        await model.downloadAndVerifyAppUpdate(release: release) { _ in
            throw AppUpdateChecker.VerifiedDownloadError.signatureInvalid
        }
        guard case .failed(let detail) = model.updateDownloadState else {
            Issue.record("expected a failed download state, got \(model.updateDownloadState)")
            return
        }
        #expect(detail == AppUpdateChecker.VerifiedDownloadError.signatureInvalid.localizedDescription)
        #expect(model.alert?.message.contains(detail) == true)
        #expect(model.alert?.message.contains(model.t(.appUpdateVerifyFailed)) == true)

        // Sürüm bilinmiyorsa hiçbir şey indirilmez.
        model.updateDownloadState = .idle
        await model.downloadAndVerifyAppUpdate { _ in
            Issue.record("a download started without an available release")
            throw AppUpdateChecker.VerifiedDownloadError.noDownloadURL
        }
        #expect(model.updateDownloadState == .idle)
    }

    @Test func startsWithFactoryRulesAndSaves() async throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.rules.count == FactoryRules.all.count)
        #expect(model.rules.allSatisfy { $0.isLocked })
        model.commitEditing(Rule(process: .anyProcess, action: .deny, remote: .domain("ads.example")))
        #expect(model.rules.count == FactoryRules.all.count + 1)
        model.saveNow()
        let reloaded = AppModel(settings: model.settings, store: model.store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
        #expect(reloaded.rules.count == model.rules.count)
    }

    @Test func sidebarScopesAndSearch() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        var unapproved = Rule(process: identityFor("Chrome"), action: .deny, remote: .domain("tracker.net"), lifetime: .oneHour, origin: .alert)
        unapproved.isApproved = false
        model.rules.append(unapproved)
        model.selectedSection = .unapproved
        #expect(model.visibleRules.map(\.id) == [unapproved.id])
        #expect(model.unapprovedCount == 1)
        model.selectedSection = .temporary
        #expect(model.visibleRules.count == 1)
        model.selectedSection = .deny
        #expect(model.visibleRules.contains { $0.id == unapproved.id })
        model.selectedSection = .allRules
        model.searchText = "tracker"
        #expect(model.visibleRules.map(\.id) == [unapproved.id])
        model.searchText = ""
        model.settings.approveOnSelection = true
        model.selectionChanged([unapproved.id])
        #expect(model.rule(unapproved.id)?.isApproved == true)
        #expect(model.groupedRules.first?.process.isAnyProcess == true)
    }

    @Test func ruleSummaryIsLocalized() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.language = .en
        let rule = Rule(process: .anyProcess, action: .allow, direction: .outgoing, ipProtocol: .tcp, ports: .single(443), remote: .domain("apple.com"))
        #expect(model.ruleSummary(rule) == "allow outgoing connections to domain apple.com (port 443, TCP)")
        model.settings.language = .tr
        #expect(model.ruleSummary(rule).hasPrefix("izin ver"))
        #expect(model.processName(.anyProcess) == "Herhangi Bir Süreç")
    }

    @Test func duplicateDetectionAndDeletion() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let rule = Rule(process: identityFor("Chrome"), action: .deny, remote: .domain("ads.net"))
        model.commitEditing(rule)
        var duplicate = rule
        duplicate.id = UUID()
        model.isNewRule = true
        model.commitEditing(duplicate)
        #expect(model.alert?.title == model.t(.ruleDuplicateTitle))
        #expect(model.rules.filter { $0.signature == rule.signature }.count == 1)
        model.alert = nil
        model.requestDelete([rule.id])
        #expect(model.alert != nil)
        model.alert?.action?()
        #expect(model.rule(rule.id) == nil)
        // Fabrika kuralı silinmez.
        let factory = try #require(model.rules.first { $0.isLocked })
        model.delete([factory.id])
        #expect(model.rule(factory.id) != nil)
    }

    @Test func alertDecisionCreatesRuleAndResolvesPending() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let flow = FlowDescriptor(process: identityFor("Chrome"), pid: 1, direction: .outgoing, ipProtocol: .tcp, remoteHost: "cdn.ads.net", remoteAddress: "1.2.3.4", remotePort: 443)
        model.pendingFlows = [flow]
        model.connections.upsert(ConnectionRecord(flow: flow, outcome: .pending))
        model.decide(flow, action: .deny, template: RuleTemplate(remoteScope: .domain), once: false)
        #expect(model.pendingFlows.isEmpty)
        #expect(model.rules.contains { $0.remote == .domain("ads.net") && $0.action == .deny && $0.origin == .alert && !$0.isApproved })
        #expect(model.connections.records.first?.outcome == .denied)
        #expect(model.recentlyBlockedAt != nil)
        model.decide(flow, action: .allow, template: nil, once: true)
        #expect(model.rules.filter { $0.origin == .alert }.count == 1)
    }

    @Test func profilesAndNetworks() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.addProfile(named: "Home")
        let profile = try #require(model.profiles.first)
        #expect(model.selectedSection == .profile(profile.id))
        model.setProfileSwitchingEnabled(true)
        model.networkChanged(id: "wifi:Cafe", name: "Cafe")
        #expect(model.pendingNetworkDecision?.id == "wifi:Cafe")
        model.assignNetwork("wifi:Cafe", name: "Cafe", to: profile.id)
        #expect(model.activeProfileID == profile.id)
        model.networkChanged(id: "wifi:Other", name: "Other")
        model.setUnknownNetworkPolicy(.deactivateProfile)
        model.networkChanged(id: "wifi:Third", name: "Third")
        #expect(model.activeProfileID == nil)
        model.removeProfile(profile.id)
        #expect(model.profiles.isEmpty && model.profileSwitching.assignments.first?.profileID == nil)
    }

    @Test func blocklistValidation() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.addBlocklist(Blocklist(name: "Plain", url: URL(string: "http://example.com/hosts")!))
        #expect(model.blocklists.isEmpty && model.alert != nil)
        model.alert = nil
        model.blocklistTask?.cancel()
        let list = Blocklist(name: "Secure", url: URL(string: "https://example.invalid/hosts")!)
        model.addBlocklist(list)
        #expect(model.blocklists.count == 1)
        model.addBlocklist(list)
        #expect(model.blocklists.count == 1 && model.toast != nil)
        let id = try #require(model.blocklists.first?.id)
        model.setBlocklistEnabled(false, id)
        #expect(model.blocklists.first?.isEnabled == false)
        model.removeBlocklist(id)
        #expect(model.blocklists.isEmpty)
    }

    @Test func editingLockBlocksChanges() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.lockEditing()
        #expect(!model.canEdit && model.settings.securityLockEditing)
        let count = model.rules.count
        model.beginNewRule()
        #expect(model.editingRule == nil && model.alert != nil)
        model.alert = nil
        model.setEnabled(false, for: Set(model.rules.map(\.id)))
        #expect(model.rules.allSatisfy { $0.isEnabled } && model.rules.count == count)
    }

    @Test func loginItemAndStatusIcon() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.setOpenAtLogin(true)
        #expect(model.loginItemState == .on && model.settings.launchAtLogin)
        model.setOpenAtLogin(false)
        #expect(model.loginItemState == .off)
        model.extensionStatus = .unavailable(reason: .unsignedBuild)
        #expect(!model.statusIconState.filterEnabled)
        model.monitorMode = .sampling
        #expect(!model.statusIconState.inactive)
    }

    @Test func summaryAndGroups() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let a = FlowDescriptor(process: identityFor("Chrome"), pid: 1, direction: .outgoing, ipProtocol: .tcp, remoteHost: "a.com", remoteAddress: "1.1.1.1", remotePort: 443)
        let b = FlowDescriptor(process: identityFor("Mail"), pid: 2, direction: .outgoing, ipProtocol: .tcp, remoteHost: "b.com", remoteAddress: "2.2.2.2", remotePort: 993)
        model.handle([.connection(ConnectionRecord(flow: a, outcome: .allowed)), .connection(ConnectionRecord(flow: b, outcome: .denied)), .traffic(flowID: a.id, bytesIn: 500, bytesOut: 100, closed: false), .sample(TrafficSample(date: Date(), bytesIn: 500, bytesOut: 100))])
        #expect(model.monitorGroups.count == 2)
        #expect(model.summary.deniedCount == 1 && model.summary.bytesIn == 500)
        #expect(model.traffic.samples.count == 1)
        model.monitorSearchText = "Mail"
        #expect(model.monitorGroups.count == 1)
        model.monitorSearchText = ""
        // Gruplama ve sıralama: sunucuya göre iki grup, trafiğe göre a.com önde; seçim grubun bağlantılarını süzer.
        model.settings.monitorGrouping = .server
        model.settings.monitorSorting = .traffic
        #expect(model.monitorGroups.map(\.title) == ["a.com", "b.com"])
        #expect(model.monitorGroups.first?.process == nil)
        model.monitorSelectedGroupKey = "b.com"
        #expect(model.groupedConnections.map(\.remoteAddress) == ["2.2.2.2"])
        // Ağaç: seçim yokken iki alan adı dalı, trafiği çok olan önde; reddedilen sayısı dalda görünür.
        model.monitorSelectedGroupKey = nil
        model.settings.monitorGrouping = .process
        let tree = model.connectionTree
        #expect(tree.map(\.domain) == ["a.com", "b.com"])
        #expect(tree[0].bytes == 600 && tree[1].denied == 1)
        model.settings.monitorSorting = .name
        model.settings.monitorGrouping = .country
        #expect(model.monitorGroups.count >= 1 && model.monitorGroups.allSatisfy { $0.process == nil })
        model.selectProcess(identityFor("Mail"))
        #expect(model.settings.monitorGrouping == .process && model.selectedGroup?.title == "Mail")
        model.settings.monitorSorting = .activity
        model.monitorSelectedGroupKey = nil
        model.createRule(from: model.connections.records[0], action: .deny, scope: .domain)
        #expect(model.rules.contains { $0.origin == .monitor && $0.remote == .domain("a.com") })
        model.clearConnections()
        #expect(model.connections.records.isEmpty)
    }

    @Test func monitorFiltersAndSinceNow() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let a = FlowDescriptor(process: identityFor("Chrome"), pid: 1, direction: .outgoing, ipProtocol: .tcp, remoteHost: "a.com", remoteAddress: "1.1.1.1", remotePort: 443)
        let b = FlowDescriptor(process: identityFor("Mail"), pid: 2, direction: .incoming, ipProtocol: .tcp, remoteHost: "b.com", remoteAddress: "2.2.2.2", remotePort: 993)
        model.handle([.connection(ConnectionRecord(flow: a, outcome: .allowed)), .connection(ConnectionRecord(flow: b, outcome: .denied))])
        #expect(model.visibleConnections.count == 2 && model.rangeConnectionCount == 2)
        #expect(!model.hasMonitorFilters)
        model.toggleMonitorFilter(.denied)
        #expect(model.visibleConnections.map(\.remoteAddress) == ["2.2.2.2"])
        // Yön süzgeçleri birbirini dışlar.
        model.toggleMonitorFilter(.incoming)
        model.toggleMonitorFilter(.outgoing)
        #expect(model.monitorFilters == [.denied, .outgoing])
        #expect(model.visibleConnections.isEmpty && model.rangeConnectionCount == 2)
        model.resetMonitorFilters()
        #expect(model.visibleConnections.count == 2 && !model.hasMonitorFilters)
        // "Şimdiden itibaren": önceki bağlantılar gizlenir, sonrakiler görünür.
        model.toggleMonitorSinceNow()
        #expect(model.monitorSince != nil && model.visibleConnections.isEmpty)
        var late = ConnectionRecord(flow: FlowDescriptor(process: identityFor("Chrome"), pid: 1, direction: .outgoing, ipProtocol: .udp, remoteHost: "c.com", remoteAddress: "3.3.3.3", remotePort: 53), outcome: .allowed)
        late.startedAt = Date().addingTimeInterval(1)
        model.handle([.connection(late)])
        #expect(model.visibleConnections.map(\.remoteAddress) == ["3.3.3.3"])
        model.toggleMonitorSinceNow()
        #expect(model.monitorSince == nil && model.visibleConnections.count == 3)
        // Şehir verisi kapalıyken yer yok, ülke merkezi var (veritabanı yüklüyse).
        #expect(model.place(for: "8.8.8.8") == nil)
        #expect(!model.usesCityData)
    }

    @Test func viewsRender() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let views: [AnyView] = [
            AnyView(ContentView()), AnyView(MonitorView()), AnyView(SettingsView()), AnyView(StatusMenuView()),
            AnyView(RuleEditorSheet(rule: Rule(process: .anyProcess, action: .allow))), AnyView(BlocklistSheet()),
            AnyView(ConnectionAlertView(flow: FlowDescriptor(process: identityFor("Chrome"), pid: 1, direction: .outgoing, ipProtocol: .tcp, remoteHost: "a.com", remoteAddress: "1.1.1.1", remotePort: 443))),
        ]
        for view in views {
            let hosting = NSHostingView(rootView: view.environment(model).environment(model.settings))
            hosting.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
            hosting.layoutSubtreeIfNeeded()
            #expect(hosting.fittingSize.width >= 0)
        }
    }

    @Test func managedConfigurationLocksSettingsAndRuleGroups() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let url = URL(string: "https://example.com/group.json")!
        model.applyManagedConfiguration(ManagedConfiguration(forcedKeys: [ManagedConfiguration.operationMode, ManagedConfiguration.ruleGroups], ruleGroupURLs: [url]))
        let before = model.settings.operationMode
        model.setOperationMode(before == .alert ? .silentDeny : .alert)
        #expect(model.settings.operationMode == before)
        let managedList = try #require(model.blocklists.first { $0.url == url })
        #expect(managedList.isManaged)
        model.removeBlocklist(managedList.id)
        model.setBlocklistEnabled(false, managedList.id)
        #expect(model.blocklists.first { $0.url == url }?.isEnabled == true)
        // Profil artık listeyi dağıtmıyor: liste kaldırılır.
        model.applyManagedConfiguration(ManagedConfiguration(forcedKeys: [], ruleGroupURLs: []))
        #expect(model.blocklists.contains { $0.url == url })
        model.applyManagedConfiguration(ManagedConfiguration(forcedKeys: [ManagedConfiguration.ruleGroups], ruleGroupURLs: []))
        #expect(!model.blocklists.contains { $0.url == url })
    }
}

private func identityFor(_ name: String) -> ProcessIdentity {
    ProcessIdentity(path: "/Applications/\(name).app/Contents/MacOS/\(name)", bundleIdentifier: "test.\(name.lowercased())", signingIdentifier: "test.\(name.lowercased())", teamIdentifier: "TEAM", displayName: name)
}
