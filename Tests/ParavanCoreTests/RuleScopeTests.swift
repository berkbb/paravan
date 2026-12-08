// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Joker desenli ve başlangıç–bitiş aralıklı hedefler, klasör kuralları, "program ve alt süreçleri" kapsamı, genel
/// amaçlı ağ araçları ve süreç argümanları.
@Suite struct RuleScopeTests {
    let engine = RuleEngine()
    let terminal = identity("Terminal", signing: "com.apple.Terminal", apple: true)
    let curl = identity("curl", path: "/usr/bin/curl", signing: "com.apple.curl", apple: true)

    // MARK: - Desen

    @Test func patternMatchesWholeTextWithWildcards() {
        #expect(HostPattern.matches("api-*.example.com", "api-eu.example.com"))
        #expect(HostPattern.matches("api-*.example.com", "API-us-2.Example.com"))
        #expect(!HostPattern.matches("api-*.example.com", "api.example.com"))
        #expect(!HostPattern.matches("api-*.example.com", "api-eu.example.com.evil.net"))
        #expect(HostPattern.matches("*.cdn-*.example.net", "a.b.cdn-7.example.net"))
        #expect(HostPattern.matches("85.140.*.*", "85.140.3.9") && !HostPattern.matches("85.140.*.*", "85.141.3.9"))
        #expect(HostPattern.matches("a*a*a", "aaa") && !HostPattern.matches("a*a*a", "aa"))
        #expect(HostPattern.isValid("api-*.example.com") && !HostPattern.isValid("example.com") && !HostPattern.isValid("*.*")
            && !HostPattern.isValid("a b*") && !HostPattern.isValid(""))
    }

    @Test func patternIsParsedAndMatchedByNameOrAddress() {
        #expect(RemoteSpec.parse("API-*.Example.com") == .pattern("api-*.example.com"))
        #expect(RemoteSpec.parse("*.example.com") == .domain("example.com"))
        #expect(RemoteSpec.parse("85.140.*.*") == .pattern("85.140.*.*"))
        let named = Rule(process: .anyProcess, action: .deny, remote: .pattern("api-*.example.com"))
        #expect(engine.matches(named, flow(host: "api-eu.example.com")))
        #expect(!engine.matches(named, flow(host: "www.example.com")) && !engine.matches(named, flow(host: nil)))
        let numeric = Rule(process: .anyProcess, action: .deny, remote: .pattern("85.140.*.*"))
        #expect(engine.matches(numeric, flow(host: nil, address: "85.140.7.1")) && !engine.matches(numeric, flow(host: nil, address: "85.1.7.1")))
    }

    @Test func patternRanksWithDomainsBelowHosts() {
        let host = Rule(process: .anyProcess, action: .allow, remote: .host("api-eu.example.com"))
        let pattern = Rule(process: .anyProcess, action: .deny, remote: .pattern("api-*.example.com"))
        let any = Rule(process: .anyProcess, action: .allow)
        #expect(engine.evaluate(flow(host: "api-eu.example.com"), rules: [pattern, host, any]) == .allow(ruleID: host.id))
        #expect(engine.evaluate(flow(host: "api-us.example.com"), rules: [pattern, host, any]) == .deny(ruleID: pattern.id))
    }

    @Test func nameIsAwaitedForAPatternAllowRule() {
        let allow = Rule(process: .anyProcess, action: .allow, remote: .pattern("api-*.example.com"))
        let nameless = flow(host: nil, address: "203.0.113.9")
        #expect(engine.shouldAwaitServerName(nameless, index: RuleIndex([allow]), deniesWithoutRule: true))
        #expect(!engine.shouldAwaitServerName(nameless, index: RuleIndex([]), deniesWithoutRule: true))
    }

    // MARK: - Başlangıç–bitiş aralığı

    @Test func spanIsParsedAndContainsBothEnds() throws {
        let span = try #require(IPAddress.parseSpan("10.0.0.5 - 10.0.0.90"))
        #expect(span.text == "10.0.0.5-10.0.0.90")
        for (address, inside) in [("10.0.0.5", true), ("10.0.0.90", true), ("10.0.0.4", false), ("10.0.0.91", false), ("::ffff:10.0.0.40", true), ("fe80::1", false)] {
            #expect(span.contains(try #require(IPAddress.parse(address))) == inside, "\(address)")
        }
        #expect(IPAddress.parseSpan("10.0.0.9-10.0.0.1") == nil && IPAddress.parseSpan("10.0.0.1-fe80::1") == nil && IPAddress.parseSpan("a-b.example.com") == nil)
        #expect(IPAddress.parseSpan("2001:db8::1-2001:db8::ff") != nil)
        #expect(RemoteSpec.parse("10.0.0.5 - 10.0.0.90") == .addressSpan("10.0.0.5-10.0.0.90"))
        #expect(RemoteSpec.parse("my-host.example.com") == .domain("my-host.example.com"))
    }

    @Test func spanMatchesAndNarrowerRangeWins() {
        let span = Rule(process: .anyProcess, action: .deny, remote: .addressSpan("10.0.0.5-10.0.0.90"))
        let wide = Rule(process: .anyProcess, action: .allow, remote: .addressRange("10.0.0.0/8"))
        #expect(engine.evaluate(flow(host: nil, address: "10.0.0.40"), rules: [wide, span]) == .deny(ruleID: span.id))
        #expect(engine.evaluate(flow(host: nil, address: "10.0.1.40"), rules: [wide, span]) == .allow(ruleID: wide.id))
        #expect(RuleAnalysis.covers(.addressRange("10.0.0.0/24"), .addressSpan("10.0.0.5-10.0.0.90"), engine: engine))
        #expect(RuleAnalysis.covers(.addressSpan("10.0.0.0-10.0.1.255"), .addressRange("10.0.1.0/24"), engine: engine))
        #expect(!RuleAnalysis.covers(.addressSpan("10.0.0.5-10.0.0.90"), .addressRange("10.0.0.0/24"), engine: engine))
        #expect(!PacketFilter.isEligible(span, activeProfile: nil))
    }

    @Test func newRemotesAndFieldsSurviveTheDocument() throws {
        var rule = Rule(process: terminal, action: .allow, remote: .pattern("api-*.example.com"), identityLevel: .signature, includesChildren: true)
        rule.setRemotes([.pattern("api-*.example.com"), .addressSpan("10.0.0.5-10.0.0.90")])
        let folder = Rule(process: ProcessIdentity(path: "/Users/test/build"), action: .allow, identityLevel: .folder)
        let data = try RuleDocument(rules: [rule, folder]).encoded()
        #expect(try RuleDocument.decode(data).rules == [rule, folder])
        let legacy = try RuleDocument.decode(Data(#"{"rules":[{"process":{"path":"/bin/x","displayName":"x","isAppleSystem":false},"action":"allow"}]}"#.utf8))
        #expect(legacy.rules.first?.includesChildren == false)
        let configuration = try #require(ParavanIPC.decode(FilterConfiguration.self, from: Data(#"{"rules":[]}"#.utf8)))
        #expect(!configuration.asksForNetworkTools)
    }

    // MARK: - Klasör kuralı

    @Test func folderRuleMatchesProgramsInsideOnly() {
        let rule = Rule(process: ProcessIdentity(path: "/Users/test/build"), action: .allow, identityLevel: .folder)
        let inside = identity("tool", path: "/Users/test/build/debug/tool")
        #expect(engine.matches(rule, flow(inside)))
        #expect(!engine.matches(rule, flow(identity("tool", path: "/Users/test/build2/tool"))))
        #expect(!engine.matches(rule, flow(identity("build", path: "/Users/test/build"))))
        let root = Rule(process: ProcessIdentity(path: "/"), action: .allow, identityLevel: .folder)
        #expect(!engine.matches(root, flow(inside)))
        // Programın kendi kuralı klasör kuralından önce gelir.
        let own = Rule(process: inside, action: .deny)
        #expect(engine.evaluate(flow(inside), rules: [rule, own]) == .deny(ruleID: own.id))
        let ownAllow = Rule(process: inside, action: .allow)
        let folderDeny = Rule(process: ProcessIdentity(path: "/Users/test/build"), action: .deny, identityLevel: .folder)
        #expect(engine.evaluate(flow(inside), rules: [folderDeny, ownAllow]) == .allow(ruleID: ownAllow.id))
    }

    // MARK: - Program ve alt süreçleri

    @Test func childrenAreCoveredOnlyWhenTheRuleSaysSo() {
        let terminal = terminal
        var tree = RuleEngine(ancestors: { pid in pid == 100 ? [identity("zsh", path: "/bin/zsh", signing: "com.apple.zsh", apple: true), terminal] : [] })
        let plain = Rule(process: terminal, action: .allow)
        let withChildren = Rule(process: terminal, action: .allow, includesChildren: true)
        #expect(!tree.matches(plain, flow(curl)))
        #expect(tree.matches(withChildren, flow(curl)) && tree.processMatch(withChildren, flow(curl)) == .inherited)
        #expect(tree.processMatch(withChildren, flow(terminal)) == .direct)
        // Başka imzalı (aynı yoldaki) ata uymaz.
        let impostor = Rule(process: identity("Terminal", signing: "com.apple.Terminal", team: "EVIL123456"), action: .allow, includesChildren: true)
        #expect(!tree.matches(impostor, flow(curl)))
        // Çözücü yoksa kural yalnızca programın kendisine uyar.
        tree.ancestors = nil
        #expect(!tree.matches(withChildren, flow(curl)) && tree.matches(withChildren, flow(terminal)))
    }

    @Test func ownRuleBeatsAnInheritedOne() {
        let terminal = terminal
        let tree = RuleEngine(ancestors: { _ in [terminal] })
        let inheritedDeny = Rule(process: terminal, action: .deny, includesChildren: true)
        let ownAllow = Rule(process: curl, action: .allow)
        #expect(tree.evaluate(flow(curl), rules: [inheritedDeny, ownAllow]) == .allow(ruleID: ownAllow.id))
        let blanket = Rule(process: .anyAppleProcess, action: .allow)
        #expect(tree.evaluate(flow(curl), rules: [blanket, inheritedDeny]) == .deny(ruleID: inheritedDeny.id))
        #expect(tree.matchingRules(for: flow(curl), in: [inheritedDeny, ownAllow]).first?.id == ownAllow.id)
    }

    @Test func ancestryWalksTheTreeAndForgetsEndedProcesses() {
        final class Tree: @unchecked Sendable {
            var parents: [pid_t: pid_t] = [300: 200, 200: 100, 100: 1]
            /// Her süreç üst sürecinin çatallanma anındaki sürümünü taşır (100 ← 200 ← 300).
            var instances: [pid_t: ProcessInstance] = [
                300: ProcessInstance(uniqueID: 7, version: 30, parentVersion: 20),
                200: ProcessInstance(uniqueID: 5, version: 20, parentVersion: 10),
                100: ProcessInstance(uniqueID: 3, version: 10, parentVersion: 1),
            ]
            var lookups = 0
        }
        func ancestry(_ tree: Tree, keepsEndedChains: Bool = false) -> ProcessAncestry {
            ProcessAncestry(
                parentOf: { tree.parents[$0] }, instanceOf: { tree.instances[$0] },
                identityOf: { pid in
                    tree.lookups += 1
                    return identity("p\(pid)", signing: "test.p\(pid)")
                },
                keepsEndedChains: keepsEndedChains
            )
        }
        let tree = Tree()
        let strict = ancestry(tree)
        #expect(strict.ancestors(of: 300).map(\.displayName) == ["p200", "p100"])
        #expect(strict.ancestors(of: 300).count == 2 && tree.lookups == 2)
        // Süreç bitti: pid'in kime ait olduğu kanıtlanamaz, zincir boştur.
        tree.instances[300] = nil
        #expect(strict.ancestors(of: 300).isEmpty)
        // Aynı pid başka bir süreçte yeniden kullanıldı: zincir baştan okunur.
        tree.instances[300] = ProcessInstance(uniqueID: 99, version: 40, parentVersion: 10)
        tree.parents[300] = 100
        #expect(strict.ancestors(of: 300).map(\.displayName) == ["p100"])
        #expect(strict.ancestors(of: 1).isEmpty && strict.ancestors(of: 4242).isEmpty)
        // Gözlem kipi: bitmiş sürecin son bilinen zinciri kalır.
        let observed = Tree()
        let lenient = ancestry(observed, keepsEndedChains: true)
        #expect(lenient.ancestors(of: 300).count == 2)
        observed.instances[300] = nil
        #expect(lenient.ancestors(of: 300).map(\.displayName) == ["p200", "p100"])
    }

    // MARK: - Genel amaçlı ağ araçları

    @Test func networkToolsAreAppleToolsByTheirSigningIdentifier() {
        #expect(NetworkTools.contains(curl))
        #expect(NetworkTools.contains(identity("python3.9", path: "/usr/bin/python3.9", signing: "com.apple.python3", apple: true)))
        // Kopyalanan ya da adı değiştirilen araç Apple imzasını taşır: yine araçtır.
        let copied = identity("c", path: "/private/tmp/c", signing: "com.apple.curl", apple: true)
        #expect(NetworkTools.contains(copied) && NetworkTools.name(of: copied) == "curl")
        // python3 sistem klasörlerinin dışından, geliştirici araçlarının paketinden çalışır.
        let python = identity("Python", path: "/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python", signing: "com.apple.python3", team: "TEAMAPPLE1", apple: true)
        #expect(NetworkTools.name(of: python) == "python3")
        // Tabloda olmayan tanımlayıcı: sistem klasöründeki dosya adı.
        #expect(NetworkTools.name(of: identity("telnet", path: "/usr/bin/telnet", signing: "com.apple.remote.telnet", apple: true)) == "telnet")
        // Aynı tanımlayıcıyı kendine yazan ad-hoc ikili Apple kodu değildir.
        #expect(!NetworkTools.contains(identity("c", path: "/private/tmp/c", signing: "com.apple.curl", apple: false)))
        #expect(!NetworkTools.contains(identity("curl", path: "/opt/homebrew/bin/curl", signing: "curl")))
        #expect(!NetworkTools.contains(identity("curl", path: "/usr/bin/curl", signing: "com.apple.curl", apple: false)))
        #expect(!NetworkTools.contains(identity("softwareupdated", path: "/usr/libexec/softwareupdated", signing: "com.apple.softwareupdated", apple: true)))
        #expect(AlertWarning.warnings(processPath: curl.path, host: "example.com", process: curl) == [.networkTool(name: "curl")])
        #expect(AlertWarning.warnings(processPath: curl.path, host: "example.com").isEmpty)
    }

    @Test func blanketAllowRulesSkipNetworkToolsWhenAsked() {
        let asking = RuleEngine(asksForNetworkTools: true)
        let blanketApple = Rule(process: .anyAppleProcess, action: .allow)
        let blanketAny = Rule(process: .anyProcess, action: .allow)
        #expect(engine.evaluate(flow(curl), rules: [blanketApple, blanketAny]).isAllowed)
        #expect(asking.evaluate(flow(curl), rules: [blanketApple, blanketAny]) == .ask)
        #expect(asking.evaluate(flow(terminal), rules: [blanketApple]).isAllowed)
        // Aracın kendi kuralı, toplu ret kuralı ve fabrika kuralları geçerli kalır.
        let own = Rule(process: curl, action: .allow, remote: .domain("example.com"))
        #expect(asking.evaluate(flow(curl, host: "example.com"), rules: [blanketApple, own]) == .allow(ruleID: own.id))
        let deny = Rule(process: .anyProcess, action: .deny, remote: .domain("example.com"))
        #expect(asking.evaluate(flow(curl, host: "example.com"), rules: [deny]) == .deny(ruleID: deny.id))
        let factory = Rule(process: .anyAppleProcess, action: .allow, remote: .domain("apple.com"), origin: .factory)
        #expect(asking.evaluate(flow(curl, host: "www.apple.com"), rules: [factory]) == .allow(ruleID: factory.id))
    }

    // MARK: - Özel süre

    @Test func customLifetimeExpiresAtItsOwnDateAndNeverBecomesPermanent() throws {
        let now = Date()
        var rule = Rule(process: curl, action: .allow, createdAt: now)
        let accepted = rule.setCustomLifetime(minutes: 45, from: now)
        #expect(accepted)
        // Bitiş anı milisaniyeye yuvarlanır; sınır, saklanan bitiş anının kendisidir.
        let end = try #require(rule.expiresAt)
        #expect(abs(end.timeIntervalSince(now) - 45 * 60) < 0.001)
        #expect(rule.lifetime == .custom && !rule.isExpired(at: now.addingTimeInterval(44 * 60)) && rule.isExpired(at: end))
        #expect(try RuleDocument.decode(RuleDocument(rules: [rule]).encoded()).rules == [rule])
        var rejected = rule
        let tooShort = rejected.setCustomLifetime(minutes: 0), tooLong = rejected.setCustomLifetime(minutes: RuleLifetime.maxCustomMinutes + 1)
        #expect(!tooShort && !tooLong && rejected == rule)
        // Bitiş anı olmayan özel süreli kural dolmuş sayılır.
        let dangling = Rule(process: curl, action: .allow, lifetime: .custom, createdAt: now)
        #expect(dangling.expiresAt == nil && dangling.isExpired(at: now) && !dangling.isActive(at: now))
        #expect(!RuleLifetime.presets.contains(.custom) && RuleLifetime.presets.count == RuleLifetime.allCases.count - 1)
    }

    // MARK: - Argümanlar

    @Test func argumentsAreReadFromTheKernelBuffer() {
        // Çekirdek yolu NUL'uyla birlikte 8 baytın katına tamamlar: 16 baytlık yoldan sonra 8 NUL.
        func buffer(argc: Int32, _ parts: [String], padding: Int = 8) -> [UInt8] {
            var bytes = withUnsafeBytes(of: argc.littleEndian) { Array($0) }
            bytes += Array("/usr/bin/python3".utf8) + [UInt8](repeating: 0, count: padding)
            for part in parts { bytes += Array(part.utf8) + [0] }
            return bytes
        }
        let parsed = ProcessArguments.parse(buffer(argc: 3, ["python3", "sync.py", "--host=example.com", "SECRET=1"]))
        #expect(parsed == ["python3", "sync.py", "--host=example.com"])
        #expect(parsed.flatMap(ProcessArguments.displayText) == "sync.py --host=example.com")
        #expect(ProcessArguments.displayText(["python3"]) == nil)
        #expect(ProcessArguments.parse([1, 0]) == nil && ProcessArguments.parse(buffer(argc: 0, [])) == nil)
        let long = ProcessArguments.parse(buffer(argc: 2, ["x", String(repeating: "a", count: 2_000)]))
        #expect(long?.last?.count == ProcessArguments.maxLength)
        #expect(ProcessArguments.read(pid: getpid())?.isEmpty == false && ProcessArguments.read(pid: 0) == nil)
    }
}
