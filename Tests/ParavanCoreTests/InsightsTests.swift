// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct InsightsTests {
    @Test func shadowOutcomeFollowsRulesAndMode() {
        let record = ConnectionRecord(flow: flow(identity("Chrome"), host: "ads.net", address: "1.2.3.4"), outcome: .allowed)
        let deny = Rule(process: .anyProcess, action: .deny, remote: .domain("ads.net"))
        let engine = RuleEngine()
        #expect(Insights.shadowOutcome(for: record, rules: [deny], engine: engine, mode: .alert, activeProfile: nil) == .denied)
        #expect(Insights.shadowOutcome(for: record, rules: [], engine: engine, mode: .alert, activeProfile: nil) == .pending)
        #expect(Insights.shadowOutcome(for: record, rules: [], engine: engine, mode: .silentDeny, activeProfile: nil) == .denied)
        #expect(Insights.shadowOutcome(for: record, rules: [], engine: engine, mode: .silentAllow, activeProfile: nil) == .allowed)
        var shadowed = record
        shadowed.shadowOutcome = .denied
        let summary = TrafficSummary(records: [shadowed, record])
        #expect(summary.shadowDeniedCount == 1 && summary.deniedCount == 0)
    }

    @Test func suggestionsListUncoveredProcesses() {
        let chrome = identity("Chrome", signing: "com.google.Chrome")
        let mail = identity("Mail", signing: "com.apple.mail", apple: true)
        let records = [
            ConnectionRecord(flow: flow(chrome, host: "a.example.com", address: "1.1.1.1"), outcome: .allowed),
            ConnectionRecord(flow: flow(chrome, host: "b.example.org", address: "1.1.1.2"), outcome: .allowed),
            ConnectionRecord(flow: flow(chrome, host: "a.example.com", address: "1.1.1.3"), outcome: .allowed),
            ConnectionRecord(flow: flow(chrome, host: nil, address: "192.168.1.9"), outcome: .allowed),
            ConnectionRecord(flow: flow(mail, host: "mail.example.com", address: "2.2.2.2"), outcome: .allowed),
        ]
        let suggestions = Insights.suggestions(records: records, rules: FactoryRules.all)
        #expect(suggestions.count == 1)
        #expect(suggestions.first?.process.displayName == "Chrome")
        #expect(suggestions.first?.connectionCount == 3)
        #expect(suggestions.first?.domains == ["example.com", "example.org"])
        let covered = Insights.suggestions(records: records, rules: [Rule(process: chrome, action: .allow)])
        #expect(covered.isEmpty)
    }

    @Test func csvEscapesFields() {
        var record = ConnectionRecord(flow: flow(identity("Tool, \"quoted\""), host: "x.com", address: "9.9.9.9"), outcome: .denied)
        record.bytesIn = 12
        let csv = Insights.csv([record], countryOf: { _ in "CH" })
        let lines = csv.split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].hasPrefix("started,ended,process"))
        #expect(lines[1].contains("\"Tool, \"\"quoted\"\"\""))
        #expect(lines[1].hasSuffix(",CH,0,12,denied,"))
    }

    @Test func connectionRecordDecodesWithoutShadowField() throws {
        let record = ConnectionRecord(flow: flow(), outcome: .allowed)
        var data = try ParavanIPC.encoder.encode(record)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "shadowOutcome")
        object.removeValue(forKey: "decidedByRule")
        data = try JSONSerialization.data(withJSONObject: object)
        let decoded = try ParavanIPC.decoder.decode(ConnectionRecord.self, from: data)
        #expect(decoded.id == record.id && decoded.shadowOutcome == nil && decoded.decidedByRule == false)
    }
}
