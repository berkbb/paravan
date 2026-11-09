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
