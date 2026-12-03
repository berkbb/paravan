// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import os

private let trackedParavanDefaults = OSAllocatedUnfairLock(initialState: [(suite: String, folder: URL)]())
private let installParavanDefaultsCleanup: Void = {
    atexit {
        for entry in trackedParavanDefaults.withLock({ $0 }) {
            guard FileManager.default.fileExists(atPath: entry.folder.path) else { continue }
            CFPreferencesAppSynchronize(entry.suite as CFString)
            try? FileManager.default.removeItem(at: entry.folder)
        }
    }
}()

/// Bir testin ayar alanı (`UserDefaults`): kullanıcının `~/Library/Preferences` klasörüne hiçbir şey yazmaz.
/// Alanın adı geçici bir klasörde mutlak bir yoldur: cfprefsd dosyayı `<yol>.plist` olarak o klasöre yazar.
/// `remove()` alanı boşaltır, cfprefsd'nin yazmasını eşzamanlar ve klasörü siler.
final class TestDefaults: @unchecked Sendable {
    let name: String
    let suite: String
    let folder: URL
    let defaults: UserDefaults

    convenience init(_ prefix: String) throws {
        let id = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanDefaults-\(id)", isDirectory: true)
        try self.init(suite: folder.appendingPathComponent("\(prefix)-\(id)").path)
    }

    private init(suite: String) throws {
        guard suite.hasPrefix("/") else { throw CocoaError(.fileWriteInvalidFileName) }
        self.suite = suite
        let url = URL(fileURLWithPath: suite)
        name = url.lastPathComponent
        folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.fileWriteUnknown) }
        self.defaults = defaults
        _ = installParavanDefaultsCleanup
        trackedParavanDefaults.withLock { $0.append((suite, folder)) }
    }

    func remove() {
        defaults.removePersistentDomain(forName: suite)
        CFPreferencesAppSynchronize(suite as CFString)
        try? FileManager.default.removeItem(at: folder)
    }

    deinit {
        remove()
    }
}
