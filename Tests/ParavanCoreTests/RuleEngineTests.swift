// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct RuleEngineTests {
    let engine = RuleEngine()

    @Test func noRulesAsks() {
        #expect(engine.evaluate(flow(), rules: []) == .ask)
    }

    @Test func specificProcessBeatsAnyProcess() {
        let deny = Rule(process: .anyProcess, action: .deny)
        let allow = Rule(process: identity("Safari", signing: "com.apple.Safari"), action: .allow)
        #expect(engine.evaluate(flow(), rules: [deny, allow]) == .allow(ruleID: allow.id))
    }

    @Test func domainMatchesSubdomainsOnly() {
        let rule = Rule(process: .anyProcess, action: .allow, remote: .domain("apple.com"))
        #expect(engine.matches(rule, flow(host: "cdn.apple.com")))
        #expect(engine.matches(rule, flow(host: "apple.com")))
        #expect(!engine.matches(rule, flow(host: "notapple.com")))
        #expect(!engine.matches(rule, flow(host: nil)))
    }

    @Test func hostIsExact() {
        let rule = Rule(process: .anyProcess, action: .allow, remote: .host("www.apple.com"))
        #expect(engine.matches(rule, flow(host: "www.apple.com")))
        #expect(!engine.matches(rule, flow(host: "cdn.apple.com")))
    }

    @Test func denyWinsTies() {
        let allow = Rule(process: .anyProcess, action: .allow, remote: .domain("apple.com"))
        let deny = Rule(process: .anyProcess, action: .deny, remote: .domain("apple.com"))
        #expect(engine.evaluate(flow(), rules: [allow, deny]) == .deny(ruleID: deny.id))
    }

    @Test func priorityOverridesSpecificity() {
        let specific = Rule(process: identity("Safari", signing: "com.apple.Safari"), action: .allow, remote: .host("www.apple.com"))
        let priority = Rule(process: .anyProcess, action: .deny, isPriority: true)
        #expect(engine.evaluate(flow(), rules: [specific, priority]) == .deny(ruleID: priority.id))
    }

    @Test func disabledExpiredAndProfileRulesAreSkipped() {
        var disabled = Rule(process: .anyProcess, action: .deny)
        disabled.isEnabled = false
        var expired = Rule(process: .anyProcess, action: .deny, lifetime: .oneMinute, createdAt: Date(timeIntervalSinceNow: -120))
        expired.expiresAt = expired.lifetime.expiry(from: expired.createdAt)
        let other = Rule(process: .anyProcess, action: .deny, profileID: UUID())
        #expect(engine.evaluate(flow(), rules: [disabled, expired, other]) == .ask)
        let active = Rule(process: .anyProcess, action: .deny, profileID: UUID())
        #expect(engine.evaluate(flow(), rules: [active], activeProfile: active.profileID) == .deny(ruleID: active.id))
    }

    @Test func portsProtocolAndDirection() {
        let rule = Rule(process: .anyProcess, action: .allow, direction: .outgoing, ipProtocol: .tcp, ports: .range(440...450))
        #expect(engine.matches(rule, flow()))
        #expect(!engine.matches(rule, flow(proto: .udp)))
        #expect(!engine.matches(rule, flow(port: 80)))
        #expect(!engine.matches(rule, flow(direction: .incoming)))
    }

    @Test func localNetworkAndRanges() {
        let local = Rule(process: .anyProcess, action: .allow, remote: .localNetwork)
        #expect(engine.matches(local, flow(host: nil, address: "192.168.1.20")))
        #expect(!engine.matches(local, flow(host: nil, address: "8.8.8.8")))
        let extra = RuleEngine(extraLocalRanges: IPAddress.parseRangeList("100.64.0.0/10"))
        #expect(extra.matches(local, flow(host: nil, address: "100.70.1.1")))
        let range = Rule(process: .anyProcess, action: .deny, remote: .addressRange("17.0.0.0/8"))
        #expect(engine.matches(range, flow()))
        #expect(!engine.matches(range, flow(address: "18.0.0.1")))
        let mapped = Rule(process: .anyProcess, action: .deny, remote: .address("17.253.144.10"))
        #expect(engine.matches(mapped, flow(address: "::ffff:17.253.144.10")))
    }

    @Test func signatureMismatchDoesNotMatchByPath() {
        let rule = Rule(process: identity("Tool", signing: "com.example.tool", team: "TEAM1"), action: .allow)
        let tampered = identity("Tool", signing: "com.example.tool", team: "OTHER")
        #expect(!engine.matches(rule, flow(tampered)))
        // İmzalı kural, aynı yoldaki (ve aynı paket kimliğini taşıyan) imzasız ikili dosyaya uymaz: yerine konmuş program.
        let unsigned = identity("Tool")
        #expect(!engine.matches(rule, flow(unsigned)))
    }

    @Test func appleProcessIdentity() {
        let rule = Rule(process: .anyAppleProcess, action: .allow, remote: .domain("apple.com"))
        #expect(engine.matches(rule, flow(identity("mDNSResponder", apple: true))))
        #expect(!engine.matches(rule, flow(identity("Chrome"))))
        #expect(!ProcessIdentity.anyAppleProcess.isAnyProcess)
    }

    @Test func templateBuildsRules() {
        let template = RuleTemplate(remoteScope: .domain, portScope: .portAndProtocol, lifetime: .oneHour)
        let rule = template.rule(for: flow(host: "cdn.apple.com"), action: .allow, approved: false)
        #expect(rule.remote == .domain("apple.com"))
        #expect(rule.ports == .single(443))
        #expect(rule.ipProtocol == .tcp)
        #expect(rule.expiresAt != nil && !rule.isApproved && rule.origin == .alert)
        let noHost = RuleTemplate(remoteScope: .domain).rule(for: flow(host: nil), action: .deny, approved: true)
        #expect(noHost.remote == .address("17.253.144.10"))
    }

    @Test func factoryRulesAreStableAndLocked() {
        #expect(FactoryRules.all.allSatisfy { $0.isLocked })
        #expect(Set(FactoryRules.all.map(\.id)).count == FactoryRules.all.count)
        #expect(FactoryRules.id("local-out") == FactoryRules.id("local-out"))
        var rules: [Rule] = []
        FactoryRules.ensure(in: &rules)
        #expect(rules.count == FactoryRules.all.count)
        rules[0].isEnabled = false
        FactoryRules.ensure(in: &rules)
        #expect(rules.count == FactoryRules.all.count && !rules[0].isEnabled)
        // mDNS ve DHCP her sürece açık; Apple alanı yalnızca Apple süreçlerine.
        let engine = RuleEngine()
        #expect(engine.evaluate(flow(identity("Chrome"), proto: .udp, host: nil, address: "224.0.0.251", port: 5353), rules: rules).isAllowed)
        #expect(engine.evaluate(flow(identity("Chrome"), host: "www.apple.com"), rules: rules) == .ask)
    }
}

@Suite struct PortAndRemoteParsingTests {
    @Test func portSpecs() {
        #expect(PortSpec.parse("") == .any)
        #expect(PortSpec.parse("any") == .any)
        #expect(PortSpec.parse("443") == .single(443))
        #expect(PortSpec.parse("8000-8080") == .range(8000...8080))
        #expect(PortSpec.parse("80-80") == .single(80))
        #expect(PortSpec.parse("90-80") == nil)
        #expect(PortSpec.parse("70000") == nil)
        #expect(PortSpec.parse("abc") == nil)
    }

    @Test func remoteSpecs() {
        #expect(RemoteSpec.parse("") == .any)
        #expect(RemoteSpec.parse("local") == .localNetwork)
        #expect(RemoteSpec.parse("10.0.0.0/8") == .addressRange("10.0.0.0/8"))
        #expect(RemoteSpec.parse("1.2.3.4") == .address("1.2.3.4"))
        #expect(RemoteSpec.parse("*.Example.com") == .domain("example.com"))
        #expect(RemoteSpec.parse("=www.example.com") == .host("www.example.com"))
        #expect(RemoteSpec.parse("not a domain") == nil)
    }

    @Test func domainHelpers() {
        #expect(DomainName.isValid("example.com"))
        #expect(DomainName.isValid("localhost"))
        #expect(!DomainName.isValid("-bad.com"))
        #expect(!DomainName.isValid("a..b"))
        #expect(DomainName.registrableDomain("www.cdn.apple.com") == "apple.com")
        #expect(DomainName.registrableDomain("www.bbc.co.uk") == "bbc.co.uk")
        #expect(DomainName.registrableDomain("apple.com") == "apple.com")
    }

    @Test func ipAddresses() {
        #expect(IPAddress.parse("192.168.1.1")?.isIPv4 == true)
        #expect(IPAddress.parse("fe80::1%en0")?.isIPv6 == true)
        #expect(IPAddress.parse("999.1.1.1") == nil)
        #expect(IPAddress.isLocal("10.1.2.3"))
        #expect(IPAddress.isLocal("fd00::1"))
        #expect(!IPAddress.isLocal("1.1.1.1"))
        #expect(IPAddress.isBroadcastOrMulticast("224.0.0.251"))
        #expect(IPAddress.isBroadcastOrMulticast("ff02::fb"))
        #expect(!IPAddress.isBroadcastOrMulticast("8.8.8.8"))
        #expect(IPAddress.parseCIDR("10.0.0.0/33") == nil)
        #expect(IPAddress.parseRangeList("10.0.0.0/8, bad, 192.168.5.5\n172.16.0.0/12").count == 3)
    }
}

/// Sıralı öncelik: hedef türü süreçten, darlık porttan önce gelir; engel listeleri uygulamaya özel genel izni yener.
@Suite struct OrderedPrecedenceTests {
    let engine = RuleEngine()
    let safari = identity("Safari", signing: "com.apple.Safari", team: "APPLE")

    @Test func addressBeatsHostAndRangeBeatsDomain() {
        let allowHost = Rule(process: safari, action: .allow, remote: .host("x.example.com"))
        let denyIP = Rule(process: safari, action: .deny, remote: .address("203.0.113.7"))
        #expect(engine.evaluate(flow(safari, host: "x.example.com", address: "203.0.113.7"), rules: [allowHost, denyIP]) == .deny(ruleID: denyIP.id))
        let allowDomain = Rule(process: .anyProcess, action: .allow, remote: .domain("example.com"))
        let denyRange = Rule(process: .anyProcess, action: .deny, remote: .addressRange("203.0.113.0/24"))
        #expect(engine.evaluate(flow(safari, host: "www.example.com", address: "203.0.113.7"), rules: [allowDomain, denyRange]) == .deny(ruleID: denyRange.id))
    }

    @Test func moreLabelsAndNarrowerRangesWin() {
        let allowWWW = Rule(process: safari, action: .allow, remote: .domain("www.example.com"))
        let denyAll = Rule(process: safari, action: .deny, remote: .domain("example.com"))
        #expect(engine.evaluate(flow(safari, host: "www.example.com"), rules: [denyAll, allowWWW]) == .allow(ruleID: allowWWW.id))
        let wide = Rule(process: .anyProcess, action: .deny, remote: .addressRange("10.0.0.0/8"))
        let narrow = Rule(process: .anyProcess, action: .allow, remote: .addressRange("10.1.0.0/16"))
        #expect(engine.evaluate(flow(host: nil, address: "10.1.2.3"), rules: [wide, narrow]) == .allow(ruleID: narrow.id))
    }

    @Test func portsDoNotOutweighTheDestinationKind() {
        let denyIP = Rule(process: .anyProcess, action: .deny, remote: .address("93.184.216.34"))
        let allowDomainPort = Rule(process: .anyProcess, action: .allow, ports: .single(443), remote: .domain("example.com"))
        #expect(engine.evaluate(flow(host: "example.com", address: "93.184.216.34", port: 443), rules: [denyIP, allowDomainPort]) == .deny(ruleID: denyIP.id))
        // Aynı hedefte daha az port kazanır.
        let allowList = Rule(process: .anyProcess, action: .allow, ports: PortSpec.parse("443, 8443")!, remote: .domain("example.com"))
        let denyRange = Rule(process: .anyProcess, action: .deny, ports: .range(1...1024), remote: .domain("example.com"))
        #expect(engine.evaluate(flow(host: "example.com", port: 443), rules: [denyRange, allowList]) == .allow(ruleID: allowList.id))
    }

    @Test func blocklistsBeatAppWideAllowButNotExplicitHosts() {
        let appAllow = Rule(process: safari, action: .allow, remote: .any)
        let entry = Rule(process: .anyProcess, action: .deny, direction: .outgoing, remote: .domain("doubleclick.net"), origin: .blocklist)
        #expect(engine.evaluate(flow(safari, host: "ad.doubleclick.net"), rules: [appAllow, entry]) == .deny(ruleID: entry.id))
        // Engel listesi girdisi iki etiketli alan adı sayılır: daha uzun bir alan adı ya da ana makine kuralı onu yener.
        let hostEntry = Rule(process: .anyProcess, action: .deny, direction: .outgoing, remote: .host("ads.x.example.com"), origin: .blocklist)
        let hostAllow = Rule(process: .anyProcess, action: .allow, remote: .host("ads.x.example.com"))
        #expect(engine.evaluate(flow(host: "ads.x.example.com"), rules: [hostEntry, hostAllow]) == .allow(ruleID: hostAllow.id))
    }

    @Test func identityCheckDenialBeatsPriorityRules() {
        let deny = Rule(process: safari, action: .deny, direction: .any, isPriority: true, origin: .identityCheck)
        let priorityAllow = Rule(process: safari, action: .allow, remote: .host("www.apple.com"), isPriority: true)
        #expect(engine.evaluate(flow(safari), rules: [priorityAllow, deny]) == .deny(ruleID: deny.id))
    }

    @Test func ruleWithSeveralRemotesMatchesAnyOfThem() throws {
        var rule = Rule(process: .anyProcess, action: .deny)
        rule.setRemotes([.domain("a.com"), .domain("b.com"), .domain("a.com")])
        #expect(rule.remote == .domain("a.com") && rule.extraRemotes == [.domain("b.com")])
        #expect(engine.matches(rule, flow(host: "x.b.com")) && engine.matches(rule, flow(host: "a.com")))
        #expect(!engine.matches(rule, flow(host: "c.com")))
        // Dizinli değerlendirme doğrusal taramayla aynı sonucu verir.
        let index = RuleIndex([rule])
        #expect(engine.evaluate(flow(host: "www.b.com"), index: index) == .deny(ruleID: rule.id))
        // Belge gidiş-dönüşü; eski belge (ek alan yok) nil okunur.
        let data = try JSONEncoder().encode(rule)
        #expect(try JSONDecoder().decode(Rule.self, from: data) == rule)
        var single = rule
        single.setRemotes([.domain("a.com")])
        #expect(single.extraRemotes == nil && single.signature != rule.signature)
        // Kapsama: tek "a.com" kuralı iki adresli kuralı kapsamaz; tersi kapsar.
        #expect(!RuleAnalysis.covers(single, rule, engine: engine))
        #expect(RuleAnalysis.covers(rule, single, engine: engine))
    }

    @Test func askRuleOverridesBroaderRuleAndLosesTies() throws {
        let allowAll = Rule(process: identity("Safari", signing: "com.apple.Safari"), action: .allow)
        let ask = Rule(process: .anyProcess, action: .ask, remote: .host("www.apple.com"))
        // Aynı süreç için dar bir sor kuralı, sürecin geniş izin kuralını o ana makinede geçersiz kılar.
        let askSafari = Rule(process: identity("Safari", signing: "com.apple.Safari"), action: .ask, remote: .host("www.apple.com"))
        #expect(engine.evaluate(flow(), rules: [allowAll, askSafari]) == .ask)
        #expect(engine.evaluate(flow(host: "cdn.apple.com"), rules: [allowAll, askSafari]) == .allow(ruleID: allowAll.id))
        // Eşit özgüllükte izin ve ret sor kuralını yener; uyan kural listesinde de sor en sonda.
        let allowHost = Rule(process: identity("Safari", signing: "com.apple.Safari"), action: .allow, remote: .host("www.apple.com"))
        #expect(engine.evaluate(flow(), rules: [askSafari, allowHost]) == .allow(ruleID: allowHost.id))
        #expect(engine.matchingRules(for: flow(), in: [askSafari, allowHost]).map(\.id) == [allowHost.id, askSafari.id])
        // Belge gidiş-dönüşü.
        #expect(try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(ask)).action == .ask)
    }

    @Test func broadcastMulticastAndBonjourAreSeparate() {
        let bonjour = Rule(process: .anyProcess, action: .allow, direction: .any, remote: .bonjour)
        let broadcast = Rule(process: .anyProcess, action: .deny, remote: .broadcast)
        let multicast = Rule(process: .anyProcess, action: .deny, remote: .multicast)
        #expect(engine.matches(bonjour, flow(host: nil, address: "224.0.0.251")) && engine.matches(bonjour, flow(host: nil, address: "ff02::fb")))
        #expect(!engine.matches(bonjour, flow(host: nil, address: "224.0.0.252")))
        #expect(engine.matches(broadcast, flow(host: nil, address: "255.255.255.255")) && !engine.matches(broadcast, flow(host: nil, address: "224.0.0.251")))
        #expect(engine.matches(multicast, flow(host: nil, address: "239.1.2.3")) && !engine.matches(multicast, flow(host: nil, address: "192.168.1.255")))
        // Bonjour çoğa gönderimden daha özgül: ikisi uyunca Bonjour kuralı kazanır.
        #expect(engine.evaluate(flow(host: nil, address: "224.0.0.251"), rules: [multicast, bonjour]) == .allow(ruleID: bonjour.id))
        #expect(RemoteSpec.parse("bonjour") == .bonjour && RemoteSpec.parse("broadcast") == .broadcast)
        #expect(RuleAnalysis.covers(multicast, Rule(process: .anyProcess, action: .deny, remote: .bonjour), engine: engine))
    }

    @Test func searchScopesGroupPolicyAndBackupKinds() {
        #expect(SearchQuery.applyingScope("host", to: "") == "host:")
        #expect(SearchQuery.applyingScope("host", to: "safari apple") == "safari host:apple")
        #expect(SearchQuery.applyingScope("ip", to: "host:apple") == "ip:apple")
        #expect(SearchQuery.applyingScope(nil, to: "x port:443") == "x 443")
        #expect(SearchQuery.applyingScope("app", to: "a ") == "a app:")
        let old = Rule(process: .anyProcess, action: .deny, remote: .domain("old.example"))
        let fresh = [old, Rule(process: .anyProcess, action: .deny, remote: .domain("new.example")), Rule(process: .anyProcess, action: .allow, remote: .domain("ok.example"))]
        let applied = RuleOperations.applyGroupPolicy(fresh, previous: [old], newDisabled: true, rejectAllow: true)
        #expect(applied.count == 2 && applied[0].isEnabled && !applied[1].isEnabled)
        // İlk indirmede (önceki kural yok) yeni kurallar kapatılmaz.
        #expect(RuleOperations.applyGroupPolicy(fresh, previous: [], newDisabled: true, rejectAllow: false).allSatisfy { $0.isEnabled })
        #expect(BackupStore.kind(of: URL(fileURLWithPath: "/b/daily-2026.paravanbackup")) == .daily)
        #expect(BackupStore.kind(of: URL(fileURLWithPath: "/b/before-import-1.paravanbackup")) == .beforeImport)
        let a = Insights.Suggestion(process: identity("A"), connectionCount: 1, bytes: 1, domains: ["x.com", "y.com"], lastSeen: Date())
        let b = Insights.Suggestion(process: identity("B"), connectionCount: 1, bytes: 1, domains: ["y.com", "1.2.3.4"], lastSeen: Date())
        #expect(Insights.groupByDomain([a, b]).map(\.domain) == ["y.com", "x.com"])
    }

    @Test func minimizedAlertSnapsToNearestCorner() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 200, height: 60)
        #expect(ScreenCorner.topRight.origin(for: size, in: screen) == CGPoint(x: 788, y: 728))
        #expect(ScreenCorner.bottomLeft.origin(for: size, in: screen) == CGPoint(x: 12, y: 12))
        #expect(ScreenCorner.nearest(to: CGRect(x: 100, y: 600, width: 200, height: 60), in: screen) == .topLeft)
        #expect(ScreenCorner.nearest(to: CGRect(x: 700, y: 50, width: 200, height: 60), in: screen) == .bottomRight)
    }

    @Test func unsignedRulesBindToFileHashAndShowCodeID() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-hash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("binary".utf8).write(to: file)
        let hash = try #require(FileDigest.sha256(path: file.path))
        #expect(hash.count == 64 && FileDigest.sha256(path: file.path) == hash)
        let rule = ProcessIdentity(path: file.path, fileHash: hash)
        #expect(rule.matches(ProcessIdentity(path: file.path, fileHash: hash)))
        #expect(!rule.matches(ProcessIdentity(path: file.path, fileHash: String(repeating: "0", count: 64))))
        #expect(!rule.matches(ProcessIdentity(path: file.path)))
        // Özeti olmayan eski kurallar yolla eşleşir.
        #expect(ProcessIdentity(path: file.path).matches(ProcessIdentity(path: file.path, fileHash: hash)))
        #expect(rule.codeID == "sha256:" + hash)
        #expect(identity("X", signing: "com.x", team: "TEAM").codeID == "TEAM/com.x")
        #expect(Rule(process: rule, action: .allow).process.fileHash == hash)
    }

    @Test func portListsParseMatchAndRoundTrip() throws {
        let spec = try #require(PortSpec.parse("20-30, 80,443 25"))
        #expect(spec.text == "20-30, 80, 443")
        #expect(spec.matches(25) && spec.matches(443) && !spec.matches(31))
        #expect(spec.portCount == 13)
        #expect(PortSpec.parse("80, 81") == .range(80...81))
        #expect(PortSpec.parse("80,") == .single(80))
        let rule = Rule(process: .anyProcess, action: .deny, ports: spec)
        let decoded = try RuleDocument.decoder().decode(Rule.self, from: RuleDocument.encoder().encode(rule))
        #expect(decoded.ports == spec)
        #expect(PacketFilter.portText(spec) == "port { 20:30 80 443 }")
    }
}

/// Uzantının akış yolundaki dizinli değerlendirme ve adı sonradan gelen (SNI) akışlar.
@Suite struct IndexedFlowDecisionTests {
    let engine = RuleEngine()
    let tool = identity("Tool", signing: "com.example.tool", team: "TEAM")
    let other = identity("Other", signing: "com.example.other", team: "TEAM")

    /// Karışık kural kümesi: engel listesi girdileri, süreç kuralları, adres, aralık, çok karşı uçlu, öncelikli, kapalı,
    /// profile bağlı ve kimlik denetimi kuralları.
    func mixedRules(profile: UUID) -> [Rule] {
        var rules: [Rule] = (0..<300).map { Rule(process: .anyProcess, action: .deny, remote: .domain("ads\($0).example"), groupID: profile, origin: .blocklist) }
        rules += (0..<50).map { Rule(process: .anyProcess, action: .deny, remote: .host("t\($0).tracker.example"), origin: .blocklist) }
        var several = Rule(process: tool, action: .allow, remote: .domain("a.example"))
        several.setRemotes([.domain("a.example"), .host("www.b.example"), .address("198.51.100.7")])
        rules += [
            Rule(process: tool, action: .deny),
            Rule(process: tool, action: .allow, remote: .domain("ok.example")),
            Rule(process: tool, action: .allow, remote: .host("ads7.example")),
            Rule(process: other, action: .allow),
            Rule(process: other, action: .deny, remote: .domain("ok.example"), isPriority: true),
            Rule(process: .anyProcess, action: .deny, remote: .address("203.0.113.5")),
            Rule(process: .anyProcess, action: .allow, ipProtocol: .tcp, ports: .single(443), remote: .addressRange("203.0.113.0/24")),
            Rule(process: .anyProcess, action: .ask, remote: .domain("ask.example")),
            Rule(process: other, action: .allow, remote: .domain("off.example"), isEnabled: false),
            Rule(process: tool, action: .allow, remote: .domain("work.example"), profileID: profile),
            Rule(process: other, action: .deny, direction: .any, isPriority: true, origin: .identityCheck),
            several,
        ]
        return rules
    }

    func flows() -> [FlowDescriptor] {
        let hosts: [String?] = [
            nil, "ads7.example", "x.ads7.example", "ADS12.example.", "t3.tracker.example", "sub.t3.tracker.example", "ok.example", "www.ok.example",
            "ask.example", "off.example", "work.example", "a.example", "www.b.example", "unknown.example", "203.0.113.5",
        ]
        let addresses = ["203.0.113.5", "203.0.113.9", "198.51.100.7", "192.0.2.1"]
        var result: [FlowDescriptor] = []
        for process in [tool, other, identity("Third", signing: "com.example.third", team: "TEAM")] {
            for host in hosts {
                for address in addresses {
                    result.append(flow(process, host: host, address: address, port: 443))
                    result.append(flow(process, proto: .udp, host: host, address: address, port: 53))
                }
            }
        }
        return result
    }

    /// Dizinli yol (uzantının kullandığı) her akışta doğrusal taramayla aynı kararı ve aynı "ada bağlı mı" yanıtını verir.
    @Test func indexedDecisionsMatchTheLinearScanOnAMixedRuleSet() {
        let profile = UUID()
        let rules = mixedRules(profile: profile)
        let index = RuleIndex(rules)
        let now = Date()
        var verdicts: Set<Verdict> = []
        for active in [nil, profile] as [UUID?] {
            for item in flows() {
                let linear = engine.evaluate(item, rules: rules, activeProfile: active, now: now)
                #expect(engine.evaluate(item, index: index, activeProfile: active, now: now) == linear)
                #expect(ServerNameVerifier.decisionDependsOnName(item, index: index, engine: engine, activeProfile: active, now: now)
                    == ServerNameVerifier.decisionDependsOnName(item, rules: rules, engine: engine, activeProfile: active, now: now))
                verdicts.insert(linear)
            }
        }
        // Küme gerçekten karışık: izin, ret ve "sor" kararlarının hepsi görüldü.
        #expect(verdicts.contains(.ask) && verdicts.contains { $0.isAllowed } && verdicts.contains { if case .deny = $0 { true } else { false } })
    }

    /// Adı bilinmeyen TLS akışı: adsız hâliyle reddedilecekse ve hiçbir ad kuralı kurtaramıyorsa ad beklenmez.
    @Test func namelessFlowsThatWouldBeDeniedAreNotLeftWaitingForAName() {
        let blocklist = Rule(process: .anyProcess, action: .deny, remote: .domain("ads.example"), origin: .blocklist)
        let denyTool = Rule(process: tool, action: .deny)
        let denyAddress = Rule(process: .anyProcess, action: .deny, remote: .address("203.0.113.5"))
        let nameless = flow(tool, host: nil, address: "203.0.113.5", port: 443)
        func awaits(_ rules: [Rule], _ item: FlowDescriptor, deniesWithoutRule: Bool = false) -> Bool {
            engine.shouldAwaitServerName(item, index: RuleIndex(rules), deniesWithoutRule: deniesWithoutRule)
        }
        // Süreç ya da adres ret kuralı: hemen reddedilir (engel listesindeki ret kuralları bunu değiştirmez).
        #expect(!awaits([denyTool, blocklist], nameless))
        #expect(!awaits([denyAddress, blocklist], flow(other, host: nil, address: "203.0.113.5", port: 443)))
        // Kuralsız süreç sessiz reddetme kipinde ya da imzasız süreç ayarıyla: hemen reddedilir.
        #expect(!awaits([blocklist], nameless, deniesWithoutRule: true))
        // Reddetmeyen adsız karar: ad beklenir (engel listesi ada göre reddedebilir).
        #expect(awaits([blocklist], nameless))
        #expect(awaits([Rule(process: tool, action: .allow), blocklist], nameless))
        // Ada bağlı izin (ya da sor) kuralı bu akışa uyabiliyorsa ad beklenir: "yalnızca şu alan adına izin ver".
        let allowName = Rule(process: tool, action: .allow, remote: .domain("ok.example"))
        #expect(awaits([denyTool, allowName], nameless))
        #expect(awaits([allowName], nameless, deniesWithoutRule: true))
        #expect(awaits([denyTool, Rule(process: .anyProcess, action: .ask, remote: .host("ask.example"))], nameless))
        var several = Rule(process: tool, action: .allow, remote: .address("198.51.100.7"))
        several.setRemotes([.address("198.51.100.7"), .host("www.b.example")])
        #expect(awaits([denyTool, several], nameless))
        // Başka sürecin, başka bağlantı noktasının, kapalı ya da etkin olmayan profilin ad kuralı kurtarmaz.
        #expect(!awaits([denyTool, Rule(process: other, action: .allow, remote: .domain("ok.example"))], nameless))
        #expect(!awaits([denyTool, Rule(process: tool, action: .allow, ports: .single(8443), remote: .domain("ok.example"))], nameless))
        #expect(!awaits([denyTool, Rule(process: tool, action: .allow, remote: .domain("ok.example"), isEnabled: false)], nameless))
        #expect(!awaits([denyTool, Rule(process: tool, action: .allow, remote: .domain("ok.example"), profileID: UUID())], nameless))
    }
}
