// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Üçüncü inceleme turu (A-2, A-4): komut satırının yönetici kapısı ve yapılandırma profili anahtarı.
@Suite struct RoundThreeGateCoreTests {
    final class Lines: @unchecked Sendable { var all: [String] = [] }
    final class Stored: @unchecked Sendable { var values: [String: Any] = [:] }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanRoundThreeGate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeTool(_ dir: URL, stored: Stored, administrator: Bool = false) -> CommandLineTool {
        var cli = CommandLineTool(
            store: RuleStore(fileURL: dir.appendingPathComponent("rules.paravanrules")),
            backups: BackupStore(directory: dir.appendingPathComponent("Backups")),
            strings: StringTable(bundle: .main), language: "en", identify: { identity($0) }, output: { _ in }
        )
        cli.preferences = CommandLineTool.Preferences(all: { [stored] in stored.values }, write: { [stored] key, value in
            stored.values[key] = value
            return true
        })
        cli.isAdministrator = { administrator }
        cli.currentUserName = { "alice" }
        return cli
    }

    private func denyGroup() -> (Blocklist, Rule) {
        let list = Blocklist(name: "Security", url: URL(string: "https://example.com/list.txt")!)
        var entry = Rule(process: .anyProcess, action: .deny, remote: .domain("bad.example"), origin: .blocklist)
        entry.groupID = list.id
        return (list, entry)
    }

    // MARK: A-4

    @Test func disablingOrRemovingADenyGroupOrEntryTouchesRulesForEveryone() {
        let (list, entry) = denyGroup()
        let old = RuleDocument(rules: [entry], blocklists: [list])
        var disabled = old
        disabled.blocklists[0].isEnabled = false
        disabled.rules[0].isEnabled = false
        #expect(GlobalRuleGate.touchesGlobalRules(from: old, to: disabled, currentUser: "alice"))
        var watch = old
        watch.blocklists[0].isWatchlist = true
        #expect(GlobalRuleGate.touchesGlobalRules(from: old, to: watch, currentUser: "alice"))
        var accepting = old
        accepting.blocklists[0].rejectsAllowRules = true
        // İzin kurallarını reddetmeye başlamak korumayı artırır; kabul etmeye başlamak sayılır.
        #expect(!GlobalRuleGate.touchesGlobalRules(from: old, to: accepting, currentUser: "alice"))
        #expect(GlobalRuleGate.touchesGlobalRules(from: accepting, to: old, currentUser: "alice"))
        var entryOff = old
        entryOff.rules[0].isEnabled = false
        #expect(GlobalRuleGate.touchesGlobalRules(from: old, to: entryOff, currentUser: "alice"))
        var excluded = old
        excluded.blocklists[0].disabledEntries = ["bad.example"]
        #expect(GlobalRuleGate.touchesGlobalRules(from: old, to: excluded, currentUser: "alice"))
        #expect(GlobalRuleGate.touchesGlobalRules(from: old, to: RuleDocument(), currentUser: "alice"))
        var emptied = old
        emptied.rules = []
        #expect(GlobalRuleGate.touchesGlobalRules(from: old, to: emptied, currentUser: "alice"))
        // Raising changes and list updates are not counted: enabling, adding a list, an update that drops an entry.
        #expect(!GlobalRuleGate.touchesGlobalRules(from: disabled, to: old, currentUser: "alice"))
        #expect(!GlobalRuleGate.touchesGlobalRules(from: RuleDocument(), to: old, currentUser: "alice"))
        var updated = emptied
        updated.blocklists[0].lastUpdated = Date(timeIntervalSince1970: 1_000)
        #expect(!GlobalRuleGate.touchesGlobalRules(from: old, to: updated, currentUser: "alice"))
    }

    @Test func duplicateIDsAreRefusedAndCountersAreIgnored() {
        let global = Rule(process: identity("Mail", signing: "com.example.mail", team: "T"), action: .deny)
        var forged = Rule(process: .anyProcess, action: .allow)
        forged.id = global.id
        let old = RuleDocument(rules: [global])
        #expect(GlobalRuleGate.touchesGlobalRules(from: old, to: RuleDocument(rules: [global, forged]), currentUser: "alice"))
        var mine = Rule(process: identity("Tool"), action: .allow, user: "alice")
        var duplicateOwn = mine
        duplicateOwn.action = .deny
        #expect(GlobalRuleGate.touchesGlobalRules(from: old, to: RuleDocument(rules: [global, mine, duplicateOwn]), currentUser: "alice"))
        mine.id = UUID()
        var used = global
        used.useCount = 7
        used.lastUsedAt = Date(timeIntervalSince1970: 5_000)
        used.isApproved = false
        #expect(!GlobalRuleGate.touchesGlobalRules(from: RuleDocument(rules: [used]), to: RuleDocument(rules: [global, mine]), currentUser: "alice"))
    }

    @Test func commandLineRefusesTheDisableAndTheDuplicateButRestoresACounterOnlyBackup() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let stored = Stored()
        stored.values["securityAdminForGlobalRules"] = true
        let store = RuleStore(fileURL: dir.appendingPathComponent("rules.paravanrules"))
        let (list, entry) = denyGroup()
        try store.save(RuleDocument(rules: [entry], blocklists: [list]))
        #expect(makeTool(dir, stored: stored).run(["rulegroup", "--disable", "Security"]) == CommandLineTool.ExitCode.noPermission)
        #expect(try #require(store.load()).blocklists[0].isEnabled)
        #expect(makeTool(dir, stored: stored, administrator: true).run(["rulegroup", "--disable", "Security"]) == 0)

        let global = Rule(process: identity("Mail", signing: "com.example.mail", team: "T"), action: .allow)
        let backupURL = dir.appendingPathComponent("backup.paravanbackup")
        try RuleDocument(rules: [global]).encoded().write(to: backupURL)
        var used = global
        used.useCount = 3
        used.lastUsedAt = Date(timeIntervalSince1970: 9_000)
        try store.save(RuleDocument(rules: [used]))
        #expect(makeTool(dir, stored: stored).run(["restore", backupURL.path]) == 0)

        var forged = Rule(process: .anyProcess, action: .allow)
        forged.id = global.id
        let forgedURL = dir.appendingPathComponent("forged.paravanbackup")
        try RuleDocument(rules: [global, forged]).encoded().write(to: forgedURL)
        #expect(makeTool(dir, stored: stored).run(["restore", forgedURL.path]) == CommandLineTool.ExitCode.noPermission)
        #expect(try #require(store.load()).rules.count == 1)
    }

    // MARK: A-2

    @Test func onlyAnAdministratorTurnsTheGateOffFromTheCommandLine() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let stored = Stored()
        stored.values["securityAdminForGlobalRules"] = true
        for value in ["false", "no", "0", "off"] {
            #expect(makeTool(dir, stored: stored).run(["write-preference", "securityAdminForGlobalRules", value]) == CommandLineTool.ExitCode.noPermission)
            #expect(stored.values["securityAdminForGlobalRules"] as? Bool == true)
        }
        // Açmak ve açık tutmak serbesttir; yönetici kapatabilir.
        #expect(makeTool(dir, stored: stored).run(["write-preference", "securityAdminForGlobalRules", "true"]) == 0)
        #expect(makeTool(dir, stored: stored, administrator: true).run(["write-preference", "securityAdminForGlobalRules", "false"]) == 0)
        #expect(stored.values["securityAdminForGlobalRules"] as? Bool == false)
        #expect(makeTool(dir, stored: stored).run(["write-preference", "securityAdminForGlobalRules", "true"]) == 0)
        #expect(stored.values["securityAdminForGlobalRules"] as? Bool == true)
    }
}
