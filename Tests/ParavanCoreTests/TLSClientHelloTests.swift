// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Security
import Testing
@testable import ParavanCore

@Suite struct TLSClientHelloTests {
    /// En küçük geçerli ClientHello: isteğe bağlı bir ek ve ardından server_name eki.
    static func hello(name: String?, nameType: UInt8 = 0) -> Data {
        func u16(_ value: Int) -> [UInt8] { [UInt8(value >> 8), UInt8(value & 0xFF)] }
        var extensions: [UInt8] = [0x00, 0x0B] + u16(2) + [0x01, 0x00] // ec_point_formats
        if let name {
            let bytes = Array(name.utf8)
            let entry = [nameType] + u16(bytes.count) + bytes
            let list = u16(entry.count) + entry
            extensions += [0x00, 0x00] + u16(list.count) + list
        }
        var body: [UInt8] = [0x03, 0x03] + Array(repeating: 0xAB, count: 32)
        body += [0x00] + u16(2) + [0x13, 0x01] + [0x01, 0x00] + u16(extensions.count) + extensions
        let handshake: [UInt8] = [0x01, 0x00] + u16(body.count) + body
        return Data([0x16, 0x03, 0x01] + u16(handshake.count) + handshake)
    }

    @Test func readsTheServerName() {
        #expect(TLSClientHello.serverName(in: Self.hello(name: "WWW.Example.com.")) == "www.example.com")
    }

    @Test func rejectsMissingBrokenOrInvalidNames() {
        #expect(TLSClientHello.serverName(in: Self.hello(name: nil)) == nil)
        #expect(TLSClientHello.serverName(in: Self.hello(name: "93.184.216.34")) == nil)
        #expect(TLSClientHello.serverName(in: Self.hello(name: "bad name.com")) == nil)
        #expect(TLSClientHello.serverName(in: Self.hello(name: "example.com", nameType: 1)) == nil)
        #expect(TLSClientHello.serverName(in: Data("GET / HTTP/1.1\r\n".utf8)) == nil)
        let full = Self.hello(name: "www.example.com")
        for length in [0, 5, 40, full.count - 3] {
            #expect(TLSClientHello.serverName(in: full.prefix(length)) == nil)
        }
    }
}

@Suite struct HelperAndUserRuleTests {
    let safari = identity("Safari", signing: "com.apple.Safari", team: "APPLE")
    let webkit = identity("WebKit Networking", signing: "com.apple.WebKit.Networking", team: "APPLE")
    let curl = identity("curl", signing: "com.apple.curl", team: "APPLE")

    @Test func viaAndUserConditionsRestrictMatches() {
        let engine = RuleEngine()
        let viaRule = Rule(process: safari, action: .deny, via: webkit)
        let userRule = Rule(process: safari, action: .deny, user: " root ")
        #expect(userRule.user == "root")
        var direct = flow(safari)
        direct.user = "berk"
        var helped = direct
        helped.via = webkit
        #expect(engine.evaluate(direct, rules: [viaRule]) == .ask)
        #expect(engine.evaluate(helped, rules: [viaRule]) == .deny(ruleID: viaRule.id))
        helped.via = curl
        #expect(engine.evaluate(helped, rules: [viaRule]) == .ask)
        #expect(engine.evaluate(direct, rules: [userRule]) == .ask)
        direct.user = "root"
        #expect(engine.evaluate(direct, rules: [userRule]) == .deny(ruleID: userRule.id))
    }

    @Test func conditionsAreMoreSpecificAndAnalysed() {
        let engine = RuleEngine()
        let plain = Rule(process: safari, action: .allow)
        let viaRule = Rule(process: safari, action: .deny, via: webkit)
        #expect(engine.specificity(of: viaRule) > engine.specificity(of: plain))
        var helped = flow(safari)
        helped.via = webkit
        #expect(engine.evaluate(helped, rules: [plain, viaRule]) == .deny(ruleID: viaRule.id))
        #expect(RuleAnalysis.covers(plain, viaRule, engine: engine))
        #expect(!RuleAnalysis.covers(viaRule, plain, engine: engine))
        #expect(!RuleAnalysis.mayOverlap(Rule(process: safari, action: .allow, user: "a"), Rule(process: safari, action: .deny, user: "b"), engine: engine))
        #expect(plain.signature != viaRule.signature)
    }

    @Test func fieldsRoundTripAndOldDocumentsDecode() throws {
        let rule = Rule(process: safari, action: .allow, via: webkit, user: "berk")
        let decoded = try RuleDocument.decoder().decode(Rule.self, from: RuleDocument.encoder().encode(rule))
        #expect(decoded == rule)
        var record = ConnectionRecord(flow: flow(safari), outcome: .allowed)
        record.via = webkit
        record.user = "berk"
        let back = try JSONDecoder().decode(ConnectionRecord.self, from: JSONEncoder().encode(record))
        #expect(back.via == webkit && back.user == "berk")
        #expect(Insights.flow(for: back).via == webkit)
    }

    @Test func lsofLoginNamesReachSampledFlows() {
        let sockets = SamplingParsers.parseLsof("p100\ncsshd\nLroot\nPTCP\nn10.0.0.2:50000->10.0.0.9:443\np200\nccurl\nPTCP\nn10.0.0.2:50001->10.0.0.9:443\n")
        #expect(sockets.map(\.user) == ["root", nil])
        var state = SamplingState()
        let update = state.apply(sockets: sockets, bytes: [], identities: { _, command in identity(command) }, includeLocal: true)
        #expect(update.records.compactMap(\.user) == ["root"])
    }

    @Test func auditTokenWords() {
        var words: [UInt32] = [0, 501, 0, 0, 0, 4242, 0, 0]
        let token = Data(bytes: &words, count: 32)
        #expect(AuditToken.pid(token) == 4242)
        #expect(AuditToken.userID(token) == 501)
        #expect(AuditToken.pid(Data([1, 2])) == 0)
        #expect(AuditToken.userName(0) == "root")
    }
}

@Suite struct IdentityLevelAndProblemTests {
    let path = "/Applications/Tool.app/Contents/MacOS/Tool"

    @Test func levelsLoosenMatching() {
        let engine = RuleEngine()
        let ruleIdentity = identity("Tool", path: path, signing: "test.tool", team: "TEAM1")
        let resigned = identity("Tool", path: path, signing: "test.tool", team: "OTHER")
        let moved = identity("Tool", path: "/tmp/Tool", signing: "test.tool", team: "TEAM1")
        let unsigned = identity("Tool", path: path)
        let strict = Rule(process: ruleIdentity, action: .allow)
        let byIdentifier = Rule(process: ruleIdentity, action: .allow, identityLevel: .codeIdentifier)
        let byPath = Rule(process: ruleIdentity, action: .allow, identityLevel: .path)
        #expect(!engine.matches(strict, flow(resigned)))
        #expect(engine.matches(byIdentifier, flow(resigned)) && engine.matches(byIdentifier, flow(moved)) && !engine.matches(byIdentifier, flow(unsigned)))
        #expect(engine.matches(byPath, flow(unsigned)) && engine.matches(byPath, flow(resigned)) && !engine.matches(byPath, flow(moved)))
        #expect(IdentityLevel.path.strength < IdentityLevel.signature.strength)
        // Farklı düzeyler birbirini kapsamaz ama örtüşebilir.
        #expect(!RuleAnalysis.covers(byPath, strict, engine: engine))
        #expect(RuleAnalysis.mayOverlap(Rule(process: resigned, action: .deny), byIdentifier, engine: engine))
        #expect(strict.signature != byPath.signature)
    }

    @Test func levelDecodesFromOldDocuments() throws {
        let rule = Rule(process: identity("Tool", path: path, signing: "test.tool", team: "T"), action: .allow, identityLevel: .path)
        let data = try RuleDocument.encoder().encode(rule)
        #expect(try RuleDocument.decoder().decode(Rule.self, from: data) == rule)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "identityLevel")
        #expect(try RuleDocument.decoder().decode(Rule.self, from: JSONSerialization.data(withJSONObject: object)).identityLevel == .signature)
    }

    @Test func problemsAreClassified() {
        #expect(CodeSignature.problem(signed: false, staticValid: false, dynamicValid: false, leafCertificate: nil) == .unsigned)
        #expect(CodeSignature.problem(signed: true, staticValid: true, dynamicValid: false, leafCertificate: nil) == .libraryInvalidated)
        #expect(CodeSignature.problem(signed: true, staticValid: false, dynamicValid: false, leafCertificate: nil) == .invalid)
        #expect(CodeSignature.problem(signed: true, staticValid: false, dynamicValid: nil, leafCertificate: nil) == .invalid)
        #expect(CodeSignature.problem(signed: true, staticValid: true, dynamicValid: true, leafCertificate: "Apple Development: A B (X)") == .developerBuild)
        #expect(CodeSignature.problem(signed: true, staticValid: true, dynamicValid: true, leafCertificate: "Developer ID Application: A (X)") == nil)
        #expect(!SignatureProblem.developerBuild.isIssue && SignatureProblem.revoked.isIssue)
        #expect(CodeSignature.problem(signed: true, staticValid: true, dynamicValid: true, leafCertificate: nil, hasCertificates: false) == .adHoc)
        #expect(CodeSignature.problem(signed: true, staticValid: true, dynamicValid: true, leafCertificate: "Me", appleAnchored: false) == .notAppleRoot)
        #expect(!SignatureProblem.adHoc.isIssue && SignatureProblem.notAppleRoot.isIssue)
        #expect(CodeSignature.isRevocation(errSecCSRevokedNotarization) && !CodeSignature.isRevocation(errSecCSUnsigned))
        // Kural kimliğine gözlem durumu taşınmaz.
        var seen = identity("Tool", path: path, signing: "test.tool", team: "T")
        seen.signatureProblem = .developerBuild
        #expect(Rule(process: seen, action: .allow).process.signatureProblem == nil)
    }

    @Test func unreadableExecutableIsReported() {
        let identity = CodeSignature.identity(from: nil, fallbackPath: "/nonexistent/paravan-test-binary")
        #expect(identity.signatureProblem == .unreadable)
        #expect(CodeSignature.info(path: "/usr/bin/true")?.problem == nil)
        #expect(CodeSignature.missingInfoProblem(path: "/usr/bin/true", infoMissing: true) == nil)
        #expect(CodeSignature.missingInfoProblem(path: "", infoMissing: true) == nil)
    }
}

@Suite struct AlertWarningTests {
    @Test func punycodeRoundTripsRFCSamples() {
        #expect(Punycode.decode("mnchen-3ya") == "münchen")
        #expect(Punycode.encode("münchen") == "mnchen-3ya")
        #expect(Punycode.encode("bücher") == "bcher-kva")
        #expect(Punycode.decode("80ak6aa92e") == "аррӏе")
        #expect(Punycode.decode("!!") == nil)
    }

    @Test func warnsAboutTranslocationAndInternationalNames() {
        let warnings = AlertWarning.warnings(processPath: "/private/var/folders/x/AppTranslocation/ABC/d/Tool.app/Contents/MacOS/Tool", host: "www.xn--80ak6aa92e.com")
        #expect(warnings == [.translocated, .internationalizedDomain(unicode: "www.аррӏе.com", ascii: "www.xn--80ak6aa92e.com")])
        #expect(AlertWarning.warnings(processPath: "/Applications/Tool.app/Contents/MacOS/Tool", host: "apple.com").isEmpty)
        #expect(IDN.forms(of: "bücher.de")?.ascii == "xn--bcher-kva.de")
    }
}
