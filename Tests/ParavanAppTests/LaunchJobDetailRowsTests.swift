// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Test modeli: ayarlar ve kural belgesi geçici konumlarda; iş klasörleri ve launchd kayıt dosyaları yalnızca testin
/// verdiği geçici dosyalar.
@MainActor
private func makeDetailModel() throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanLaunchJobDetails")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanLaunchJobDetails-\(UUID().uuidString)", isDirectory: true)
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
    return (model, defaults, folder)
}

@MainActor
private final class DetailClock {
    var now = Date()
}

@MainActor
private func writePlist(_ object: Any, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0).write(to: url)
}

@MainActor
private func makeTool(_ name: String, in folder: URL) throws -> String {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(name)
    try Data("#!/usr/bin/false\n".utf8).write(to: url)
    return try #require(LaunchJobs.resolvedPath(url.path))
}

@MainActor
@Suite struct LaunchJobDetailRowsTests {
    @Test func testModelsReadNoOverrideFilesByDefault() async throws {
        let (model, defaults, folder) = try makeDetailModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.launchJobWatch.overrideFiles == nil)
        _ = model.launchJobRows(for: "/Applications/Tool.app/Contents/MacOS/Tool")
        await model.launchJobWatch.task?.value
        #expect(model.launchJobWatch.stamps == [])
    }

    @Test func rowsNameTheTriggerAndTheDisabledStateInEachLanguage() async throws {
        let (model, defaults, folder) = try makeDetailModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let agents = folder.appendingPathComponent("Agents"), daemons = folder.appendingPathComponent("Daemons")
        let programs = folder.appendingPathComponent("Programs")
        let loginTool = try makeTool("login-tool", in: programs)
        let bootTool = try makeTool("boot-tool", in: programs)
        let keptTool = try makeTool("kept-tool", in: programs)
        let scheduledTool = try makeTool("scheduled-tool", in: programs)
        let socketTool = try makeTool("socket-tool", in: programs)
        let plainTool = try makeTool("plain-tool", in: programs)
        let offTool = try makeTool("off-tool", in: programs)
        try writePlist(["Label": "test.login", "Program": loginTool, "RunAtLoad": true], to: agents.appendingPathComponent("login.plist"))
        try writePlist(["Label": "test.boot", "Program": bootTool, "RunAtLoad": true], to: daemons.appendingPathComponent("boot.plist"))
        try writePlist(["Label": "test.kept", "Program": keptTool, "KeepAlive": true, "Sockets": ["Listener": [String: Any]()]], to: daemons.appendingPathComponent("kept.plist"))
        try writePlist(["Label": "test.scheduled", "Program": scheduledTool, "StartInterval": 3600], to: agents.appendingPathComponent("scheduled.plist"))
        try writePlist(["Label": "test.socket", "Program": socketTool, "MachServices": ["test.socket": true]], to: agents.appendingPathComponent("socket.plist"))
        try writePlist(["Label": "test.plain", "Program": plainTool], to: agents.appendingPathComponent("plain.plist"))
        try writePlist(["Label": "test.off", "Program": offTool, "Disabled": true], to: daemons.appendingPathComponent("off.plist"))
        let overrides = LaunchJobs.OverrideFiles(system: folder.appendingPathComponent("disabled.plist"), user: folder.appendingPathComponent("disabled.501.plist"))
        try writePlist(["test.login": true], to: overrides.user)
        model.launchJobWatch.folders = [LaunchJobs.Folder(url: agents, kind: .userAgent), LaunchJobs.Folder(url: daemons, kind: .daemon)]
        model.launchJobWatch.overrideFiles = overrides
        let clock = DetailClock()
        model.launchJobWatch.now = { clock.now }
        _ = model.launchJobRows(for: loginTool)
        await model.launchJobWatch.task?.value

        func text(_ tool: String) -> String? { model.launchJobRows(for: tool).first?.text }
        model.settings.language = .en
        #expect(text(loginTool) == "test.login — launch agent of this user · starts at login · disabled")
        #expect(text(bootTool) == "test.boot — system launch daemon · starts at system startup")
        #expect(text(keptTool) == "test.kept — system launch daemon · kept running")
        #expect(text(scheduledTool) == "test.scheduled — launch agent of this user · runs on a schedule")
        #expect(text(socketTool) == "test.socket — launch agent of this user · starts on demand")
        #expect(text(plainTool) == "test.plain — launch agent of this user")
        #expect(text(offTool) == "test.off — system launch daemon · disabled")

        model.settings.language = .tr
        #expect(text(loginTool) == "test.login — bu kullanıcının başlatma aracısı · oturum açılışında başlar · devre dışı bırakılmış")
        #expect(text(bootTool) == "test.boot — sistem başlatma hizmeti · sistem açılışında başlar")
        #expect(text(offTool) == "test.off — sistem başlatma hizmeti · devre dışı bırakılmış")

        model.settings.language = .ro
        #expect(text(loginTool) == "test.login — agent de lansare al acestui utilizator · pornește la autentificare · dezactivat")
        #expect(text(keptTool) == "test.kept — daemon de lansare al sistemului · rulează permanent")

        // Hiçbir metin işin etkin ya da çalışıyor olduğunu söylemez.
        model.settings.language = .en
        for tool in [loginTool, bootTool, keptTool, scheduledTool, socketTool, plainTool, offTool] {
            let row = try #require(text(tool)).lowercased()
            #expect(!row.contains("enabled") && !row.contains("active") && !row.contains("running now"))
        }
    }

    @Test func aChangedOverrideFileIsNoticedOnceTheIntervalPassed() async throws {
        let (model, defaults, folder) = try makeDetailModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let daemons = folder.appendingPathComponent("Daemons")
        let tool = try makeTool("daemon-tool", in: folder.appendingPathComponent("Programs"))
        try writePlist(["Label": "test.daemon", "Program": tool], to: daemons.appendingPathComponent("daemon.plist"))
        let overrides = LaunchJobs.OverrideFiles(system: folder.appendingPathComponent("disabled.plist"), user: folder.appendingPathComponent("disabled.501.plist"))
        try writePlist(["test.daemon": false], to: overrides.system)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -120)], ofItemAtPath: overrides.system.path)
        let clock = DetailClock()
        model.settings.language = .en
        model.launchJobWatch.folders = [LaunchJobs.Folder(url: daemons, kind: .daemon)]
        model.launchJobWatch.overrideFiles = overrides
        model.launchJobWatch.now = { clock.now }

        _ = model.launchJobRows(for: tool)
        await model.launchJobWatch.task?.value
        #expect(model.launchJobRows(for: tool).map(\.text) == ["test.daemon — system launch daemon"])

        // Yalnızca kayıt dosyası değişir; klasör aynı kalır.
        try writePlist(["test.daemon": true], to: overrides.system)
        clock.now = clock.now.addingTimeInterval(model.launchJobWatch.interval)
        _ = model.launchJobRows(for: tool)
        let task = try #require(model.launchJobWatch.task)
        await task.value
        #expect(model.launchJobRows(for: tool).map(\.text) == ["test.daemon — system launch daemon · disabled"])

        // Kayıt dosyası silinince yalnızca plist'in anahtarı sayılır.
        try FileManager.default.removeItem(at: overrides.system)
        clock.now = clock.now.addingTimeInterval(model.launchJobWatch.interval)
        _ = model.launchJobRows(for: tool)
        await model.launchJobWatch.task?.value
        #expect(model.launchJobRows(for: tool).map(\.text) == ["test.daemon — system launch daemon"])
    }
}
