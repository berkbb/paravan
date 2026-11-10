// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct RuleAnalysisTests {
    let safari = identity("Safari", signing: "com.apple.Safari", team: "APPLE")
    let mail = identity("Mail", signing: "com.apple.mail", team: "APPLE")

    @Test func narrowRuleCoveredByBroaderSameAction() {
        let broad = Rule(process: safari, action: .allow, remote: .domain("apple.com"))
        let narrow = Rule(process: safari, action: .allow, remote: .host("www.apple.com"))
        let findings = RuleAnalysis.findings(in: [broad, narrow])
        #expect(findings[narrow.id] == [.coveredBy(broad.id)])
        #expect(findings[broad.id] == nil)
    }

    @Test func oppositeRuleInBetweenKeepsNarrowRule() {
        // Ara özgüllükte karşıt bir kural var: dar kural silinirse www.apple.com reddedilir.
        let broad = Rule(process: .anyProcess, action: .allow, remote: .any)
        let middle = Rule(process: safari, action: .deny, remote: .domain("apple.com"))
        let narrow = Rule(process: safari, action: .allow, remote: .host("www.apple.com"))
        let findings = RuleAnalysis.findings(in: [broad, middle, narrow])
        #expect(findings[narrow.id] == nil)
    }

    @Test func removingCoveredRuleNeverChangesVerdicts() {
        let engine = RuleEngine()
        let rules = [
            Rule(process: .anyProcess, action: .allow, ports: .single(443)),
            Rule(process: safari, action: .allow, ports: .single(443), remote: .domain("apple.com")),
            Rule(process: safari, action: .deny, remote: .domain("ads.example")),
            Rule(process: mail, action: .allow, ports: .range(1...1024), remote: .addressRange("17.0.0.0/8")),
            Rule(process: mail, action: .allow, ports: .single(993), remote: .address("17.1.2.3")),
        ]
        let flows = [
            flow(safari, host: "www.apple.com", port: 443), flow(safari, host: "ads.example", address: "1.2.3.4", port: 443),
            flow(mail, host: nil, address: "17.1.2.3", port: 993), flow(mail, host: "imap.example", address: "17.9.9.9", port: 143),
        ]
        let findings = RuleAnalysis.findings(in: rules, engine: engine)
        #expect(!findings.isEmpty)
        for (id, list) in findings where list.contains(where: { if case .coveredBy = $0 { true } else { false } }) {
            let without = rules.filter { $0.id != id }
            for flow in flows {
                #expect(engine.evaluate(flow, rules: rules).isAllowed == engine.evaluate(flow, rules: without).isAllowed)
            }
        }
    }

    @Test func temporaryRuleCannotCoverPermanentOne() {
        let temporary = Rule(process: safari, action: .allow, remote: .any, lifetime: .oneHour)
        let permanent = Rule(process: safari, action: .allow, remote: .domain("apple.com"))
        #expect(RuleAnalysis.findings(in: [temporary, permanent])[permanent.id] == nil)
    }

    @Test func profileRuleCannotCoverGlobalRule() {
        let profiled = Rule(process: safari, action: .allow, remote: .any, profileID: UUID())
        let global = Rule(process: safari, action: .allow, remote: .domain("apple.com"))
        #expect(RuleAnalysis.findings(in: [profiled, global])[global.id] == nil)
    }

    @Test func factoryAndDisabledRulesAreNotReported() {
        let broad = Rule(process: .anyProcess, action: .allow)
        let factory = Rule(process: .anyProcess, action: .allow, ports: .single(53), origin: .factory)
        let disabled = Rule(process: safari, action: .allow, isEnabled: false)
        let findings = RuleAnalysis.findings(in: [broad, factory, disabled])
        #expect(findings[factory.id] == nil)
        #expect(findings[disabled.id] == nil)
    }

    @Test func identicalRulesFlagOnlyTheNewerOne() {
        let older = Rule(process: safari, action: .deny, remote: .domain("ads.example"), createdAt: Date(timeIntervalSince1970: 1_000))
        let newer = Rule(process: safari, action: .deny, remote: .domain("ads.example"), createdAt: Date(timeIntervalSince1970: 2_000))
        let findings = RuleAnalysis.findings(in: [older, newer])
        #expect(findings[older.id] == nil)
        #expect(findings[newer.id] == [.coveredBy(older.id)])
    }

    @Test func priorityIsUnnecessaryWithoutConflicts() {
        let priority = Rule(process: safari, action: .deny, remote: .domain("ads.example"), isPriority: true)
        let unrelated = Rule(process: mail, action: .allow)
        #expect(RuleAnalysis.findings(in: [priority, unrelated])[priority.id] == [.unnecessaryPriority])
    }

    @Test func priorityMattersWhenAMoreSpecificOppositeRuleOverlaps() {
        let priority = Rule(process: .anyProcess, action: .deny, remote: .domain("example.com"), isPriority: true)
        let specific = Rule(process: safari, action: .allow, remote: .host("www.example.com"))
        #expect(RuleAnalysis.findings(in: [priority, specific])[priority.id] == nil)
    }

    @Test func coverageOfPortsAndRemotes() {
        let engine = RuleEngine()
        #expect(RuleAnalysis.covers(PortSpec.range(1...1024), .single(443)))
        #expect(!RuleAnalysis.covers(PortSpec.single(443), .range(400...500)))
        #expect(RuleAnalysis.covers(RemoteSpec.addressRange("10.0.0.0/8"), .addressRange("10.1.0.0/16"), engine: engine))
        #expect(!RuleAnalysis.covers(RemoteSpec.addressRange("10.1.0.0/16"), .addressRange("10.0.0.0/8"), engine: engine))
        #expect(RuleAnalysis.covers(RemoteSpec.localNetwork, .address("192.168.1.4"), engine: engine))
        #expect(!RuleAnalysis.covers(RemoteSpec.domain("apple.com"), .address("17.1.2.3"), engine: engine))
        // Alan adı ile adres örtüşebilir (çözümleme bilinmez).
        let a = Rule(process: safari, action: .allow, remote: .domain("apple.com"))
        let b = Rule(process: safari, action: .deny, remote: .address("17.1.2.3"))
        #expect(RuleAnalysis.mayOverlap(a, b, engine: engine))
    }
}

@Suite struct LocalPortRuleTests {
    let server = identity("Server", signing: "test.server", team: "TEAM")

    @Test func localPortRestrictsIncomingRules() {
        let engine = RuleEngine()
        let rule = Rule(process: server, action: .deny, direction: .incoming, localPorts: .single(22))
        var ssh = flow(server, direction: .incoming, host: nil, address: "203.0.113.5", port: 51_000)
        ssh.localPort = 22
        var web = ssh
        web.localPort = 8080
        #expect(engine.evaluate(ssh, rules: [rule]) == .deny(ruleID: rule.id))
        #expect(engine.evaluate(web, rules: [rule]) == .ask)
    }

    @Test func templateUsesLocalPortForIncomingFlows() {
        var incoming = flow(server, direction: .incoming, host: nil, address: "203.0.113.5", port: 51_000)
        incoming.localPort = 8000
        let rule = RuleTemplate(remoteScope: .any, portScope: .portOnly).rule(for: incoming, action: .allow, approved: true)
        #expect(rule.localPorts == .single(8000))
        #expect(rule.ports == .any)
        let outgoing = RuleTemplate(remoteScope: .any, portScope: .portOnly).rule(for: flow(server), action: .allow, approved: true)
        #expect(outgoing.ports == .single(443))
        #expect(outgoing.localPorts == .any)
    }

    @Test func newFieldsDecodeFromOldDocuments() throws {
        let rule = Rule(process: server, action: .allow, localPorts: .range(8000...8080), notifiesOnMatch: true, playsSoundOnMatch: true)
        let data = try RuleDocument.encoder().encode(rule)
        let decoded = try RuleDocument.decoder().decode(Rule.self, from: data)
        #expect(decoded == rule)
        // Eski biçim: yeni alanlar yok.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "localPorts")
        object.removeValue(forKey: "notifiesOnMatch")
        object.removeValue(forKey: "playsSoundOnMatch")
        let legacy = try RuleDocument.decoder().decode(Rule.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(legacy.localPorts == .any && !legacy.notifiesOnMatch && !legacy.playsSoundOnMatch)
    }
}

@Suite struct SearchQueryTests {
    @Test func parsesWordsPhrasesAndScopes() {
        let query = SearchQuery(#"safari "apple push" port:443 Host:cdn.example.com"#)
        #expect(query.terms.map(\.value) == ["safari", "apple push", "443", "cdn.example.com"])
        #expect(query.terms.map(\.scope) == [nil, nil, "port", "host"])
    }

    @Test func matchesAllTermsWithDomainLabelsAndRanges() {
        let fields = ["app": ["Safari"], "host": ["foo.bar.com"], "ip": ["10.0.0.0/8"], "port": ["443"]]
        #expect(SearchQuery("safari bar.com").matches(fields))
        #expect(!SearchQuery("safari oobar.com").matches(fields))
        #expect(SearchQuery("ip:10.1.2.3").matches(fields))
        #expect(SearchQuery("port:443").matches(fields))
        #expect(!SearchQuery("port:80").matches(fields))
        #expect(!SearchQuery("safari mail").matches(fields))
        #expect(!SearchQuery("foobar.com").matches(["host": ["foo.bar.com"]]))
    }
}

@Suite struct RuleIndexTests {
    /// Rastgele kurallar ve akışlarla: dizinli değerlendirme doğrusal taramayla birebir aynı kararı (ve kuralı) verir.
    @Test func indexedEvaluationMatchesLinearScan() {
        var generator = SystemRandomNumberGenerator()
        let apps = (0..<4).map { identity("App\($0)", signing: "test.app\($0)", team: "T") }
        let names = ["example.com", "www.example.com", "cdn.example.com", "ads.tracker.net", "tracker.net", "foo.org", "a.b.foo.org"]
        let addresses = ["93.184.216.34", "10.0.0.5", "203.0.113.9"]
        for _ in 0..<40 {
            var rules: [Rule] = []
            for _ in 0..<Int.random(in: 5...40, using: &generator) {
                let remote: RemoteSpec
                switch Int.random(in: 0..<6, using: &generator) {
                case 0: remote = .domain(names.randomElement(using: &generator)!)
                case 1: remote = .host(names.randomElement(using: &generator)!)
                case 2: remote = .address(addresses.randomElement(using: &generator)!)
                case 3: remote = .addressRange("10.0.0.0/8")
                case 4: remote = .localNetwork
                default: remote = .any
                }
                let process = Bool.random(using: &generator) ? ProcessIdentity.anyProcess : apps.randomElement(using: &generator)!
                rules.append(Rule(process: process, action: Bool.random(using: &generator) ? .allow : .deny, ports: Bool.random(using: &generator) ? .any : .single(443),
                                  remote: remote, isPriority: Int.random(in: 0..<8, using: &generator) == 0))
            }
            let index = RuleIndex(rules)
            let engine = RuleEngine()
            for _ in 0..<30 {
                let host: String? = Bool.random(using: &generator) ? names.randomElement(using: &generator)! : nil
                let probe = flow(apps.randomElement(using: &generator)!, host: host, address: addresses.randomElement(using: &generator)!,
                                 port: Bool.random(using: &generator) ? 443 : 80)
                #expect(engine.evaluate(probe, index: index) == engine.evaluate(probe, rules: rules))
            }
        }
    }

    @Test func largeBlocklistIsFast() {
        let rules = (0..<200_000).map { Rule(process: .anyProcess, action: .deny, remote: .domain("ads\($0).example")) }
        let index = RuleIndex(rules)
        let engine = RuleEngine()
        let start = Date()
        for i in 0..<1_000 {
            _ = engine.evaluate(flow(identity("Browser"), host: "www.ads\(i * 7).example", address: "93.184.216.34"), index: index)
        }
        #expect(Date().timeIntervalSince(start) < 1.0)
        #expect(engine.evaluate(flow(identity("Browser"), host: "x.ads42.example", address: "1.1.1.1"), index: index).isAllowed == false)
    }
}
