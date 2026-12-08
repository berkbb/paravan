// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Üçüncü inceleme turu: hesap başına kilit işareti ve kopyası (D-1), silinen liste girdileri ve bilinmeyen ağ
/// politikası (B-5), yapılandırma profilinin listeleri (B-6).
@Suite struct RoundThreeLockCoreTests {
    let app = identity("Editor", signing: "test.editor", team: "TEAM")

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-lock3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Geçici klasörde, dosyaların sahibi olan hesabı "root" sayan işaret.
    private func marker(in folder: URL, uid: uid_t = getuid(), userName: String? = nil) -> EditingLockMarker {
        var marker = EditingLockMarker(fileURL: folder.appendingPathComponent("editing-lock-\(uid)"), uid: uid, userName: userName)
        marker.trustedOwnerID = Int(getuid())
        return marker
    }

    private func run(_ command: String) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    // MARK: D-1 hesap başına işaret

    @Test func markerAndSnapshotArePerAccount() {
        let mine = EditingLockMarker(uid: 501, userName: "someone")
        #expect(mine.fileURL.path == "/Library/Application Support/Paravan/editing-lock-501")
        #expect(mine.snapshotURL.path == "/Library/Application Support/Paravan/locked-rules-501.json")
        #expect(mine.legacyFileURL.path == "/Library/Application Support/Paravan/editing-lock")
        #expect(mine.legacySnapshotURL.path == "/Library/Application Support/Paravan/locked-rules.json")
        #expect(EditingLockMarker().uid == getuid())

        let content = Data("{\"rules\":[]}\n".utf8)
        let command = mine.createCommand(snapshot: content)
        let snapshot = "'/Library/Application Support/Paravan/locked-rules-501.json'"
        let folder = "'/Library/Application Support/Paravan'", file = "'/Library/Application Support/Paravan/editing-lock-501'"
        let staged = "'/Library/Application Support/Paravan/locked-rules-501.json.new'"
        let legacy = "'/Library/Application Support/Paravan/editing-lock' '/Library/Application Support/Paravan/locked-rules.json'"
        let parts: [String] = [
            "umask 077", "/bin/mkdir -p \(folder)", "/usr/sbin/chown root:wheel \(folder)", "/bin/chmod 755 \(folder)",
            "/usr/bin/touch \(file)", "/usr/sbin/chown root:wheel \(file)", "/bin/chmod 644 \(file)",
            EditingLockMarker.embedded(content) + " > \(staged)", "/bin/mv -f \(staged) \(snapshot)",
            "/usr/sbin/chown root:wheel \(snapshot)", "/bin/chmod 600 \(snapshot)",
            "{ /bin/chmod +a 'user:someone allow read' \(snapshot) || /bin/chmod 644 \(snapshot) ; }", "/bin/rm -f \(legacy)",
        ]
        let expected = parts.joined(separator: " && ")
        #expect(command == expected)
        #expect(!command.contains("\"") && !command.contains("\\") && !command.contains("$") && !command.contains("`"))
        let remove = "/bin/rm -f \(file) \(snapshot) \(legacy)"
        #expect(mine.removeCommand == remove)
        // Başka bir hesabın dosyalarına dokunulmaz.
        let other = EditingLockMarker(uid: 502, userName: "other")
        #expect(!other.createCommand(snapshot: content).contains("-501") && !other.removeCommand.contains("-501"))
        #expect(PacketFilter.administratorScript(command).hasPrefix("do shell script"))
    }

    /// Erişim denetimi girdisi yalnızca güvenli adlarla yazılır; yazılamıyorsa kopya eskisi gibi 644 olur.
    @Test func readEntryOnlyForPlainNames() {
        #expect(EditingLockMarker.readEntry(for: "jane.doe_2-x") == "'user:jane.doe_2-x allow read'")
        for bad in [nil, "", "-rf", "a b", "o'neil", "a;b", "ayşe", "a$b", "a\"b"] as [String?] {
            #expect(EditingLockMarker.readEntry(for: bad) == nil)
        }
        let command = EditingLockMarker(uid: 501, userName: "a b").createCommand(snapshot: Data("x".utf8))
        #expect(command.contains("/bin/chmod 600 '/Library/Application Support/Paravan/locked-rules-501.json' && /bin/chmod 644 '/Library/Application Support/Paravan/locked-rules-501.json'"))
        #expect(!command.contains("+a"))
    }

    /// Komutun kabuk sözdizimi (root sahipliği dışında) geçerli kullanıcı olarak geçici klasörde çalıştırılır: kopya
    /// 600 ve hesaba okuma izni veren girdiyle yazılır, ortak eski dosyalar kalkar; girdi eklenemezse 644 olur.
    @Test func createCommandRunsInATemporaryFolder() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = try #require(getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_name) })
        let lock = marker(in: folder, userName: name)
        try Data().write(to: lock.legacyFileURL)
        try Data("old".utf8).write(to: lock.legacySnapshotURL)
        var snapshot = LockSnapshot(document: RuleDocument(rules: [Rule(process: app, action: .deny)]))
        snapshot.uid = getuid()
        let content = try EditingLockMarker.encodeSnapshot(snapshot)
        let command = lock.createCommand(snapshot: content).replacingOccurrences(of: "/usr/sbin/chown root:wheel", with: "/usr/bin/true")
        #expect(try run(command) == 0)
        #expect(try Data(contentsOf: lock.snapshotURL) == content)
        let attributes = try FileManager.default.attributesOfItem(atPath: lock.snapshotURL.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(FileManager.default.fileExists(atPath: lock.fileURL.path))
        #expect(!FileManager.default.fileExists(atPath: lock.legacyFileURL.path) && !FileManager.default.fileExists(atPath: lock.legacySnapshotURL.path))
        // Okuma izni dosya kipinden değil girdiden gelir: kip 000 olsa da hesap okuyabilir.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lock.snapshotURL.path)
        #expect(try Data(contentsOf: lock.snapshotURL) == content)
        #expect(lock.readSnapshot() == .loaded(snapshot))

        // Ad çözülemezse girdi eklenemez: kopya 644 olur, komut yine başarılıdır.
        let unknown = marker(in: folder, userName: "paravan-no-such-user-\(UInt32.random(in: 1000...9999))")
        try FileManager.default.removeItem(at: lock.snapshotURL)
        #expect(try run(unknown.createCommand(snapshot: content).replacingOccurrences(of: "/usr/sbin/chown root:wheel", with: "/usr/bin/true")) == 0)
        let fallback = try FileManager.default.attributesOfItem(atPath: unknown.snapshotURL.path)
        #expect((fallback[.posixPermissions] as? NSNumber)?.intValue == 0o644)
        // Kaldırma komutu da sözdizimce geçerlidir ve yalnızca bu hesabın dosyalarını siler.
        let otherMarker = folder.appendingPathComponent("editing-lock-\(getuid() + 1)")
        try Data().write(to: otherMarker)
        #expect(try run(unknown.removeCommand) == 0)
        #expect(!FileManager.default.fileExists(atPath: unknown.fileURL.path) && !FileManager.default.fileExists(atPath: unknown.snapshotURL.path))
        #expect(FileManager.default.fileExists(atPath: otherMarker.path))
    }

    @Test func snapshotIsReadOnlyForItsOwnAccount() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = RuleDocument(rules: [Rule(process: app, action: .deny)])
        let mine = marker(in: folder)
        // Başka bir hesabın işareti bu hesabı kilitlemez.
        let other = marker(in: folder, uid: getuid() + 1)
        try Data().write(to: other.fileURL)
        var theirs = LockSnapshot(document: document)
        theirs.uid = other.uid
        try EditingLockMarker.encodeSnapshot(theirs).write(to: other.snapshotURL)
        #expect(other.isPresent && !mine.isPresent)
        #expect(mine.readSnapshot() == .missing)

        // Bu hesabın işareti var, kopya yok, bozuk ya da başka hesabın: okunamaz (kilit kalır, geri yükleme yok).
        try Data().write(to: mine.fileURL)
        #expect(mine.isPresent)
        #expect(mine.readSnapshot() == .unreadable)
        try Data("garbage".utf8).write(to: mine.snapshotURL)
        #expect(mine.readSnapshot() == .unreadable)
        try EditingLockMarker.encodeSnapshot(theirs).write(to: mine.snapshotURL)
        #expect(mine.readSnapshot() == .unreadable)
        var own = LockSnapshot(document: document)
        own.uid = mine.uid
        try EditingLockMarker.encodeSnapshot(own).write(to: mine.snapshotURL)
        #expect(mine.readSnapshot() == .loaded(own))
        // Root'a ait olmayan dosya sayılmaz.
        #expect(!EditingLockMarker(fileURL: mine.fileURL).isPresent)
    }

    /// Önceki sürümün Mac başına tek işareti ve kimliksiz kopyası eskisi gibi geçerlidir.
    @Test func legacyLockIsStillHonoured() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let mine = marker(in: folder)
        let legacy = LockSnapshot(document: RuleDocument(rules: [Rule(process: app, action: .deny)]))
        try Data().write(to: mine.legacyFileURL)
        #expect(mine.isPresent)
        #expect(mine.readSnapshot() == .missing)
        try EditingLockMarker.encodeSnapshot(legacy).write(to: mine.legacySnapshotURL)
        #expect(legacy.uid == nil && mine.readSnapshot() == .loaded(legacy))
        // Bu hesabın işareti varsa eski kopyaya bakılmaz.
        try Data().write(to: mine.fileURL)
        #expect(mine.readSnapshot() == .unreadable)
    }

    // MARK: B-5 silinen girdiler

    private func listDocument(lastUpdated: Date?, interval: Blocklist.UpdateInterval = .daily) -> (RuleDocument, Blocklist) {
        let list = Blocklist(name: "L", url: URL(string: "https://lists.example/l.txt")!, updateInterval: interval, lastUpdated: lastUpdated, entryCount: 3)
        let entries = ["a.example", "b.example", "c.example"].map {
            Rule(process: .anyProcess, action: .deny, remote: .domain($0), groupID: list.id, origin: .blocklist)
        }
        return (RuleDocument(rules: entries + [Rule(process: app, action: .deny)], blocklists: [list]), list)
    }

    @Test func deletedEntriesAndAFutureUpdateDateAreDetected() throws {
        let now = Date()
        let (original, list) = listDocument(lastUpdated: now.addingTimeInterval(-3600))
        let snapshot = try RuleDocument.decoder().decode(LockSnapshot.self, from: EditingLockMarker.encodeSnapshot(LockSnapshot(document: original, now: now)))
        #expect(snapshot.matches(original, now: now))

        // Girdiler silindi ve güncelleme anı ileri alındı (inceleme bulgusu).
        var tampered = original
        tampered.rules.removeAll { $0.origin == .blocklist }
        tampered.blocklists[0].lastUpdated = now.addingTimeInterval(100 * 365 * 24 * 3600)
        #expect(!snapshot.matches(tampered, now: now))
        #expect(snapshot.listsNeedingUpdate(tampered, now: now) == [list.id])
        let restored = snapshot.restore(into: tampered, now: now)
        #expect(restored.blocklists[0].lastUpdated == nil && restored.blocklists[0].needsUpdate(now: now))

        // Girdi silindi, güncelleme anı değişmedi.
        var deleted = original
        deleted.rules.remove(at: 0)
        #expect(!snapshot.matches(deleted, now: now))
        // Girdi başka bir girdiyle değiştirildi (sayı aynı).
        var swapped = original
        swapped.rules[0].remote = .domain("junk.example")
        #expect(!snapshot.matches(swapped, now: now))
        // Yalnızca güncelleme anı ileride: sonraki güncellemeyi engellerdi.
        var frozen = original
        frozen.blocklists[0].lastUpdated = now.addingTimeInterval(3600)
        #expect(!snapshot.matches(frozen, now: now))
        #expect(snapshot.restore(into: frozen, now: now).blocklists[0].lastUpdated == nil)
        // Kilitlenmeden önceki bir ana çekilen güncelleme anı açıklama sayılmaz.
        deleted.blocklists[0].lastUpdated = now.addingTimeInterval(-60)
        #expect(!snapshot.matches(deleted, now: now))
    }

    /// Kilitliyken olağan güncelleme (girdi sayısı değişir, güncelleme anı kilitlenmeden sonra ve şimdiden önce) alarm vermez.
    @Test func legitimateUpdateWhileLockedIsNotAnAlarm() {
        let lockedAt = Date()
        let (original, list) = listDocument(lastUpdated: nil, interval: .never)
        let snapshot = LockSnapshot(document: original, now: lockedAt)
        let later = lockedAt.addingTimeInterval(2 * 3600)
        let parsed = BlocklistParser.rules(for: BlocklistParser.parse("a.example", format: .domains), blocklist: list, approved: true)
        var updated = original
        updated.rules.removeAll { $0.groupID == list.id }
        updated.rules += parsed
        updated.blocklists[0].lastUpdated = lockedAt.addingTimeInterval(3600)
        updated.blocklists[0].entryCount = parsed.count
        #expect(snapshot.matches(updated, now: later))
        #expect(snapshot.listsNeedingUpdate(updated, now: later).isEmpty)
        // "Güncelleme yok" seçili listede de girdiler silinirse liste işaretlenir (uygulama onu yeniden indirir).
        var deleted = original
        deleted.rules.remove(at: 1)
        #expect(snapshot.listsNeedingUpdate(deleted, now: later) == [list.id])
    }

    /// Önceki (ikinci tur) kopyaların durumunda girdi özetleri yok: silinen girdiler denetlenmez, kopya doğrulanır.
    @Test func snapshotsWithoutEntryDigestsStillVerify() throws {
        let (original, _) = listDocument(lastUpdated: nil)
        var object = try #require(JSONSerialization.jsonObject(with: EditingLockMarker.encodeSnapshot(LockSnapshot(document: original))) as? [String: Any])
        var state = try #require(object["state"] as? [String: Any])
        state.removeValue(forKey: "listEntries")
        state.removeValue(forKey: "takenAt")
        object["state"] = state
        let old = try RuleDocument.decoder().decode(LockSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.state?.listEntries == nil && old.uid == nil)
        var deleted = original
        deleted.rules.remove(at: 0)
        #expect(old.matches(original) && old.matches(deleted))
    }

    // MARK: B-5 bilinmeyen ağ politikası

    @Test func unknownNetworkPolicyLimitsTheAcceptedProfile() {
        let now = Date()
        let home = Profile(name: "Home"), office = Profile(name: "Office"), open = Profile(name: "Open"), kept = Profile(name: "Kept")
        func snapshot(_ policy: UnknownNetworkPolicy, unknownProfile: UUID? = nil) -> (LockSnapshot, RuleDocument) {
            var switching = ProfileSwitching(isEnabled: true, unknownNetworkPolicy: policy, assignments: [
                NetworkAssignment(id: "en0@aa:bb:cc:dd:ee:01", displayName: "Office", profileID: office.id),
                NetworkAssignment(id: "en0@aa:bb:cc:dd:ee:02", displayName: "Cafe", profileID: kept.id, keepsCurrentProfile: true),
            ])
            switching.unknownNetworkProfileID = unknownProfile
            let document = RuleDocument(profiles: [home, office, open, kept], activeProfileID: home.id, profileSwitching: switching)
            return (LockSnapshot(document: document, now: now), document)
        }
        func accepts(_ pair: (LockSnapshot, RuleDocument), _ id: UUID?) -> Bool {
            var document = pair.1
            document.activeProfileID = id
            return pair.0.matches(document, now: now)
        }
        // Bir ağa atanmış profil kabul edilir (açılışta bağlı ağ bilinmez); "etkin profili koru" atamasının profili edilmez.
        for policy in UnknownNetworkPolicy.allCases {
            #expect(accepts(snapshot(policy), office.id))
            #expect(!accepts(snapshot(policy), kept.id))
        }
        // Bilinmeyen ağda yalnızca politikanın verdiği profil.
        #expect(accepts(snapshot(.ask), nil) && !accepts(snapshot(.ask), open.id))
        #expect(accepts(snapshot(.deactivateProfile), nil))
        #expect(!accepts(snapshot(.keepCurrent), nil) && !accepts(snapshot(.keepCurrent), open.id))
        let activating = snapshot(.activateProfile, unknownProfile: open.id)
        #expect(accepts(activating, open.id) && !accepts(activating, nil))
        // Politika "etkinleştir" değilken artakalan profil kimliği sayılmaz.
        #expect(!accepts(snapshot(.ask, unknownProfile: open.id), open.id))
        let (asking, document) = snapshot(.ask)
        var tampered = document
        tampered.activeProfileID = open.id
        #expect(asking.restore(into: tampered, now: now).activeProfileID == home.id)
    }

    // MARK: B-6 yapılandırma profilinin listeleri

    @Test func managedListsAreLeftOutInBothDirections() {
        let now = Date()
        let own = Blocklist(name: "Own", url: URL(string: "https://lists.example/own.txt")!)
        let managed = Blocklist(name: "Managed", url: URL(string: "https://lists.example/managed.txt")!, isManaged: true)
        let ownEntry = Rule(process: .anyProcess, action: .deny, remote: .domain("own.example"), groupID: own.id, origin: .blocklist)
        let managedEntry = Rule(process: .anyProcess, action: .deny, remote: .domain("managed.example"), groupID: managed.id, origin: .blocklist)
        let original = RuleDocument(rules: [ownEntry, managedEntry], blocklists: [own, managed])
        let snapshot = LockSnapshot(document: original, now: now)
        #expect(snapshot.blocklists.map(\.id) == [own.id])
        #expect(snapshot.state?.listEntries?.keys.sorted() == [own.id.uuidString])

        // Profil listeyi kaldırdı, yeni bir liste ekledi ya da girdileri değişti: alarm yok, geri yükleme dokunmaz.
        let replaced = Blocklist(name: "Managed 2", url: URL(string: "https://lists.example/m2.txt")!, isManaged: true)
        var reconciled = original
        reconciled.blocklists = [own, replaced]
        reconciled.rules = [ownEntry]
        #expect(snapshot.matches(reconciled, now: now))
        var emptied = original
        emptied.rules = [ownEntry]
        #expect(snapshot.matches(emptied, now: now))

        // Başka bir nedenle geri yüklenirken yönetilen liste ve girdileri belgedeki hâliyle (aynı kimlikle) kalır.
        var tampered = original
        tampered.rules.append(Rule(process: .anyProcess, action: .allow))
        let restored = snapshot.restore(into: tampered, now: now)
        let restoredIDs = Set(restored.blocklists.map(\.id))
        #expect(restored.blocklists.count == 2 && restoredIDs == [own.id, managed.id])
        #expect(restored.rules.contains { $0.id == managedEntry.id } && !restored.rules.contains { $0.action == .allow })
        #expect(snapshot.matches(restored, now: now))

        // Önceki sürümün kopyasındaki yönetilen liste (eski kimlikle) de karşılaştırılmaz.
        var legacy = LockSnapshot(document: RuleDocument(rules: [ownEntry], blocklists: [own]), now: now)
        legacy.blocklists.append(LockSnapshot.normalized(Blocklist(name: "Managed", url: managed.url, isManaged: true)))
        #expect(legacy.matches(original, now: now))

        // Kendi listesini "yönetilen" diye işaretlemek denetimden kaçırmaz; yönetilen liste adına izin kuralı da yazılamaz.
        var disguised = original
        disguised.blocklists[0].isManaged = true
        disguised.rules.removeAll { $0.id == ownEntry.id }
        #expect(!snapshot.matches(disguised, now: now))
        #expect(snapshot.listsNeedingUpdate(disguised, now: now) == [own.id])
        let back = snapshot.restore(into: disguised, now: now)
        #expect(back.blocklists.filter { $0.id == own.id }.count == 1 && back.blocklists.first { $0.id == own.id }?.isManaged == false)
        var forged = original
        forged.rules.append(Rule(process: .anyProcess, action: .allow, groupID: managed.id, origin: .blocklist))
        #expect(!snapshot.matches(forged, now: now))
    }
}
