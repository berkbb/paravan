// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct RuleGroupFileTests {
    let json = """
    {
      "name": "Group", "description": "Example",
      "rules": [
        {"action": "allow", "process": "/Applications/Bar.app/Contents/MacOS/Bar", "remote-hosts": "sw-update.example.at"},
        {"action": "deny", "process": "identifier.TEAM123/com.example.tool", "remote-domains": ["ads.example", "track.example"], "priority": "high", "ports": "80, 443", "protocol": "tcp"},
        {"action": "allow", "process": "any", "direction": "incoming", "ports": "22", "remote": "local-net", "disabled": true, "notes": "ssh"},
        {"action": "allow", "process": "/Applications/Terminal.app/Contents/MacOS/Terminal", "via": "/sbin/ping", "remote-addresses": "10.0.0.0/8, 192.168.1.1"},
        {"action": "ask", "process": "any"},
        {"action": "deny", "process": "any", "remote": "bpf"},
        {"action": "deny", "process": "any", "remote-addresses": "10.0.0.1-10.0.0.9"}
      ],
      "denied-remote-domains": ["evil.example"],
      "denied-remote-addresses": ["203.0.113.0/24", "nope"],
      "denied-remote-notes": "Blocked %REMOTE%"
    }
    """

    @Test func convertsRulesAndShortForms() throws {
        let parsed = try #require(RuleGroupFile.parse(Data(json.utf8)))
        #expect(parsed.name == "Group" && parsed.skipped == 3)
        let rules = parsed.rules
        #expect(rules.count == 9)
        #expect(rules[6].remote == .addressSpan("10.0.0.1-10.0.0.9") && rules[6].action == .deny)
        #expect(rules[0].process.path == "/Applications/Bar.app/Contents/MacOS/Bar" && rules[0].remote == .host("sw-update.example.at"))
        #expect(rules[1].process.signingIdentifier == "com.example.tool" && rules[1].process.teamIdentifier == "TEAM123")
        #expect(rules[1].isPriority && rules[1].ports == PortSpec.parse("80, 443") && rules[1].ipProtocol == .tcp && rules[2].remote == .domain("track.example"))
        #expect(rules[3].direction == .incoming && rules[3].localPorts == .single(22) && rules[3].ports == .any && !rules[3].isEnabled && rules[3].remote == .localNetwork)
        #expect(rules[4].via?.path == "/sbin/ping" && rules[4].remote == .addressRange("10.0.0.0/8") && rules[5].remote == .address("192.168.1.1"))
        #expect(rules[7].remote == .domain("evil.example") && rules[7].notes == "Blocked evil.example" && rules[7].process.isAnyProcess && rules[7].action == .deny)
        #expect(rules[8].remote == .addressRange("203.0.113.0/24"))
    }

    @Test func paravanDocumentsAreNotMistakenForRuleGroups() throws {
        let document = RuleDocument(rules: [Rule(process: .anyProcess, action: .allow)])
        #expect(RuleGroupFile.parse(try document.encoded()) == nil)
        #expect(RuleGroupFile.parse(Data("[]".utf8)) == nil)
        #expect(BlocklistParser.parse(json, format: .automatic).rules.count == 9)
    }
}

@Suite struct ManagedConfigurationTests {
    @Test func reconcileAddsAdoptsAndRemovesManagedLists() {
        let a = URL(string: "https://example.com/a.json")!, b = URL(string: "https://example.com/b.json")!
        var lists = [Blocklist(name: "Mine", url: a, isEnabled: false), Blocklist(name: "Old", url: URL(string: "https://old.example/x")!, isManaged: true)]
        let result = ManagedConfiguration(forcedKeys: [ManagedConfiguration.ruleGroups], ruleGroupURLs: [a, b]).reconcile(&lists)
        #expect(result.added == 1 && result.removed.count == 1)
        #expect(lists.map(\.url) == [a, b] && lists.allSatisfy { $0.isManaged && $0.isEnabled })
        #expect(ManagedConfiguration(defaults: .standard).ruleGroupURLs.isEmpty)
    }
}

@Suite struct NetsetParsingTests {
    @Test func firehollNetsetBecomesAddressRules() {
        let text = "#\n# firehol_level1\n#\n0.0.0.0/8\n1.10.16.0/20\n223.254.0.0/16\n"
        let result = BlocklistParser.parse(text, format: .domains)
        // 0.0.0.0/8 ayrılmış bir aralıktır (hiçbir yere gitmez); engel listesinden kural olmaz.
        #expect(result.addresses == ["1.10.16.0/20", "223.254.0.0/16"] && result.domains.isEmpty && result.skippedLines == 1)
    }
}

@Suite struct MergeStrategyTests {
    let app = identity("Tool", signing: "test.tool", team: "T")

    @Test func strategiesResolveConflicts() {
        let mineDeny = Rule(process: app, action: .deny, remote: .domain("example.com"))
        let mineOther = Rule(process: app, action: .allow, remote: .domain("other.com"))
        let factory = Rule(process: .anyProcess, action: .allow, remote: .localNetwork, origin: .factory)
        let importedAllow = Rule(process: app, action: .allow, remote: .domain("example.com"))
        let importedNew = Rule(process: app, action: .deny, remote: .domain("new.com"))

        var keep = [factory, mineDeny, mineOther]
        let keepReport = RuleOperations.merge([importedAllow, importedNew], into: &keep, approved: true, strategy: .keepExisting)
        #expect(keepReport == .init(added: 1, replaced: 0, removed: 0))
        #expect(keep.first { $0.remote == .domain("example.com") }?.action == .deny)

        var prefer = [factory, mineDeny, mineOther]
        let preferReport = RuleOperations.merge([importedAllow, importedNew], into: &prefer, approved: true, strategy: .preferImported)
        #expect(preferReport == .init(added: 1, replaced: 1, removed: 0))
        #expect(prefer.filter { $0.remote == .domain("example.com") }.map(\.action) == [.allow])

        var replace = [factory, mineDeny, mineOther]
        let replaceReport = RuleOperations.merge([importedAllow], into: &replace, approved: true, strategy: .replace)
        #expect(replaceReport == .init(added: 1, replaced: 0, removed: 2))
        #expect(replace.count == 2 && replace.contains { $0.origin == .factory })
    }
}
