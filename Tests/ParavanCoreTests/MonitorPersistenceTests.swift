// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Testing
@testable import ParavanCore

private func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-tests-" + UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct SignatureTrackerTests {
    let path = "/Applications/Editor.app/Contents/MacOS/Editor"

    @Test func sameSignatureIsNotAChange() {
        var tracker = SignatureTracker()
        let original = identity("Editor", path: path, signing: "test.editor", team: "TEAM1")
        #expect(tracker.observe(original) == nil)
        #expect(tracker.observe(original) == nil)
        #expect(tracker.changes.isEmpty)
    }

    @Test func differentTeamAtSamePathIsReported() throws {
        var tracker = SignatureTracker()
        let t0 = Date(timeIntervalSince1970: 1_000)
        tracker.observe(identity("Editor", path: path, signing: "test.editor", team: "TEAM1"), at: t0)
        let observed = tracker.observe(identity("Editor", path: path, signing: "test.editor", team: "EVIL"), at: t0.addingTimeInterval(60))
        let change = try #require(observed)
        #expect(change.previous.teamIdentifier == "TEAM1")
        #expect(change.current.teamIdentifier == "EVIL")
        #expect(!change.lostSignature)
        #expect(tracker.changes.count == 1)
        // Yeni imza öğrenildi: aynı imza tekrar görülünce yeni değişiklik yok.
        #expect(tracker.observe(identity("Editor", path: path, signing: "test.editor", team: "EVIL")) == nil)
    }

    @Test func losingTheSignatureIsReported() throws {
        var tracker = SignatureTracker()
        tracker.observe(identity("Editor", path: path, signing: "test.editor", team: "TEAM1"))
        let observed = tracker.observe(identity("Editor", path: path))
        let change = try #require(observed)
        #expect(change.lostSignature)
    }

    @Test func signingAPreviouslyUnsignedProgramIsAChange() {
        var tracker = SignatureTracker()
        tracker.observe(identity("Tool", path: "/usr/local/bin/tool"))
        // İmzasız programın yerine konan imzalı dosya başka bir programdır: kazanılan imza da bildirilir.
        #expect(tracker.observe(identity("Tool", path: "/usr/local/bin/tool", signing: "test.tool", team: "TEAM")) != nil)
    }

    @Test func denyRuleTargetsTheNewIdentityAndIsUnapproved() throws {
        var tracker = SignatureTracker()
        tracker.observe(identity("Editor", path: path, signing: "test.editor", team: "TEAM1"))
        let observed = tracker.observe(identity("Editor", path: path, signing: "test.editor", team: "EVIL"))
        let change = try #require(observed)
        let rule = SignatureTracker.denyRule(for: change, notes: "note")
        #expect(rule.action == .deny && !rule.isApproved && rule.isPriority && rule.direction == .any)
        #expect(rule.process.teamIdentifier == "EVIL")
        // Eski (gerçek) imzalı program bu kurala uymaz.
        #expect(!rule.process.matches(identity("Editor", path: path, signing: "test.editor", team: "TEAM1")))
    }

    @Test func storeRoundTrip() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SignatureStore(fileURL: folder.appendingPathComponent("signatures.json"))
        var tracker = SignatureTracker()
        tracker.observe(identity("Editor", path: path, signing: "test.editor", team: "TEAM1"))
        tracker.observe(identity("Editor", path: path, signing: "test.editor", team: "TEAM2"))
        try store.save(tracker)
        #expect(store.load() == tracker)
        #expect(SignatureStore(fileURL: folder.appendingPathComponent("missing.json")).load() == SignatureTracker())
    }
}

@Suite struct HistoryStoreTests {
    private func record(_ name: String, started: Date, ended: Date? = nil, outcome: ConnectionRecord.Outcome = .allowed) -> ConnectionRecord {
        var record = ConnectionRecord(flow: flow(identity(name), host: "example.com", address: "93.184.216.34"), outcome: outcome)
        record.startedAt = started
        record.endedAt = ended
        record.bytesIn = 1_000
        return record
    }

    @Test func encryptedRoundTrip() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let keys = InMemoryHistoryKeyProvider()
        let store = HistoryStore(fileURL: folder.appendingPathComponent("history.bin"), keyProvider: keys)
        let now = PreciseDate.rounded(Date())
        let snapshot = HistorySnapshot(
            savedAt: now, records: [record("Safari", started: now.addingTimeInterval(-30), ended: now)],
            samples: [TrafficSample(date: now, bytesIn: 10, bytesOut: 20)], processBytes: ["sig:x:-": [10, 20]]
        )
        try store.save(snapshot)
        #expect(try store.load() == snapshot)
        // Dosyada düz metin yok.
        let raw = try Data(contentsOf: store.fileURL)
        #expect(raw.prefix(4) == HistoryStore.magic)
        #expect(raw.range(of: Data("example.com".utf8)) == nil)
    }

    @Test func wrongKeyFailsAndMissingFileIsNil() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("history.bin")
        #expect(try HistoryStore(fileURL: url, keyProvider: InMemoryHistoryKeyProvider()).load() == nil)
        try HistoryStore(fileURL: url, keyProvider: InMemoryHistoryKeyProvider()).save(HistorySnapshot(records: [], samples: []))
        #expect(throws: (any Error).self) { try HistoryStore(fileURL: url, keyProvider: InMemoryHistoryKeyProvider(key: SymmetricKey(size: .bits256))).load() }
        #expect(throws: HistoryStore.StoreError.noKey) { try HistoryStore(fileURL: url, keyProvider: InMemoryHistoryKeyProvider()).load() }
    }

    @Test func eraseRemovesFileAndKey() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let keys = InMemoryHistoryKeyProvider()
        let store = HistoryStore(fileURL: folder.appendingPathComponent("history.bin"), keyProvider: keys)
        try store.save(HistorySnapshot(records: [], samples: []))
        store.erase()
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
        #expect(try keys.key(create: false) == nil)
    }

    @Test func boundingDropsOldRecordsClosesOpenOnesAndRemovesPending() {
        let now = Date()
        let snapshot = HistorySnapshot(
            savedAt: now,
            records: [
                record("Old", started: now.addingTimeInterval(-10 * 24 * 3600), ended: now.addingTimeInterval(-10 * 24 * 3600)),
                record("Open", started: now.addingTimeInterval(-60)),
                record("Pending", started: now.addingTimeInterval(-5), outcome: .pending),
                record("Recent", started: now.addingTimeInterval(-120), ended: now.addingTimeInterval(-100)),
            ],
            samples: [TrafficSample(date: now.addingTimeInterval(-10 * 24 * 3600), bytesIn: 1, bytesOut: 1), TrafficSample(date: now, bytesIn: 1, bytesOut: 1)]
        )
        let bounded = snapshot.bounded(days: 7, limit: 10, now: now)
        #expect(bounded.records.map(\.process.displayName) == ["Open", "Recent"])
        #expect(bounded.records.allSatisfy { $0.endedAt != nil })
        #expect(bounded.samples.count == 1)
        #expect(snapshot.bounded(days: 7, limit: 1, now: now).records.map(\.process.displayName) == ["Recent"])
    }
}

@Suite struct ListeningSocketTests {
    let lsof = """
    p100
    csshd
    PTCP
    n*:22 (LISTEN)
    PTCP
    n*:22 (LISTEN)
    PTCP
    n192.168.1.5:22->192.168.1.9:50123 (ESTABLISHED)
    p200
    cnode
    PTCP
    n127.0.0.1:3000 (LISTEN)
    PTCP
    n192.168.1.5:50500->93.184.216.34:443 (ESTABLISHED)
    p300
    cmDNSResponder
    PUDP
    n*:5353
    """

    @Test func collectsListeningSocketsAndMergesDuplicates() {
        let sockets = SamplingParsers.parseLsof(lsof)
        let listening = ListeningSocket.collect(sockets) { pid, command in identity(command, path: "/bin/\(command)") }
        #expect(listening.map(\.port) == [22, 5353, 3000])
        #expect(listening.first { $0.port == 3000 }?.isLoopbackOnly == true)
        #expect(listening.first { $0.port == 22 }?.localAddress == "*")
        #expect(listening.first { $0.port == 5353 }?.ipProtocol == .udp)
    }

    /// Gerçek `-F pcPnT` çıktısı: durum ayrı `T` satırında.
    @Test func readsTCPStateFromFieldOutput() {
        let fields = "p100\ncsshd\nPTCP\nn*:22\nTST=LISTEN\nTQR=0\nPTCP\nn10.0.0.2:22->10.0.0.9:50000\nTST=ESTABLISHED\np300\ncmDNSResponder\nPUDP\nn*:5353\n"
        let sockets = SamplingParsers.parseLsof(fields)
        #expect(sockets.map(\.state) == ["LISTEN", "ESTABLISHED", nil])
        let listening = ListeningSocket.collect(sockets) { _, command in identity(command) }
        #expect(listening.map(\.port) == [22, 5353])
        var state = SamplingState()
        let update = state.apply(sockets: sockets, bytes: [], identities: { _, command in identity(command) }, includeLocal: true)
        #expect(update.records.first?.direction == .incoming)
    }

    @Test func connectionsToListeningPortsAreIncoming() {
        var state = SamplingState()
        let update = state.apply(sockets: SamplingParsers.parseLsof(lsof), bytes: [], identities: { _, command in identity(command) }, includeLocal: true)
        let ssh = update.records.first { $0.localPort == 22 }
        let web = update.records.first { $0.remotePort == 443 }
        #expect(ssh?.direction == .incoming)
        #expect(web?.direction == .outgoing)
    }
}

@Suite struct MinuteHistoryTests {
    @Test func samplesAccumulateIntoMinuteBuckets() {
        var history = TrafficHistory(capacity: 10)
        let base = Date(timeIntervalSince1970: 1_800_000_000) // dakika başı
        history.accumulate(TrafficSample(date: base.addingTimeInterval(5), bytesIn: 10, bytesOut: 1), bucket: 60)
        history.accumulate(TrafficSample(date: base.addingTimeInterval(50), bytesIn: 5, bytesOut: 2), bucket: 60)
        history.accumulate(TrafficSample(date: base.addingTimeInterval(61), bytesIn: 1, bytesOut: 1), bucket: 60)
        #expect(history.samples.count == 2)
        #expect(history.samples[0].date == base && history.samples[0].bytesIn == 15 && history.samples[0].bytesOut == 3)
        #expect(history.samples[1].date == base.addingTimeInterval(60))
    }

    @Test func snapshotKeepsMinuteSamples() throws {
        let now = Date()
        let snapshot = HistorySnapshot(savedAt: now, records: [], samples: [], minuteSamples: [TrafficSample(date: now, bytesIn: 1, bytesOut: 2)])
        let decoded = try JSONDecoder().decode(HistorySnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded.minuteSamples.count == 1)
    }
}
