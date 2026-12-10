// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Test modeli: ayarlar ve kural belgesi geçici konumlarda; iş klasörleri yalnızca testin verdiği geçici klasörler.
@MainActor
private func makeLaunchJobModel() throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanLaunchJobs")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanLaunchJobs-\(UUID().uuidString)", isDirectory: true)
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
    return (model, defaults, folder)
}

/// Testin elle ilerlettiği saat.
@MainActor
private final class ManualClock {
    var now = Date()
}

@MainActor
private func writeJob(_ object: [String: Any], to folder: URL, name: String) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0).write(to: folder.appendingPathComponent(name))
}

@MainActor
private func makeProgram(_ name: String, in folder: URL) throws -> String {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(name)
    try Data("#!/usr/bin/false\n".utf8).write(to: url)
    return try #require(LaunchJobs.resolvedPath(url.path))
}

@MainActor
@Suite struct LaunchJobRowsTests {
    @Test func testModelsReadNoLaunchJobFoldersByDefault() async throws {
        let (model, defaults, folder) = try makeLaunchJobModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.launchJobWatch.folders == nil)
        #expect(model.launchJobRows(for: "/Applications/Tool.app/Contents/MacOS/Tool").isEmpty)
        await model.launchJobWatch.task?.value
        #expect(model.launchJobIndex.isEmpty)
        #expect(model.launchJobWatch.stamps == [])
    }

    @Test func rowsAreLocalizedPerKindAndAbsentWithoutAJob() async throws {
        let (model, defaults, folder) = try makeLaunchJobModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let user = folder.appendingPathComponent("UserAgents"), global = folder.appendingPathComponent("GlobalAgents")
        let daemons = folder.appendingPathComponent("Daemons"), programs = folder.appendingPathComponent("Programs")
        let agentTool = try makeProgram("agent-tool", in: programs)
        let sharedTool = try makeProgram("shared-tool", in: programs)
        let daemonTool = try makeProgram("daemon-tool", in: programs)
        let lonelyTool = try makeProgram("lonely-tool", in: programs)
        try writeJob(["Label": "test.agent", "Program": agentTool], to: user, name: "test.agent.plist")
        try writeJob(["Label": "test.shared", "ProgramArguments": [sharedTool, "--all"]], to: global, name: "test.shared.plist")
        try writeJob(["Label": "test.daemon", "Program": daemonTool], to: daemons, name: "test.daemon.plist")
        for number in 0..<4 { try writeJob(["Label": "test.many\(number)", "Program": sharedTool], to: user, name: "many\(number).plist") }
        model.launchJobWatch.folders = [
            LaunchJobs.Folder(url: user, kind: .userAgent), LaunchJobs.Folder(url: global, kind: .globalAgent), LaunchJobs.Folder(url: daemons, kind: .daemon),
        ]
        let clock = ManualClock()
        model.launchJobWatch.now = { clock.now }

        #expect(model.launchJobRows(for: agentTool).isEmpty) // ilk bakış taramayı başlatır
        await model.launchJobWatch.task?.value

        model.settings.language = .en
        #expect(model.launchJobRows(for: agentTool).map(\.text) == ["test.agent — launch agent of this user"])
        #expect(model.launchJobRows(for: daemonTool).map(\.text) == ["test.daemon — system launch daemon"])
        #expect(model.launchJobRows(for: agentTool).first?.help == (LaunchJobs.resolvedPath(user.path) ?? "") + "/test.agent.plist")
        #expect(model.launchJobRows(for: lonelyTool).isEmpty)
        #expect(model.launchJobRows(for: "/Applications/Tool.app/Contents/MacOS/Tool").isEmpty)

        // Aynı programı başlatan beş iş: en çok üç satır, kararlı sırada.
        let shared = model.launchJobRows(for: sharedTool)
        #expect(shared.map(\.text) == ["test.many0 — launch agent of this user", "test.many1 — launch agent of this user", "test.many2 — launch agent of this user"])
        #expect(Set(shared.map(\.id)).count == 3)

        model.settings.language = .tr
        #expect(model.launchJobRows(for: agentTool).map(\.text) == ["test.agent — bu kullanıcının başlatma aracısı"])
        #expect(model.launchJobRows(for: daemonTool).map(\.text) == ["test.daemon — sistem başlatma hizmeti"])
        model.settings.language = .ro
        #expect(model.launchJobRows(for: agentTool).map(\.text) == ["test.agent — agent de lansare al acestui utilizator"])

        // Yalnızca genel aracı kalınca tür metni değişir.
        try FileManager.default.removeItem(at: user)
        #expect(model.launchJobWatch.task == nil)
        clock.now = clock.now.addingTimeInterval(model.launchJobWatch.interval)
        _ = model.launchJobRows(for: sharedTool)
        await model.launchJobWatch.task?.value
        #expect(model.launchJobRows(for: sharedTool).map(\.text) == ["test.shared — agent de lansare pentru toți utilizatorii"])
    }

    @Test func aJobAddedLaterAppearsOnceTheIntervalPassed() async throws {
        let (model, defaults, folder) = try makeLaunchJobModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let user = folder.appendingPathComponent("UserAgents"), programs = folder.appendingPathComponent("Programs")
        let firstTool = try makeProgram("first-tool", in: programs)
        let laterTool = try makeProgram("later-tool", in: programs)
        try writeJob(["Label": "test.first", "Program": firstTool], to: user, name: "first.plist")
        let clock = ManualClock()
        model.settings.language = .en
        model.launchJobWatch.folders = [LaunchJobs.Folder(url: user, kind: .userAgent)]
        model.launchJobWatch.interval = 5
        model.launchJobWatch.now = { clock.now }

        _ = model.launchJobRows(for: firstTool)
        await model.launchJobWatch.task?.value
        #expect(model.launchJobRows(for: firstTool).count == 1)
        #expect(model.launchJobRows(for: laterTool).isEmpty)

        try writeJob(["Label": "test.later", "Program": laterTool], to: user, name: "later.plist")
        // Aralık dolmadan klasöre bakılmaz.
        clock.now = clock.now.addingTimeInterval(4)
        #expect(model.launchJobRows(for: laterTool).isEmpty)
        #expect(model.launchJobWatch.task == nil)

        clock.now = clock.now.addingTimeInterval(2)
        _ = model.launchJobRows(for: laterTool)
        let task = try #require(model.launchJobWatch.task)
        await task.value
        #expect(model.launchJobRows(for: laterTool).map(\.text) == ["test.later — launch agent of this user"])
        #expect(model.launchJobRows(for: firstTool).count == 1)

        // Klasör değişmediyse yeniden taranmaz: dizin aynı kalır.
        let stamps = model.launchJobWatch.stamps
        clock.now = clock.now.addingTimeInterval(10)
        _ = model.launchJobRows(for: laterTool)
        await model.launchJobWatch.task?.value
        #expect(model.launchJobWatch.stamps == stamps)
        #expect(model.launchJobRows(for: laterTool).count == 1)
    }
}
