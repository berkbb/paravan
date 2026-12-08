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
        let marker = EditingLockMarker(uid: 501, userName: "someone")
        #expect(marker.createCommand.contains("'/Library/Application Support/Paravan/editing-lock-501'"))
        #expect(marker.createCommand.contains("chown root:wheel"))
        #expect(!marker.createCommand.contains("\""))
        #expect(marker.removeCommand == "/bin/rm -f '/Library/Application Support/Paravan/editing-lock-501' '/Library/Application Support/Paravan/locked-rules-501.json'"
            + " '/Library/Application Support/Paravan/editing-lock' '/Library/Application Support/Paravan/locked-rules.json'")
        // Kopya dosya yoluyla değil, komutun içinde taşınır: root kullanıcının yazabildiği hiçbir yolu okumaz.
        let content = Data("{\"rules\":[]}\n".utf8)
        let command = marker.createCommand(snapshot: content)
        #expect(command.contains(" && " + EditingLockMarker.embedded(content) + " > '/Library/Application Support/Paravan/locked-rules-501.json.new'"
            + " && /bin/mv -f '/Library/Application Support/Paravan/locked-rules-501.json.new' '/Library/Application Support/Paravan/locked-rules-501.json'"))
        #expect(command.contains("/usr/sbin/chown root:wheel '/Library/Application Support/Paravan/locked-rules-501.json' && /bin/chmod 600 '/Library/Application Support/Paravan/locked-rules-501.json'"))
        #expect(!command.contains("/bin/cp") && !command.contains("/tmp") && !command.contains("/var/folders"))
        #expect(!command.contains("\"") && !command.contains("\\") && !command.contains("$") && !command.contains("`"))
        #expect(PacketFilter.administratorScript(command).hasSuffix("with administrator privileges"))
        #expect(PacketFilter.administratorScript(marker.createCommand).hasPrefix("do shell script"))
    }

    /// Komutun içindeki boru hattı (yetkisiz çalıştırılır) kopyayı bayt bayt geri üretir; binlerce kurallık kopya da
    /// komut satırı sınırının altında kalır.
    @Test func embeddedSnapshotIsReproducedByThePipeline() throws {
        let rules = (0..<3_000).map { Rule(process: identity("App\($0)", signing: "com.example.app\($0)", team: "TEAM"), action: .allow, remote: .domain("host\($0).example.com")) }
        let content = try EditingLockMarker.encodeSnapshot(LockSnapshot(document: RuleDocument(rules: rules)))
        let pipeline = EditingLockMarker.embedded(content)
        #expect(pipeline.utf8.count < 512 * 1024)
        #expect(!pipeline.contains("\"") && !pipeline.contains("\\") && !pipeline.contains("$") && !pipeline.contains("`") && !pipeline.contains("'"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", pipeline]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let reproduced = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(reproduced == content)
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

    /// Kopyanın izlemediği kökenlerle (engel listesi, kimlik denetimi) yazılmış izin kuralı kilidi aşamaz: belge
    /// kopyayla uyuşmaz sayılır ve kural geri yüklemede atılır.
    @Test func allowRulesCannotHideBehindUnprotectedOrigins() {
        let now = Date()
        let list = Blocklist(name: "L", url: URL(string: "https://example.com/l")!)
        let deny = Rule(process: app, action: .deny, remote: .domain("ads.example"))
        let entry = Rule(process: .anyProcess, action: .deny, remote: .domain("x.example"), groupID: list.id, origin: .blocklist)
        let original = RuleDocument(rules: [deny, entry], blocklists: [list])
        let snapshot = LockSnapshot(document: original, now: now)

        var tampered = original
        tampered.rules.append(Rule(process: .anyProcess, action: .allow, isPriority: true, origin: .blocklist))
        tampered.rules.append(Rule(process: app, action: .allow, isPriority: true, groupID: list.id, origin: .blocklist))
        tampered.rules.append(Rule(process: app, action: .allow, isPriority: true, origin: .identityCheck))
        #expect(!snapshot.matches(tampered, now: now))
        let restored = snapshot.restore(into: tampered, now: now)
        #expect(!restored.rules.contains { $0.action != .deny })
        #expect(restored.rules.contains { $0.id == deny.id } && restored.rules.contains { $0.id == entry.id })
        #expect(snapshot.matches(restored, now: now))

        // Kilitliyken olağan: liste güncellemesinin ret girdileri ve kimlik denetimi reddi.
        var normal = original
        normal.rules.append(Rule(process: .anyProcess, action: .deny, remote: .domain("y.example"), groupID: list.id, origin: .blocklist))
        normal.rules.append(Rule(process: app, action: .deny, direction: .any, isPriority: true, origin: .identityCheck))
        normal.blocklists[0].lastUpdated = now.addingTimeInterval(60) // güncelleme anını işler (`BlocklistUpdate.record`)
        #expect(snapshot.matches(normal, now: now.addingTimeInterval(120)))
    }

    /// Kural grubunun izin kuralları kopyaya girer; kilitliyken gelen güncelleme onları değiştiremez, ret kuralları yenilenir.
    @Test func ruleGroupAllowRulesAreProtectedAndFrozenWhileLocked() {
        let now = Date()
        var group = Blocklist(name: "G", url: URL(string: "https://example.com/g")!, isRuleGroup: true)
        group.format = .paravanRules
        let allow = Rule(process: app, action: .allow, remote: .domain("ok.example"), groupID: group.id, origin: .blocklist)
        let deny = Rule(process: app, action: .deny, remote: .domain("bad.example"), groupID: group.id, origin: .blocklist)
        let original = RuleDocument(rules: [allow, deny], blocklists: [group])
        let snapshot = LockSnapshot(document: original, now: now)
        #expect(snapshot.rules.map(\.id) == [allow.id])

        let freshAllow = Rule(process: .anyProcess, action: .allow, groupID: group.id, origin: .blocklist)
        let freshDeny = Rule(process: app, action: .deny, remote: .domain("worse.example"), groupID: group.id, origin: .blocklist)
        let updated = LockSnapshot.lockedGroupUpdate([freshAllow, freshDeny], previous: [allow, deny])
        #expect(updated.map(\.id) == [allow.id, freshDeny.id])
        var recorded = group
        recorded.lastUpdated = now.addingTimeInterval(60) // güncelleme anını işler (`BlocklistUpdate.record`)
        #expect(snapshot.matches(RuleDocument(rules: updated, blocklists: [recorded]), now: now.addingTimeInterval(120)))
        // Kilit yokken yapılacak olağan güncelleme kopyayla uyuşmaz: yeni izin kuralı açılışta atılır.
        let unlocked = RuleDocument(rules: [freshAllow, freshDeny], blocklists: [group])
        #expect(!snapshot.matches(unlocked, now: now))
        let restored = snapshot.restore(into: unlocked, now: now)
        #expect(restored.rules.map(\.id) == [allow.id, freshDeny.id])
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
