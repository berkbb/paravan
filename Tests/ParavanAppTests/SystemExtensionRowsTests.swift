// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

/// Test modeli: ayarlar ve kural belgesi geçici konumlarda; kayıt dosyası yalnızca testin verdiği geçici dosya.
@MainActor
private func makeExtensionModel() throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanSystemExtensionRows")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanSystemExtensionRows-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
    return (model, defaults, folder)
}

/// Testin elle ilerlettiği saat.
@MainActor
private final class ManualClock {
    var now = Date()
}

private let staged = "/Library/SystemExtensions/2B3C4D5E-0000-4000-8000-00000000BCDE/test.example.vpn.extension.systemextension"

/// Kayıt dosyasını yazar ve değişiklik zamanını verilen ana ayarlar (art arda yazmalar aynı zamanı taşımasın).
@MainActor
private func writeDatabase(_ extensions: [[String: Any]], to url: URL, modified: Date) throws {
    try PropertyListSerialization.data(fromPropertyList: ["extensions": extensions], format: .binary, options: 0).write(to: url)
    try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
}

private func vpnEntry(app: String) -> [String: Any] {
    ["identifier": "test.example.vpn.extension", "stagedBundleURL": ["relative": "file://\(staged)/"], "container": ["bundlePath": app], "state": "unknown"]
}

@MainActor
@Suite struct SystemExtensionRowsTests {
    private let process = ProcessIdentity(path: staged, signingIdentifier: "test.example.vpn.extension", teamIdentifier: "ABCDE12345", displayName: "VPN")

    @Test func testModelsReadNoDatabaseButStillShowTheRow() async throws {
        let (model, defaults, folder) = try makeExtensionModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.language = .en
        #expect(model.systemExtensionWatch.databaseURL == nil)
        // Yalnızca yol: kayıt okunamasa da satır görünür, uygulama "bilinmiyor".
        let row = try #require(model.systemExtensionRow(for: process))
        #expect(row.text == "Owning app unknown")
        #expect(row.help.isEmpty)
        #expect(model.systemExtensionWatch.task == nil)
        #expect(model.systemExtensionEntries.isEmpty)
        #expect(model.systemExtensionRow(for: ProcessIdentity(path: "/Applications/Example VPN.app", displayName: "Example VPN")) == nil)
        #expect(model.systemExtensionRow(for: ProcessIdentity(path: "/usr/libexec/test.systemextension/Contents/MacOS/test", displayName: "test")) == nil)
    }

    @Test func rowNamesTheApplicationInEveryLanguage() async throws {
        let (model, defaults, folder) = try makeExtensionModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let database = folder.appendingPathComponent("db.plist")
        let clock = ManualClock()
        try writeDatabase([vpnEntry(app: "/Applications/Example VPN.app")], to: database, modified: clock.now)
        model.systemExtensionWatch.databaseURL = database
        model.systemExtensionWatch.now = { clock.now }

        model.settings.language = .en
        #expect(model.systemExtensionRow(for: process)?.text == "Owning app unknown") // ilk bakış okumayı başlatır
        await model.systemExtensionWatch.task?.value
        let row = try #require(model.systemExtensionRow(for: process))
        #expect(row.text == "Extension of Example VPN")
        #expect(row.help == "/Applications/Example VPN.app")
        model.settings.language = .tr
        #expect(model.systemExtensionRow(for: process)?.text == "Example VPN uygulamasının uzantısı")
        #expect(model.t(.inspectorSystemExtension) == "Sistem uzantısı")
        #expect(model.t(.inspectorDeveloper) == "Geliştirici")
        model.settings.language = .ro
        #expect(model.systemExtensionRow(for: process)?.text == "Extensie a aplicației Example VPN")
        #expect(model.t(.systemExtensionAppUnknown) == "Aplicația căreia îi aparține este necunoscută")
    }

    @Test func unreadableDatabaseFallsBackToUnknownApp() async throws {
        let (model, defaults, folder) = try makeExtensionModel()
        defer {
            defaults.remove()
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: folder.appendingPathComponent("db.plist").path)
            try? FileManager.default.removeItem(at: folder)
        }
        let database = folder.appendingPathComponent("db.plist")
        try writeDatabase([vpnEntry(app: "/Applications/Example VPN.app")], to: database, modified: Date())
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: database.path)
        model.settings.language = .tr
        model.systemExtensionWatch.databaseURL = database
        _ = model.systemExtensionRow(for: process)
        await model.systemExtensionWatch.task?.value
        #expect(model.systemExtensionRow(for: process)?.text == "Ait olduğu uygulama bilinmiyor")
        #expect(model.systemExtensionEntries.isEmpty)
    }

    @Test func changedDatabaseIsReadAgainOnceTheIntervalPassed() async throws {
        let (model, defaults, folder) = try makeExtensionModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let database = folder.appendingPathComponent("db.plist")
        let clock = ManualClock()
        try writeDatabase([], to: database, modified: clock.now.addingTimeInterval(-60))
        model.settings.language = .en
        model.systemExtensionWatch.databaseURL = database
        model.systemExtensionWatch.interval = 5
        model.systemExtensionWatch.now = { clock.now }

        _ = model.systemExtensionRow(for: process)
        await model.systemExtensionWatch.task?.value
        #expect(model.systemExtensionRow(for: process)?.text == "Owning app unknown")

        try writeDatabase([vpnEntry(app: "/Applications/Example VPN.app")], to: database, modified: clock.now)
        // Aralık dolmadan dosyaya bakılmaz.
        clock.now = clock.now.addingTimeInterval(4)
        #expect(model.systemExtensionRow(for: process)?.text == "Owning app unknown")
        #expect(model.systemExtensionWatch.task == nil)

        clock.now = clock.now.addingTimeInterval(2)
        _ = model.systemExtensionRow(for: process)
        let task = try #require(model.systemExtensionWatch.task)
        await task.value
        #expect(model.systemExtensionRow(for: process)?.text == "Extension of Example VPN")

        // Dosya değişmediyse yeniden okunmaz: kayıtlar aynı kalır.
        let stamp = model.systemExtensionWatch.stamp
        clock.now = clock.now.addingTimeInterval(10)
        _ = model.systemExtensionRow(for: process)
        await model.systemExtensionWatch.task?.value
        #expect(model.systemExtensionWatch.stamp == stamp)
        #expect(model.systemExtensionEntries.count == 1)

        // Dosya silinince kayıtlar boşalır, satır "bilinmiyor"a döner.
        try FileManager.default.removeItem(at: database)
        clock.now = clock.now.addingTimeInterval(10)
        _ = model.systemExtensionRow(for: process)
        await model.systemExtensionWatch.task?.value
        #expect(model.systemExtensionRow(for: process)?.text == "Owning app unknown")
    }

    @Test func developerNameNeedsATeamAndIsNeverShownForApplePrograms() async throws {
        let (model, defaults, folder) = try makeExtensionModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        // Takımsız, Apple'ın kendi ve imza sorunlu süreçlerde imzaya hiç bakılmaz.
        #expect(model.developerName(for: ProcessIdentity(path: "/usr/bin/true", signingIdentifier: "com.apple.true", isAppleSystem: true)) == nil)
        #expect(model.developerName(for: ProcessIdentity(path: "/usr/bin/true", signingIdentifier: "com.apple.true")) == nil)
        let invalid = ProcessIdentity(path: "/usr/bin/true", signingIdentifier: "test.tool", teamIdentifier: "ABCDE12345", signatureProblem: .invalid)
        #expect(model.developerName(for: invalid) == nil)
        model.revokedPaths.insert("/usr/libexec/revoked-tool")
        #expect(model.developerName(for: ProcessIdentity(path: "/usr/libexec/revoked-tool", signingIdentifier: "test.tool", teamIdentifier: "ABCDE12345")) == nil)
        #expect(SignatureLookups.shared.developers["/usr/libexec/revoked-tool"] == nil)
        // Takım iddia eden ama diskte Apple imzalı program: arama sonucu gelince de ad yok.
        let claimed = ProcessIdentity(path: "/usr/bin/true", signingIdentifier: "test.tool", teamIdentifier: "ABCDE12345")
        _ = model.developerName(for: claimed)
        await SignatureLookups.shared.settle()
        #expect(model.developerName(for: claimed) == nil)
        #expect(SignatureLookups.shared.developers["/usr/bin/true"]?.isCurrent == true)
    }
}
