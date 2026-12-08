// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Kural çekirdeğinin güvenlik sertleştirmeleri: içe aktarmada kökene güvenmeme, dosya özeti iğnesi, ad ve adres
/// desenlerinin ayrılması, Punycode taşması, dosyadan okunan süre ve sayaçlar, ihtiyatlı gereksizlik çözümlemesi,
/// klasör eşleşmesi, DHCP fabrika kuralı, kural grubu tanımlayıcıları ve uyarı şablonu.
@Suite struct SecurityRulesTests {
    let engine = RuleEngine()
    let terminal = identity("Terminal", signing: "com.apple.Terminal", apple: true)
    let curl = identity("curl", path: "/usr/bin/curl", signing: "com.apple.curl", apple: true)
    let app = identity("Tool", signing: "test.tool", team: "T")

    func decodeRule(_ json: String) throws -> Rule {
        try RuleDocument.decoder().decode(Rule.self, from: Data(json.utf8))
    }

    func milliseconds(_ date: Date) -> Int64 { PreciseDate.milliseconds(date) }

    // MARK: - İçe aktarma

    @Test func importDistrustsOriginGroupAndCounters() {
        var hidden = Rule(process: .anyProcess, action: .allow, groupID: UUID(), origin: .blocklist, lastUsedAt: Date(), useCount: 99)
        hidden.createdAt = Date().addingTimeInterval(400 * 24 * 3600)
        let elevated = Rule(process: app, action: .allow, remote: .domain("example.com"), origin: .identityCheck)
        let factory = Rule(process: .anyProcess, action: .allow, remote: .localNetwork, origin: .factory)

        for strategy in RuleOperations.MergeStrategy.allCases {
            var rules: [Rule] = []
            let report = RuleOperations.merge([hidden, elevated, factory], into: &rules, approved: false, strategy: strategy)
            #expect(report.added == 3 && rules.count == 3)
            #expect(rules.allSatisfy { $0.origin == .user && $0.groupID == nil && $0.useCount == 0 && $0.lastUsedAt == nil && !$0.isApproved })
            #expect(rules.allSatisfy { $0.createdAt <= Date().addingTimeInterval(1) })
        }
        var plain: [Rule] = []
        #expect(RuleOperations.merge([hidden, elevated], into: &plain, approved: false) == 2)
        #expect(plain.allSatisfy { $0.origin == .user && $0.groupID == nil && $0.useCount == 0 })
    }

    @Test func importedIdentityCheckOriginCannotOutrankAPriorityDeny() {
        let deny = Rule(process: app, action: .deny, isPriority: true)
        let elevated = Rule(process: app, action: .allow, remote: .domain("example.com"), origin: .identityCheck)
        var rules = [deny]
        _ = RuleOperations.merge([elevated], into: &rules, approved: true, strategy: .keepExisting)
        #expect(engine.evaluate(flow(app, host: "www.example.com"), rules: rules) == .deny(ruleID: deny.id))
    }

    // MARK: - Dosya özeti

    @Test func fileHashPinRefusesSignedImpostor() {
        let pinned = ProcessIdentity(path: "/usr/local/bin/tool", bundleIdentifier: "org.foo.u", fileHash: "aa")
        let same = ProcessIdentity(path: "/usr/local/bin/tool", bundleIdentifier: "org.foo.u", hasSignatureIssue: true, fileHash: "aa")
        let changed = ProcessIdentity(path: "/usr/local/bin/tool", bundleIdentifier: "org.foo.u", hasSignatureIssue: true, fileHash: "bb")
        let unknown = ProcessIdentity(path: "/usr/local/bin/tool", bundleIdentifier: "org.foo.u")
        let signedSamePath = ProcessIdentity(path: "/usr/local/bin/tool", signingIdentifier: "tool-55aa", codeHash: "c1")
        let signedSameBundle = ProcessIdentity(path: "/tmp/X.app/Contents/MacOS/X", bundleIdentifier: "org.foo.u", signingIdentifier: "org.foo.u", codeHash: "c2")
        #expect(pinned.matches(same))
        #expect(!pinned.matches(changed) && !pinned.matches(unknown))
        #expect(!pinned.matches(signedSamePath) && !pinned.matches(signedSameBundle))
        // Özeti olmayan (eski) imzasız kural eskisi gibi paket kimliği ya da yolla eşlenir.
        let legacy = ProcessIdentity(path: "/usr/local/bin/tool", bundleIdentifier: "org.foo.u")
        #expect(legacy.matches(same) && legacy.matches(changed))
        let rule = Rule(process: pinned, action: .allow)
        #expect(engine.evaluate(flow(signedSameBundle), rules: [rule]) == .ask)
        #expect(engine.evaluate(flow(same), rules: [rule]) == .allow(ruleID: rule.id))
    }

    // MARK: - Desenler

    @Test func addressPatternMatchesAddressesOnly() throws {
        let allow = Rule(process: .anyProcess, action: .allow, remote: .pattern("192.168.*.*"))
        #expect(!engine.matches(allow, flow(host: "192.168.1.attacker.example", address: "6.6.6.6")))
        #expect(engine.matches(allow, flow(host: "192.168.1.attacker.example", address: "192.168.1.9")))
        #expect(engine.matches(allow, flow(host: nil, address: "::ffff:192.168.7.1")))
        #expect(!engine.matches(allow, flow(host: nil, address: "fe80::192")))
        let six = Rule(process: .anyProcess, action: .deny, remote: .pattern("2001:db8:*"))
        #expect(engine.matches(six, flow(host: nil, address: "2001:db8::1")) && !engine.matches(six, flow(host: nil, address: "2001:db9::1")))
        #expect(!engine.matches(six, flow(host: "2001:db8:x", address: "6.6.6.6")))
        #expect(HostPattern.matchesAddress("85.140.*.*", try #require(IPAddress.parse("85.140.3.9"))))
        #expect(!HostPattern.matchesName("85.140.*.*", "85.140.a.attacker.example"))
    }

    @Test func namePatternMatchesNamesOnly() {
        let deny = Rule(process: .anyProcess, action: .deny, remote: .pattern("ad*.cafe.de"))
        #expect(!HostPattern.isAddressShaped("ad*.cafe.de") && HostPattern.isAddressShaped("85.140.*.*") && HostPattern.isAddressShaped("fe80::*"))
        #expect(engine.matches(deny, flow(host: "ads.cafe.de")) && engine.matches(deny, flow(host: "ADS.Cafe.de.")))
        #expect(!engine.matches(deny, flow(host: nil, address: "10.0.0.1")))
        // Ad deseni adres metnine uymaz.
        let odd = Rule(process: .anyProcess, action: .deny, remote: .pattern("*.example.1*"))
        #expect(!engine.matches(odd, flow(host: nil, address: "10.0.0.1")))
    }

    @Test func patternNeedsOneCompleteLiteralPart() {
        for valid in ["*.example.com", "ads*.example.com", "api-*.example.com", "85.140.*.*", "10.*", "2001:db8:*", "fe80:0:*"] {
            #expect(HostPattern.isValid(valid), "\(valid)")
        }
        for invalid in ["*e*", "*.*m", "*.c*", "*", "*.*", "*.*.*.*", "*:*", "api-*", "exa*mple:80", "a b*.com", "example.com", "", "fe80::*"] {
            #expect(!HostPattern.isValid(invalid), "\(invalid)")
        }
        #expect(RemoteSpec.parse("*e*") == nil && RemoteSpec.parse("85.140.*.*") == .pattern("85.140.*.*"))
    }

    @Test func addressPatternRanksLikeAnAddressRange() {
        let pattern = Rule(process: .anyProcess, action: .deny, remote: .pattern("85.140.*.*"))
        let range = Rule(process: .anyProcess, action: .deny, remote: .addressRange("85.140.0.0/16"))
        let domain = Rule(process: .anyProcess, action: .allow, remote: .domain("cdn.tracker.example.com"))
        #expect(engine.specificity(of: pattern) == engine.specificity(of: range))
        #expect(engine.evaluate(flow(host: "a.cdn.tracker.example.com", address: "85.140.1.2"), rules: [domain, pattern]) == .deny(ruleID: pattern.id))
        // Adres deseni ada bağlı değildir: sunucu adı beklenmez.
        let allow = Rule(process: .anyProcess, action: .allow, remote: .pattern("85.140.*.*"))
        #expect(!engine.shouldAwaitServerName(flow(host: nil, address: "203.0.113.9"), index: RuleIndex([allow]), deniesWithoutRule: true))
    }

    // MARK: - Punycode

    @Test func punycodeOverflowIsRejectedWithoutTrapping() {
        #expect(Punycode.decode("hz767205604493046e") == nil)
        #expect(IDN.forms(of: "xn--hz767205604493046e.example.com") == nil)
        #expect(Punycode.decode("mnchen-3ya") == "münchen")
    }

    // MARK: - Dosyadan okunan süre ve sayaçlar

    @Test func timedRuleWithoutExpiryNeverBecomesPermanent() throws {
        let process = #"{"path":"/usr/bin/curl","displayName":"curl","isAppleSystem":false}"#
        let now = Date()
        // Eski oluşturulma anı: süre çoktan dolmuş.
        let old = try decodeRule(#"{"process":\#(process),"action":"allow","lifetime":"oneHour","createdAt":\#(milliseconds(now.addingTimeInterval(-7200)))}"#)
        #expect(old.isExpired(at: now))
        // Oluşturulma anı yok ya da gelecekte: en geç şimdi + süre.
        let bare = try decodeRule(#"{"process":\#(process),"action":"allow","lifetime":"oneHour"}"#)
        let future = try decodeRule(#"{"process":\#(process),"action":"allow","lifetime":"oneHour","createdAt":\#(milliseconds(now.addingTimeInterval(400 * 24 * 3600)))}"#)
        for rule in [bare, future] {
            let end = try #require(rule.expiresAt)
            #expect(end <= Date().addingTimeInterval(3600 + 1) && rule.isExpired(at: Date().addingTimeInterval(3600 + 2)))
        }
        // Bellekte bitiş anı olmayan süreli kural da dolmuş sayılır.
        var loose = Rule(process: curl, action: .allow, lifetime: .oneHour)
        loose.expiresAt = nil
        #expect(loose.isExpired(at: now))
        #expect(!Rule(process: curl, action: .allow).isExpired(at: now.addingTimeInterval(10 * 365 * 24 * 3600)))
    }

    @Test func expiryFromAFileIsCappedByTheLifetime() throws {
        let process = #"{"path":"/usr/bin/curl","displayName":"curl","isAppleSystem":false}"#
        let far = milliseconds(Date().addingTimeInterval(20 * 365 * 24 * 3600))
        let year = TimeInterval(RuleLifetime.maxCustomMinutes) * 60
        let preset = try decodeRule(#"{"process":\#(process),"action":"allow","lifetime":"oneHour","expiresAt":\#(far)}"#)
        #expect(try #require(preset.expiresAt) <= Date().addingTimeInterval(3600 + 1))
        let custom = try decodeRule(#"{"process":\#(process),"action":"allow","lifetime":"custom","expiresAt":\#(far)}"#)
        #expect(try #require(custom.expiresAt) <= Date().addingTimeInterval(year + 1))
        #expect(try decodeRule(#"{"process":\#(process),"action":"allow","lifetime":"custom"}"#).isExpired())
        // Uygulamanın kendi yazdığı kurallar değişmeden okunur.
        var own = Rule(process: curl, action: .allow, lifetime: .thirtyDays)
        #expect(try RuleDocument.decoder().decode(Rule.self, from: RuleDocument.encoder().encode(own)) == own)
        own.setCustomLifetime(minutes: RuleLifetime.maxCustomMinutes)
        #expect(try RuleDocument.decoder().decode(Rule.self, from: RuleDocument.encoder().encode(own)) == own)
    }

    @Test func countersFromAFileCannotTrap() throws {
        let process = #"{"path":"/usr/bin/curl","displayName":"curl","isAppleSystem":false}"#
        let negative = try decodeRule(#"{"process":\#(process),"action":"allow","useCount":-5}"#)
        #expect(negative.useCount == 0)
        var rules = [try decodeRule(#"{"process":\#(process),"action":"allow","useCount":9223372036854775807}"#)]
        RuleOperations.recordUse(of: rules[0].id, in: &rules)
        #expect(rules[0].useCount == Int.max && rules[0].lastUsedAt != nil)
    }

    @Test func sessionRuleFromTheFutureIsPruned() {
        let now = Date(), boot = now.addingTimeInterval(-3600)
        let current = Rule(process: curl, action: .allow, lifetime: .untilRestart, createdAt: now.addingTimeInterval(-60))
        let forged = Rule(process: curl, action: .allow, lifetime: .untilRestart, createdAt: now.addingTimeInterval(400 * 24 * 3600))
        let stale = Rule(process: curl, action: .allow, lifetime: .untilQuit, createdAt: boot.addingTimeInterval(-1))
        let permanent = Rule(process: curl, action: .deny)
        #expect(RuleOperations.pruneSessionRules([current, forged, stale, permanent], bootTime: boot, now: now) == [current, permanent])
    }

    // MARK: - Gereksizlik çözümlemesi

    @Test func folderDenyPriorityIsNotReportedUnnecessary() {
        let folder = Rule(process: ProcessIdentity(path: "/Apps/Tools"), action: .deny, isPriority: true, identityLevel: .folder)
        let inside = Rule(process: identity("foo", path: "/Apps/Tools/foo", signing: "test.foo", team: "T"), action: .allow)
        let target = flow(inside.process)
        #expect(engine.evaluate(target, rules: [folder, inside]) == .deny(ruleID: folder.id))
        var plain = folder
        plain.isPriority = false
        #expect(engine.evaluate(target, rules: [plain, inside]) == .allow(ruleID: inside.id))
        #expect(RuleAnalysis.findings(in: [folder, inside], engine: engine)[folder.id]?.contains(.unnecessaryPriority) != true)
    }

    @Test func inheritedDenyIsNotReportedCovered() {
        let tree = RuleEngine(ancestors: { [terminal] _ in [terminal] })
        let narrow = Rule(process: terminal, action: .deny, remote: .domain("example.com"), includesChildren: true)
        let broad = Rule(process: terminal, action: .deny, includesChildren: true)
        let child = Rule(process: curl, action: .allow)
        let target = flow(curl, host: "www.example.com")
        #expect(tree.evaluate(target, rules: [narrow, broad, child]) == .deny(ruleID: narrow.id))
        #expect(tree.evaluate(target, rules: [broad, child]) == .allow(ruleID: child.id))
        let findings = RuleAnalysis.findings(in: [narrow, broad, child], engine: tree)
        #expect(findings[narrow.id]?.contains(.coveredBy(broad.id)) != true)
        // Karşıt kural yokken dar kural gerçekten gereksizdir.
        #expect(RuleAnalysis.findings(in: [narrow, broad], engine: tree)[narrow.id] == [.coveredBy(broad.id)])
    }

    @Test func pathRulesAtDifferentPathsDoNotCoverEachOther() {
        let first = Rule(process: identity("Tool", path: "/a/tool", signing: "test.tool", team: "T"), action: .deny, identityLevel: .path)
        let second = Rule(process: identity("Tool", path: "/b/tool", signing: "test.tool", team: "T"), action: .deny, identityLevel: .path)
        #expect(RuleAnalysis.findings(in: [first, second], engine: engine).isEmpty)
        #expect(!RuleAnalysis.covers(first, second, engine: engine) && !RuleAnalysis.covers(second, first, engine: engine))
        var twin = first
        twin.id = UUID()
        #expect(RuleAnalysis.covers(first, twin, engine: engine))
        // Klasör kuralı yalnızca içindeki klasörün kuralını kapsar.
        let outer = Rule(process: ProcessIdentity(path: "/Apps"), action: .deny, identityLevel: .folder)
        let inner = Rule(process: ProcessIdentity(path: "/Apps/Tools"), action: .deny, identityLevel: .folder)
        let other = Rule(process: ProcessIdentity(path: "/AppsEvil/Tools"), action: .deny, identityLevel: .folder)
        #expect(RuleAnalysis.covers(outer, inner, engine: engine) && !RuleAnalysis.covers(inner, outer, engine: engine))
        #expect(!RuleAnalysis.covers(outer, other, engine: engine) && !RuleAnalysis.mayOverlap(inner, other, engine: engine))
    }

    @Test func coverageFollowsRealIdentityMatching() {
        // Apple kuralı, aynı tanımlayıcıyı taşıyan ad-hoc kuralı kapsamaz.
        let apple = Rule(process: curl, action: .allow)
        let adHoc = Rule(process: ProcessIdentity(path: "/tmp/c", signingIdentifier: "com.apple.curl", codeHash: "c1"), action: .allow)
        #expect(!RuleAnalysis.covers(apple, adHoc, engine: engine))
        // Dosya özetine bağlı kural bağlı olmayanı kapsamaz; tersi kapsar.
        let pinned = Rule(process: ProcessIdentity(path: "/usr/local/bin/tool", fileHash: "aa"), action: .allow)
        let loose = Rule(process: ProcessIdentity(path: "/usr/local/bin/tool"), action: .allow)
        #expect(!RuleAnalysis.covers(pinned, loose, engine: engine) && RuleAnalysis.covers(loose, pinned, engine: engine))
        // Ağ araçları ayarı açıkken toplu Apple izni curl'ün kendi iznini kapsamaz.
        let blanket = Rule(process: .anyAppleProcess, action: .allow)
        #expect(RuleAnalysis.covers(blanket, apple, engine: engine))
        #expect(!RuleAnalysis.covers(blanket, apple, engine: RuleEngine(asksForNetworkTools: true)))
    }

    // MARK: - Klasör eşleşmesi

    @Test func folderMatchingComparesPathComponents() {
        let folder = ProcessIdentity(path: "/Apps/Foo")
        func inside(_ path: String) -> Bool { folder.matches(ProcessIdentity(path: path), level: .folder) }
        #expect(inside("/Apps/Foo/tool") && inside("/Apps/Foo/Sub/tool") && inside("/Apps/Foo/\u{301}x"))
        #expect(!inside("/Apps/FooEvil/tool") && !inside("/Apps/Foo") && !inside("/Apps") && !inside(""))
        #expect(ProcessIdentity(path: "/Apps/Foo/").matches(ProcessIdentity(path: "/Apps/Foo/tool"), level: .folder))
        #expect(!ProcessIdentity(path: "/").matches(ProcessIdentity(path: "/bin/ls"), level: .folder))
        #expect(!ProcessIdentity(path: "//").matches(ProcessIdentity(path: "/bin/ls"), level: .folder))
    }

    // MARK: - Fabrika kuralları

    @Test func dhcpFactoryRuleIsLimitedToLocalNetworkAndBroadcast() throws {
        let deny = Rule(process: app, action: .deny, direction: .any)
        let rules = FactoryRules.all + [deny]
        let dhcp = try #require(FactoryRules.all.first { $0.id == FactoryRules.id("dhcp") })
        #expect(engine.evaluate(flow(app, proto: .udp, host: nil, address: "6.6.6.6", port: 67), rules: rules) == .deny(ruleID: deny.id))
        #expect(engine.evaluate(flow(app, proto: .udp, host: nil, address: "255.255.255.255", port: 67), rules: rules) == .allow(ruleID: dhcp.id))
        #expect(engine.evaluate(flow(app, direction: .incoming, proto: .udp, host: nil, address: "192.168.1.1", port: 68), rules: [dhcp, deny]) == .allow(ruleID: dhcp.id))
        #expect(engine.evaluate(flow(app, proto: .udp, host: nil, address: "169.254.10.1", port: 67), rules: [dhcp, deny]) == .allow(ruleID: dhcp.id))
    }

    @Test func storedFactoryRuleTakesTheCurrentDefinition() throws {
        var stored = Rule(id: FactoryRules.id("dhcp"), process: .anyProcess, action: .allow, direction: .any, ipProtocol: .udp, ports: .range(67...68), isEnabled: false, origin: .factory, createdAt: .distantPast, useCount: 5)
        stored.notes = "x"
        let canonical = FactoryRules.canonical(stored)
        #expect(canonical.remotes == [.localNetwork, .broadcast] && !canonical.isEnabled && canonical.useCount == 5 && canonical.notes == "x")
        #expect(FactoryRules.all.allSatisfy { FactoryRules.canonical($0) == $0 })
        let user = Rule(process: app, action: .allow)
        #expect(FactoryRules.canonical(user) == user)
        // Eski belgedeki (her yere açık) DHCP kuralı çözülürken yeni tanıma taşınır; öncelik verilmiş bir fabrika kuralı
        // da tanımına döner.
        let decoded = try RuleDocument.decoder().decode(Rule.self, from: RuleDocument.encoder().encode(stored))
        #expect(decoded == canonical)
        var enabled = stored
        enabled.isEnabled = true
        enabled.isPriority = true
        let migrated = try RuleDocument.decoder().decode(Rule.self, from: RuleDocument.encoder().encode(enabled))
        #expect(!migrated.isPriority)
        let deny = Rule(process: app, action: .deny, direction: .any)
        #expect(engine.evaluate(flow(app, proto: .udp, host: nil, address: "6.6.6.6", port: 67), rules: [migrated, deny]) == .deny(ruleID: deny.id))
    }

    // MARK: - Kural grubu ve uyarı şablonu

    @Test func teamlessAppleIdentifierInAGroupMatchesOnlyAppleCode() throws {
        let data = Data(#"{"rules":[{"action":"allow","process":"identifier.com.apple.curl"}]}"#.utf8)
        let rule = try #require(RuleGroupFile.parse(data)?.rules.first)
        #expect(rule.process.isAppleSystem)
        let impostor = ProcessIdentity(path: "/tmp/c", signingIdentifier: "com.apple.curl", codeHash: "c1")
        #expect(engine.evaluate(flow(impostor), rules: [rule]) == .ask)
        #expect(engine.evaluate(flow(curl), rules: [rule]) == .allow(ruleID: rule.id))
    }

    @Test func alertTemplateNeverBuildsADomainFromAnAddress() {
        let literal = flow(app, host: "1.2.3.4", address: "1.2.3.4")
        #expect(RuleTemplate(remoteScope: .domain).rule(for: literal, action: .allow, approved: true).remote == .address("1.2.3.4"))
        #expect(RuleTemplate(remoteScope: .host).rule(for: literal, action: .allow, approved: true).remote == .address("1.2.3.4"))
        #expect(RuleTemplate(remoteScope: .domain).rule(for: flow(app, host: "www.example.com"), action: .allow, approved: true).remote == .domain("example.com"))
        #expect(DomainName.registrableDomain("1.2.3.4") == "1.2.3.4" && DomainName.registrableDomain("2001:db8::1") == "2001:db8::1")
        #expect(DomainName.registrableDomain("www.example.or.jp") == "example.or.jp")
        #expect(DomainName.registrableDomain("example.ne.jp") == "example.ne.jp")
        #expect(DomainName.registrableDomain("a.x.sch.uk") == "x.sch.uk")
        #expect(DomainName.registrableDomain("www.example.go.kr") == "example.go.kr")
    }

    @Test func mixedRemotesRankByTheBroadestKind() {
        var wide = Rule(process: app, action: .allow, remote: .address("1.2.3.4"))
        wide.setRemotes([.address("1.2.3.4"), .any])
        let deny = Rule(process: app, action: .deny, remote: .domain("example.com"))
        #expect(engine.evaluate(flow(app, host: "ads.example.com", address: "9.9.9.9"), rules: [wide, deny]) == .deny(ruleID: deny.id))
        // Aynı türden ek karşı uçlarda sıralama ana karşı uca göredir (değişmedi).
        var same = Rule(process: app, action: .allow, remote: .domain("a.example.com"))
        same.setRemotes([.domain("a.example.com"), .domain("example.org")])
        #expect(engine.specificity(of: same) == engine.specificity(of: Rule(process: app, action: .allow, remote: .domain("a.example.com"))))
    }
}
