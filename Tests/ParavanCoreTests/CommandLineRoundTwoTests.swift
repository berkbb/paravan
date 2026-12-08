// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct CommandLineRoundTwoTests {
    final class Lines: @unchecked Sendable {
        var all: [String] = []
    }

    struct Harness {
        let folder: URL
        let lines = Lines()
        var store: RuleStore { RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules")) }

        init() throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-cli2-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        func tool(adminSetting: Bool = false, administrator: Bool = false) -> CommandLineTool {
            var cli = CommandLineTool(
                store: store, backups: BackupStore(directory: folder.appendingPathComponent("Backups")),
                strings: StringTable(bundle: .main), language: "en", identify: { identity($0) }, output: { [lines] in lines.all.append($0) }
            )
            cli.preferences = CommandLineTool.Preferences(all: { ["securityAdminForGlobalRules": adminSetting] }, write: { _, _ in true })
            cli.isAdministrator = { administrator }
            cli.currentUserName = { "alice" }
            return cli
        }

        func cleanup() { try? FileManager.default.removeItem(at: folder) }
    }

    let app = identity("Tool", signing: "test.tool", team: "T")

    // MARK: - M-13

    @Test func gateComparisonIsPure() {
        let global = Rule(process: app, action: .allow)
        let mine = Rule(process: app, action: .allow, user: "alice")
        let other = Rule(process: app, action: .allow, user: "bob")
        let base = RuleDocument(rules: [global, mine, other])
        func touches(_ new: RuleDocument) -> Bool { GlobalRuleGate.touchesGlobalRules(from: base, to: new, currentUser: "alice") }
        #expect(!touches(base))
        var onlyMine = base
        onlyMine.rules[1].isEnabled = false
        #expect(!touches(onlyMine))
        var changedGlobal = base
        changedGlobal.rules[0].isEnabled = false
        #expect(touches(changedGlobal))
        var changedOther = base
        changedOther.rules[2].action = .deny
        #expect(touches(changedOther))
        #expect(touches(RuleDocument(rules: [mine, other])))
        #expect(touches(RuleDocument(rules: base.rules + [Rule(process: app, action: .deny)])))
        // Yeni bir "herkes" izin kuralı kişisel kural olarak eklenirse kapıya takılmaz.
        #expect(!touches(RuleDocument(rules: base.rules + [Rule(process: app, action: .deny, user: "alice")])))
        // Engel listesinin ret girdileri kapıyı ilgilendirmez; izin kuralı taşıyan liste ilgilendirir.
        let denyEntry = Rule(process: app, action: .deny, origin: .blocklist)
        let allowEntry = Rule(process: app, action: .allow, origin: .blocklist)
        #expect(!touches(RuleDocument(rules: base.rules + [denyEntry])))
        #expect(touches(RuleDocument(rules: base.rules + [allowEntry])))
        #expect(GlobalRuleGate.touchesGlobalRules(from: nil, to: base, currentUser: "alice"))
    }

    @Test func restoreAndWriteAreRefusedForNonAdministrators() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        let global = Rule(process: app, action: .allow)
        let mine = Rule(process: app, action: .allow, user: "alice")
        let profile = Profile(name: "Work")
        try harness.store.save(RuleDocument(rules: [global, mine], profiles: [profile]))
        let source = harness.folder.appendingPathComponent("new.paravanrules")
        try RuleDocument(rules: [global, mine, Rule(process: app, action: .allow)]).encoded().write(to: source)

        // Ayar kapalı: serbest.
        #expect(harness.tool(adminSetting: false).run(["restore", source.path]) == 0)
        try harness.store.save(RuleDocument(rules: [global, mine], profiles: [profile]))
        // Ayar açık, yönetici değil: reddedilir, dosya değişmez.
        harness.lines.all = []
        #expect(harness.tool(adminSetting: true).run(["restore", source.path]) == CommandLineTool.ExitCode.noPermission)
        #expect(harness.lines.all.last?.contains("administrator") == true)
        #expect(harness.store.load()?.rules.count == 2)
        // Yönetici: serbest.
        #expect(harness.tool(adminSetting: true, administrator: true).run(["restore", source.path]) == 0)
        try harness.store.save(RuleDocument(rules: [global, mine], profiles: [profile]))
        // Herkesin kurallarına dokunmayan değişiklik (profil etkinleştirme) serbest kalır.
        #expect(harness.tool(adminSetting: true).run(["profile", "--activate", "Work"]) == 0)
        #expect(harness.store.load()?.activeProfileID == profile.id)
        // Kural grubu izin kuralı taşıyorsa ve açılıp kapatılıyorsa kapıya takılır.
        let list = Blocklist(name: "Allow list", url: URL(string: "https://example.invalid/a")!, format: .domains, isEnabled: false)
        let entry = Rule(process: app, action: .allow, isEnabled: false, groupID: list.id, origin: .blocklist)
        try harness.store.save(RuleDocument(rules: [entry], blocklists: [list]))
        #expect(harness.tool(adminSetting: true).run(["rulegroup", "--enable", "Allow list"]) == CommandLineTool.ExitCode.noPermission)
        #expect(harness.store.load()?.rules.first?.isEnabled == false)
    }

    // MARK: - L-16

    @Test func restoreOverPartlyReadFileKeepsCopyAndReportsSkipped() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        try harness.store.save(RuleDocument(rules: [Rule(process: app, action: .allow, user: "alice"), Rule(process: app, action: .deny, user: "alice")]))
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: harness.store.fileURL)) as? [String: Any])
        var rules = try #require(json["rules"] as? [[String: Any]])
        rules[1]["action"] = "bogus"
        json["rules"] = rules
        try JSONSerialization.data(withJSONObject: json).write(to: harness.store.fileURL)
        let source = harness.folder.appendingPathComponent("new.paravanrules")
        try RuleDocument(rules: []).encoded().write(to: source)
        #expect(harness.tool().run(["restore", source.path]) == 0)
        let copies = try FileManager.default.contentsOfDirectory(atPath: harness.folder.path).filter { $0.contains("partly-read") }
        #expect(copies.count == 1)
        #expect(harness.lines.all.contains { $0.contains("1 rules") && $0.contains("skipped") }, "\(harness.lines.all)")
    }

    @Test func restoreOverUnreadableFileKeepsCopy() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        try Data("not a rule file".utf8).write(to: harness.store.fileURL)
        let source = harness.folder.appendingPathComponent("new.paravanrules")
        try RuleDocument(rules: []).encoded().write(to: source)
        #expect(harness.tool().run(["restore", source.path]) == 0)
        let copies = try FileManager.default.contentsOfDirectory(atPath: harness.folder.path).filter { $0.contains("unreadable") }
        #expect(copies.count == 1)
        let kept = try Data(contentsOf: harness.folder.appendingPathComponent(copies[0]))
        #expect(kept == Data("not a rule file".utf8))
    }

    // MARK: - L-23

    @Test func managedRuleGroupCannotBeDisabled() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        let managed = Blocklist(name: "Managed", url: URL(string: "https://example.invalid/m")!, format: .domains, isManaged: true)
        let plain = Blocklist(name: "Plain", url: URL(string: "https://example.invalid/p")!, format: .domains)
        try harness.store.save(RuleDocument(blocklists: [managed, plain]))
        let cli = harness.tool()
        #expect(cli.run(["rulegroup", "--disable", "Managed"]) == CommandLineTool.ExitCode.noPermission)
        #expect(harness.store.load()?.blocklists.first { $0.name == "Managed" }?.isEnabled == true)
        #expect(cli.run(["rulegroup", "--disable", "Plain"]) == 0)
        #expect(cli.run(["rulegroup", "--disable", "Missing"]) == CommandLineTool.ExitCode.noInput)
    }

    // MARK: - L-27

    @Test func controlCharactersInNamesDoNotReachTheTerminal() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        let evil = identity("Evil\u{1B}[2J\u{07}", signing: "test.evil", team: "T")
        let rule = Rule(process: evil, action: .allow, user: "alice")
        let list = Blocklist(name: "List\u{1B}[31m", url: URL(string: "https://example.invalid/l")!, format: .domains)
        try harness.store.save(RuleDocument(rules: [rule], profiles: [Profile(name: "P\u{9B}x")], blocklists: [list]))
        let cli = harness.tool()
        for command in [["rules"], ["profile"], ["rulegroup"]] {
            harness.lines.all = []
            #expect(cli.run(command) == 0)
            let text = harness.lines.all.joined(separator: "\n")
            #expect(!text.unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x07 || $0.value == 0x9B }, "\(command)")
            #expect(text.contains("\\x1B") || text.contains("\\x9B"))
        }
        // JSON kalır geçerli.
        harness.lines.all = []
        #expect(cli.run(["rules", "--json"]) == 0)
        let decoded = try RuleDocument.decoder().decode([Rule].self, from: Data(harness.lines.all.joined(separator: "\n").utf8))
        #expect(decoded == [rule])
        #expect(CommandLineTool.safe("a\tb\nc\u{7F}", keepingLayout: true) == "a\tb\nc\\x7F")
        #expect(CommandLineTool.safe("a\tb") == "a\\x09b")
    }

    // MARK: - L-29

    @Test func exportIsPrivateFromCreation() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        try harness.store.save(RuleDocument(rules: [Rule(process: app, action: .allow)]))
        let target = harness.folder.appendingPathComponent("out.paravanrules")
        #expect(harness.tool().run(["export", target.path]) == 0)
        let mode = try #require(FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? NSNumber)
        #expect(mode.intValue == 0o600)
        #expect(try RuleDocument.decode(Data(contentsOf: target)).rules.count == 1)
        // Var olan 0644 dosya da 0600 olur; geçici dosya kalmaz.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
        #expect(harness.tool().run(["export", target.path]) == 0)
        let again = try #require(FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? NSNumber)
        #expect(again.intValue == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: harness.folder.path).allSatisfy { !$0.hasSuffix(".tmp") })
    }

    // MARK: - L-31

    @Test func exitCodesAreConsistentAndAlwaysExplained() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        let good = Blocklist(name: "Good", url: URL(string: "https://example.invalid/g")!, format: .domains)
        let bad = Blocklist(name: "Bad", url: URL(string: "https://example.invalid/b")!, format: .domains)
        try harness.store.save(RuleDocument(blocklists: [good, bad]))
        var cli = harness.tool()
        cli.fetch = { $0.path == "/g" ? Data("ads.example\n".utf8) : nil }
        #expect(cli.run(["update-rule-groups"]) == CommandLineTool.ExitCode.failure)
        #expect(harness.lines.all.last?.contains("1 rule groups") == true, "\(harness.lines.all)")
        #expect(harness.store.load()?.rules.count == 1, "the updated list is still saved")
        // Etkin liste yoksa sessiz değil.
        try harness.store.save(RuleDocument(blocklists: []))
        harness.lines.all = []
        #expect(cli.run(["update-rule-groups"]) == CommandLineTool.ExitCode.failure && !harness.lines.all.isEmpty)
        // Bulunamayan profil: 66.
        harness.lines.all = []
        #expect(cli.run(["profile", "--activate", "Nope"]) == CommandLineTool.ExitCode.noInput && !harness.lines.all.isEmpty)
    }
}
