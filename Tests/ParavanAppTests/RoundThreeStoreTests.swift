// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Security
import Testing
@testable import Paravan
@testable import ParavanCore

/// Anahtar Zinciri'nin geçici reddini taklit eden anahtar kaynağı.
private final class RefusingHistoryKeys: HistoryKeyProvider, @unchecked Sendable {
    private let lock = NSLock()
    private let stored: SymmetricKey
    private var refusing = true

    var failing: Bool {
        get { lock.withLock { refusing } }
        set { lock.withLock { refusing = newValue } }
    }

    init(key: SymmetricKey) {
        stored = key
    }

    func key(create: Bool) throws -> SymmetricKey? {
        try lock.withLock {
            if refusing { throw KeychainHistoryKeyProvider.KeychainError.status(errSecInteractionNotAllowed) }
            return stored
        }
    }

    func deleteKey() throws {}
}

@MainActor
private func makeHistoryModel(folder: URL, keys: any HistoryKeyProvider) throws -> (AppModel, TestDefaults) {
    let defaults = try TestDefaults("ParavanStore3")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem(), historyKeys: keys)
    model.lockMarker = EditingLockMarker(fileURL: folder.appendingPathComponent("no-marker"))
    return (model, defaults)
}

@MainActor
@Suite struct RoundThreeStoreTests {
    // MARK: B-11

    /// Anahtar Zinciri geçici olarak reddederken okunabilir geçmiş yana alınmaz ve üzerine yazılmaz; kayıt denemesi
    /// okumayı yeniden başlatır, anahtar gelince geçmiş okunur ve sonra yazılır. Yeni kopya birikmez.
    @Test func historyIsNotSetAsideAfterATemporaryKeychainFailure() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanStore3-\(UUID().uuidString)")
        let file = folder.appendingPathComponent("history.paravanhistory")
        let key = SymmetricKey(size: .bits256)
        try HistoryStore(fileURL: file, keyProvider: InMemoryHistoryKeyProvider(key: key))
            .save(HistorySnapshot(records: [], samples: [TrafficSample(date: Date(), bytesIn: 9, bytesOut: 9)]))
        let original = try Data(contentsOf: file)
        let keys = RefusingHistoryKeys(key: key)
        let (model, defaults) = try makeHistoryModel(folder: folder, keys: keys)
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let setAside = { (try FileManager.default.contentsOfDirectory(atPath: folder.path)).filter { $0.hasPrefix("history.paravanhistory.unreadable-") } }

        await model.loadHistory().value
        #expect(model.historyLoad == .unavailable(attempts: 1))
        model.traffic.append(TrafficSample(date: Date(), bytesIn: 1, bytesOut: 1))
        model.saveHistoryNow()
        // Kayıt yapılmadı, okuma yeniden başladı.
        #expect(model.historyLoad == .loading)
        #expect(try setAside().isEmpty && Data(contentsOf: file) == original)
        // Yeniden okuma biter (aynı anda yalnızca bir okuma sürer): yine geçici hata.
        for _ in 0..<500 where model.historyLoad == .loading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.historyLoad == .unavailable(attempts: 2))
        #expect(try setAside().isEmpty && Data(contentsOf: file) == original)

        // Anahtar geri geldi: yeniden okunur ve birleştirilir.
        keys.failing = false
        await model.loadHistory(attempt: 2).value
        #expect(model.historyLoad == .ready)
        #expect(model.traffic.samples.contains { $0.bytesIn == 9 })
        model.saveHistoryNow()
        #expect(try setAside().isEmpty)
        let saved = try HistoryStore(fileURL: file, keyProvider: InMemoryHistoryKeyProvider(key: key)).load()
        #expect(saved?.samples.contains { $0.bytesIn == 9 } == true && saved?.samples.contains { $0.bytesIn == 1 } == true)
    }

    /// Yeniden okuma sınırlıdır: sınıra varınca kayıt denemesi okuma başlatmaz, dosyaya da dokunmaz.
    @Test func historyRetriesAreBounded() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanStore3-\(UUID().uuidString)")
        let (model, defaults) = try makeHistoryModel(folder: folder, keys: RefusingHistoryKeys(key: SymmetricKey(size: .bits256)))
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.historyLoad = .unavailable(attempts: AppModel.historyLoadRetryLimit)
        #expect(!model.historyMayBeSaved())
        #expect(model.historyLoad == .unavailable(attempts: AppModel.historyLoadRetryLimit))
        model.historyLoad = .unavailable(attempts: AppModel.historyLoadRetryLimit - 1)
        #expect(!model.historyMayBeSaved())
        #expect(model.historyLoad == .loading)
    }

    /// Klasör seçicisinin genişlik denetimi çekirdekteki denetimle aynı sonucu verir (içe aktarma onu kullanır).
    @Test func pickerAndImportAgreeOnTooBroadFolders() {
        let home = "/Users/someone"
        for path in ["/", "/Applications", "/Users", "/Users/other", home, home + "/Library", home + "/Applications", "/Volumes/Backup", "/usr/local",
                     home + "/Dev/bin", "/Volumes/Backup/Tools", "/Applications/Tools", "/usr/local/bin"] {
            #expect(AppModel.isTooBroad(path, homePath: home) == RuleOperations.isTooBroadFolder(path, homePath: home), "\(path)")
        }
    }
}
