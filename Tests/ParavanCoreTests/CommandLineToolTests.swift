// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct CommandLineToolTests {
    final class Output: @unchecked Sendable {
        var lines: [String] = []
    }

    func tool(folder: URL, output: Output) -> CommandLineTool {
        CommandLineTool(
            store: RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules")),
            backups: BackupStore(directory: folder.appendingPathComponent("Backups")),
            strings: StringTable(bundle: .main), language: "en",
            identify: { path in identity(URL(fileURLWithPath: path).lastPathComponent, path: path, signing: "test.app", team: "TEAM") },
            output: { output.lines.append($0) }
        )
    }

    @Test func preferencesRuleGroupsTrafficLogAndLock() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = Output()
        var cli = tool(folder: folder, output: output)
        // Desteklenmeyen ortam: kapanış kodu başarısız.
        #expect(cli.run(["list-preferences"]) == CommandLineTool.ExitCode.failure)
        nonisolated(unsafe) var prefs: [String: Any] = ["language": "tr", "alertMinimized": false]
        cli.preferences = CommandLineTool.Preferences(all: { prefs }, write: { key, value in prefs[key] = value; return true })
        output.lines = []
        #expect(cli.run(["list-preferences"]) == 0)
        #expect(output.lines == ["alertMinimized = false", "language = tr"], "\(output.lines)")
        #expect(cli.run(["read-preference", "language"]) == 0 && output.lines.last == "tr")
        #expect(cli.run(["read-preference", "missing"]) == CommandLineTool.ExitCode.noInput)
        #expect(cli.run(["write-preference", "monitorHistoryDays", "7"]) == 0 && prefs["monitorHistoryDays"] as? Int == 7)
        // Kilit komut satırını kapsıyorsa yazma reddedilir.
        cli.writesLocked = { true }
        #expect(cli.run(["write-preference", "alertMinimized", "true"]) == CommandLineTool.ExitCode.noPermission && prefs["alertMinimized"] as? Bool == false)
        cli.writesLocked = { false }
        // Kural grubu güncelleme: sahte indirme.
        let list = Blocklist(name: "Ads", url: URL(string: "https://example.invalid/hosts")!, format: .domains)
        try RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules")).save(RuleDocument(blocklists: [list]))
        cli.fetch = { _ in Data("ads.example\ntrack.example\n".utf8) }
        #expect(cli.run(["update-rule-groups"]) == 0)
        let saved = try #require(RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules")).load())
        #expect(saved.rules.filter { $0.groupID == list.id }.count == 2 && saved.blocklists.first?.entryCount == 2)
        // Trafik günlüğü CSV.
        let record = ConnectionRecord(flow: FlowDescriptor(process: identity("Mail"), pid: 1, direction: .outgoing, ipProtocol: .tcp, remoteHost: "mail.example", remoteAddress: "203.0.113.5", remotePort: 993), outcome: .allowed)
        cli.history = { HistorySnapshot(records: [record], samples: []) }
        output.lines = []
        #expect(cli.run(["log-traffic"]) == 0 && output.lines.joined().contains("mail.example"))
        #expect(cli.run(["log-traffic", "--since", "2999-01-01"]) == 0 && !output.lines.last!.contains("mail.example"))
        #expect(cli.run(["log-traffic", "--since"]) == CommandLineTool.ExitCode.usage)
    }

    @Test func checksListsBacksUpAndExports() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = Output()
        let cli = tool(folder: folder, output: output)
        #expect(cli.run(["rules"]) == CommandLineTool.ExitCode.noInput)

        let app = identity("Editor", path: "/Applications/Editor", signing: "test.app", team: "TEAM")
        let deny = Rule(process: app, action: .deny, remote: .domain("ads.example"))
        let allow = Rule(process: app, action: .allow, ports: .single(443))
        try RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules")).save(RuleDocument(rules: [deny, allow]))

        #expect(cli.run(["check", "--app", "/Applications/Editor", "--host", "x.ads.example", "--port", "443"]) == CommandLineTool.ExitCode.deny)
        #expect(output.lines.last?.hasPrefix("Denied by rule") == true)
        #expect(cli.run(["check", "--app", "/Applications/Editor", "--host", "example.org", "--port", "443"]) == CommandLineTool.ExitCode.allow)
        #expect(cli.run(["check", "--app", "/Applications/Editor", "--address", "1.2.3.4", "--port", "80"]) == CommandLineTool.ExitCode.noRule)
        #expect(cli.run(["check", "--app", "/Applications/Editor"]) == CommandLineTool.ExitCode.usage)
        #expect(cli.run(["check", "--app", "/Applications/Editor", "--host", "a.b", "--port", "x"]) == CommandLineTool.ExitCode.usage)

        output.lines = []
        #expect(cli.run(["rules"]) == 0)
        #expect(output.lines.count == 2 && output.lines[0].contains("ads.example"))
        output.lines = []
        #expect(cli.run(["rules", "--json"]) == 0)
        let decoded = try RuleDocument.decoder().decode([Rule].self, from: Data(output.lines.joined().utf8))
        #expect(decoded == [deny, allow])

        #expect(cli.run(["backup"]) == 0)
        #expect(BackupStore(directory: folder.appendingPathComponent("Backups")).backups().count == 1)
        let exported = folder.appendingPathComponent("out.paravanrules")
        #expect(cli.run(["export", exported.path]) == 0)
        #expect(try RuleDocument.decode(Data(contentsOf: exported)).rules == [deny, allow])
        #expect(cli.run(["nope"]) == CommandLineTool.ExitCode.usage)
    }
}

@Suite struct MultiUserTests {
    @Test func systemTokenMatchesSystemAccountsOnly() {
        let engine = RuleEngine()
        let app = identity("Daemon", signing: "test.daemon", team: "T")
        let rule = Rule(process: app, action: .deny, user: UserScope.systemToken)
        var root = flow(app)
        root.user = "root"
        var service = flow(app)
        service.user = "_mdnsresponder"
        var person = flow(app)
        person.user = "someone-\(UUID().uuidString.prefix(6))"
        #expect(engine.matches(rule, root) && engine.matches(rule, service) && !engine.matches(rule, person))
        #expect(UserScope.isGlobal(nil) && UserScope.isGlobal(UserScope.systemToken) && !UserScope.isGlobal("berk"))
    }

    @Test func privateUsersOnlyReachTheirOwnApp() {
        var record = ConnectionRecord(flow: flow(identity("App")), outcome: .allowed)
        record.user = "alice"
        let event = FilterEvent.connection(record)
        #expect(UserPrivacy.visible(event, to: "alice", privateUsers: ["alice"]))
        #expect(!UserPrivacy.visible(event, to: "bob", privateUsers: ["alice"]))
        #expect(UserPrivacy.visible(event, to: "bob", privateUsers: []))
        #expect(UserPrivacy.visible(.sample(TrafficSample(date: Date(), bytesIn: 1, bytesOut: 1)), to: "bob", privateUsers: ["alice"]))
        let config = FilterConfiguration().with { $0.hidesFromOtherUsers = true }
        let decoded = ParavanIPC.decode(FilterConfiguration.self, from: ParavanIPC.encode(config))
        #expect(decoded?.hidesFromOtherUsers == true)
    }

    @Test func restoreMapsUsersAndRefusesWhileAppRuns() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-restore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = identity("Tool", signing: "test.tool", team: "T")
        let source = folder.appendingPathComponent("old.paravanrules")
        try RuleDocument(rules: [Rule(process: app, action: .allow, user: "olduser"), Rule(process: app, action: .deny)]).encoded().write(to: source)
        var lines: [String] = []
        var running = true
        func make() -> CommandLineTool {
            CommandLineTool(
                store: RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules")), backups: BackupStore(directory: folder.appendingPathComponent("Backups")),
                strings: StringTable(bundle: .main), language: "en", identify: { identity($0) }, output: { lines.append($0) }, isAppRunning: { running }
            )
        }
        #expect(make().run(["users", source.path]) == 0 && lines == ["olduser"])
        #expect(make().run(["restore", source.path, "--map", "olduser=newuser"]) == CommandLineTool.ExitCode.failure)
        running = false
        #expect(make().run(["restore", source.path, "--map", "bad"]) == CommandLineTool.ExitCode.usage)
        #expect(make().run(["restore", source.path, "--map", "olduser=newuser"]) == 0)
        let restored = try #require(RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules")).load())
        #expect(restored.rules.compactMap(\.user) == ["newuser"])
    }
}

@Suite struct CLIProfileAndGroupTests {
    @Test func profilesAndRuleGroupsCanBeListedAndSwitched() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-cli2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        let work = Profile(name: "Work")
        let list = Blocklist(name: "Ads", url: URL(string: "https://example.com/ads")!)
        let entry = Rule(process: .anyProcess, action: .deny, remote: .domain("ads.example"), groupID: list.id, origin: .blocklist)
        try store.save(RuleDocument(rules: [entry], profiles: [work], blocklists: [list]))
        var lines: [String] = []
        var tool = CommandLineTool(store: store, backups: BackupStore(directory: folder.appendingPathComponent("Backups")), strings: StringTable(bundle: .main),
                                   language: "en", identify: { identity($0) }, output: { lines.append($0) })
        tool.version = "9.9"
        #expect(tool.run(["--version"]) == 0 && lines.last == "Paravan 9.9")
        #expect(tool.run(["profile", "--activate", "work"]) == 0)
        #expect(store.load()?.activeProfileID == work.id)
        #expect(tool.run(["profile", "--activate", "nope"]) == CommandLineTool.ExitCode.noInput)
        lines = []
        #expect(tool.run(["profile"]) == 0 && lines == ["* Work"])
        #expect(tool.run(["rulegroup", "--disable", "ads"]) == 0)
        let saved = try #require(store.load())
        #expect(saved.blocklists.first?.isEnabled == false && saved.rules.first?.isEnabled == false)
        #expect(tool.run(["profile", "--deactivate-all"]) == 0 && store.load()?.activeProfileID == nil)
    }
}
