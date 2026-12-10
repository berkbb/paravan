// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Geçici klasörde iş klasörleri, sahte program ve sahte launchd kayıt dosyaları; gerçek `/private/var/db` ya da
/// `~/Library` okunmaz.
private struct DetailSandbox {
    let root: URL
    var agents: URL { root.appendingPathComponent("Agents", isDirectory: true) }
    var daemons: URL { root.appendingPathComponent("Daemons", isDirectory: true) }
    var overrides: LaunchJobs.OverrideFiles {
        LaunchJobs.OverrideFiles(system: root.appendingPathComponent("disabled.plist"), user: root.appendingPathComponent("disabled.501.plist"))
    }

    let program: String

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanLaunchDetails-\(UUID().uuidString)", isDirectory: true)
        for folder in [root.appendingPathComponent("Agents"), root.appendingPathComponent("Daemons")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let url = root.appendingPathComponent("tool")
        try Data("#!/usr/bin/false\n".utf8).write(to: url)
        program = url.path
    }

    var folders: [LaunchJobs.Folder] {
        [LaunchJobs.Folder(url: agents, kind: .userAgent), LaunchJobs.Folder(url: daemons, kind: .daemon)]
    }

    func plist(_ object: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
    }

    /// İş sözlüğüne programı ekleyip veriden okur.
    func job(_ keys: [String: Any], kind: LaunchJob.Kind = .userAgent, overrides: LaunchJobs.Overrides = .none) throws -> LaunchJob? {
        var object = keys
        object["Program"] = program
        return LaunchJobs.job(from: try plist(object), fileName: "test.job", plistPath: "/test.job.plist", kind: kind, overrides: overrides)
    }

    func write(_ object: Any, to url: URL) throws {
        try plist(object).write(to: url)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

@Suite struct LaunchJobDetailsTests {
    @Test func triggersFollowTheirPriority() throws {
        let sandbox = try DetailSandbox()
        defer { sandbox.remove() }
        let cases: [([String: Any], LaunchJob.Trigger?)] = [
            (["KeepAlive": true, "Sockets": ["Listener": ["SockServiceName": "8080"]]], .keepAlive),
            (["KeepAlive": ["SuccessfulExit": false], "RunAtLoad": true, "StartInterval": 60], .keepAlive),
            (["KeepAlive": [String: Any]()], .keepAlive),
            (["OnDemand": false, "MachServices": ["test.service": true]], .keepAlive),
            (["OnDemand": true], nil),
            (["KeepAlive": false, "RunAtLoad": true], .atStart),
            (["RunAtLoad": true, "StartInterval": 300, "WatchPaths": ["/tmp/x"]], .atStart),
            (["RunAtLoad": false, "StartInterval": 300], .scheduled),
            (["StartCalendarInterval": ["Hour": 3, "Minute": 0]], .scheduled),
            (["StartCalendarInterval": [["Weekday": 1], ["Weekday": 4]], "LaunchEvents": ["test": [String: Any]()]], .scheduled),
            (["Sockets": ["Listener": [String: Any]()]], .onDemand),
            (["MachServices": ["test.service": true]], .onDemand),
            (["WatchPaths": ["/tmp/watched"]], .onDemand),
            (["QueueDirectories": ["/tmp/queue"]], .onDemand),
            (["StartOnMount": true], .onDemand),
            (["LaunchEvents": ["com.apple.notifyd.matching": [String: Any]()]], .onDemand),
            (["StartOnMount": false], nil),
            ([:], nil),
        ]
        for (keys, expected) in cases {
            let job = try #require(try sandbox.job(keys))
            #expect(job.trigger == expected, "\(keys.keys.sorted())")
        }
    }

    @Test func wrongValueTypesCountAsAbsent() throws {
        let sandbox = try DetailSandbox()
        defer { sandbox.remove() }
        let wrong: [[String: Any]] = [
            ["KeepAlive": 1], ["KeepAlive": "true"], ["KeepAlive": [true]], ["OnDemand": 0], ["OnDemand": "NO"],
            ["RunAtLoad": 1], ["RunAtLoad": "YES"], ["RunAtLoad": [true]],
            ["StartInterval": "60"], ["StartInterval": true], ["StartInterval": 1.5], ["StartCalendarInterval": "daily"], ["StartCalendarInterval": 3],
            ["Sockets": ["a"]], ["Sockets": "a"], ["MachServices": "test.service"], ["MachServices": ["test.service"]],
            ["WatchPaths": "/tmp/watched"], ["WatchPaths": ["a": 1]], ["QueueDirectories": "/tmp/queue"], ["StartOnMount": 1], ["StartOnMount": "true"],
            ["LaunchEvents": ["x"]], ["LaunchEvents": 7],
            ["Disabled": 1], ["Disabled": "true"], ["Disabled": [true]],
        ]
        for keys in wrong {
            let job = try #require(try sandbox.job(keys), "\(keys.keys.sorted())")
            #expect(job.trigger == nil && !job.isDisabled, "\(keys.keys.sorted())")
        }
        // Türü yanlış bir üst öncelikli anahtar, doğru türdeki alt öncelikli anahtarı gölgelemez.
        #expect(try sandbox.job(["KeepAlive": 1, "RunAtLoad": true])?.trigger == .atStart)
        #expect(try sandbox.job(["RunAtLoad": "YES", "StartInterval": 60])?.trigger == .scheduled)
        #expect(LaunchJobs.boolean(NSNumber(value: 1)) == nil && LaunchJobs.boolean(true) == true && LaunchJobs.boolean(nil) == nil)
        #expect(LaunchJobs.integer(NSNumber(value: 60)) && !LaunchJobs.integer(true) && !LaunchJobs.integer(2.5) && !LaunchJobs.integer("60"))
    }

    @Test func overridesWinOverTheDisabledKeyInBothDirections() throws {
        let sandbox = try DetailSandbox()
        defer { sandbox.remove() }
        let disabledValues: [Bool?] = [true, false, nil]
        let overrideValues: [Bool?] = [true, false, nil]
        for kind in [LaunchJob.Kind.daemon, .userAgent, .globalAgent] {
            for disabled in disabledValues {
                for override in overrideValues {
                    var own: [String: Bool] = [:]
                    if let override { own["test.job"] = override }
                    // Öbür alanın dosyasında ters kayıt: işe yalnızca kendi alanının kaydı uygulanır.
                    let other: [String: Bool] = ["test.job": !(override ?? disabled ?? false)]
                    let overrides = kind == .daemon ? LaunchJobs.Overrides(system: own, user: other) : LaunchJobs.Overrides(system: other, user: own)
                    var keys: [String: Any] = ["Label": "test.job"]
                    if let disabled { keys["Disabled"] = disabled }
                    let job = try #require(try sandbox.job(keys, kind: kind, overrides: overrides))
                    #expect(job.isDisabled == (override ?? (disabled == true)), "\(kind) Disabled=\(String(describing: disabled)) override=\(String(describing: override))")
                }
            }
        }
    }

    @Test func eachKindReadsItsOwnOverrideFile() throws {
        let sandbox = try DetailSandbox()
        defer { sandbox.remove() }
        try sandbox.write(["Label": "test.agent", "Program": sandbox.program, "Disabled": true], to: sandbox.agents.appendingPathComponent("agent.plist"))
        try sandbox.write(["Label": "test.daemon", "Program": sandbox.program], to: sandbox.daemons.appendingPathComponent("daemon.plist"))
        try sandbox.write(["test.daemon": true, "test.agent": true], to: sandbox.overrides.system)
        try sandbox.write(["test.agent": false, "test.daemon": false], to: sandbox.overrides.user)
        let jobs = LaunchJobs.scan(sandbox.folders, overrideFiles: sandbox.overrides)
        #expect(jobs.map(\.label) == ["test.agent", "test.daemon"])
        #expect(jobs.map(\.isDisabled) == [false, true])
        // Kayıt dosyası verilmezse yalnızca `Disabled` anahtarı sayılır.
        #expect(LaunchJobs.scan(sandbox.folders).map(\.isDisabled) == [true, false])
    }

    @Test func malformedOrUnreadableOverrideFilesMeanNoOverride() throws {
        let sandbox = try DetailSandbox()
        defer { sandbox.remove() }
        try sandbox.write(["Label": "test.agent", "Program": sandbox.program, "Disabled": true], to: sandbox.agents.appendingPathComponent("agent.plist"))
        try sandbox.write(["Label": "test.daemon", "Program": sandbox.program], to: sandbox.daemons.appendingPathComponent("daemon.plist"))
        let files = sandbox.overrides
        let expectedWithoutOverride = [true, false]
        func states() -> [Bool] { LaunchJobs.scan(sandbox.folders, overrideFiles: files).map(\.isDisabled) }

        // Dosya yok.
        #expect(states() == expectedWithoutOverride)
        // Çözümlenemeyen, kökü sözlük olmayan, boş dosyalar.
        try Data([0xFF, 0x00, 0xFE]).write(to: files.user)
        try sandbox.write([["test.daemon": true]], to: files.system)
        #expect(states() == expectedWithoutOverride)
        try Data().write(to: files.user)
        try sandbox.write("test.daemon", to: files.system)
        #expect(states() == expectedWithoutOverride)
        // Sınırı aşan, ama başka açıdan geçerli dosyalar (sonuna boşluk eklenmiş plist).
        let padding = Data(repeating: 0x20, count: LaunchJobs.maxFileSize)
        let oversizedUser = try sandbox.plist(["test.agent": false]) + padding
        #expect((try PropertyListSerialization.propertyList(from: oversizedUser, format: nil) as? [String: Bool]) == ["test.agent": false])
        try oversizedUser.write(to: files.user)
        try (try sandbox.plist(["test.daemon": true]) + padding).write(to: files.system)
        #expect(states() == expectedWithoutOverride)
        // Dizin ve kırık bağ okunmaz (FIFO'yu aynı okuyucu için `LaunchJobsTests` sınar).
        try FileManager.default.removeItem(at: files.user)
        try FileManager.default.removeItem(at: files.system)
        try FileManager.default.createDirectory(at: files.user, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: files.system.path, withDestinationPath: sandbox.root.appendingPathComponent("nowhere").path)
        #expect(states() == expectedWithoutOverride)
        try FileManager.default.removeItem(at: files.user)
        try FileManager.default.removeItem(at: files.system)

        // Yalnızca String → Boolean girdileri sayılır; diğerleri yok sayılır, dosyanın geri kalanı geçerli kalır.
        try sandbox.write(["test.agent": 0, "test.daemon": "true", "other": ["nested": true]], to: files.user)
        try sandbox.write(["test.daemon": 1, "test.agent": [false]], to: files.system)
        #expect(states() == expectedWithoutOverride)
        try sandbox.write(["test.agent": false, "noise": "yes", "count": 3], to: files.user)
        try sandbox.write(["test.daemon": true, "noise": ["a"]], to: files.system)
        #expect(states() == [false, true])
    }

    @Test func hostileLabelsMatchOnlyByExactBytesAndStayHidden() throws {
        let sandbox = try DetailSandbox()
        defer { sandbox.remove() }
        let hostile = "evil\nlabel\r\u{0007}\u{001B}[31m\u{202E}gnp.exe"
        let overrides = LaunchJobs.Overrides(system: [:], user: [hostile: true])
        let job = try #require(try sandbox.job(["Label": hostile], overrides: overrides))
        #expect(job.isDisabled)
        #expect(job.label.hasPrefix("evil label") && !job.label.contains("\n") && !job.label.contains("\u{001B}"))
        // Temizlenmiş görünen ad kayıtta aranmaz.
        #expect(try sandbox.job(["Label": hostile], overrides: LaunchJobs.Overrides(system: [:], user: [job.label: true]))?.isDisabled == false)

        // Unicode'ca eşdeğer ama baytları farklı ad eşleşmez (launchd de bayt bayt karşılaştırır).
        let composed = "test.caf\u{E9}", decomposed = "test.cafe\u{301}"
        #expect(composed == decomposed)
        #expect(try sandbox.job(["Label": decomposed], overrides: LaunchJobs.Overrides(system: [:], user: [composed: true]))?.isDisabled == false)
        #expect(try sandbox.job(["Label": composed], overrides: LaunchJobs.Overrides(system: [:], user: [composed: true]))?.isDisabled == true)
        // Dosyada ikisi birden varsa ikisi de ayrı kalır (Swift sözlüğünde ikisi aynı anahtar olurdu; dosya elle yazılır).
        let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict>"
            + "<key>\(composed)</key><true/><key>\(decomposed)</key><false/></dict></plist>"
        try Data(xml.utf8).write(to: sandbox.overrides.user)
        let read = LaunchJobs.Overrides.read(sandbox.overrides)
        #expect(try sandbox.job(["Label": composed], overrides: read)?.isDisabled == true)
        #expect(try sandbox.job(["Label": decomposed, "Disabled": true], overrides: read)?.isDisabled == false)

        // Sınırı aşan ham ad kayıtta aranmaz; yalnızca `Disabled` sayılır.
        let long = String(repeating: "a", count: LaunchJobs.maxRawLabelLength + 1)
        let longOverrides = LaunchJobs.Overrides(system: [:], user: [long: true])
        let longJob = try #require(try sandbox.job(["Label": long], overrides: longOverrides))
        #expect(!longJob.isDisabled && longJob.label.count <= LaunchJobs.maxLabelLength)
        #expect(try sandbox.job(["Label": long, "Disabled": true], overrides: LaunchJobs.Overrides(system: [:], user: [long: false]))?.isDisabled == true)
        // `Label` metin değilse kayda bakılmaz (görünen ad dosya adıdır).
        #expect(try sandbox.job(["Label": 42], overrides: LaunchJobs.Overrides(system: [:], user: ["test.job": true, "42": true]))?.isDisabled == false)
    }

    @Test func standardOverrideFilesAreLaunchdsTwoFiles() {
        let files = LaunchJobs.OverrideFiles.standard(uid: 501)
        #expect(files.system.path == "/private/var/db/com.apple.xpc.launchd/disabled.plist")
        #expect(files.user.path == "/private/var/db/com.apple.xpc.launchd/disabled.501.plist")
    }

    @Test func stampsChangeWhenAnOverrideFileChanges() throws {
        let sandbox = try DetailSandbox()
        defer { sandbox.remove() }
        let files = sandbox.overrides
        #expect(LaunchJobs.stamps(sandbox.folders, overrideFiles: nil) == LaunchJobs.folderStamps(sandbox.folders))
        let missing = LaunchJobs.stamps(sandbox.folders, overrideFiles: files)
        #expect(missing.count == 4 && missing[2] == nil && missing[3] == nil)

        try sandbox.write(["test.job": true], to: files.user)
        try sandbox.write(["test.job": true], to: files.system)
        let earlier = Date(timeIntervalSinceNow: -120)
        for url in [files.user, files.system] { try FileManager.default.setAttributes([.modificationDate: earlier], ofItemAtPath: url.path) }
        let before = LaunchJobs.stamps(sandbox.folders, overrideFiles: files)
        #expect(before[2] != nil && before[3] != nil)
        #expect(LaunchJobs.stamps(sandbox.folders, overrideFiles: files) == before)

        try sandbox.write(["test.job": false], to: files.user)
        let after = LaunchJobs.stamps(sandbox.folders, overrideFiles: files)
        #expect(after[3] != before[3] && after[2] == before[2] && Array(after[0..<2]) == Array(before[0..<2]))
    }
}
