// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os
import Testing
@testable import ParavanCore

/// Büyüyen veride ucuz kalması gereken depolar: bağlantı günlüğünün kimlik dizini ve kural dosyasının yazma sırası.
@Suite struct ConnectionLogIndexTests {
    private func record(_ index: Int, pid: Int32 = 100) -> ConnectionRecord {
        let flow = FlowDescriptor(process: identity("App"), pid: pid, direction: .outgoing, ipProtocol: .tcp, remoteAddress: "192.0.2.\(index % 250)", remotePort: 443)
        return ConnectionRecord(flow: flow, outcome: .allowed)
    }

    @Test func updatesFindRecordsAfterTheOldestWereDropped() {
        var log = ConnectionLog(capacity: 100)
        let all = (0..<250).map { record($0) }
        for item in all { log.upsert(item) }
        #expect(log.records.map(\.id) == all.suffix(100).map(\.id))

        // Düşen kayıt güncellenmez; kalanların en eskisi ve en yenisi bulunur.
        log.update(id: all[0].id) { $0.bytesIn = 1 }
        log.update(id: all[150].id) { $0.bytesIn = 7 }
        log.update(id: all[249].id) { $0.bytesIn = 9 }
        #expect(log.records.first?.bytesIn == 7)
        #expect(log.records.last?.bytesIn == 9)
        #expect(log.records.reduce(0) { $0 + $1.bytesIn } == 16)

        // Var olan kayıt yerinde değişir, günlük büyümez.
        var changed = all[200]
        changed.bytesOut = 5
        log.upsert(changed)
        #expect(log.records.count == 100)
        #expect(log.records[50].bytesOut == 5)
    }

    @Test func removalAndBulkLoadKeepTheIndexInStep() {
        let all = (0..<10).map { record($0) }
        // Aynı kimlik iki kez: sonuncusu kalır (sona geçer).
        var log = ConnectionLog(records: all + [all[3]], capacity: 100)
        #expect(log.records.count == 10)
        #expect(log.records.last?.id == all[3].id)
        log.remove(id: all[2].id)
        log.update(id: all[9].id) { $0.bytesIn = 4 }
        log.update(id: all[2].id) { $0.bytesIn = 99 }
        #expect(log.records.count == 9)
        #expect(log.records.first { $0.id == all[9].id }?.bytesIn == 4)
        #expect(log.records.reduce(0) { $0 + $1.bytesIn } == 4)
        #expect(!log.records.contains { $0.bytesIn == 99 })
        log.removeAll()
        log.upsert(all[5])
        log.update(id: all[5].id) { $0.bytesIn = 2 }
        #expect(log.records.map(\.bytesIn) == [2])
        // Eşitlik yalnızca kayıtlara ve kapasiteye bakar (dizinin iç sayaçlarına değil).
        #expect(log == ConnectionLog(records: log.records, capacity: 100))
    }

    @Test func openRecordsAreGroupedByProcessInRecordOrder() {
        var log = ConnectionLog(capacity: 100)
        let first = record(1, pid: 10), second = record(2, pid: 20), third = record(3, pid: 10), closed = record(4, pid: 10)
        for item in [first, second, third, closed] { log.upsert(item) }
        log.update(id: closed.id) { $0.endedAt = $0.startedAt }
        let groups = log.openIDsByPID()
        #expect(groups[10] == [first.id, third.id])
        #expect(groups[20] == [second.id])
        #expect(groups.count == 2)
    }
}

@Suite struct RuleSaveQueueTests {
    private func document(rules count: Int) -> RuleDocument {
        RuleDocument(rules: (0..<count).map { _ in Rule(process: .anyProcess, action: .deny) })
    }

    /// Yazma sürerken gelen iki kayıttan yalnızca yenisi yazılır; sıra korunur.
    @Test func onlyTheNewestQueuedSaveIsWritten() async throws {
        let written = OSAllocatedUnfairLock(initialState: [Int]())
        let started = DispatchSemaphore(value: 0), gate = DispatchSemaphore(value: 0)
        let queue = RuleSaveQueue { document in
            if document.rules.count == 1 {
                started.signal()
                gate.wait()
            }
            written.withLock { $0.append(document.rules.count) }
        }
        let first = Task { try await queue.save(document(rules: 1)) }
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                started.wait()
                continuation.resume()
            }
        }
        let second = Task { try await queue.save(document(rules: 2)) }
        try await waitUntil { queue.requestedSaves == 2 }
        let third = Task { try await queue.save(document(rules: 3)) }
        try await waitUntil { queue.requestedSaves == 3 }
        gate.signal()
        try await first.value
        try await second.value
        try await third.value
        #expect(written.withLock { $0 } == [1, 3])
    }

    @Test func saveNowWritesBeforeReturningAndReportsFailure() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanSaveQueue-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        let queue = RuleSaveQueue(store: store)
        try queue.saveNow(document(rules: 4))
        #expect(store.load()?.rules.count == 4)
        queue.discardPending()

        struct Refused: Error {}
        let failing = RuleSaveQueue { _ in throw Refused() }
        #expect(throws: Refused.self) { try failing.saveNow(document(rules: 1)) }
    }

    private func waitUntil(_ condition: @Sendable () -> Bool) async throws {
        for _ in 0..<2_000 where !condition() { try await Task.sleep(for: .milliseconds(1)) }
        #expect(condition())
    }
}
