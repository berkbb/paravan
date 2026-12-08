// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct IdentityCheckTests {
    let engine = RuleEngine()

    private func suspicious(_ name: String = "Tool") -> ProcessIdentity {
        ProcessIdentity(path: "/usr/local/bin/" + name.lowercased(), displayName: name, hasSignatureIssue: true)
    }

    @Test func anyProcessRulesSkipProcessesWithSignatureIssues() {
        let wildcard = Rule(process: .anyProcess, action: .allow, remote: .domain("example.com"))
        let factory = Rule(process: .anyProcess, action: .allow, ports: .single(53), origin: .factory)
        let specific = Rule(process: ProcessIdentity(path: "/usr/local/bin/tool", displayName: "Tool"), action: .deny, remote: .domain("evil.example"))
        let web = flow(suspicious(), host: "www.example.com", address: "93.184.216.34", port: 443)
        #expect(engine.evaluate(web, rules: [wildcard]) == .ask)
        #expect(engine.skippedWildcardRule(for: web, rules: [wildcard])?.id == wildcard.id)
        #expect(engine.evaluate(flow(suspicious(), host: nil, address: "192.168.1.1", port: 53), rules: [factory]) == .allow(ruleID: factory.id))
        #expect(engine.evaluate(flow(suspicious(), host: "evil.example", address: "203.0.113.1", port: 443), rules: [wildcard, specific]) == .deny(ruleID: specific.id))
        // İmzası sağlam süreç etkilenmez.
        let trusted = flow(identity("Safari", signing: "com.apple.Safari"), host: "www.example.com")
        #expect(engine.evaluate(trusted, rules: [wildcard]) == .allow(ruleID: wildcard.id))
        #expect(engine.skippedWildcardRule(for: trusted, rules: [wildcard]) == nil)
    }

    @Test func ruleIdentitiesDropObservedState() {
        let observed = ProcessIdentity(path: "/x", signingIdentifier: "x", displayName: "X", hasSignatureIssue: true, codeHash: "abcd")
        let rule = Rule(process: observed, action: .allow)
        // İmza sorunu kurala taşınmaz; ad-hoc (takımsız) imzanın sağlaması ise kuralı o derlemeye bağlar.
        #expect(rule.process.hasSignatureIssue == nil && rule.process.codeHash == "abcd")
        #expect(rule.process.matches(observed))
    }

    @Test func identityFromSignatureInfoFlagsIssuesAndAdHocHashes() {
        let invalid = CodeSignature.Info(path: "/x", identifier: "x", teamIdentifier: nil, isApplePlatform: false, isValid: false)
        #expect(CodeSignature.identity(from: invalid, fallbackPath: "/x").hasSignatureIssue == true)
        let adHoc = CodeSignature.Info(path: "/y", identifier: "y", teamIdentifier: nil, isApplePlatform: false, isValid: true, codeHash: "0011")
        let adHocIdentity = CodeSignature.identity(from: adHoc, fallbackPath: "/y")
        #expect(adHocIdentity.hasSignatureIssue == false && adHocIdentity.codeHash == "0011")
        let team = CodeSignature.Info(path: "/z", identifier: "z", teamIdentifier: "TEAM", isApplePlatform: false, isValid: true, codeHash: "2233")
        #expect(CodeSignature.identity(from: team, fallbackPath: "/z").codeHash == nil)
        // İmza bilgisi okunamayan süreç doğrulanamamıştır: sorunlu sayılır.
        #expect(CodeSignature.identity(from: nil, fallbackPath: "/gone").hasSignatureIssue == true)
    }

    @Test func rebuiltAdHocProgramIsAChangeButTeamSignedUpdatesAreNot() throws {
        var tracker = SignatureTracker()
        let path = "/Users/me/bin/tool"
        tracker.observe(ProcessIdentity(path: path, signingIdentifier: "tool", displayName: "tool", codeHash: "aaaa"))
        let observed = tracker.observe(ProcessIdentity(path: path, signingIdentifier: "tool", displayName: "tool", codeHash: "bbbb"))
        let change = try #require(observed)
        #expect(change.previous.codeHash == "aaaa" && change.current.codeHash == "bbbb")
        #expect(SignatureTracker.denyRule(for: change, notes: "").origin == .identityCheck)
        var team = SignatureTracker()
        team.observe(ProcessIdentity(path: "/Applications/A.app/Contents/MacOS/A", signingIdentifier: "a", teamIdentifier: "T", displayName: "A", codeHash: nil))
        #expect(team.observe(ProcessIdentity(path: "/Applications/A.app/Contents/MacOS/A", signingIdentifier: "a", teamIdentifier: "T", displayName: "A")) == nil)
    }

    @Test func signedRulesNeverMatchUnsignedOrAppleLookAlikes() {
        let path = "/Applications/Tool.app/Contents/MacOS/Tool"
        let signed = ProcessIdentity(path: path, bundleIdentifier: "test.tool", signingIdentifier: "test.tool", teamIdentifier: "TEAM", displayName: "Tool")
        let rule = Rule(process: signed, action: .allow)
        // Aynı yol ve paket kimliği, imza yok.
        #expect(!rule.process.matches(ProcessIdentity(path: path, bundleIdentifier: "test.tool", displayName: "Tool")))
        #expect(rule.process.matches(signed))
        // Apple kuralı: aynı tanımlayıcıyı taşıyan ama Apple olmayan (ad-hoc) kod uymaz.
        let safari = ProcessIdentity(path: "/Applications/Safari.app/Contents/MacOS/Safari", signingIdentifier: "com.apple.Safari", displayName: "Safari", isAppleSystem: true)
        let appleRule = Rule(process: safari, action: .allow)
        let fake = ProcessIdentity(path: "/tmp/Safari", signingIdentifier: "com.apple.Safari", displayName: "Safari", codeHash: "beef")
        #expect(appleRule.process.matches(safari))
        #expect(!appleRule.process.matches(fake))
        #expect(!Rule(process: .anyAppleProcess, action: .allow).process.matches(fake))
    }

    @Test func adHocRulesAreBoundToTheirBuild() {
        let build1 = ProcessIdentity(path: "/Users/me/bin/tool", signingIdentifier: "tool", displayName: "tool", codeHash: "aaaa")
        let build2 = ProcessIdentity(path: "/Users/me/bin/tool", signingIdentifier: "tool", displayName: "tool", codeHash: "bbbb")
        let rule = Rule(process: build1, action: .allow)
        #expect(rule.process.codeHash == "aaaa")
        #expect(rule.process.matches(build1))
        #expect(!rule.process.matches(build2))
        // Farklı derlemelerin kuralları yinelenen sayılmaz.
        #expect(rule.signature != Rule(process: build2, action: .allow).signature)
        // Eski (sağlamasız) ad-hoc kurallar geriye dönük olarak tanımlayıcıyla eşleşmeye devam eder.
        var legacy = Rule(process: build1, action: .allow)
        legacy.process.codeHash = nil
        #expect(legacy.process.matches(build2))
        // Takımlı imzada sağlama kurala yazılmaz.
        let team = ProcessIdentity(path: "/x", signingIdentifier: "x", teamIdentifier: "T", displayName: "x", codeHash: "cccc")
        #expect(Rule(process: team, action: .allow).process.codeHash == nil)
    }

    @Test func systemBinariesAreRecognisedAsApple() throws {
        // Gerçek Apple ikilisi "anchor apple" sınamasından geçer; Apple dışı imza geçmez.
        let ls = try #require(CodeSignature.info(path: "/bin/ls"))
        #expect(ls.isApplePlatform && ls.isValid)
    }

    @Test func identityCheckOriginRoundTrips() throws {
        let rule = Rule(process: .anyProcess, action: .deny, origin: .identityCheck)
        let decoded = try RuleDocument.decoder().decode(Rule.self, from: RuleDocument.encoder().encode(rule))
        #expect(decoded.origin == .identityCheck)
    }
}

@Suite struct ServerNameVerifierTests {
    @Test func verifiesAndCachesResolution() {
        let counter = ResolveCounter()
        let verifier = ServerNameVerifier { name in
            counter.increment()
            return name == "www.example.com" ? ["93.184.216.34", "2606:2800:220:1::1"] : []
        }
        #expect(verifier.cachedResult(host: "www.example.com", address: "93.184.216.34") == nil)
        #expect(verifier.verify(host: "WWW.example.com", address: "93.184.216.34"))
        #expect(verifier.cachedResult(host: "www.example.com", address: "93.184.216.34") == true)
        #expect(verifier.cachedResult(host: "www.example.com", address: "::ffff:93.184.216.34") == true)
        // Sahte ad: başka bir adrese bağlanırken bildirilen ad.
        #expect(verifier.cachedResult(host: "www.example.com", address: "203.0.113.66") == false)
        #expect(counter.value == 1)
        // Süresi dolan kayıt yeniden çözülmeli.
        #expect(verifier.cachedResult(host: "www.example.com", address: "93.184.216.34", now: Date().addingTimeInterval(ServerNameVerifier.lifetime + 1)) == nil)
    }

    @Test func onlyNameDependentDecisionsNeedVerification() {
        let engine = RuleEngine()
        let allowDomain = Rule(process: .anyProcess, action: .allow, remote: .domain("apple.com"))
        let named = flow(identity("Tool", signing: "t", team: "T"), host: "www.apple.com", address: "203.0.113.66")
        #expect(ServerNameVerifier.decisionDependsOnName(named, rules: [allowDomain], engine: engine, activeProfile: nil))
        let allowAll = Rule(process: .anyProcess, action: .allow)
        #expect(!ServerNameVerifier.decisionDependsOnName(named, rules: [allowAll], engine: engine, activeProfile: nil))
        #expect(!ServerNameVerifier.decisionDependsOnName(flow(host: nil), rules: [allowDomain], engine: engine, activeProfile: nil))
    }

    @Test func olderFilterConfigurationsStillDecode() throws {
        let json = Data(#"{"rules":[],"operationMode":"silentDeny"}"#.utf8)
        let configuration = try #require(ParavanIPC.decode(FilterConfiguration.self, from: json))
        #expect(configuration.operationMode == .silentDeny && configuration.verifyServerNames && configuration.denyUnsignedProcesses)
    }
}

private final class ResolveCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

@Suite struct DNSExceptionTests {
    @Test func exceptionsAreNormalisedForTheSystem() {
        let config = DNSEncryption(exceptions: [" Corp.Example. ", "*.intranet.local", "corp.example", "not a domain", ""])
        #expect(config.normalizedExceptions == ["corp.example", "intranet.local"])
    }
}

@Suite struct BroadcastTests {
    @Test func subnetBroadcastsAreRecognisedOnLocalNetworksOnly() {
        #expect(IPAddress.isBroadcastOrMulticast("192.168.1.255"))
        #expect(IPAddress.isBroadcastOrMulticast("10.0.0.255"))
        #expect(IPAddress.isBroadcastOrMulticast("255.255.255.255"))
        #expect(IPAddress.isBroadcastOrMulticast("224.0.0.251"))
        #expect(IPAddress.isBroadcastOrMulticast("ff02::fb"))
        #expect(!IPAddress.isBroadcastOrMulticast("203.0.113.255"))
        #expect(!IPAddress.isBroadcastOrMulticast("192.168.1.20"))
    }
}

@Suite struct UntrustedCodeBlocklistTests {
    @Test func denyRulesAndBlocklistsStillApplyToUntrustedCode() {
        let engine = RuleEngine()
        let unsigned = ProcessIdentity(path: "/tmp/evil", displayName: "evil", hasSignatureIssue: true)
        let blocklist = Rule(process: .anyProcess, action: .deny, remote: .domain("malware.example"), origin: .blocklist)
        let wildcardDeny = Rule(process: .anyProcess, action: .deny, remote: .address("203.0.113.9"))
        #expect(engine.evaluate(flow(unsigned, host: "c2.malware.example", address: "198.51.100.1"), rules: [blocklist]) == .deny(ruleID: blocklist.id))
        #expect(engine.evaluate(flow(unsigned, host: nil, address: "203.0.113.9"), rules: [wildcardDeny]) == .deny(ruleID: wildcardDeny.id))
    }

    @Test func identityDenyForUnsignedBinaryDoesNotBlockSignedReinstall() {
        let engine = RuleEngine()
        let deny = Rule(process: ProcessIdentity(path: "/Applications/A.app/Contents/MacOS/A", bundleIdentifier: "a.app", displayName: "A"), action: .deny, direction: .any, isPriority: true, origin: .identityCheck)
        let reinstalled = ProcessIdentity(path: "/Applications/A.app/Contents/MacOS/A", bundleIdentifier: "a.app", signingIdentifier: "a.app", teamIdentifier: "T", displayName: "A")
        #expect(engine.evaluate(flow(reinstalled), rules: [deny]) == .ask)
        #expect(engine.evaluate(flow(ProcessIdentity(path: "/Applications/A.app/Contents/MacOS/A", bundleIdentifier: "a.app", displayName: "A")), rules: [deny]) == .deny(ruleID: deny.id))
    }
}
