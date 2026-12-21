// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

private let packageRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// A made-up mail app identity; the fake identify closure returns it for any path.
private let mailApp = ProcessIdentity(
    path: "/Applications/Mail.app/Contents/MacOS/Mail", bundleIdentifier: "test.mail", signingIdentifier: "test.mail",
    teamIdentifier: "TEAM", displayName: "Mail", isAppleSystem: false
)

/// A temporary rule file with one deny rule for a host and one allow rule for an address, plus English settings.
@MainActor
private struct Fixture {
    let folder: URL
    let store: RuleStore
    let defaults: TestDefaults
    let settings: AppSettings
    let deny = Rule(process: mailApp, action: .deny, ports: .single(443), remote: .host("tracker.example"))
    let allow = Rule(process: mailApp, action: .allow, remote: .address("203.0.113.5"))

    init(writeRules: Bool = true) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanShortcuts-\(UUID().uuidString)", isDirectory: true)
        store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        if writeRules { try store.save(RuleDocument(rules: [deny, allow])) }
        defaults = try TestDefaults("ParavanShortcuts")
        settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        settings.language = .en
    }

    func check(host: String, port: Int? = nil) throws -> (verdict: ShortcutVerdict, message: String) {
        try ShortcutActions.check(
            app: mailApp.path, host: host, port: port, ipProtocol: nil, direction: nil, store: store, settings: settings,
            identify: { _ in mailApp }
        )
    }

    func fileData() -> Data? { try? Data(contentsOf: store.fileURL) }

    func remove() {
        defaults.remove()
        try? FileManager.default.removeItem(at: folder)
    }
}

@Suite("Shortcuts actions")
@MainActor
struct ShortcutActionsTests {
    @Test("Check Connection returns the deny verdict with the command line tool's text and leaves the rule file unchanged")
    func checkDeniesByHost() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let before = try #require(fixture.fileData())

        let result = try fixture.check(host: " Tracker.example ", port: 443)
        #expect(result.verdict == .deny)
        let line = ShortcutActions.run(["rules"], store: fixture.store, settings: fixture.settings, identify: { _ in mailApp }).lines.first
        let expected = fixture.settings.t(.cliVerdictDeny, try #require(line))
        #expect(result.message == expected)
        // Read-only: the rule file is byte for byte the same and no backup folder was made.
        #expect(fixture.fileData() == before)
        #expect(!FileManager.default.fileExists(atPath: fixture.folder.appendingPathComponent("Backups").path))
    }

    @Test("An address goes to the command line tool as --address and matches the address rule")
    func checkAllowsByAddress() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try fixture.check(host: "203.0.113.5", port: 993)
        #expect(result.verdict == .allow)
        #expect(result.message.hasPrefix(String(fixture.settings.t(.cliVerdictAllow).prefix(while: { $0 != "%" }))))
    }

    @Test("A host no rule covers gives the no-rule verdict and its text")
    func checkWithoutMatchingRule() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let result = try fixture.check(host: "news.example")
        #expect(result.verdict == .noRule)
        #expect(result.message == fixture.settings.t(.cliVerdictNoRule))
    }

    @Test("An invalid port and a missing rule file fail with the command line tool's message")
    func checkFailures() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(throws: ShortcutActions.Failure(message: fixture.settings.t(.validationPortInvalid))) {
            try fixture.check(host: "tracker.example", port: 70000)
        }
        let empty = try Fixture(writeRules: false)
        defer { empty.remove() }
        #expect(throws: ShortcutActions.Failure(message: empty.settings.t(.cliNoDocument, empty.store.fileURL.path))) {
            try empty.check(host: "tracker.example")
        }
        #expect(throws: ShortcutActions.Failure(message: empty.settings.t(.cliNoDocument, empty.store.fileURL.path))) {
            try ShortcutActions.rules(store: empty.store, settings: empty.settings)
        }
        // Nothing was created by the failed reads.
        #expect(!FileManager.default.fileExists(atPath: empty.folder.path))
    }

    @Test("List Rules returns the command line tool's lines, caps them with a note and changes nothing")
    func listRules() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let before = try #require(fixture.fileData())
        let cliLines = ShortcutActions.run(["rules"], store: fixture.store, settings: fixture.settings, identify: { _ in mailApp }).lines

        let all = try ShortcutActions.rules(store: fixture.store, settings: fixture.settings)
        #expect(all.lines == cliLines)
        #expect(all.lines.count == 2)
        #expect(all.lines[0].hasPrefix(String(fixture.deny.id.uuidString.prefix(8))))
        #expect(all.message == fixture.settings.t(.intentRulesSummary, 2))

        let capped = try ShortcutActions.rules(store: fixture.store, settings: fixture.settings, limit: 1)
        #expect(capped.lines == [cliLines[0]])
        #expect(capped.message == fixture.settings.t(.intentRulesSummary, 2) + "\n" + fixture.settings.t(.intentRulesCapped, 1, 2))
        #expect(fixture.fileData() == before)
    }

    @Test("Every string key the actions use is in the en, tr and ro tables", arguments: ["en", "tr", "ro"])
    func stringTablesCarryActionKeys(code: String) throws {
        let table = try #require(StringTable.load(contentsOf: packageRoot.appendingPathComponent("Resources/\(code).lproj/Localizable.strings")))
        let keys: [LKey] = [
            .intentCheckTitle, .intentCheckDescription, .intentAppParameter, .intentHostParameter, .intentDirectionParameter,
            .intentVerdictType, .intentVerdictAllow, .intentVerdictDeny, .intentVerdictNoRule,
            .intentRulesTitle, .intentRulesDescription, .intentRulesSummary, .intentRulesCapped,
            .columnPort, .columnProtocol, .directionOutgoing, .directionIncoming,
        ]
        for key in keys {
            #expect(table[key.rawValue]?.isEmpty == false, "\(code): \(key.rawValue)")
        }
    }
}
