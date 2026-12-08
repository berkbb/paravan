// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct GroupGateTests {
    /// İndirilen kural grubu bir hesabı ya da sistem hesaplarını seçemez: grup kuralları her zaman herkes içindir.
    @Test func groupRulesNeverKeepTheUserOfTheDownloadedFile() throws {
        var root = Rule(process: ProcessIdentity(path: "/usr/local/bin/tool", displayName: "tool"), action: .allow)
        root.user = "root"
        var system = Rule(process: .anyProcess, action: .deny, remote: .domain("bad.example"))
        system.user = UserScope.systemToken
        let data = try RuleDocument(rules: [root, system]).encoded()
        let list = Blocklist(name: "Group", url: try #require(URL(string: "https://example.invalid/group.json")))
        let parsed = try BlocklistUpdate.parse(data, blocklist: list, approved: true)
        #expect(parsed.format == .paravanRules && parsed.rules.count == 2)
        #expect(parsed.rules.allSatisfy { $0.user == nil && $0.origin == .blocklist && $0.groupID == list.id })
    }
}
