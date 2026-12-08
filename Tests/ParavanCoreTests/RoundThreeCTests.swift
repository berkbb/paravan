// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Üçüncü inceleme turu, C bulguları: komut satırı çıktısı, çıkış kodları, geçici dosya adı, abonelik adresleri.
@Suite struct RoundThreeCTests {
    final class Lines: @unchecked Sendable {
        var all: [String] = []
    }

    final class Prefs: @unchecked Sendable {
        var values: [String: Any] = [:]
    }

    struct Harness {
        let folder: URL
        let lines = Lines()
        let prefs = Prefs()
        var store: RuleStore { RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules")) }

        init() throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-cli3-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        func tool(running: Bool = false) -> CommandLineTool {
            var cli = CommandLineTool(
                store: store, backups: BackupStore(directory: folder.appendingPathComponent("Backups")),
                strings: StringTable(bundle: .main), language: "en", identify: { identity($0) },
                output: { [lines] in lines.all.append($0) }, isAppRunning: { running }
            )
            cli.preferences = CommandLineTool.Preferences(all: { [prefs] in prefs.values }, write: { [prefs] key, value in
                prefs.values[key] = value
                return true
            })
            return cli
        }

        func cleanup() { try? FileManager.default.removeItem(at: folder) }
    }

    /// Uçbirimde ham hâlde bulunmaması gereken karakterler (C0 satır sonu ve sekme dışında, DEL, C1, biçim karakterleri).
    static func hasRawControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let value = scalar.value
            return (value < 0x20 && value != 9 && value != 10) || (0x7F...0x9F).contains(value) || value == 0x2028 || value == 0x2029
                || scalar.properties.generalCategory == .format
        }
    }

    // MARK: - C-1 JSON ve CSV çıktısı

    @Test func rulesJSONStaysValidAndGivesTheSameNameBack() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        let name = "Del\u{7F}Nel\u{85}Rlo\u{202E}Tag\u{E0041}Ls\u{2028}"
        let rule = Rule(process: identity(name, signing: "test.odd", team: "T"), action: .allow)
        try harness.store.save(RuleDocument(rules: [rule]))
        #expect(harness.tool().run(["rules", "--json"]) == 0)
        let text = harness.lines.all.joined(separator: "\n")
        #expect(!Self.hasRawControl(text), "\(text)")
        let decoded = try RuleDocument.decoder().decode([Rule].self, from: Data(text.utf8))
        #expect(decoded.first?.process.displayName == name)
        #expect(decoded == [rule])
        // Vekil çifti: BMP dışındaki etiket karakteri geçerli JSON kaçışıyla yazılır.
        #expect(CommandLineTool.jsonSafe("\"a\u{E0041}\u{85}\"") == "\"a\\uDB40\\uDC41\\u0085\"")
    }

    @Test func trafficCSVIsFaithfulInAFileAndEscapedOnATerminal() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        let process = identity("Mail\u{85}\u{202E}x", signing: "test.mail", team: "T")
        let record = ConnectionRecord(
            flow: FlowDescriptor(process: process, pid: 1, direction: .outgoing, ipProtocol: .tcp, remoteHost: "mail\u{7F}.example", remoteAddress: "203.0.113.5", remotePort: 993),
            outcome: .allowed
        )
        var cli = harness.tool()
        cli.history = { HistorySnapshot(records: [record], samples: []) }
        let expected = Insights.csv([record])

        // Dosyaya ya da boruya: alanlar özgün veriyle aynı.
        cli.outputIsTerminal = { false }
        #expect(cli.run(["log-traffic"]) == 0)
        #expect(harness.lines.all.joined(separator: "\n") + "\n" == expected)

        // Uçbirime: hiçbir denetim karakteri ham ulaşmaz.
        cli.outputIsTerminal = { true }
        harness.lines.all = []
        #expect(cli.run(["log-traffic"]) == 0)
        let shown = harness.lines.all.joined(separator: "\n")
        #expect(!Self.hasRawControl(shown) && shown.contains("Mail\\x85\\u{202E}x") && shown.contains("mail\\x7F.example"), "\(shown)")
    }

    // MARK: - C-2 Yanıltıcı Unicode karakterleri

    @Test func misleadingFormatCharactersAreShownEscaped() throws {
        let text = "a\u{202E}b\u{2066}c\u{200B}d\u{200D}e\u{2028}f\u{2029}g\u{FEFF}h\u{E0041}i\u{AD}j"
        #expect(CommandLineTool.safe(text) == "a\\u{202E}b\\u{2066}c\\u{200B}d\\u{200D}e\\u{2028}f\\u{2029}g\\u{FEFF}h\\u{E0041}i\\xADj")
        #expect(CommandLineTool.safe("Plain ünïcödé 名前 👍") == "Plain ünïcödé 名前 👍")

        let harness = try Harness()
        defer { harness.cleanup() }
        let evil = identity("txt.\u{202E}exe", signing: "test.evil", team: "T")
        try harness.store.save(RuleDocument(rules: [Rule(process: evil, action: .allow)], profiles: [Profile(name: "P\u{2067}x")]))
        for command in [["rules"], ["profile"]] {
            harness.lines.all = []
            #expect(harness.tool().run(command) == 0)
            #expect(!Self.hasRawControl(harness.lines.all.joined(separator: "\n")), "\(command): \(harness.lines.all)")
        }
    }

    // MARK: - C-5 Çıkış kodları

    @Test func editingLockRefusalIs77AndQuitFirstStays70() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        let profile = Profile(name: "Work")
        try harness.store.save(RuleDocument(rules: [Rule(process: identity("Tool"), action: .allow)], profiles: [profile]))
        let source = harness.folder.appendingPathComponent("old.paravanrules")
        try RuleDocument().encoded().write(to: source)

        var locked = harness.tool()
        locked.writesLocked = { true }
        #expect(locked.run(["profile", "--activate", "Work"]) == CommandLineTool.ExitCode.noPermission)
        #expect(locked.run(["write-preference", "a", "1"]) == CommandLineTool.ExitCode.noPermission)
        #expect(locked.run(["restore", source.path]) == CommandLineTool.ExitCode.noPermission)
        #expect(harness.store.load()?.activeProfileID == nil && harness.store.load()?.rules.count == 1)

        let running = harness.tool(running: true)
        #expect(running.run(["profile", "--activate", "Work"]) == CommandLineTool.ExitCode.failure)
        #expect(running.run(["restore", source.path]) == CommandLineTool.ExitCode.failure)
    }

    // MARK: - C-4 Komut satırından seçilen profil elle seçilmiştir

    @Test func profileChosenFromTheCommandLineIsHandPicked() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        let profile = Profile(name: "Home")
        try harness.store.save(RuleDocument(profiles: [profile], activeProfileID: profile.id))
        harness.prefs.values[ProfileSwitching.automaticProfileKey] = profile.id.uuidString
        // Aynı profil yeniden seçilse de işaret silinir.
        #expect(harness.tool().run(["profile", "--activate", "home"]) == 0)
        #expect(harness.prefs.values[ProfileSwitching.automaticProfileKey] as? String == "")
        // Reddedilen yazma işarete dokunmaz.
        harness.prefs.values[ProfileSwitching.automaticProfileKey] = profile.id.uuidString
        #expect(harness.tool(running: true).run(["profile", "--deactivate-all"]) == CommandLineTool.ExitCode.failure)
        #expect(harness.prefs.values[ProfileSwitching.automaticProfileKey] as? String == profile.id.uuidString)
    }

    // MARK: - C-6 Uzun hedef adı, abonelik adresleri

    @Test func exportToALongFileNameWorks() throws {
        let harness = try Harness()
        defer { harness.cleanup() }
        try harness.store.save(RuleDocument(rules: [Rule(process: identity("Tool"), action: .allow)]))
        let target = harness.folder.appendingPathComponent(String(repeating: "r", count: 230) + ".paravanrules")
        #expect(harness.tool().run(["export", target.path]) == 0, "\(harness.lines.all)")
        #expect(try RuleDocument.decode(Data(contentsOf: target)).rules.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: harness.folder.path).allSatisfy { !$0.hasSuffix(".tmp") })
    }

    @Test func embeddedLoopbackAndEmptyLabelSourcesAreRefused() {
        for text in [
            "https://[::127.0.0.1]/l", "https://[::10.0.0.1]/l", "https://[::8.8.8.8]/l", "https://[2002:7f00:1::]/l",
            "https://[2002:c0a8:101::1]/l", "https://[2002:a00:1::]/l", "https://localhost../l", "https://localhost.../l",
            "https://lists..example/l", "https://.example/l",
        ] {
            #expect(!Blocklist.isAcceptableSource(URL(string: text)!), "\(text)")
        }
        for text in ["https://[2002:5db8:d822::1]/l", "https://lists.example./l", "https://[2001:4860::8888]/l", "https://93.184.216.34/l"] {
            #expect(Blocklist.isAcceptableSource(URL(string: text)!), "\(text)")
        }
    }
}
