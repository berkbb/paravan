// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct EditingLockMarkerTests {
    @Test func userOwnedFileDoesNotCountAsMarker() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let marker = EditingLockMarker(fileURL: url)
        #expect(!marker.isPresent)
        try Data().write(to: url)
        #expect(!marker.isPresent) // kullanıcıya ait: sahte işaret
        #expect(EditingLockMarker(fileURL: URL(fileURLWithPath: "/etc/hosts")).isPresent) // root'a ait
    }

    @Test func commandsQuoteThePathAndSetRootOwnership() {
        let marker = EditingLockMarker()
        #expect(marker.createCommand.contains("'/Library/Application Support/Paravan/editing-lock'"))
        #expect(marker.createCommand.contains("chown root:wheel"))
        #expect(!marker.createCommand.contains("\""))
        #expect(marker.removeCommand == "/bin/rm -f '/Library/Application Support/Paravan/editing-lock' '/Library/Application Support/Paravan/locked-rules.json'")
        #expect(marker.createCommand(snapshotSource: "/tmp/x.json").contains("/bin/cp '/tmp/x.json' '/Library/Application Support/Paravan/locked-rules.json'"))
        #expect(PacketFilter.administratorScript(marker.createCommand).hasPrefix("do shell script"))
    }
}

@Suite struct LockSnapshotTests {
    let app = identity("Editor", signing: "test.editor", team: "TEAM")

    @Test func outsideChangesAreUndoneButVolatileStateIsKept() throws {
        let now = Date()
        var permanent = Rule(process: app, action: .deny, remote: .domain("ads.example"))
        let session = Rule(process: app, action: .allow, lifetime: .untilQuit)
        let blocked = Rule(process: .anyProcess, action: .deny, remote: .domain("x.example"), groupID: UUID(), origin: .blocklist)
        let list = Blocklist(name: "L", url: URL(string: "https://example.com/l")!)
        let original = RuleDocument(rules: [permanent, session], profiles: [Profile(name: "Work")], blocklists: [list])
        let snapshot = LockSnapshot(document: original, now: now)
        let decoded = try RuleDocument.decoder().decode(LockSnapshot.self, from: EditingLockMarker.encodeSnapshot(snapshot))
        #expect(decoded == snapshot)

        // Kilitliyken olağan değişiklikler: sayaç, liste güncellemesi, yeni oturum kuralı.
        var normal = original
        normal.rules[0].useCount = 9
        normal.rules.append(Rule(process: app, action: .allow, remote: .host("a.example"), lifetime: .untilQuit))
        normal.blocklists[0].entryCount = 500
        #expect(snapshot.matches(normal, now: now))

        // Dışarıdan: kalıcı kural silindi, yeni kalıcı izin ve 30 günlük izin eklendi, profil silindi.
        var tampered = normal
        tampered.rules.removeFirst()
        tampered.rules.append(Rule(process: .anyProcess, action: .allow))
        tampered.rules.append(Rule(process: app, action: .allow, lifetime: .thirtyDays))
        tampered.rules.append(blocked)
        tampered.profiles = []
        #expect(!snapshot.matches(tampered, now: now))
        let restored = snapshot.restore(into: tampered, now: now)
        #expect(snapshot.matches(restored, now: now))
        permanent.useCount = 0
        #expect(restored.rules.contains { $0.id == permanent.id })
        #expect(restored.rules.contains { $0.id == session.id })
        #expect(!restored.rules.contains { $0.lifetime == .thirtyDays })
        #expect(!restored.rules.contains { $0.id == blocked.id }) // kopyada olmayan listenin girdisi
        #expect(restored.profiles.count == 1)
    }

    @Test func expiredTimedRulesAreNotResurrected() {
        let now = Date()
        let timed = Rule(process: app, action: .allow, lifetime: .oneHour, createdAt: now.addingTimeInterval(-30 * 60))
        let snapshot = LockSnapshot(document: RuleDocument(rules: [timed]), now: now)
        let later = now.addingTimeInterval(2 * 3600)
        #expect(snapshot.matches(RuleDocument(rules: []), now: later))
        #expect(snapshot.restore(into: RuleDocument(rules: []), now: later).rules.isEmpty)
    }
}
