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
        #expect(rule.process.hasSignatureIssue == nil && rule.process.codeHash == nil)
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
        #expect(CodeSignature.identity(from: nil, fallbackPath: "/gone").hasSignatureIssue == nil)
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

    @Test func identityCheckOriginRoundTrips() throws {
        let rule = Rule(process: .anyProcess, action: .deny, origin: .identityCheck)
        let decoded = try RuleDocument.decoder().decode(Rule.self, from: RuleDocument.encoder().encode(rule))
        #expect(decoded.origin == .identityCheck)
    }
}
