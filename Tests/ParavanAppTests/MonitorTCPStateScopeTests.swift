// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// İzleyici araması: `state:`, `pid:` ve `local:` kapsamları kaydın TCP durumu, süreç kimliği ve yerel ucuyla eşleşir.
@MainActor
@Suite struct MonitorTCPStateScopeTests {
    private func makeModel() throws -> (AppModel, TestDefaults, URL) {
        let defaults = try TestDefaults("ParavanTCPStateScope")
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanTCPStateScope-\(UUID().uuidString)")
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem(), historyKeys: InMemoryHistoryKeyProvider())
        return (model, defaults, folder)
    }

    private func record(_ name: String, pid: Int32, localAddress: String?, localPort: UInt16?, state: String?) -> ConnectionRecord {
        let process = ProcessIdentity(path: "/Applications/\(name).app/Contents/MacOS/\(name)", bundleIdentifier: "test.\(name.lowercased())", displayName: name)
        var record = ConnectionRecord(
            flow: FlowDescriptor(process: process, pid: pid, direction: .outgoing, ipProtocol: .tcp, remoteAddress: "203.0.113.7", remotePort: 443, localPort: localPort),
            outcome: .allowed
        )
        record.decidedByRule = true
        record.tcpState = state
        record.localAddress = localAddress
        return record
    }

    @Test func monitorSearchUsesStatePIDAndLocalScopes() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.connections.upsert(record("Alpha", pid: 123, localAddress: "192.168.1.5", localPort: 52345, state: "ESTABLISHED"))
        model.connections.upsert(record("Beta", pid: 12, localAddress: "fe80::1", localPort: 6000, state: "CLOSE_WAIT"))
        model.connections.upsert(record("Gamma", pid: 77, localAddress: nil, localPort: nil, state: nil))
        func visible(_ text: String) -> Set<String> {
            model.monitorSearchText = text
            return Set(model.visibleConnections.map(\.process.displayName))
        }
        #expect(visible("state:established") == ["Alpha"])
        #expect(visible("state:CLOSE_WAIT") == ["Beta"])
        #expect(visible("pid:12") == ["Beta"])
        #expect(visible("pid:123") == ["Alpha"])
        #expect(visible("pid:1").isEmpty)
        #expect(visible("local:192.168.1.5") == ["Alpha"])
        #expect(visible("local:52345") == ["Alpha"])
        #expect(visible("local:fe80::1") == ["Beta"])
        #expect(visible("local:6000") == ["Beta"])
        #expect(visible("") == ["Alpha", "Beta", "Gamma"])
        // Kapsamsız terim yerel uç, durum ve süreç kimliğinde aranmaz.
        // (Yerel kapı zaten `port` alanındadır; kapsamsız "52345" onunla eşleşir, `local` yüzünden değil.)
        #expect(visible("192.168").isEmpty)
        #expect(visible("192.168.1.5").isEmpty)
        #expect(visible("fe80::1").isEmpty)
        #expect(visible("establ").isEmpty)
        #expect(visible("close_wait").isEmpty)
        #expect(visible("123").isEmpty)
        #expect(visible("local:192.168.1.5") == ["Alpha"])
        #expect(visible("state:establ") == ["Alpha"])
    }

    @Test func monitorScopeMenuOffersTheNewScopes() {
        for scope in ["state", "pid", "local"] {
            #expect(SearchScopeMenu.monitorScopes.contains(scope))
            #expect(SearchQuery.scopes.contains(scope))
        }
        #expect(SearchScopeMenu.titleKey("state") == .inspectorTCPState)
        #expect(SearchScopeMenu.titleKey("pid") == .inspectorPID)
        #expect(SearchScopeMenu.titleKey("local") == .searchScopeLocal)
        // Her kapsamın kendi başlığı vardır (varsayılan başlık yalnızca `iface` için).
        let titles = SearchScopeMenu.monitorScopes.map(SearchScopeMenu.titleKey)
        #expect(Set(titles).count == titles.count)
        // Kural listesi bu alanları almaz.
        #expect(!SearchScopeMenu.ruleScopes.contains("state") && !SearchScopeMenu.ruleScopes.contains("pid") && !SearchScopeMenu.ruleScopes.contains("local"))
    }
}
