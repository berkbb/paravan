// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import Testing
@testable import ParavanCore

/// Geçici klasörlerde üç iş klasörü ve sahte programlar; gerçek `~/Library` ya da `/Library` okunmaz.
private struct LaunchJobSandbox {
    let root: URL
    var user: URL { root.appendingPathComponent("UserAgents", isDirectory: true) }
    var global: URL { root.appendingPathComponent("GlobalAgents", isDirectory: true) }
    var daemons: URL { root.appendingPathComponent("Daemons", isDirectory: true) }
    var programs: URL { root.appendingPathComponent("Programs", isDirectory: true) }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanLaunchJobs-\(UUID().uuidString)", isDirectory: true)
        for folder in [user, global, daemons, programs] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    var folders: [LaunchJobs.Folder] {
        [LaunchJobs.Folder(url: user, kind: .userAgent), LaunchJobs.Folder(url: global, kind: .globalAgent), LaunchJobs.Folder(url: daemons, kind: .daemon)]
    }

    /// Sahte yürütülebilir dosya; dönen yol çözülmemiş yoldur.
    func program(_ name: String) throws -> String {
        let url = programs.appendingPathComponent(name)
        try Data("#!/usr/bin/false\n".utf8).write(to: url)
        return url.path
    }

    func write(_ object: Any, to folder: URL, name: String, format: PropertyListSerialization.PropertyListFormat = .xml) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: object, format: format, options: 0)
        try data.write(to: folder.appendingPathComponent(name))
    }

    func writeRaw(_ data: Data, to folder: URL, name: String) throws {
        try data.write(to: folder.appendingPathComponent(name))
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

private func resolved(_ path: String) -> String {
    LaunchJobs.resolvedPath(path) ?? path
}

private func isSingleCleanLine(_ text: String) -> Bool {
    !text.unicodeScalars.contains { scalar in
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator, .format: true
        default: false
        }
    }
}

@Suite struct LaunchJobsTests {
    @Test func programAndProgramArgumentsFormsAreRead() throws {
        let sandbox = try LaunchJobSandbox()
        defer { sandbox.remove() }
        let first = try sandbox.program("first-tool")
        let second = try sandbox.program("second-tool")
        let third = try sandbox.program("third-tool")
        try sandbox.write(["Label": "test.program", "Program": first], to: sandbox.user, name: "test.program.plist")
        try sandbox.write(["Label": "test.arguments", "ProgramArguments": [second, "--flag"]], to: sandbox.user, name: "test.arguments.plist")
        // `Program` varsa `ProgramArguments`ın ilk öğesi yalnızca argv[0]'dır.
        try sandbox.write(["Label": "test.both", "Program": third, "ProgramArguments": [first]], to: sandbox.user, name: "test.both.plist", format: .binary)
        let index = LaunchJobIndex(LaunchJobs.scan(sandbox.folders))
        #expect(index.jobs(forExecutable: resolved(first)).map(\.label) == ["test.program"])
        #expect(index.jobs(forExecutable: resolved(second)).map(\.label) == ["test.arguments"])
        #expect(index.jobs(forExecutable: resolved(third)).map(\.label) == ["test.both"])
        let job = try #require(index.jobs(forExecutable: resolved(first)).first)
        #expect(job.kind == .userAgent && job.plistPath == resolved(sandbox.user.path) + "/test.program.plist")
        #expect(job.programPath == resolved(first))
    }

    @Test func relativeMissingAndMalformedProgramPathsAreIgnored() throws {
        let sandbox = try LaunchJobSandbox()
        defer { sandbox.remove() }
        let tool = try sandbox.program("tool")
        try sandbox.write(["Label": "relative", "Program": "tool"], to: sandbox.user, name: "relative.plist")
        try sandbox.write(["Label": "dot", "ProgramArguments": ["./tool"]], to: sandbox.user, name: "dot.plist")
        try sandbox.write(["Label": "tilde", "Program": "~/tool"], to: sandbox.user, name: "tilde.plist")
        try sandbox.write(["Label": "missing", "Program": sandbox.programs.appendingPathComponent("absent").path], to: sandbox.user, name: "missing.plist")
        try sandbox.write(["Label": "nul", "Program": tool + "\u{0}/../../bin/sh"], to: sandbox.user, name: "nul.plist", format: .binary)
        try sandbox.write(["Label": "long", "Program": "/" + String(repeating: "a/", count: 2_000)], to: sandbox.user, name: "long.plist")
        #expect(LaunchJobs.scan(sandbox.folders).isEmpty)
        #expect(LaunchJobs.resolvedPath(tool + "\u{0}x") == nil && LaunchJobs.resolvedPath("tool") == nil && LaunchJobs.resolvedPath("") == nil)
        #expect(LaunchJobs.resolvedPath(tool) != nil)
    }

    @Test func symlinkedProgramMatchesTheResolvedExecutable() throws {
        let sandbox = try LaunchJobSandbox()
        defer { sandbox.remove() }
        let target = try sandbox.program("real-tool")
        let link = sandbox.programs.appendingPathComponent("linked-tool").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)
        try sandbox.write(["Label": "test.linked", "Program": link], to: sandbox.daemons, name: "test.linked.plist")
        let index = LaunchJobIndex(LaunchJobs.scan(sandbox.folders))
        // Sistemin verdiği yürütülebilir dosya yolu gerçek yoldur (`/private/var/…`); eşleşme tam eşitliktir.
        let real = try #require(LaunchJobs.resolvedPath(target))
        #expect(!real.contains("linked-tool"))
        #expect(index.jobs(forExecutable: real).map(\.label) == ["test.linked"])
        #expect(index.jobs(forExecutable: link).isEmpty)
        #expect(index.jobs(forExecutable: real + "x").isEmpty && index.jobs(forExecutable: sandbox.programs.path).isEmpty)
    }

    @Test func kindFollowsTheFolderAndLabelFallsBackToTheFileName() throws {
        let sandbox = try LaunchJobSandbox()
        defer { sandbox.remove() }
        let user = try sandbox.program("user-tool")
        let global = try sandbox.program("global-tool")
        let daemon = try sandbox.program("daemon-tool")
        let numbered = try sandbox.program("numbered-tool")
        let blank = try sandbox.program("blank-tool")
        try sandbox.write(["Program": user], to: sandbox.user, name: "com.example.user.plist")
        try sandbox.write(["Label": "test.global", "Program": global], to: sandbox.global, name: "global.plist")
        try sandbox.write(["Label": "test.daemon", "Program": daemon], to: sandbox.daemons, name: "daemon.plist")
        try sandbox.write(["Label": 42, "Program": numbered], to: sandbox.global, name: "numbered.job.plist")
        try sandbox.write(["Label": " \n\t\u{200B}\u{202E} ", "Program": blank], to: sandbox.daemons, name: "blank.plist")
        let index = LaunchJobIndex(LaunchJobs.scan(sandbox.folders))
        #expect(index.jobs(forExecutable: resolved(user)).map(\.label) == ["com.example.user"])
        #expect(index.jobs(forExecutable: resolved(user)).first?.kind == .userAgent)
        #expect(index.jobs(forExecutable: resolved(global)).first?.kind == .globalAgent)
        #expect(index.jobs(forExecutable: resolved(daemon)).first?.kind == .daemon)
        #expect(index.jobs(forExecutable: resolved(numbered)).map(\.label) == ["numbered.job"])
        #expect(index.jobs(forExecutable: resolved(blank)).map(\.label) == ["blank"])
    }

    @Test func standardFoldersAreTheThreeLaunchdFolders() {
        let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
        let folders = LaunchJobs.standardFolders(home: home)
        #expect(folders.map(\.kind) == [.userAgent, .globalAgent, .daemon])
        #expect(folders.map(\.url.path) == ["/Users/example/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"])
    }

    @Test func programsInSystemFoldersAreIgnored() throws {
        let sandbox = try LaunchJobSandbox()
        defer { sandbox.remove() }
        try sandbox.write(["Label": "shell", "ProgramArguments": ["/bin/sh", "-c", "echo hello"]], to: sandbox.user, name: "shell.plist")
        try sandbox.write(["Label": "env", "Program": "/usr/bin/env"], to: sandbox.global, name: "env.plist")
        try sandbox.write(["Label": "libexec", "Program": "/usr/libexec/PlistBuddy"], to: sandbox.daemons, name: "libexec.plist")
        // Sistem klasörüne çıkan bir bağ da yok sayılır (çözülmüş yola bakılır).
        let link = sandbox.programs.appendingPathComponent("my-shell").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "/bin/zsh")
        try sandbox.write(["Label": "linked-shell", "Program": link], to: sandbox.user, name: "linked-shell.plist")
        #expect(LaunchJobs.scan(sandbox.folders).isEmpty)
        #expect(LaunchJobs.isSystemPath("/System/Library/CoreServices/x") && LaunchJobs.isSystemPath("/sbin/ping"))
        #expect(!LaunchJobs.isSystemPath("/usr/local/bin/tool") && !LaunchJobs.isSystemPath("/Applications/Tool.app/Contents/MacOS/Tool"))
    }

    @Test func hostileFilesAreSkippedWithoutCrashing() throws {
        let sandbox = try LaunchJobSandbox()
        defer { sandbox.remove() }
        let tool = try sandbox.program("tool")
        let valid: [String: Any] = ["Label": "test.valid", "Program": tool]
        let folder = sandbox.user
        try sandbox.writeRaw(Data([0xFF, 0x00, 0xFE, 0x41, 0x0A]), to: folder, name: "garbage.plist")
        try sandbox.writeRaw(Data("<?xml version=\"1.0\"?><plist><dict><key>Program</key>".utf8), to: folder, name: "truncated.plist")
        try sandbox.writeRaw(Data(), to: folder, name: "empty.plist")
        try sandbox.write([tool], to: folder, name: "array-root.plist")
        try sandbox.write("just a string", to: folder, name: "string-root.plist")
        try sandbox.write(["Label": "number", "Program": 7], to: folder, name: "program-number.plist")
        try sandbox.write(["Label": "dict", "Program": ["path": tool]], to: folder, name: "program-dict.plist")
        try sandbox.write(["Label": "arguments-string", "ProgramArguments": tool], to: folder, name: "arguments-string.plist")
        try sandbox.write(["Label": "arguments-empty", "ProgramArguments": [String]()], to: folder, name: "arguments-empty.plist")
        try sandbox.write(["Label": "arguments-number", "ProgramArguments": [1, tool]], to: folder, name: "arguments-number.plist")
        // Türü yanlış `Program`, `ProgramArguments` ile kurtarılmaz.
        try sandbox.write(["Label": "mixed", "Program": false, "ProgramArguments": [tool]], to: folder, name: "mixed.plist")
        // Sınırı aşan, ama başka açıdan geçerli bir plist.
        try sandbox.write(["Label": String(repeating: "x", count: LaunchJobs.maxFileSize), "Program": tool], to: folder, name: "huge.plist")
        // Doğru içerik ama yanlış uzantı.
        try sandbox.write(valid, to: folder, name: "valid.txt")
        try sandbox.write(valid, to: folder, name: "valid.plist.bak")
        // `.plist` adlı dizin, dizine giden bağ, kırık bağ, FIFO (okuma takılmamalı).
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("directory.plist"), withIntermediateDirectories: true)
        try sandbox.write(valid, to: folder.appendingPathComponent("directory.plist"), name: "nested.plist")
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("dirlink.plist").path, withDestinationPath: sandbox.programs.path)
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("dangling.plist").path, withDestinationPath: sandbox.root.appendingPathComponent("nowhere").path)
        #expect(mkfifo(folder.appendingPathComponent("fifo.plist").path, 0o600) == 0)
        #expect(LaunchJobs.scan(sandbox.folders).isEmpty)
        #expect(LaunchJobs.boundedContents(of: folder.appendingPathComponent("fifo.plist").path, limit: 1_024) == nil)
        #expect(LaunchJobs.job(from: Data(), fileName: "x", plistPath: "/x.plist", kind: .userAgent) == nil)

        // Düzenli bir dosyaya giden bağ izlenir.
        let outside = sandbox.root.appendingPathComponent("outside.plist")
        try PropertyListSerialization.data(fromPropertyList: valid, format: .xml, options: 0).write(to: outside)
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("linked.plist").path, withDestinationPath: outside.path)
        let jobs = LaunchJobs.scan(sandbox.folders)
        #expect(jobs.map(\.label) == ["test.valid"])
        #expect(jobs.first?.plistPath == resolved(folder.path) + "/linked.plist")
    }

    @Test func labelsAreCleanedAndBounded() throws {
        let sandbox = try LaunchJobSandbox()
        defer { sandbox.remove() }
        let tool = try sandbox.program("tool")
        let other = try sandbox.program("other")
        let hostile = "evil\nlabel\r\u{0007}\u{001B}[31m\u{202E}gnp.exe\u{2028}" + String(repeating: "A", count: 100_000)
        try sandbox.write(["Label": hostile, "Program": tool], to: sandbox.user, name: "hostile.plist")
        // Satır sonu içeren dosya adı da (etiket yoksa görünen ad olur) temizlenir.
        try sandbox.write(["Program": other], to: sandbox.user, name: "line\nbreak\u{0007}.plist")
        let index = LaunchJobIndex(LaunchJobs.scan(sandbox.folders))
        let job = try #require(index.jobs(forExecutable: resolved(tool)).first)
        #expect(job.label.count <= LaunchJobs.maxLabelLength)
        #expect(isSingleCleanLine(job.label))
        #expect(job.label.hasPrefix("evil label"))
        let named = try #require(index.jobs(forExecutable: resolved(other)).first)
        #expect(named.label == "line break")
        #expect(isSingleCleanLine(named.plistDisplayPath) && named.plistPath.contains("\n"))
    }

    @Test func fileCountLimitIsHonoured() throws {
        let sandbox = try LaunchJobSandbox()
        defer { sandbox.remove() }
        for number in 0..<6 {
            let tool = try sandbox.program("tool-\(number)")
            try sandbox.write(["Label": "test.job\(number)", "Program": tool], to: sandbox.user, name: "job\(number).plist")
        }
        #expect(LaunchJobs.scan(sandbox.folders, fileLimit: 2).count == 2)
        #expect(LaunchJobs.scan(sandbox.folders, fileLimit: 0).isEmpty)
        #expect(LaunchJobs.scan(sandbox.folders).count == 6)
    }

    @Test func severalJobsForOneProgramComeInStableOrder() throws {
        let sandbox = try LaunchJobSandbox()
        defer { sandbox.remove() }
        let tool = try sandbox.program("shared-tool")
        try sandbox.write(["Label": "test.zeta", "Program": tool], to: sandbox.daemons, name: "zeta.plist")
        try sandbox.write(["Label": "test.beta", "Program": tool], to: sandbox.user, name: "beta.plist")
        try sandbox.write(["Label": "test.alpha", "ProgramArguments": [tool, "--x"]], to: sandbox.user, name: "alpha.plist")
        try sandbox.write(["Label": "test.alpha", "Program": tool], to: sandbox.user, name: "alpha-copy.plist")
        try sandbox.write(["Label": "test.gamma", "Program": tool], to: sandbox.global, name: "gamma.plist")
        let first = LaunchJobIndex(LaunchJobs.scan(sandbox.folders)).jobs(forExecutable: resolved(tool))
        #expect(first.map(\.label) == ["test.alpha", "test.alpha", "test.beta", "test.gamma", "test.zeta"])
        #expect(first.map(\.kind) == [.userAgent, .userAgent, .userAgent, .globalAgent, .daemon])
        #expect(first[0].plistPath.hasSuffix("alpha-copy.plist") && first[1].plistPath.hasSuffix("alpha.plist"))
        #expect(LaunchJobIndex(LaunchJobs.scan(sandbox.folders)).jobs(forExecutable: resolved(tool)) == first)
    }

    @Test func folderStampsChangeWhenAFileIsAdded() throws {
        let sandbox = try LaunchJobSandbox()
        defer { sandbox.remove() }
        let missing = LaunchJobs.Folder(url: sandbox.root.appendingPathComponent("absent"), kind: .daemon)
        let before = LaunchJobs.folderStamps(sandbox.folders + [missing])
        #expect(before.count == 4 && before[3] == nil && before[0] != nil)
        try sandbox.write(["Label": "test.new", "Program": "/Applications/None"], to: sandbox.user, name: "new.plist")
        let after = LaunchJobs.folderStamps(sandbox.folders + [missing])
        #expect(after[0] != before[0] && after[1] == before[1])
    }
}
