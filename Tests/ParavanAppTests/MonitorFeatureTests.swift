// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import Network
import SwiftUI
import Testing
@testable import Paravan
@testable import ParavanCore

/// Test modeli: ayarlar ve kural belgesi geçici konumlarda; geçmiş anahtarı bellek içinde.
@MainActor
private func makeFeatureModel(keys: InMemoryHistoryKeyProvider = InMemoryHistoryKeyProvider(), folder: URL? = nil) throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanFeatures")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = folder ?? FileManager.default.temporaryDirectory.appendingPathComponent("ParavanFeatures-\(UUID().uuidString)")
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem(), historyKeys: keys)
    return (model, defaults, folder)
}

private func sampleRecord(_ name: String, signing: String? = "test.app", team: String? = "TEAM", started: Date = Date()) -> ConnectionRecord {
    let process = ProcessIdentity(
        path: "/Applications/\(name).app/Contents/MacOS/\(name)", bundleIdentifier: "test.\(name.lowercased())", signingIdentifier: signing,
        teamIdentifier: team, displayName: name
    )
    var record = ConnectionRecord(
        flow: FlowDescriptor(process: process, pid: 42, direction: .outgoing, ipProtocol: .tcp, remoteHost: "api.example.com", remoteAddress: "203.0.113.7", remotePort: 443, date: started),
        outcome: .allowed
    )
    record.decidedByRule = true
    return record
}

@MainActor
@Suite struct MonitorFeatureTests {
    @Test func hiddenProcessesLeaveTheMonitorButNotTheLog() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let noisy = sampleRecord("Noisy"), quiet = sampleRecord("Quiet", signing: "test.quiet")
        model.connections.upsert(noisy)
        model.connections.upsert(quiet)
        model.hideInMonitor(noisy.process)
        #expect(model.visibleConnections.map(\.id) == [quiet.id])
        #expect(model.summary.processCount == 1)
        #expect(model.connections.records.count == 2)
        model.settings.monitorShowHidden = true
        #expect(model.visibleConnections.count == 2)
        model.unhideInMonitor(noisy.process.matchKey)
        model.settings.monitorShowHidden = false
        #expect(model.visibleConnections.count == 2)
        // Ayar kalıcı.
        model.hideInMonitor(noisy.process)
        #expect(AppSettings(defaults: defaults.defaults, bundle: .main).monitorHiddenProcesses.map(\.key) == [noisy.process.matchKey])
    }

    @Test func signatureChangeAsksByDefaultAndTrustMovesRules() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.settings.signatureChangeResponse == .ask)
        let original = sampleRecord("Editor", team: "TEAM1").process
        let allow = Rule(process: original, action: .allow, remote: .domain("example.com"))
        model.rules.append(allow)
        let before = model.rules.count
        model.observeSignature(of: original)
        #expect(model.signatureChanges.isEmpty)
        let updated = sampleRecord("Editor", team: "TEAM2").process
        model.observeSignature(of: updated)
        // Sor kipinde kural oluşmaz; soru sırada bekler.
        #expect(model.signatureChanges.count == 1 && model.signatureQueue.count == 1)
        #expect(model.rules.count == before)
        model.trustSignatureChange(model.signatureChanges[0])
        #expect(model.rule(allow.id)?.process.teamIdentifier == "TEAM2")
        #expect(model.rule(allow.id)?.process.matches(updated) == true)
        #expect(model.signatureChanges.isEmpty && model.signatureQueue.isEmpty)
        #expect(model.rules.count == before)
    }

    @Test func denyAnswerCreatesApprovedRuleAndPostponeKeepsTheChange() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let before = model.rules.count
        model.observeSignature(of: sampleRecord("Editor", team: "TEAM1").process)
        model.observeSignature(of: sampleRecord("Editor", team: "OTHER").process)
        model.observeSignature(of: sampleRecord("Viewer", signing: "test.viewer", team: "TEAM1").process)
        model.observeSignature(of: sampleRecord("Viewer", signing: nil, team: nil).process)
        #expect(model.signatureQueue.count == 2)
        model.postponeSignatureChange(model.signatureQueue[1])
        #expect(model.signatureQueue.count == 1 && model.signatureChanges.count == 2)
        model.denySignatureChange(model.signatureQueue[0])
        let rule = try #require(model.rules.last)
        #expect(model.rules.count == before + 1)
        #expect(rule.action == .deny && rule.isApproved && rule.isPriority && rule.process.teamIdentifier == "OTHER" && !rule.notes.isEmpty)
        #expect(model.signatureChanges.count == 1 && model.signatureQueue.isEmpty)
        // Kayıt diske yazılır ve yeniden açılışta okunur.
        model.saveSignaturesNow()
        let (reopened, defaults2, _) = try makeFeatureModel(folder: folder)
        defer { defaults2.remove() }
        #expect(reopened.signatureChanges.count == 1 && reopened.signatureChanges[0].lostSignature)
        reopened.clearSignatureChanges()
        #expect(reopened.signatureChanges.isEmpty)
    }

    @Test func askFollowsTheOperationMode() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let before = model.rules.count
        // Sessiz kiplerde soru gösterilemez: önlem amaçlı reddetme kuralı.
        for (index, mode) in [OperationMode.silentAllow, .silentDeny].enumerated() {
            model.settings.operationMode = mode
            #expect(model.effectiveSignatureResponse == .deny)
            let name = "App\(index)"
            model.observeSignature(of: sampleRecord(name, signing: "test.\(name)", team: "TEAM1").process)
            model.observeSignature(of: sampleRecord(name, signing: "test.\(name)", team: "OTHER").process)
        }
        #expect(model.signatureQueue.isEmpty && model.rules.count == before + 2)
        #expect(model.rules.suffix(2).allSatisfy { $0.origin == .identityCheck && !$0.isApproved })
        model.settings.operationMode = .alert
        #expect(model.effectiveSignatureResponse == .ask)
        model.settings.signatureChangeResponse = .report
        #expect(model.effectiveSignatureResponse == .report)
    }

    @Test func revokingThePrecautionaryDenialMovesRules() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.operationMode = .silentAllow
        let old = sampleRecord("Editor", team: "TEAM1").process
        let allow = Rule(process: old, action: .allow, remote: .domain("example.com"))
        model.rules.append(allow)
        model.observeSignature(of: old)
        let updated = sampleRecord("Editor", team: "TEAM2").process
        model.observeSignature(of: updated)
        let denial = try #require(model.rules.first { $0.origin == .identityCheck })
        let engine = RuleEngine()
        let probe = FlowDescriptor(process: updated, pid: 1, direction: .outgoing, ipProtocol: .tcp, remoteHost: "www.example.com", remoteAddress: "93.184.216.34", remotePort: 443)
        #expect(engine.evaluate(probe, rules: model.rules) == .deny(ruleID: denial.id))
        model.revokeDenial(denial.id)
        #expect(!model.rules.contains { $0.origin == .identityCheck })
        #expect(engine.evaluate(probe, rules: model.rules) == .allow(ruleID: allow.id))
        #expect(model.signatureChanges.isEmpty)
    }

    @Test func modificationIsAnsweredInsideTheConnectionAlert() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let old = sampleRecord("Editor", team: "TEAM1").process
        model.rules.append(Rule(process: old, action: .allow, remote: .domain("example.com")))
        model.observeSignature(of: old)
        let updated = sampleRecord("Editor", team: "TEAM2").process
        let flow = FlowDescriptor(process: updated, pid: 9, direction: .outgoing, ipProtocol: .tcp, remoteHost: "api.example.com", remoteAddress: "93.184.216.34", remotePort: 443)
        model.flowNeedsDecision(flow)
        #expect(model.pendingSignatureChange(for: flow) != nil)
        model.acceptModification(for: flow)
        // Taşınan izin kuralı akışa uydu; uyarı izinle kapandı.
        #expect(model.pendingFlows.isEmpty && model.signatureQueue.isEmpty)
        #expect(model.connections.records.first { $0.id == flow.id }?.outcome == .allowed)

        let other = sampleRecord("Viewer", signing: "test.viewer", team: "TEAM1").process
        model.observeSignature(of: other)
        let second = FlowDescriptor(process: sampleRecord("Viewer", signing: "test.viewer", team: "EVIL").process, pid: 10, direction: .outgoing, ipProtocol: .tcp, remoteAddress: "203.0.113.9", remotePort: 443)
        model.flowNeedsDecision(second)
        model.denyModification(for: second)
        #expect(model.pendingFlows.isEmpty)
        #expect(model.rules.contains { $0.origin == .identityCheck && $0.isApproved && $0.process.teamIdentifier == "EVIL" })
        #expect(model.connections.records.first { $0.id == second.id }?.outcome == .denied)
    }

    @Test func automaticDenyAndReportOnlyResponses() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let before = model.rules.count
        model.settings.signatureChangeResponse = .deny
        model.observeSignature(of: sampleRecord("Editor", team: "TEAM1").process)
        model.observeSignature(of: sampleRecord("Editor", team: "OTHER").process)
        #expect(model.rules.count == before + 1 && model.rules.last?.isApproved == false && model.signatureQueue.isEmpty)
        model.settings.signatureChangeResponse = .report
        model.observeSignature(of: sampleRecord("Viewer", signing: "test.viewer", team: "TEAM1").process)
        model.observeSignature(of: sampleRecord("Viewer", signing: nil, team: nil).process)
        #expect(model.signatureChanges.count == 2 && model.rules.count == before + 1 && model.signatureQueue.isEmpty)
        #expect(AppSettings(defaults: defaults.defaults, bundle: .main).signatureChangeResponse == .report)
    }

    @Test func historyIsRestoredAcrossLaunches() async throws {
        let keys = InMemoryHistoryKeyProvider()
        let (model, defaults, folder) = try makeFeatureModel(keys: keys)
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        var closed = sampleRecord("Safari", started: Date().addingTimeInterval(-60))
        closed.endedAt = Date().addingTimeInterval(-30)
        closed.bytesIn = 5_000
        model.connections.upsert(closed)
        model.connections.upsert(sampleRecord("Mail", signing: "test.mail"))
        model.traffic.append(TrafficSample(date: Date(), bytesIn: 100, bytesOut: 50))
        model.saveHistoryNow()
        let (reopened, defaults2, _) = try makeFeatureModel(keys: keys, folder: folder)
        defer { defaults2.remove() }
        await reopened.loadHistory().value
        #expect(reopened.connections.records.count == 2)
        #expect(reopened.connections.records.allSatisfy { !$0.isOpen })
        #expect(reopened.connections.records.first { $0.id == closed.id }?.bytesIn == 5_000)
        #expect(reopened.traffic.samples.count == 1)
        // Kapatınca dosya silinir; yeniden açılışta geçmiş gelmez.
        reopened.setHistoryPersistence(false)
        let (third, defaults3, _) = try makeFeatureModel(keys: keys, folder: folder)
        defer { defaults3.remove() }
        third.settings.monitorPersistHistory = true
        await third.loadHistory().value
        #expect(third.connections.records.isEmpty)
    }

    @Test func redundantScopeListsCoveredRules() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let process = sampleRecord("Safari").process
        let broad = Rule(process: process, action: .deny, remote: .domain("ads.example"))
        let narrow = Rule(process: process, action: .deny, remote: .host("x.ads.example"))
        let priority = Rule(process: process, action: .allow, remote: .domain("unrelated.example"), isPriority: true)
        model.rules += [broad, narrow, priority]
        model.selectedSection = .redundant
        #expect(Set(model.visibleRules.map(\.id)) == [narrow.id, priority.id])
        #expect(model.findingText(.coveredBy(broad.id)).contains("ads.example"))
        model.removeUnnecessaryPriorities()
        #expect(model.rule(priority.id)?.isPriority == false)
        #expect(model.visibleRules.map(\.id) == [narrow.id])
    }

    @Test func cancelAllAnswersEveryWaitingAlertOnce() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let before = model.rules.count
        let flows = (0..<3).map { index in
            FlowDescriptor(process: sampleRecord("App\(index)", signing: "test.app\(index)").process, pid: Int32(index), direction: .outgoing, ipProtocol: .tcp, remoteAddress: "203.0.113.\(index)", remotePort: 443)
        }
        for flow in flows { model.flowNeedsDecision(flow) }
        #expect(model.connections.records.filter { $0.outcome == .pending }.count == 3)
        #expect(model.pendingFlows.count == 3)
        model.bringAlertToFront(flows[2])
        #expect(model.pendingFlows.first?.id == flows[2].id)
        model.answerQueued(flows[0], action: .deny)
        #expect(model.pendingFlows.count == 2)
        #expect(model.connections.records.first { $0.id == flows[0].id }?.outcome == .denied)
        model.cancelAllAlerts()
        #expect(model.pendingFlows.isEmpty)
        #expect(model.rules.count == before)
        // İptal: bekleyenler bir kez reddedilir.
        #expect(model.connections.records.filter { $0.outcome == .denied }.count == 3)
        model.alertWindows.dismissAll()
    }

    @Test func incomingRuleFromListeningSocket() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let socket = ListeningSocket(process: sampleRecord("Server").process, pids: [7], ipProtocol: .tcp, localAddress: "*", port: 8080)
        #expect(model.incomingVerdict(for: socket) == nil)
        model.createIncomingRule(for: socket, action: .deny)
        let rule = try #require(model.rules.last)
        #expect(rule.direction == .incoming && rule.localPorts == .single(8080) && rule.action == .deny)
        #expect(model.incomingVerdict(for: socket) == .deny)
        #expect(model.ruleSummary(rule).contains("8080"))
    }

    @Test func ruleMatchNotificationIsRateLimited() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let record = sampleRecord("Safari")
        let rule = Rule(process: record.process, action: .allow, notifiesOnMatch: true)
        model.rules.append(rule)
        let now = Date()
        model.ruleMatched(rule.id, record: record, allowed: true, observed: true, now: now)
        let first = model.ruleNotifiedAt[rule.id.uuidString + "|" + record.domain]
        model.ruleMatched(rule.id, record: record, allowed: true, observed: true, now: now.addingTimeInterval(10))
        #expect(model.ruleNotifiedAt[rule.id.uuidString + "|" + record.domain] == first)
        model.ruleMatched(rule.id, record: record, allowed: true, observed: true, now: now.addingTimeInterval(61))
        #expect(model.ruleNotifiedAt[rule.id.uuidString + "|" + record.domain] == now.addingTimeInterval(61))
    }

    @Test func packetFilterStateFollowsRulesAndRestarts() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.packetFilterState == .off)
        model.rules.append(Rule(process: .anyProcess, action: .deny, remote: .address("198.51.100.7")))
        model.rules.append(Rule(process: sampleRecord("Safari").process, action: .deny, remote: .address("198.51.100.8")))
        #expect(model.packetFilterPreview.eligible == 1 && model.packetFilterPreview.processRules == 1)
        // Uygulanmış gibi işaretle (gerçek pfctl testte çalışmaz).
        let applied = Date()
        model.settings.pfEnabled = true
        model.settings.pfAppliedAt = applied
        model.settings.pfAppliedKey = PacketFilter.rulesKey(for: model.rules, activeProfile: model.activeProfileID)
        #expect(model.packetFilterState == .active(since: applied))
        model.rules.append(Rule(process: .anyProcess, action: .deny, remote: .addressRange("203.0.113.0/24")))
        #expect(model.packetFilterState == .outdated(since: applied))
        model.settings.pfAppliedAt = Date(timeIntervalSince1970: 0)
        #expect(model.packetFilterState == .clearedByRestart)
        // Ayar sıfırlaması pf durumunu silmez (yüklü kurallar kaldırılabilmeli).
        model.settings.resetAll()
        #expect(model.settings.pfEnabled)
    }

    @Test func mapLinesAndMarkersAreHitTested() {
        typealias Route = MapMonitorView.Route
        let routes = [
            Route(id: "a", points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], marker: CGPoint(x: 100, y: 0), radius: 10),
            Route(id: "b", points: [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 100)], marker: CGPoint(x: 0, y: 100), radius: 10),
            // 180. boylamda sarılan hat: ekran boyu sıçrama hat sayılmaz.
            Route(id: "c", points: [CGPoint(x: -500, y: 50), CGPoint(x: 500, y: 50)], marker: CGPoint(x: 500, y: 50), radius: 10),
        ]
        #expect(MapMonitorView.hitTest(CGPoint(x: 50, y: 5), routes: routes) == "a")
        #expect(MapMonitorView.hitTest(CGPoint(x: 4, y: 60), routes: routes) == "b")
        #expect(MapMonitorView.hitTest(CGPoint(x: 103, y: 3), routes: routes) == "a")
        #expect(MapMonitorView.hitTest(CGPoint(x: 50, y: 50), routes: routes) == nil)
        #expect(MapMonitorView.segmentDistance(CGPoint(x: 5, y: 5), CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0)) == hypot(5, 5))
    }

    @Test func routeDetailGroupsAppsAndServers() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        var first = sampleRecord("Safari", signing: "test.safari")
        first.bytesIn = 100
        first.endedAt = Date()
        var second = sampleRecord("Safari", signing: "test.safari")
        second.bytesIn = 50
        var mail = sampleRecord("Mail", signing: "test.mail")
        mail.outcome = .denied
        let apps = MapRouteDetail.apps(for: [first, second, mail])
        #expect(apps.map(\.process.displayName) == ["Safari", "Mail"])
        #expect(apps[0].lines.count == 1 && apps[0].lines[0].count == 2 && apps[0].lines[0].bytesIn == 150 && apps[0].lines[0].open)
        #expect(apps[1].lines[0].denied)
        let node = MapMonitorView.Node(id: "TR", location: MapLocation(key: "TR", country: "TR", city: nil, region: "", coordinate: Countries.Coordinate(latitude: 39.9, longitude: 32.8)), bytes: 150, connections: 3)
        let view = NSHostingView(rootView: MapRouteDetail(node: node) {}.environment(model).environment(model.settings))
        #expect(view.fittingSize.width <= 360 && view.fittingSize.height > 0)
    }

    @Test func disablingABlocklistEntrySticksAcrossListsAndToggles() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let a = Blocklist(name: "A", url: URL(string: "https://example.com/a")!)
        let b = Blocklist(name: "B", url: URL(string: "https://example.com/b")!)
        model.blocklists = [a, b]
        model.rules += BlocklistParser.rules(for: BlocklistParser.parse("t.co\nads.example", format: .domains), blocklist: a, approved: true)
        model.rules += BlocklistParser.rules(for: BlocklistParser.parse("t.co", format: .domains), blocklist: b, approved: true)
        let entry = try #require(model.rules.first { $0.groupID == a.id && $0.remote == .domain("t.co") })
        model.setEnabled(false, for: [entry.id])
        #expect(model.rules.filter { $0.remote == .domain("t.co") }.allSatisfy { !$0.isEnabled })
        #expect(model.blocklists.allSatisfy { $0.disabledEntries == ["t.co"] })
        model.setBlocklistEnabled(false, a.id)
        model.setBlocklistEnabled(true, a.id)
        #expect(model.rules.first { $0.groupID == a.id && $0.remote == .domain("t.co") }?.isEnabled == false)
        #expect(model.rules.first { $0.groupID == a.id && $0.remote == .domain("ads.example") }?.isEnabled == true)
        model.setEnabled(true, for: [entry.id])
        #expect(model.blocklists.allSatisfy { $0.disabledEntries.isEmpty })
    }

    @Test func resolvedPendingFlowsCloseTheirAlerts() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let flow = FlowDescriptor(process: sampleRecord("App").process, pid: 3, direction: .outgoing, ipProtocol: .tcp, remoteAddress: "203.0.113.4", remotePort: 443)
        model.flowNeedsDecision(flow)
        #expect(model.pendingFlows.count == 1)
        var record = ConnectionRecord(flow: flow, outcome: .allowed, ruleID: UUID())
        record.decidedByRule = true
        model.handle([.connection(record)])
        #expect(model.pendingFlows.isEmpty)
        #expect(model.connections.records.first { $0.id == flow.id }?.outcome == .allowed)
    }

    @Test func lockedEditingLetsAlertsCreateOnlyTemporaryRules() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.lockEditing()
        #expect(!model.canEdit)
        let flow = FlowDescriptor(process: sampleRecord("App").process, pid: 3, direction: .outgoing, ipProtocol: .tcp, remoteHost: "api.example.com", remoteAddress: "203.0.113.4", remotePort: 443)
        model.pendingFlows = [flow]
        model.decide(flow, action: .allow, template: RuleTemplate(remoteScope: .domain, lifetime: .forever), once: false)
        #expect(model.rules.last?.lifetime == .untilQuit)
        let settingsView = NSHostingView(rootView: SettingsView().environment(model).environment(model.settings))
        #expect(settingsView.fittingSize.width.isFinite)
    }

    @Test func editingAnOldRuleToATimedLifetimeCountsFromNow() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let old = Rule(process: sampleRecord("App").process, action: .allow, createdAt: Date().addingTimeInterval(-2 * 24 * 3600))
        model.rules.append(old)
        model.isNewRule = false
        var edited = old
        edited.lifetime = .oneHour
        model.commitEditing(edited)
        let expires = try #require(model.rule(old.id)?.expiresAt)
        #expect(expires > Date().addingTimeInterval(3500))
        // Özel sürenin bitiş anı düzenleyiciden geldiği gibi kalır.
        var custom = old
        custom.setCustomLifetime(minutes: 45)
        model.commitEditing(custom)
        #expect(model.rule(old.id)?.lifetime == .custom && model.rule(old.id)?.expiresAt == custom.expiresAt)
    }

    @Test func ruleGroupRulesStayDisabledAndKeysCoverAnyRemote() {
        let group = Blocklist(name: "G", url: URL(string: "https://example.com/g.json")!, isRuleGroup: true)
        let rule = Rule(process: sampleRecord("App").process, action: .allow, remote: .any, groupID: group.id, origin: .blocklist)
        let key = Blocklist.entryKey(of: rule)
        #expect(key != nil)
        let entry = Rule(process: .anyProcess, action: .deny, remote: .domain("Ads.Example"), origin: .blocklist)
        #expect(Blocklist.entryKey(of: entry) == "ads.example")
    }

    @Test func suggestionsRespectUnapprovedSetting() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.markNewRulesUnapproved = true
        let suggestion = Insights.Suggestion(process: sampleRecord("App").process, connectionCount: 1, bytes: 0, domains: ["example.com"], lastSeen: Date())
        model.applySuggestion(suggestion, action: .allow, domainsOnly: true)
        #expect(model.rules.last?.isApproved == false)
    }

    @Test func controlCenterWidgetsAndFocus() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.controlCenterWidgets == ControlCenterWidget.defaults)
        model.toggleWidget(.sent24h)
        model.moveWidget(.sent24h, by: -1)
        #expect(model.controlCenterWidgets == [.openConnections, .denied24h, .sent24h, .suggestions])
        model.toggleWidget(.openConnections)
        #expect(model.settings.controlCenterWidgets == ["denied24h", "sent24h", "suggestions"])

        let now = Date()
        var old = sampleRecord("Old", signing: "test.old", started: now.addingTimeInterval(-2 * 24 * 3600))
        old.outcome = .denied
        old.endedAt = old.startedAt.addingTimeInterval(1)
        var recent = sampleRecord("Recent", signing: "test.recent", started: now.addingTimeInterval(-60))
        recent.outcome = .denied
        var busy = sampleRecord("Busy", signing: "test.busy", started: now.addingTimeInterval(-200))
        busy.endedAt = now.addingTimeInterval(-150)
        busy.bytesIn = 5_000
        for record in [old, recent, busy] { model.connections.upsert(record) }
        #expect(model.deniedRecords(since: now.addingTimeInterval(-AppModel.widgetWindow)).map(\.process.displayName) == ["Recent"])
        model.trafficMinutes.append(TrafficSample(date: now.addingTimeInterval(-120), bytesIn: 100, bytesOut: 40))
        model.trafficMinutes.append(TrafficSample(date: now.addingTimeInterval(-3 * 24 * 3600), bytesIn: 9_999, bytesOut: 9_999))
        #expect(model.traffic(since: now.addingTimeInterval(-AppModel.widgetWindow)) == (40, 100))
        #expect(model.topProcesses(in: now.addingTimeInterval(-190)...now.addingTimeInterval(-160)).map(\.process.displayName) == ["Busy"])
        #expect(model.topProcesses(in: now.addingTimeInterval(-100)...now.addingTimeInterval(-90)).map(\.process.displayName).contains("Busy") == false)

        model.openWidget(.denied24h, now: now)
        #expect(model.monitorFilters.count == 1 && model.monitorChartRange?.lowerBound == now.addingTimeInterval(-AppModel.widgetWindow))
        model.analyze(now.addingTimeInterval(-30)...now)
        #expect(model.monitorFilters.isEmpty && model.monitorChartRange == now.addingTimeInterval(-30)...now)
    }

    @Test func favoritesFlagsAndThresholds() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let record = sampleRecord("Fav", signing: "test.fav")
        let other = sampleRecord("Other", signing: "test.other")
        model.connections.upsert(record)
        model.connections.upsert(other)
        model.toggleFavorite(AppModel.favoriteKey(process: record.process))
        #expect(model.isFavorite(record) && !model.isFavorite(other))
        model.monitorFavoritesOnly = true
        #expect(model.visibleConnections.map(\.process.displayName) == ["Fav"])
        model.resetMonitorFilters()
        #expect(!model.monitorFavoritesOnly)

        let watch = Blocklist(name: "Watch", url: URL(string: "https://example.com/w")!, isWatchlist: true)
        model.blocklists.append(watch)
        let result = BlocklistParser.Result(format: .domains, domains: ["example.com"], rules: [], skippedLines: 0)
        model.rules += BlocklistParser.rules(for: result, blocklist: watch, approved: true)
        #expect(model.flaggingList(for: record)?.id == watch.id)
        model.setBlocklistWatch(false, watch.id)
        let watchRules = model.rules.filter { $0.groupID == watch.id }
        #expect(watchRules.allSatisfy { $0.isEnabled })
        #expect(model.flaggingList(for: record) == nil)

        model.settings.notifyProcessTrafficMB = 1
        let start = Date()
        model.processBytes[record.process.matchKey] = (0, 0)
        model.checkTrafficThresholds(now: start)
        model.processBytes[record.process.matchKey] = (3_000_000, 0)
        model.checkTrafficThresholds(now: start.addingTimeInterval(11 * 60))
        #expect(model.watchNotifiedAt["volume|" + record.process.matchKey] != nil)
    }

    @Test func notificationsAreLoggedAndWebhookStaysOff() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.notify(title: "A", body: "B")
        #expect(model.notificationLog.map(\.title) == ["A"])
        #expect(model.webhookSentAt.isEmpty)
        model.settings.webhookEnabled = true
        model.settings.webhookURL = "http://insecure.example"
        model.notify(title: "C", body: "D")
        #expect(model.webhookSentAt.isEmpty)
        model.clearNotificationLog()
        #expect(model.notificationLog.isEmpty)
    }

    @Test func flowCollectorReceivesNetFlowOverLoopback() async throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            model.settings.flowCollectorEnabled = false
            model.applyFlowCollectorSetting()
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let port = Int.random(in: 40_000...50_000)
        model.settings.flowCollectorPort = port
        model.settings.flowCollectorEnabled = true
        model.applyFlowCollectorSetting()
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        func u32(_ v: Int) -> [UInt8] { u16(v >> 16) + u16(v) }
        let record: [UInt8] = [192, 168, 1, 5] + [8, 8, 8, 8] + u32(0) + u16(1) + u16(2) + u32(2) + u32(300) + u32(1_000) + u32(2_000)
            + u16(50_000) + u16(53) + [0, 0, 17, 0] + u16(0) + u16(0) + [0, 0] + u16(0)
        let datagram = Data(u16(5) + u16(1) + u32(3_000) + u32(1_800_000_000) + u32(0) + u32(0) + [0, 0] + u16(0) + record)
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .udp)
        connection.start(queue: .global())
        defer { connection.cancel() }
        for _ in 0..<30 where model.flowAggregates.isEmpty {
            connection.send(content: datagram, completion: .contentProcessed { _ in })
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.flowAggregates.values.first?.flow.destination == "8.8.8.8")
        #expect(model.flowExporters.keys.contains("127.0.0.1"))
    }

    @Test func customMMDBIsCopiedAndUsedFirst() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        func string(_ text: String) -> [UInt8] {
            let bytes = Array(text.utf8)
            return bytes.count < 29 ? [UInt8(2 << 5 | bytes.count)] + bytes : [UInt8(2 << 5 | 29), UInt8(bytes.count - 29)] + bytes
        }
        func map(_ pairs: [(String, [UInt8])]) -> [UInt8] { [UInt8(7 << 5 | pairs.count)] + pairs.flatMap { string($0.0) + $0.1 } }
        let record = map([("country", map([("iso_code", string("JP"))])), ("autonomous_system_number", [UInt8(6 << 5 | 4), 0, 0, 0x0B, 0x5D]),
                          ("autonomous_system_organization", string("Example Org"))])
        var tree: [UInt8] = []
        for depth in 0..<8 {
            let next = depth == 7 ? 8 + 16 : depth + 1
            let bit = depth == 7 ? 1 : 0
            let left = bit == 0 ? next : 8, right = bit == 1 ? next : 8
            tree += [UInt8(left >> 16), UInt8(left >> 8 & 0xFF), UInt8(left & 0xFF), UInt8(right >> 16), UInt8(right >> 8 & 0xFF), UInt8(right & 0xFF)]
        }
        let metadata = map([("node_count", [UInt8(6 << 5 | 4), 0, 0, 0, 8]), ("record_size", [UInt8(5 << 5 | 2), 0, 24]), ("ip_version", [UInt8(5 << 5 | 2), 0, 4]),
                            ("database_type", string("Test-DB"))])
        let source = folder.appendingPathComponent("test.mmdb")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(tree + Array(repeating: 0, count: 16) + record + MMDBReader.marker + metadata).write(to: source)
        model.importCustomGeoDatabase(from: source)
        #expect(model.customGeoDatabases.map(\.databaseType) == ["Test-DB"])
        #expect(FileManager.default.fileExists(atPath: model.customGeoDirectory.appendingPathComponent("test.mmdb").path))
        #expect(model.countryCode(for: "1.9.9.9") == "JP")
        #expect(model.organization(for: "1.9.9.9")?.number == 2_909)
        model.removeCustomGeoDatabase("test.mmdb")
        #expect(model.customGeoDatabases.isEmpty)
    }

    @Test func ipfixExportReachesTheCollector() async throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            model.settings.flowCollectorEnabled = false
            model.applyFlowCollectorSetting()
            model.settings.ipfixExportEnabled = false
            model.applyIPFIXExportSetting()
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let port = Int.random(in: 50_001...60_000)
        model.settings.flowCollectorPort = port
        model.settings.flowCollectorEnabled = true
        model.applyFlowCollectorSetting()
        var record = sampleRecord("Exported", signing: "test.exported")
        record.bytesOut = 1_234
        model.connections.upsert(record)
        #expect(model.pendingIPFIXRecords().first?.application == "Exported")
        #expect(model.pendingIPFIXRecords().isEmpty) // değişmeyen kayıt yeniden gönderilmez
        model.ipfixExported.removeAll()
        model.settings.ipfixExportHost = "127.0.0.1"
        model.settings.ipfixExportPort = port
        model.settings.ipfixExportEnabled = true
        model.applyIPFIXExportSetting()
        for _ in 0..<40 where model.flowAggregates.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
            if model.flowAggregates.isEmpty { model.ipfixExported.removeAll(); model.ipfixExportCount = 0; model.exportIPFIX() }
        }
        let flow = model.flowAggregates.values.first?.flow
        #expect(flow?.destination == "203.0.113.7" && flow?.destinationPort == 443 && (flow?.bytes ?? 0) >= 1_234)
    }

    @Test func blocklistEntriesStayOutOfRuleScopes() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let list = Blocklist(name: "Ads", url: URL(string: "https://example.com/ads")!)
        model.blocklists.append(list)
        let result = BlocklistParser.Result(format: .domains, domains: ["ads.example", "track.example"], rules: [], skippedLines: 0)
        model.rules += BlocklistParser.rules(for: result, blocklist: list, approved: false)
        model.selectedSection = .allRules
        #expect(!model.visibleRules.contains { $0.origin == .blocklist })
        model.selectedSection = .unapproved
        #expect(model.visibleRules.isEmpty && model.unapprovedCount == 0)
        model.selectedSection = .adBlocker
        #expect(model.visibleRules.count == 2)
        #expect(model.activeBlocklistEntryCount == 2 && model.ownRules.allSatisfy { $0.origin != .blocklist })
        model.setAllBlocklistsEnabled(false)
        #expect(model.activeBlocklistEntryCount == 0 && model.blocklists.allSatisfy { !$0.isEnabled })
        #expect(SidebarSection(id: SidebarSection.adBlocker.id) == .adBlocker)
    }

    @Test func setupCanRunAgainAndRemoveAdBlocking() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let list = try #require(AppModel.setupAdBlocklist)
        var added = list
        added.id = UUID()
        model.blocklists.append(added)
        model.settings.setupCompleted = true
        model.restartSetup()
        #expect(model.showSetupWizard && model.setupAdBlockingActive)
        model.completeSetup(mode: .alert, blockAds: false)
        #expect(!model.showSetupWizard && !model.blocklists.contains { $0.url == list.url })
        #expect(model.settings.operationMode == .alert)
    }

    @Test func widgetLayoutPlaceholderLocationAndProcessKinds() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.controlCenterWidgets = [.openConnections, .denied24h, .blocked24h, .suggestions]
        #expect(model.widgetRows.map(\.count) == [3, 1])
        model.toggleWidgetWidth(.denied24h)
        #expect(model.isWide(.denied24h) && model.widgetRows == [[.openConnections, .denied24h], [.blocked24h, .suggestions]])
        model.moveWidget(.suggestions, before: .openConnections)
        #expect(model.controlCenterWidgets.first == .suggestions)
        model.moveWidget(.trafficRatio, before: .blocked24h)
        #expect(model.controlCenterWidgets.contains(.trafficRatio))

        // Konumu bilinmeyen herkese açık adres yer tutucuya, özel adres hiçbir yere düşmez.
        if model.countryCode(for: "1.2.3.4") == nil {
            #expect(model.mapLocation(for: "1.2.3.4")?.key == MapLocation.unknownKey)
            #expect(model.mapTitle(model.mapLocation(for: "1.2.3.4")!) == model.t(.mapUnknownLocation))
        }
        #expect(model.mapLocation(for: "192.0.2.1") == nil)

        let vpn = ProcessIdentity(path: "/Applications/VPN.app/Contents/Library/SystemExtensions/x.systemextension/Contents/MacOS/x", displayName: "VPN")
        let sim = ProcessIdentity(path: "/Users/u/Library/Developer/CoreSimulator/Devices/A/data/App.app/App", displayName: "App")
        #expect(vpn.isNetworkExtension && !vpn.isSimulator && sim.isSimulator)
        var record = sampleRecord("Plain")
        record.process = vpn
        model.connections.upsert(record)
        model.settings.monitorShowNetworkExtensions = false
        #expect(!model.visibleConnections.contains { $0.process.isNetworkExtension })
        model.settings.monitorShowNetworkExtensions = true
        #expect(model.visibleConnections.contains { $0.process.isNetworkExtension })
    }

    @Test func appleServiceExplanationIsShownAsPolicy() async throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let trustd = ProcessIdentity(path: "/usr/libexec/trustd", signingIdentifier: "com.apple.trustd", displayName: "trustd", isAppleSystem: true)
        // İmza ana iş parçacığının dışında denetlenir; açıklama sonuç gelince verilir.
        _ = model.accessPolicy(for: trustd)
        await SignatureLookups.shared.settle()
        let policy = try #require(model.accessPolicy(for: trustd))
        #expect(policy.applicationDescription == model.t(.appleServiceTrust) && policy.developerName == model.t(.iapBuiltinSource))
        // Olaysız bir eylem (VoiceOver kapalı) benzetilmiş sayılır; koruma kapatılınca kabul edilir.
        if NSApp != nil, NSApp.currentEvent == nil, !NSWorkspace.shared.isVoiceOverEnabled {
            #expect(!model.acceptsAlertInput())
        }
        model.settings.securityBlockSimulatedInput = false
        #expect(model.acceptsAlertInput())
    }

    @Test func uninstallKeepsOrDeletesData() async throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.saveNow()
        #expect(FileManager.default.fileExists(atPath: model.store.fileURL.path))
        let kept = await model.uninstall(deleteData: false, moveToTrash: true)
        #expect(kept.allSatisfy(\.done) && FileManager.default.fileExists(atPath: model.store.fileURL.path))
        let deleted = await model.uninstall(deleteData: true, moveToTrash: true)
        #expect(deleted.contains { $0.text == model.t(.uninstallUserData) && $0.done })
        #expect(!FileManager.default.fileExists(atPath: model.dataDirectory.path) && model.uninstallDeletedData)
    }

    @Test func alertNoteIsStoredWithTheRule() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let record = sampleRecord("Noted", signing: "test.noted")
        let flow = Insights.flow(for: record)
        model.pendingFlows = [flow]
        model.decide(flow, action: .allow, template: RuleTemplate(remoteScope: .host, portScope: .any), once: false, note: "  needed for sync ")
        #expect(model.rules.last?.notes == "needed for sync")
    }

    @Test func ruleExtrasDisabledFilterMonitorAndModified() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = sampleRecord("Ruled", signing: "test.ruled").process
        var off = Rule(process: app, action: .deny, remote: .domain("ads.example"))
        off.isEnabled = false
        model.rules.append(off)
        model.selectedSection = .allRules
        #expect(model.visibleRules.contains { $0.id == off.id })
        model.settings.rulesShowDisabled = false
        #expect(!model.visibleRules.contains { $0.id == off.id })
        model.updateNotes("why", for: off.id)
        #expect(model.rules.first { $0.id == off.id }?.modifiedAt != nil)
        model.showRuleInMonitor(off)
        #expect(model.monitorSearchText == "host:ads.example")
        // Yalnızca retteki bildirim: izin verilen eşleşmede tetiklenmez (hız sınırı anahtarı yazılmaz).
        var notifying = Rule(process: app, action: .allow, notifiesOnMatch: true)
        notifying.notifyOn = .deny
        model.rules.append(notifying)
        model.ruleMatched(notifying.id, record: sampleRecord("Ruled", signing: "test.ruled"), allowed: true, observed: true)
        #expect(model.ruleNotifiedAt.isEmpty)
        let decoded = try RuleDocument.decoder().decode(Rule.self, from: RuleDocument.encoder().encode(notifying))
        #expect(decoded.notifyOn == .deny)
    }

    @Test func monitorRemoveProtocolScopeAndAllowedFilter() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let tcp = sampleRecord("TCPApp", signing: "test.tcp")
        var denied = sampleRecord("Denied", signing: "test.denied")
        denied.outcome = .denied
        model.connections.upsert(tcp)
        model.connections.upsert(denied)
        model.monitorSearchText = "proto:tcp"
        #expect(model.visibleConnections.count == 2)
        model.monitorSearchText = "proto:udp"
        #expect(model.visibleConnections.isEmpty)
        model.monitorSearchText = ""
        model.toggleMonitorFilter(.allowed)
        #expect(model.visibleConnections.map(\.process.displayName) == ["TCPApp"])
        model.connections.remove(id: tcp.id)
        #expect(!model.connections.records.contains { $0.id == tcp.id })
    }

    @Test func catalogIsWellFormed() {
        let urls = AppModel.catalog.map(\.blocklist.url)
        #expect(Set(urls).count == urls.count && urls.allSatisfy { Blocklist.isAcceptableSource($0) })
        #expect(AppModel.setupAdBlocklist?.url.host == "pgl.yoyo.org")
        #expect(!urls.contains { $0.host == "urlhaus.abuse.ch" })
    }

    @Test func importAsksForAStrategyThenReports() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = sampleRecord("Imported", signing: "test.imported").process
        let file = folder.appendingPathComponent("in.paravanrules")
        try RuleDocument(rules: [Rule(process: app, action: .allow, remote: .domain("example.com"))]).encoded().write(to: file)
        model.importDocument(at: file)
        #expect(model.pendingImport?.rules.count == 1)
        model.applyImport(.replace)
        #expect(model.pendingImport == nil && model.rules.contains { $0.remote == .domain("example.com") })
        #expect(model.backupStore.backups().contains { $0.lastPathComponent.hasPrefix("before-import") })
    }

    @Test func bulkEditChangesOnlyChosenFields() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = sampleRecord("Bulk", signing: "test.bulk").process
        let first = Rule(process: app, action: .allow, remote: .domain("a.example"), notes: "keep")
        let second = Rule(process: app, action: .allow, remote: .domain("b.example"), lifetime: .oneHour)
        model.rules += [first, second]
        var change = BulkRuleChange()
        change.action = .deny
        change.priority = true
        change.appendNote = "audit"
        model.applyBulkChange(change, to: [first.id, second.id])
        let edited = model.rules.filter { [first.id, second.id].contains($0.id) }
        #expect(edited.allSatisfy { $0.action == .deny && $0.isPriority && $0.modifiedAt != nil })
        #expect(edited.first { $0.id == first.id }?.notes == "keep\naudit")
        #expect(edited.first { $0.id == second.id }?.lifetime == .oneHour)
        let factory = model.rules.first { $0.isLocked }!
        model.applyBulkChange(change, to: [factory.id])
        #expect(model.rules.first { $0.id == factory.id }?.action == factory.action)
    }

    @Test func rowRuleStateReflectsRules() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let record = sampleRecord("RowApp", signing: "test.rowapp")
        #expect(model.rowRuleState(record) == .noRule)
        let deny = Rule(process: record.process, action: .deny, remote: .domain("example.com"))
        model.rules.append(deny)
        // Açık ve izin verilmiş bağlantıyı yeni ret kuralı tersine çevirir: çakışma; kapanmış kayıtta yalnızca ret.
        #expect(model.rowRuleState(record) == .conflict(deny.id))
        var closed = record
        closed.endedAt = Date()
        #expect(model.rowRuleState(closed) == .denied(deny.id))
        var pending = record
        pending.outcome = .pending
        #expect(model.rowRuleState(pending) == .pending)
    }

    @Test func localRuleGroupsMoveToggleAndDelete() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let first = Rule(process: .anyProcess, action: .deny, remote: .domain("a.example"))
        let second = Rule(process: .anyProcess, action: .deny, remote: .domain("b.example"))
        model.rules += [first, second]
        model.addFolder(named: "  Work  ", with: [first.id])
        let group = try #require(model.folders.first)
        #expect(group.name == "Work" && model.selectedSection == .folder(group.id))
        #expect(model.visibleRules.map(\.id) == [first.id])
        model.setFolder(group.id, for: [second.id])
        #expect(model.folderRuleIDs(group.id) == [first.id, second.id])
        // Birlikte kapatma ve açma; karışık durum nil.
        model.setFolderEnabled(false, group.id)
        #expect(model.folderEnabledState(group.id) == false)
        model.setEnabled(true, for: [first.id])
        #expect(model.folderEnabledState(group.id) == nil)
        // Belge gidiş-dönüşü grupları ve üyelikleri korur.
        let decoded = try RuleDocument.decode(model.document.encoded())
        #expect(decoded.folders == model.folders && decoded.rules.filter { $0.folderID == group.id }.count == 2)
        // Kuralları koruyarak silme: grupsuz kalırlar; silerek silme: kurallar gider.
        model.removeFolder(group.id, deleteRules: false)
        #expect(model.folders.isEmpty && model.rules.contains { $0.id == first.id && $0.folderID == nil })
        #expect(model.selectedSection == .allRules)
        model.addFolder(named: "Games", with: [first.id, second.id])
        let games = try #require(model.folders.first)
        model.removeFolder(games.id, deleteRules: true)
        #expect(!model.rules.contains { $0.id == first.id || $0.id == second.id })
    }

    @Test func unknownNetworksCanActivateAProfileAndMetersScale() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.addProfile(named: "Cafe")
        let cafe = try #require(model.profiles.first)
        model.setProfileSwitchingEnabled(true)
        model.setUnknownNetworkPolicy(.activateProfile, profileID: cafe.id)
        model.networkChanged(id: "net-1", name: "Guest")
        #expect(model.activeProfileID == cafe.id && model.pendingNetworkDecision == nil)
        // Profil silinince politika "sor"a döner.
        model.removeProfile(cafe.id)
        #expect(model.profileSwitching.unknownNetworkPolicy == .ask && model.profileSwitching.unknownNetworkProfileID == nil)
        // Yeni ağ uyarısından profil oluşturma: ağa atanır.
        model.createProfile(named: "Home", forNetwork: "net-2", networkName: "Home Wi-Fi")
        let home = try #require(model.profiles.first { $0.name == "Home" })
        #expect(model.profileSwitching.assignments.contains { $0.id == "net-2" && $0.profileID == home.id })
        #expect(AppModel.meterFraction(500) == 0 && AppModel.meterFraction(100_000_000) == 1)
        #expect(AppModel.meterFraction(1_000_000) > 0.5 && AppModel.meterFraction(1_000_000) < 0.7)
        #expect(LoadedLibraries.isCandidate("/Applications/X.app/Contents/Frameworks/Y.framework/Y", executable: "/Applications/X.app/Contents/MacOS/X"))
        #expect(!LoadedLibraries.isCandidate("/usr/lib/libSystem.B.dylib", executable: "/x"))
        #expect(!LoadedLibraries.mappedPaths(pid: getpid()).isEmpty)
    }

    @Test func ruleFiltersMaintenanceScopesAndFolderCopies() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let missing = Rule(process: ProcessIdentity(path: "/nonexistent/Gone.app/Contents/MacOS/Gone", displayName: "Gone"), action: .allow, identityLevel: .path)
        let ask = Rule(process: .anyProcess, action: .ask, remote: .bonjour)
        model.rules += [missing, ask]
        #expect(model.isMissingExecutable(missing) && !model.isMissingExecutable(ask))
        #expect(RuleFilter.ask.matches(ask) && RuleFilter.localDestination.matches(ask) && !RuleFilter.nameDestination.matches(ask))
        model.selectedSection = .noIdentityCheck
        #expect(model.visibleRules.map(\.id) == [missing.id])
        model.selectedSection = .identityMismatch
        #expect(model.visibleRules.map(\.id) == [missing.id])
        model.addFolder(named: "G")
        let group = try #require(model.folders.first)
        model.copyRules([missing.id], toFolder: group.id)
        #expect(model.rules.filter { $0.folderID == group.id }.count == 1 && model.rules.contains { $0.id == missing.id && $0.folderID == nil })
        model.setFolderNotes(group.id, "Work apps")
        #expect(model.folders.first?.notes == "Work apps")
    }

    @Test func networksFilterAndProfileEditor() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let wifi = NetworkAssignment(id: "wifi:Home", displayName: "Home", profileID: nil)
        let wired = NetworkAssignment(id: "router:aa", displayName: "Office LAN", profileID: nil, keepsCurrentProfile: true)
        model.profileSwitching.assignments = [wifi, wired]
        #expect(NetworkFilter.apply([wifi, wired], search: "", kind: .wifi, action: .all).map(\.id) == ["wifi:Home"])
        #expect(NetworkFilter.apply([wifi, wired], search: "office", kind: .all, action: .all).map(\.id) == ["router:aa"])
        #expect(NetworkFilter.apply([wifi, wired], search: "", kind: .all, action: .keep).map(\.id) == ["router:aa"])
        let profile = Profile(name: " Home ", systemImage: "house", operationMode: .silentAllow)
        model.saveProfile(profile, networks: ["wifi:Home"])
        #expect(model.profiles.first?.name == "Home" && model.profiles.first?.systemImage == "house")
        #expect(model.profileSwitching.assignments.first { $0.id == "wifi:Home" }?.profileID == profile.id)
        // Ağ seçimden çıkarılınca profilsiz kalır.
        model.saveProfile(model.profiles[0], networks: [])
        #expect(model.profileSwitching.assignments.first { $0.id == "wifi:Home" }?.profileID == nil)
        // Konum: Konum Servisleri açık ve konum biliniyorsa ağa yazılır; yeniden atamada korunur; eski belgede yok.
        model.settings.monitorAutoLocation = true
        model.locatedCoordinate = Countries.Coordinate(latitude: 39.9, longitude: 32.8)
        model.networkChanged(id: "wifi:Home", name: "Home")
        #expect(model.profileSwitching.assignments.first { $0.id == "wifi:Home" }?.latitude == 39.9)
        model.locatedCoordinate = nil
        model.assignNetwork("wifi:Home", name: "Home", to: nil)
        #expect(model.profileSwitching.assignments.first { $0.id == "wifi:Home" }?.longitude == 32.8)
        let legacy = try JSONDecoder().decode(NetworkAssignment.self, from: Data(#"{"id":"x","displayName":"X","lastSeen":0}"#.utf8))
        #expect(legacy.latitude == nil)
        model.settings.absoluteDatesHeld = true
        #expect(model.settings.relative(Date()) == model.settings.date(Date()))
        model.settings.absoluteDatesHeld = false
        // Kilitliyken profil geçişine izin verilebilir.
        model.settings.lockAllowsProfileSwitching = true
        model.lockEditing()
        model.activateProfile(profile.id)
        #expect(model.activeProfileID == profile.id)
        #expect(ManagedConfiguration(forcedKeys: [ManagedConfiguration.skipSetup], ruleGroupURLs: [], skipsSetup: true).skipsSetup)
    }

    @Test func treeShapesBranchStatesSortingAndDomainHiding() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        var mail = sampleRecord("Mail", signing: "test.mail")
        mail.bytesIn = 900
        var denied = sampleRecord("Chat", signing: "test.chat")
        denied.outcome = .denied
        model.connections.upsert(mail)
        model.connections.upsert(denied)
        let tree = model.connectionNodes(.appDomainHost)
        #expect(tree.count == 2 && tree[0].title == "Mail")
        #expect(tree[0].children.first?.title == "example.com" && tree[0].children.first?.children.first?.title == "api.example.com")
        #expect(model.allNodeIDs(tree).count == 6)
        #expect(model.connectionNodes(.countryAppDomain).first?.children.count == 2)
        #expect(BranchRuleState.combine([.allowed(UUID()), .denied(UUID())]) == .mixed)
        #expect(BranchRuleState.combine([.allowed(UUID()), .noRule]) == .partial)
        #expect(BranchRuleState.combine([.noRule]) == .none)
        // Ret süzgecinde ret sayısına göre geçici sıralama; süzgeç kalkınca seçilen sıralama döner.
        model.settings.monitorSorting = .name
        model.monitorFilters = [.denied]
        #expect(model.effectiveMonitorSorting == .denied)
        model.monitorFilters = []
        #expect(model.effectiveMonitorSorting == .name)
        // Alan adı gizleme: bağlantılar listeden çıkar, sayısı "gizlenenler" satırında.
        model.hideDomainInMonitor("example.com")
        #expect(model.monitoredRecords.isEmpty && model.hiddenConnectionCount == 2)
        model.unhideInMonitor("d:example.com")
        #expect(model.hiddenConnectionCount == 0)
        model.monitorSummaryWindow = 300
        #expect(model.geoSummary.processCount == 2)
    }

    @Test func hourlyHistoryLogDaysMapFilterAndManualLocation() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let now = Date()
        model.recordTraffic(TrafficSample(date: now, bytesIn: 100, bytesOut: 50))
        model.recordTraffic(TrafficSample(date: now.addingTimeInterval(1), bytesIn: 10, bytesOut: 5))
        #expect(model.trafficHours.samples.count == 1 && model.trafficHours.samples.first?.bytesIn == 110)
        // Saatlik geçmiş geçmiş günü sınırından bağımsız olarak saklanır; eski dosyalar dakikalıktan türetilir.
        let old = HistorySnapshot(records: [], samples: [], minuteSamples: [], hourSamples: [TrafficSample(date: now.addingTimeInterval(-200 * 86_400), bytesIn: 1, bytesOut: 1)])
        #expect(old.bounded(days: 3, limit: 10).hourSamples.count == 1)
        #expect(AppModel.hourly([TrafficSample(date: now, bytesIn: 1, bytesOut: 0), TrafficSample(date: now.addingTimeInterval(60), bytesIn: 2, bytesOut: 0)]).count <= 2)
        // Günlük günlere bölünür; en yeni altta seçeneği sırayı çevirir.
        let today = sampleRecord("A", started: now)
        let yesterday = sampleRecord("B", started: now.addingTimeInterval(-86_400))
        let days = ConnectionLogDays.group([yesterday, today], newestAtBottom: false)
        #expect(days.count == 2 && days[0].records.first?.id == today.id)
        #expect(ConnectionLogDays.group([today, yesterday], newestAtBottom: true).first?.records.first?.id == yesterday.id)
        // Elle konum haritanın merkezi olur.
        model.settings.mapManualLocation = [41.0, 29.0]
        #expect(model.homeCoordinate.latitude == 41.0 && model.homeCoordinate.longitude == 29.0)
        model.mapFilterKeys = ["nowhere"]
        model.connections.upsert(today)
        #expect(model.visibleConnections.isEmpty && model.visibleConnections(applyingMapFilter: false).count == 1)
        model.resetMonitorFilters()
        #expect(model.mapFilterKeys.isEmpty)
    }

    @Test func ownBinariesAreExemptFromIdentityChecks() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.operationMode = .silentAllow
        // Paravan'ın kendi programı: çalışan uygulamanın (burada test çalıştırıcısının) paketinin içinde.
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().appendingPathComponent("Contents/MacOS/Paravan").path
        let first = ProcessIdentity(path: path, bundleIdentifier: ParavanIPC.appBundleIdentifier, signingIdentifier: ParavanIPC.appBundleIdentifier, displayName: "Paravan")
        var second = first
        second.codeHash = "abcd"
        second.teamIdentifier = "OTHER"
        model.observeSignature(of: first)
        model.observeSignature(of: second)
        #expect(!model.rules.contains { $0.origin == .identityCheck })
        // Başka bir program için aynı akış ret kuralı üretir (sessiz kipte önlem olarak).
        let other = ProcessIdentity(path: "/Applications/Other.app/Contents/MacOS/Other", bundleIdentifier: "com.example.other", signingIdentifier: "com.example.other", teamIdentifier: "T1", displayName: "Other")
        var otherChanged = other
        otherChanged.teamIdentifier = "T2"
        model.observeSignature(of: other)
        model.observeSignature(of: otherChanged)
        #expect(model.rules.contains { $0.origin == .identityCheck })
        // Yolda "Paravan.app" geçmesi yetmez (D-10).
        #expect(!AppModel.isOwnProcess(ProcessIdentity(path: "/x/Paravan.app/Contents/MacOS/paravan-cli")))
    }

    @Test func controlCenterTemporaryRulesAndDeniedGroups() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        var busy = sampleRecord("Busy", signing: "test.busy")
        busy.bytesIn = 9_000
        var quiet = sampleRecord("Quiet", signing: "test.quiet")
        quiet.bytesIn = 10
        var denied1 = sampleRecord("Blocked", signing: "test.blocked")
        denied1.outcome = .denied
        var denied2 = sampleRecord("Blocked", signing: "test.blocked")
        denied2.outcome = .denied
        for record in [busy, quiet, denied1, denied2] { model.connections.upsert(record) }
        #expect(model.topProcesses().first?.process.displayName == "Busy")
        let groups = model.recentlyDeniedGroups()
        #expect(groups.count == 1 && groups[0].records.count == 1)
        model.denyForFiveMinutes(busy.process)
        let deny = try #require(model.temporaryRule(for: busy.process, action: .deny))
        #expect(deny.isPriority && deny.lifetime == .fiveMinutes && (deny.expiresAt ?? .distantPast) > Date().addingTimeInterval(290))
        model.allowForFiveMinutes(denied1)
        #expect(model.temporaryRule(for: denied1.process, action: .allow, remote: .host("api.example.com")) != nil)
        model.cancelTimer(deny.id)
        #expect(model.temporaryRule(for: busy.process, action: .deny) == nil)
        let panel = NSHostingView(rootView: StatusMenuView().environment(model).environment(model.settings))
        #expect(panel.fittingSize.width <= 360)
    }

    @Test func chartRangeFiltersTheListAndLogRenders() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let now = Date()
        var old = sampleRecord("Old", signing: "test.old", started: now.addingTimeInterval(-300))
        old.endedAt = now.addingTimeInterval(-240)
        let fresh = sampleRecord("Fresh", signing: "test.fresh", started: now.addingTimeInterval(-10))
        model.connections.upsert(old)
        model.connections.upsert(fresh)
        model.monitorChartRange = now.addingTimeInterval(-60)...now
        #expect(model.visibleConnections.map(\.id) == [fresh.id])
        model.resetMonitorFilters()
        #expect(model.visibleConnections.count == 2)
        model.recordTraffic(TrafficSample(date: now, bytesIn: 5, bytesOut: 5))
        #expect(model.trafficMinutes.samples.count == 1)
        let log = NSHostingView(rootView: ConnectionLogView().environment(model).environment(model.settings).frame(width: 700, height: 300))
        #expect(log.fittingSize.width.isFinite)
        let chart = NSHostingView(rootView: ChartMonitorView().environment(model).environment(model.settings).frame(width: 700, height: 300))
        #expect(chart.fittingSize.width.isFinite)
    }

    @Test func focusModeAndPrecedenceOrder() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let safari = sampleRecord("Safari", signing: "test.safari").process
        let mail = sampleRecord("Mail", signing: "test.mail").process
        let broad = Rule(process: .anyProcess, action: .deny, remote: .domain("example.com"))
        let specific = Rule(process: safari, action: .allow, remote: .host("www.example.com"))
        let other = Rule(process: mail, action: .allow)
        model.rules += [broad, specific, other]
        model.focus(on: safari)
        #expect(model.visibleRules.map(\.id).prefix(2) == [specific.id, broad.id])
        #expect(!model.visibleRules.contains { $0.id == other.id })
        model.focusIncludesAnyProcess = false
        #expect(model.visibleRules.map(\.id) == [specific.id])
        model.focusProcess = nil
        model.rulesSortByPrecedence = true
        #expect(model.showsRulesInPrecedenceOrder)
        let view = NSHostingView(rootView: RulesListView().environment(model).environment(model.settings).frame(width: 800, height: 400))
        #expect(view.fittingSize.width.isFinite)
    }

    @Test func setupWizardAppliesModeAndBlocklist() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(!model.settings.setupCompleted)
        let wizard = NSHostingView(rootView: SetupWizardView().environment(model).environment(model.settings))
        #expect(wizard.fittingSize.width <= 540)
        // Engelleme seçeneği listeyi hemen indirir; test ağa çıkmasın diye kapalı denenir.
        #expect(AppModel.setupAdBlocklist?.url.host == "pgl.yoyo.org")
        model.completeSetup(mode: .silentAllow, blockAds: false)
        #expect(model.settings.setupCompleted && model.settings.operationMode == .silentAllow)
        #expect(model.blocklists.isEmpty)
        model.alert = nil
    }

    @Test func unusedRulesAndExpiredTemporaryRules() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let process = sampleRecord("App").process
        let stale = Rule(process: process, action: .allow, remote: .domain("old.example"), createdAt: Date().addingTimeInterval(-200 * 24 * 3600))
        var used = Rule(process: process, action: .allow, remote: .domain("new.example"), createdAt: Date().addingTimeInterval(-200 * 24 * 3600))
        used.lastUsedAt = Date()
        let temporary = Rule(process: process, action: .deny, remote: .domain("t.example"), lifetime: .oneMinute, createdAt: Date().addingTimeInterval(-120))
        model.rules += [stale, used, temporary]
        model.selectedSection = .unused
        #expect(model.visibleRules.map(\.id) == [stale.id])
        model.pruneExpiredRules()
        #expect(!model.rules.contains { $0.id == temporary.id })
        let expired = try #require(model.expiredRules.first)
        #expect(expired.remote == .domain("t.example"))
        model.restoreExpiredRule(expired.id)
        #expect(model.rules.contains { $0.remote == .domain("t.example") && $0.lifetime == .forever })
        #expect(model.expiredRules.isEmpty)
        // Belgeye yazılıp okunur.
        let document = try RuleDocument.decode(model.document.encoded())
        #expect(document.expiredRules.isEmpty)
    }

    @Test func profileModeAndNetworks() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let profile = Profile(name: "Sunum", operationMode: .silentAllow)
        model.profiles = [profile]
        model.settings.operationMode = .alert
        model.activateProfile(profile.id)
        #expect(model.settings.operationMode == .silentAllow)
        model.profileSwitching.assignments = [NetworkAssignment(id: "wifi:Home", displayName: "Home", profileID: nil)]
        model.renameNetwork("wifi:Home", to: "Ev")
        #expect(model.profileSwitching.assignments.first?.displayName == "Ev")
        // Eski belgelerdeki profiller kipsiz okunur.
        let legacy = try JSONDecoder().decode(Profile.self, from: Data(#"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Eski","systemImage":"house","createdAt":0}"#.utf8))
        #expect(legacy.operationMode == nil)
        let view = NSHostingView(rootView: NetworksView().environment(model).environment(model.settings).frame(width: 700, height: 300))
        #expect(view.fittingSize.width.isFinite)
    }

    @Test func newViewsRender() throws {
        let (model, defaults, folder) = try makeFeatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let settings = model.settings
        model.listeningSockets = [ListeningSocket(process: sampleRecord("Server").process, pids: [7, 8], ipProtocol: .tcp, localAddress: "*", port: 22)]
        model.listeningUpdatedAt = Date()
        let listening = NSHostingView(rootView: ListeningSocketsView().environment(model).environment(settings).frame(width: 800, height: 400))
        #expect(listening.fittingSize.width.isFinite)
        model.stopListeningRefresh()
        settings.alertMinimized = true
        let flow = FlowDescriptor(process: sampleRecord("Test").process, pid: 1, direction: .incoming, ipProtocol: .tcp, remoteAddress: "203.0.113.5", remotePort: 51_000, localPort: 22)
        let alert = NSHostingView(rootView: ConnectionAlertView(flow: flow).environment(model).environment(settings))
        #expect(alert.fittingSize.width <= 560 && alert.fittingSize.height > 0)
        let queue = NSHostingView(rootView: AlertQueueView(current: flow.id).environment(model).environment(settings))
        #expect(queue.fittingSize.width <= 580)
        let change = SignatureTracker.Change(
            path: "/Applications/Test.app/Contents/MacOS/Test", displayName: "Test",
            previous: SignatureTracker.Seen(signingIdentifier: "test.app", teamIdentifier: "TEAM1", isAppleSystem: false, firstSeen: Date(), lastSeen: Date()),
            current: sampleRecord("Test", team: "TEAM2").process, date: Date()
        )
        let signatureAlert = NSHostingView(rootView: SignatureChangeAlertView(change: change).environment(model).environment(settings))
        #expect(signatureAlert.fittingSize.width <= 560 && signatureAlert.fittingSize.height > 0)
    }
}
