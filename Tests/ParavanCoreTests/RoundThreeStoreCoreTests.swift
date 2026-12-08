// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Security
import Testing
@testable import ParavanCore

/// Üçüncü inceleme turu: içe aktarma ve kural grubu kimlikleri, IPv6 desenleri, yedekler, kural dosyası, geçmiş ve
/// sürümler arası fabrika kuralları.
@Suite struct RoundThreeStoreCoreTests {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-store3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func importJSON(_ json: String) throws -> (rules: [Rule], report: RuleOperations.MergeReport) {
        let document = try RuleDocument.decode(Data(json.utf8))
        var rules: [Rule] = []
        let report = RuleOperations.merge(document.rules, into: &rules, approved: false, strategy: .keepExisting)
        return (rules, report)
    }

    private func outgoing(_ process: ProcessIdentity) -> FlowDescriptor {
        FlowDescriptor(process: process, pid: 4242, direction: .outgoing, ipProtocol: .tcp, remoteHost: "evil.example", remoteAddress: "203.0.113.5", remotePort: 443)
    }

    // MARK: B-3 içe aktarılan kimlikler

    /// Yalnızca paket kimliği taşıyan kimlik (imzasız, dosya özetsiz, yolsuz) alınmaz: aynı kimliği bildiren her imzasız
    /// programa uyardı. Apple işareti bunu değiştirmez (yoksa "herhangi bir Apple süreci" olurdu).
    @Test func bundleOnlyIdentityIsNotImported() throws {
        for apple in [false, true] {
            let json = #"[{"process":{"path":"","bundleIdentifier":"com.apple.Safari","displayName":"Safari","isAppleSystem":\#(apple)},"action":"allow"}]"#
            let (rules, report) = try importJSON(json)
            #expect(rules.isEmpty && report.skipped == 1, "apple=\(apple)")
        }
    }

    /// Yolu olan ama dosya özeti olmayan imzasız kimlikte paket kimliği atılır ve Apple işareti kalkar: başka yerdeki aynı
    /// paket kimlikli imzasız program uymaz, kuraldaki yoldaki program uyar.
    @Test func unsignedIdentityWithoutFileHashMatchesOnlyItsPath() throws {
        let json = #"[{"process":{"path":"/Applications/Foo.app/Contents/MacOS/Foo","bundleIdentifier":"com.foo.app","displayName":"Foo","isAppleSystem":true},"action":"allow"}]"#
        let rule = try #require(try importJSON(json).rules.first)
        #expect(rule.process.bundleIdentifier == nil && !rule.process.isAppleSystem && rule.process.path == "/Applications/Foo.app/Contents/MacOS/Foo")
        let engine = RuleEngine()
        let impostor = ProcessIdentity(path: "/Users/x/Downloads/Foo.app/Contents/MacOS/Foo", bundleIdentifier: "com.foo.app", displayName: "Foo", hasSignatureIssue: true)
        #expect(engine.evaluate(outgoing(impostor), rules: [rule]).ruleID == nil)
        let real = ProcessIdentity(path: "/Applications/Foo.app/Contents/MacOS/Foo", bundleIdentifier: "com.foo.app", displayName: "Foo", hasSignatureIssue: true)
        #expect(engine.evaluate(outgoing(real), rules: [rule]).ruleID == rule.id)
    }

    /// Fazla geniş klasörlerin klasör kuralları içe aktarılmaz; başka bir kullanıcının geniş alt klasörü de.
    @Test func tooBroadFolderRulesAreNotImported() throws {
        for path in ["/Users", "/Applications", "/", "/Users/someone", "/Users/someone/Library", "/private/tmp/", "//usr//bin", "/Volumes/Backup"] {
            let json = #"[{"process":{"path":"\#(path)","displayName":"F","isAppleSystem":false},"identityLevel":"folder","action":"allow"}]"#
            let (rules, report) = try importJSON(json)
            #expect(rules.isEmpty && report.skipped == 1, "\(path)")
        }
        let json = #"[{"process":{"path":"/Users/someone/Dev/bin","displayName":"bin","isAppleSystem":false},"identityLevel":"folder","action":"allow"}]"#
        #expect(try importJSON(json).rules.count == 1)
    }

    @Test func coreTooBroadCheckAgreesWithThePicker() {
        let home = "/Users/someone"
        for path in ["/", "/Applications", "/Users", "/Users/other", home, home + "/Library", home + "/Applications", "/Volumes/Backup", "/usr/local", "/System/Volumes/Data"] {
            #expect(RuleOperations.isTooBroadFolder(path, homePath: home), "\(path)")
        }
        for path in [home + "/Dev/bin", "/Volumes/Backup/Tools", "/Applications/Tools", "/usr/local/bin", home + "/Library/Scripts"] {
            #expect(!RuleOperations.isTooBroadFolder(path, homePath: home), "\(path)")
        }
    }

    /// Kullanıcının kendi kurallarının dışa aktarılıp geri alınması kayıpsızdır (yalnızca "kod tanımlayıcısı" düzeyi
    /// bilinçli olarak imza düzeyine döner).
    @Test func ownRulesSurviveAnExportImportRoundTrip() throws {
        let unsignedWithHash = ProcessIdentity(path: "/Users/me/bin/tool", bundleIdentifier: "me.tool", displayName: "tool", fileHash: "aa")
        var originals: [Rule] = [
            Rule(process: unsignedWithHash, action: .allow),
            Rule(process: ProcessIdentity(path: "/Users/me/bin/adhoc", signingIdentifier: "adhoc", displayName: "adhoc", codeHash: "deadbeef"), action: .allow),
            Rule(process: ProcessIdentity(path: "/Applications/T.app/Contents/MacOS/T", bundleIdentifier: "com.t", signingIdentifier: "com.t", teamIdentifier: "ABCDE12345", displayName: "T"), action: .deny),
            Rule(process: ProcessIdentity(path: "/usr/bin/curl", signingIdentifier: "com.apple.curl", displayName: "curl", isAppleSystem: true), action: .allow),
            Rule(process: .anyProcess, action: .deny, remote: .domain("evil.example")),
            Rule(process: .anyAppleProcess, action: .allow, remote: .domain("example.org")),
            Rule(process: ProcessIdentity(path: "/Users/me/Dev/bin", displayName: "bin"), action: .allow, identityLevel: .folder),
            Rule(process: ProcessIdentity(path: "/Users/me/bin/self", signingIdentifier: "selfsigned", displayName: "self", codeHash: "c0de"), action: .allow, includesChildren: true),
        ]
        originals[0].notes = "kept"
        let decoded = try RuleDocument.decode(try RuleDocument(rules: originals).encoded())
        var merged: [Rule] = []
        let report = RuleOperations.merge(decoded.rules, into: &merged, approved: true, strategy: .keepExisting)
        #expect(report.added == originals.count && report.skipped == 0)
        for (original, imported) in zip(originals, merged) {
            #expect(imported.process == original.process && imported.signature == original.signature && imported.notes == original.notes, "\(original.process.path)")
        }
    }

    // MARK: B-2 kural grupları

    /// Kural grubunun kuralları içe aktarılan kurallar gibi denetlenir: takımsız "com.apple." tanımlayıcısı Apple koduna
    /// bağlanır, yalnızca paket kimliği ve geniş klasör alınmaz (atlanan satırlara sayılır), "kod tanımlayıcısı" düzeyi
    /// imza düzeyine döner.
    @Test func ruleGroupRulesAreNormalisedLikeImports() throws {
        let payload = #"""
        [{"process":{"path":"","signingIdentifier":"com.apple.Safari","displayName":"Safari","isAppleSystem":false},"action":"allow"},
         {"process":{"path":"","bundleIdentifier":"com.foo","displayName":"Foo","isAppleSystem":false},"action":"allow","identityLevel":"codeIdentifier"},
         {"process":{"path":"/Users","displayName":"U","isAppleSystem":false},"action":"allow","identityLevel":"folder"},
         {"process":{"path":"/Applications/T.app/Contents/MacOS/T","signingIdentifier":"com.t","teamIdentifier":"ABCDE12345","displayName":"T","isAppleSystem":false},"action":"deny","identityLevel":"codeIdentifier"}]
        """#
        let list = Blocklist(name: "G", url: try #require(URL(string: "https://rules.example/g.json")), isRuleGroup: true)
        let parsed = try BlocklistUpdate.parse(Data(payload.utf8), blocklist: list, approved: false)
        #expect(parsed.format == .paravanRules && parsed.rules.count == 2 && parsed.skippedLines == 2)
        let safari = try #require(parsed.rules.first { $0.process.signingIdentifier == "com.apple.Safari" })
        #expect(safari.process.isAppleSystem && safari.origin == .blocklist && safari.groupID == list.id)
        let team = try #require(parsed.rules.first { $0.process.signingIdentifier == "com.t" })
        #expect(team.identityLevel == .signature)
        let rules = BlocklistUpdate.applied(parsed, blocklist: list, previous: [])
        let impostor = ProcessIdentity(path: "/private/tmp/x", signingIdentifier: "com.apple.Safari", displayName: "x", codeHash: "ab")
        #expect(RuleEngine().evaluate(outgoing(impostor), rules: rules).ruleID == nil)
    }

    // MARK: B-4 IPv6 desenleri

    @Test func newIPv6PatternsWithCompressionOrUnmatchableGroupsAreInvalid() {
        for pattern in ["2001:db8:abcd::*", "fe80::*", "::ffff:a00:*", "*::1", ":db8:*", "2001:db8:*:", "2001:db8:01*", "2001:00*", "0:0:0:0:0:ffff:*", "0:0:0:0:0:FFFF*"] {
            #expect(!HostPattern.isValid(pattern), "\(pattern)")
            #expect(RemoteSpec.parse(pattern) == nil, "\(pattern)")
        }
        for pattern in ["2001:db8:*", "2001:db8:0:*", "2001:0db8:*", "2001:db8:1*", "2001:db8:*:5", "*:1", "0:0:0:0:0:ff*", "64:ff9b:0:0:0:0:*"] {
            #expect(HostPattern.isValid(pattern), "\(pattern)")
        }
    }

    /// Saklanmış "X::*" deseni tam metinde "X:0:*" olarak karşılaştırılır: sıkıştırılınca başka biçimde yazılan
    /// adreslere de uyar, X'ten sonra sıfır olmayan grup taşıyan adreslere uymaz. Öncelik buna göre ölçülür.
    @Test func storedCompressedPatternsMatchWhatTheirAuthorMeant() throws {
        func m(_ pattern: String, _ address: String) throws -> Bool { HostPattern.matchesAddress(pattern, try #require(IPAddress.parse(address))) }
        #expect(try m("2001:db8:abcd::*", "2001:db8:abcd::5"))
        #expect(try m("2001:db8:abcd::*", "2001:db8:abcd:0:1::"))
        #expect(try m("2001:db8:abcd::*", "2001:db8:abcd:0:1:0:0:1"))
        #expect(try !m("2001:db8:abcd::*", "2001:db8:abcd:1::5"))
        #expect(try m("1:2:3:4:5:6:7::*", "1:2:3:4:5:6:7:0"))
        #expect(try !m("1:2:3:4:5:6:7::*", "1:2:3:4:5:6:7:1"))
        #expect(try m("fe80::*", "fe80::1%en0") && !m("fe80::*", "fe80:1::1"))
        #expect(HostPattern.addressPrefixBits("2001:db8:abcd::*") == 64)
        #expect(HostPattern.addressPrefixBits("2001:db8::*:5") == 48)
        #expect(HostPattern.addressPrefixBits("2001:db8:*") == 32 && HostPattern.addressPrefixBits("85.140.*.*") == 16)
        // Öncelik: "/64" eski desen "/48" yeni desenden dardır (eşitlikte ret kazanırdı).
        let wide = Rule(process: .anyProcess, action: .deny, remote: .pattern("2001:db8:abcd:*"))
        let narrow = Rule(process: .anyProcess, action: .allow, remote: .pattern("2001:db8:abcd::*"))
        let verdict = RuleEngine().evaluate(FlowDescriptor(process: .anyProcess, pid: 1, direction: .outgoing, ipProtocol: .tcp, remoteAddress: "2001:db8:abcd:0:1::", remotePort: 443), rules: [wide, narrow])
        #expect(verdict.ruleID == narrow.id)
    }

    // MARK: B-8 sabit bağ olmayan birimler

    /// Bağ kurulamayınca kullanılan özel oluşturma var olan dosyanın üzerine yazmaz ve içeriği tam yazar.
    @Test func exclusiveCreateNeverOverwrites() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("daily-x.paravanbackup")
        try BackupStore.createExclusively(Data("first".utf8), at: url)
        #expect(try Data(contentsOf: url) == Data("first".utf8))
        #expect(throws: CocoaError(.fileWriteFileExists)) { try BackupStore.createExclusively(Data("second".utf8), at: url) }
        #expect(try Data(contentsOf: url) == Data("first".utf8))
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    // MARK: B-9 yedekten geri yükleme

    @Test func restoredDocumentDropsForgedOrigins() throws {
        let t = ProcessIdentity(path: "/Applications/T.app/Contents/MacOS/T", signingIdentifier: "com.t", teamIdentifier: "ABCDE12345", displayName: "T")
        let list = Blocklist(name: "L", url: try #require(URL(string: "https://lists.example/l.txt")))
        let forgedAllow = Rule(process: t, action: .allow, origin: .identityCheck)
        let realDeny = Rule(process: t, action: .deny, isPriority: true, origin: .identityCheck)
        var orphan = Rule(process: .anyProcess, action: .allow, remote: .domain("evil.example"), origin: .blocklist)
        orphan.groupID = UUID()
        var noGroup = Rule(process: .anyProcess, action: .allow, remote: .domain("evil2.example"), origin: .blocklist)
        noGroup.groupID = nil
        var entry = Rule(process: .anyProcess, action: .deny, remote: .domain("ads.example"), origin: .blocklist)
        entry.groupID = list.id
        let user = Rule(process: t, action: .deny, isPriority: true)
        let document = RuleDocument(rules: FactoryRules.all + [forgedAllow, realDeny, orphan, noGroup, entry, user], blocklists: [list])
        let restored = RuleOperations.restorable(try RuleDocument.decode(try document.encoded()))
        let demoted = try #require(restored.rules.first { $0.id == forgedAllow.id })
        #expect(demoted.origin == .user && !demoted.isApproved)
        #expect(restored.rules.first { $0.id == realDeny.id }?.origin == .identityCheck)
        #expect(!restored.rules.contains { $0.id == orphan.id || $0.id == noGroup.id })
        #expect(restored.rules.contains { $0.id == entry.id } && restored.rules.contains { $0.id == user.id })
        #expect(restored.rules.count == FactoryRules.all.count + 4)
        // Öncelikli kullanıcı reddi artık kazanır.
        #expect(RuleEngine().evaluate(outgoing(t), rules: restored.rules.filter { $0.id != realDeny.id }).ruleID == user.id)
        // Bu Mac'in kendi yedeği değişmez.
        let own = RuleDocument(rules: FactoryRules.all + [realDeny, entry, user], blocklists: [list])
        #expect(RuleOperations.restorable(own) == own)
    }

    // MARK: B-10 izinleri yüzünden okunamayan kural dosyası

    @Test func ruleFilesThatExistButCannotBeOpenedAreUnreadable() throws {
        let folder = try temporaryFolder()
        defer {
            for name in ["rules.paravanrules", "rules.paravanrules.bak"] {
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: folder.appendingPathComponent(name).path)
            }
            try? FileManager.default.removeItem(at: folder)
        }
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        let mine = RuleDocument(rules: [Rule(process: identity("Editor", signing: "test.editor", team: "TEAM"), action: .deny)])
        try store.save(mine)
        try store.save(mine)
        let previous = store.fileURL.appendingPathExtension("bak")
        // Yalnızca asıl dosya kapalı: önceki kopyadan okunur.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: store.fileURL.path)
        guard (try? Data(contentsOf: store.fileURL)) == nil else { return } // root olarak çalışıyorsa izin denetlenmez
        if case .loaded(let document, let fromPreviousCopy) = store.loadResult() {
            #expect(fromPreviousCopy && document.rules == mine.rules)
        } else {
            Issue.record("the previous copy should be read")
        }
        // İkisi de kapalı: okunamaz (yok değil).
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: previous.path)
        #expect(store.loadResult() == .unreadable)
        #expect(store.load() == nil)
    }

    // MARK: B-11 geçici Anahtar Zinciri hatası

    /// Anahtar Zinciri anahtarı şimdilik vermiyorsa okuma geçici hatayla biter (dosya yana alınmaz); anahtar yoksa ya da
    /// dosya var olan anahtarla çözülemiyorsa kalıcı hatadır.
    @Test func keychainFailuresAreTemporaryButMissingOrWrongKeysArePermanent() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("history.paravanhistory")
        let keys = FlakyHistoryKeys(key: SymmetricKey(size: .bits256))
        let store = HistoryStore(fileURL: url, keyProvider: keys)
        try store.save(HistorySnapshot(records: [], samples: [TrafficSample(date: Date(), bytesIn: 1, bytesOut: 1)]))
        keys.failing = true
        do {
            _ = try store.load()
            Issue.record("load should fail while the keychain refuses")
        } catch {
            #expect(!HistoryStore.isPermanentLoadFailure(error))
        }
        // Kaydetme de yazmaz (anahtar alınamıyor): dosya aynı kalır.
        let original = try Data(contentsOf: url)
        #expect(throws: (any Error).self) { try store.save(HistorySnapshot(records: [], samples: [])) }
        #expect(try Data(contentsOf: url) == original)
        keys.failing = false
        #expect(try store.load()?.samples.count == 1)
        // Anahtar yok: kalıcı.
        do {
            _ = try HistoryStore(fileURL: url, keyProvider: InMemoryHistoryKeyProvider()).load()
            Issue.record("a missing key must not open the file")
        } catch {
            #expect(HistoryStore.isPermanentLoadFailure(error))
        }
        // Başka anahtar: kalıcı.
        do {
            _ = try HistoryStore(fileURL: url, keyProvider: InMemoryHistoryKeyProvider(key: SymmetricKey(size: .bits256))).load()
            Issue.record("a different key must not open the file")
        } catch {
            #expect(HistoryStore.isPermanentLoadFailure(error))
        }
    }

    // MARK: Sürümler arası fabrika kuralları

    /// Eski bir sürümün kullanıcı kuralına indirdiği fabrika kuralı yükseltmede yeniden fabrika kuralı olur; değiştirilmiş
    /// kopya yeni kimlikle kalır ve fabrika kuralı ayrıca eklenir. Tekrarlanan çağrı bir şey değiştirmez.
    @Test func factoryRuleDemotedByAnOlderVersionComesBack() throws {
        let definition = FactoryRules.all[0]
        var demoted = definition
        demoted.origin = .user
        demoted.isApproved = false
        demoted.isEnabled = false
        demoted.notes = "kapalı"
        var rules = [demoted]
        FactoryRules.ensure(in: &rules)
        #expect(rules.count == FactoryRules.all.count)
        let restored = try #require(rules.first { $0.id == definition.id })
        #expect(restored.origin == .factory && restored.isLocked && !restored.isEnabled && restored.notes == "kapalı" && restored.isApproved)
        var again = rules
        FactoryRules.ensure(in: &again)
        #expect(again == rules)

        var edited = Rule(id: definition.id, process: .anyProcess, action: .allow, remote: .any, origin: .user)
        edited.notes = "edited"
        var mixed = [edited]
        FactoryRules.ensure(in: &mixed)
        #expect(mixed.count == FactoryRules.all.count + 1)
        #expect(mixed.first { $0.id == definition.id } == definition)
        let copy = try #require(mixed.first { $0.notes == "edited" })
        #expect(copy.origin == .user && copy.id != definition.id && copy.remote == .any)
        var stable = mixed
        FactoryRules.ensure(in: &stable)
        #expect(stable == mixed)

        // Aynı kimlikli iki kopya: biri fabrika kuralı olur, öteki yeni kimlik alır (yinelenen kimlik kalmaz).
        var twins = [demoted, demoted]
        FactoryRules.ensure(in: &twins)
        #expect(Set(twins.map(\.id)).count == twins.count)
        #expect(twins.filter { $0.id == definition.id }.count == 1)
    }
}

/// Anahtar Zinciri'nin geçici reddini taklit eden anahtar kaynağı.
final class FlakyHistoryKeys: HistoryKeyProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SymmetricKey?
    private var refusing = false

    var failing: Bool {
        get { lock.withLock { refusing } }
        set { lock.withLock { refusing = newValue } }
    }

    init(key: SymmetricKey?) {
        stored = key
    }

    func key(create: Bool) throws -> SymmetricKey? {
        try lock.withLock {
            if refusing { throw KeychainHistoryKeyProvider.KeychainError.status(errSecInteractionNotAllowed) }
            if stored == nil, create { stored = SymmetricKey(size: .bits256) }
            return stored
        }
    }

    func deleteKey() throws {
        lock.withLock { stored = nil }
    }
}
