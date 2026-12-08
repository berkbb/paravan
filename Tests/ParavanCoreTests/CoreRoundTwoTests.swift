// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Security
import Testing
@testable import ParavanCore

/// İkinci güvenlik incelemesinin çekirdek bulguları: çalışan programın imza zinciri, içe aktarılan kimlikler, IPv6
/// desenleri, tanımsız fabrika kuralları, imzasız kodun kapsama çözümlemesi, görünmez ad karakterleri ve geri alınan saat.
@Suite struct CoreRoundTwoTests {
    // MARK: - Çalışan programın imzası (M-1)

    /// Geçici klasörde ad-hoc imzalı, kaynak dosyalı küçük bir paket derler, imzadan sonra kaynağını değiştirir ve
    /// çalıştırır: çalışan kod geçerlidir, diskteki paketin kaynak mührü bozuktur (güncellemesi süren uygulama gibi;
    /// kaynak çalıştırmadan önce değiştirilir, çünkü macOS çalışan paketlere yazmayı engelleyebilir). Derleyici ya da
    /// imzalama aracı yoksa nil (sınanacak bir şey yok).
    private func launchBundledToolWithChangedResource(in folder: URL, identifier: String) throws -> (process: Process, bundle: URL)? {
        let source = folder.appendingPathComponent("tool.c")
        try "#include <unistd.h>\nint main(void) { sleep(60); return 0; }\n".write(to: source, atomically: true, encoding: .utf8)
        let bundle = folder.appendingPathComponent("Tool.bundle")
        let macOS = bundle.appendingPathComponent("Contents/MacOS"), resources = bundle.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": identifier, "CFBundleExecutable": "tool", "CFBundleName": "Tool", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let resource = resources.appendingPathComponent("data.txt")
        try Data("original".utf8).write(to: resource)
        func run(_ tool: String, _ arguments: [String]) throws -> Bool {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        }
        guard try run("/usr/bin/xcrun", ["clang", "-o", macOS.appendingPathComponent("tool").path, source.path]),
              try run("/usr/bin/codesign", ["-f", "-s", "-", "-i", identifier, bundle.path]) else { return nil }
        try Data("changed".utf8).write(to: resource)
        let process = Process()
        process.executableURL = macOS.appendingPathComponent("tool")
        try process.run()
        return (process, bundle)
    }

    /// Takım ve Apple kimliği çalışan kodun sertifika zincirinden okunur: paketin diskteki bir kaynağı sonradan değişse de
    /// (ör. güncelleme sürerken) çalışan programın imza gereksinimi sağlanmaya devam eder. Eskiden zincir diskteki kodun
    /// tam doğrulamasıyla (bütün kaynaklar) sınanıyordu: bu durumda başarısız olur ve takım düşerdi.
    @Test func requirementOfARunningProgramSurvivesAChangedBundleOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-r2-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let identifier = "net.example.paravan-r2-tool"
        guard let launched = try launchBundledToolWithChangedResource(in: folder, identifier: identifier) else { return }
        defer { launched.process.terminate(); launched.process.waitUntilExit() }
        var code: SecCode?
        for _ in 0..<50 where code == nil {
            _ = SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: launched.process.processIdentifier] as CFDictionary, [], &code)
            if code == nil { usleep(20_000) }
        }
        let dynamic = try #require(code)
        var staticRef: SecStaticCode?
        #expect(SecCodeCopyStaticCode(dynamic, [], &staticRef) == errSecSuccess)
        let staticCode = try #require(staticRef)
        var requirementRef: SecRequirement?
        #expect(SecRequirementCreateWithString("identifier \"\(identifier)\"" as CFString, [], &requirementRef) == errSecSuccess)
        let requirement = try #require(requirementRef)
        // Diskteki tam doğrulama başarısız (eski denetimin düştüğü durum) …
        var freshRef: SecStaticCode?
        #expect(SecStaticCodeCreateWithPath(launched.bundle as CFURL, [], &freshRef) == errSecSuccess)
        let fresh = try #require(freshRef)
        #expect(SecStaticCodeCheckValidity(fresh, [], requirement) != errSecSuccess)
        // … çalışan kodun denetimi ve yalnızca imzaya bakan disk denetimi ise sağlanır.
        #expect(CodeSignature.satisfies(requirement, staticCode: staticCode, dynamic: dynamic))
        #expect(CodeSignature.satisfies(requirement, staticCode: fresh, dynamic: nil))
        let info = try #require(CodeSignature.info(pid: launched.process.processIdentifier))
        #expect(info.isValid && info.isAdHoc && info.teamIdentifier == nil && !info.isApplePlatform && info.problem == .adHoc)
    }

    /// Çalışan Apple ikilisi çalışan kodun zinciriyle Apple kodu olarak tanınır; ad-hoc imza ne Apple ne takımlıdır.
    @Test func runningAppleBinaryIsAppleCode() throws {
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate(); sleeper.waitUntilExit() }
        var info: CodeSignature.Info?
        for _ in 0..<50 where info == nil {
            info = CodeSignature.info(pid: sleeper.processIdentifier)
            if info == nil { usleep(20_000) }
        }
        let apple = try #require(info)
        #expect(apple.isValid && apple.isApplePlatform && apple.teamIdentifier == nil && apple.problem == nil)
    }

    // MARK: - İçe aktarılan kimlikler (M-2)

    private let impostor = ProcessIdentity(
        path: "/tmp/evil", signingIdentifier: "com.apple.curl", displayName: "evil", isAppleSystem: false, hasSignatureIssue: false, codeHash: "deadbeef"
    )
    private let realCurl = ProcessIdentity(path: "/usr/bin/curl", signingIdentifier: "com.apple.curl", displayName: "curl", isAppleSystem: true, hasSignatureIssue: false)

    private func importOne(_ rule: Rule) -> (rules: [Rule], report: RuleOperations.MergeReport) {
        var rules: [Rule] = []
        let report = RuleOperations.merge([rule], into: &rules, approved: true, strategy: .keepExisting)
        return (rules, report)
    }

    private func roundTrip(_ rule: Rule) throws -> Rule {
        try #require(try RuleDocument.decode(RuleDocument.encoder().encode([rule])).rules.first)
    }

    @Test func importedTeamlessAppleIdentifierMatchesOnlyAppleCode() throws {
        let rule = try roundTrip(Rule(process: ProcessIdentity(path: "/usr/bin/curl", signingIdentifier: "com.apple.curl", displayName: "curl"), action: .allow))
        #expect(!rule.process.isAppleSystem)
        let imported = importOne(rule).rules
        #expect(imported.first?.process.isAppleSystem == true)
        let engine = RuleEngine()
        #expect(engine.evaluate(flow(impostor, host: "example.com"), rules: imported) == .ask)
        #expect(engine.evaluate(flow(realCurl, host: "example.com"), rules: imported).ruleID == imported.first?.id)
        // Uyumluluk biçimindeki tanımlayıcı aynı sonucu verir.
        var compat: [Rule] = []
        let group = try #require(RuleGroupFile.parse(Data(#"{"name":"g","rules":[{"process":"identifier.com.apple.curl","action":"allow"}]}"#.utf8)))
        _ = RuleOperations.merge(group.rules, into: &compat, approved: true)
        #expect(engine.evaluate(flow(impostor, host: "example.com"), rules: compat) == .ask)
    }

    @Test func importedTeamlessIdentifierFallsBackToThePath() throws {
        let process = ProcessIdentity(path: "/opt/tools/bin/sync", bundleIdentifier: "net.example.sync", signingIdentifier: "net.example.sync", displayName: "sync")
        let imported = try #require(importOne(Rule(process: process, action: .allow)).rules.first)
        #expect(imported.process.signingIdentifier == nil && imported.process.bundleIdentifier == nil && imported.process.path == "/opt/tools/bin/sync")
        let engine = RuleEngine()
        let elsewhere = ProcessIdentity(path: "/tmp/sync", signingIdentifier: "net.example.sync", displayName: "sync", hasSignatureIssue: false, codeHash: "aa")
        #expect(engine.evaluate(flow(elsewhere, host: "example.com"), rules: [imported]) == .ask)
        let atPath = ProcessIdentity(path: "/opt/tools/bin/sync", signingIdentifier: "net.example.sync", displayName: "sync", hasSignatureIssue: false, codeHash: "aa")
        #expect(engine.evaluate(flow(atPath, host: "example.com"), rules: [imported]).ruleID == imported.id)
    }

    @Test func importedTeamlessIdentifierWithoutPathIsSkipped() throws {
        let rule = Rule(process: ProcessIdentity(path: "", signingIdentifier: "net.example.sync", displayName: "sync"), action: .allow)
        let (rules, report) = importOne(rule)
        // Yolsuz kimlikten tanımlayıcı atılsaydı kural "herhangi bir süreç" olurdu.
        #expect(rules.isEmpty && report.skipped == 1 && report.added == 0)
        var plain: [Rule] = []
        #expect(RuleOperations.merge([rule], into: &plain, approved: true) == 0 && plain.isEmpty)
        // Aracı süreç koşulu da aynı denetimden geçer.
        let viaRule = Rule(process: realCurl, action: .allow, via: ProcessIdentity(path: "", signingIdentifier: "net.example.helper", displayName: "helper"))
        #expect(importOne(viaRule).report.skipped == 1)
    }

    @Test func importedAdHocIdentityWithCodeHashIsKept() throws {
        let adHoc = ProcessIdentity(path: "", signingIdentifier: "net.example.sync", displayName: "sync", codeHash: "cafe")
        let imported = try #require(importOne(Rule(process: adHoc, action: .allow)).rules.first)
        #expect(imported.process.signingIdentifier == "net.example.sync" && imported.process.codeHash == "cafe")
        let other = ProcessIdentity(path: "/tmp/sync", signingIdentifier: "net.example.sync", displayName: "sync", hasSignatureIssue: false, codeHash: "beef")
        #expect(RuleEngine().evaluate(flow(other, host: "example.com"), rules: [imported]) == .ask)
    }

    @Test func importedCodeIdentifierLevelReturnsToSignature() throws {
        var rule = Rule(process: realCurl, action: .allow)
        rule.identityLevel = .codeIdentifier
        let imported = try #require(importOne(try roundTrip(rule)).rules.first)
        #expect(imported.identityLevel == .signature)
        #expect(RuleEngine().evaluate(flow(impostor, host: "example.com"), rules: [imported]) == .ask)
    }

    /// Dosyaya boş takımla yazılmış kural takımsızdır: Apple ve kod sağlaması denetimlerini atlayamaz.
    @Test func emptyTeamInARuleIsTeamless() {
        let rule = ProcessIdentity(path: "", signingIdentifier: "net.example.sync", teamIdentifier: "", displayName: "sync", codeHash: "cafe")
        let other = ProcessIdentity(path: "/tmp/sync", signingIdentifier: "net.example.sync", displayName: "sync", codeHash: "beef")
        #expect(!rule.matches(other))
        let apple = ProcessIdentity(path: "", signingIdentifier: "com.apple.curl", teamIdentifier: "", displayName: "curl", isAppleSystem: true)
        #expect(!apple.matches(impostor) && apple.matches(realCurl))
    }

    // MARK: - IPv6 desenleri (M-3)

    @Test func ipv6PatternMatchesTheFullAddress() throws {
        let any = identity("Tool", signing: "net.example.tool", team: "TEAM")
        let rule = Rule(process: .anyProcess, action: .deny, remote: .pattern("2001:db8:0:*"))
        let engine = RuleEngine()
        for address in ["2001:db8::5", "2001:db8:0:1::5", "2001:0db8:0000:0000:0000:0000:0000:0005"] {
            #expect(engine.evaluate(flow(any, host: nil, address: address), rules: [rule]) == .deny(ruleID: rule.id), "\(address)")
        }
        #expect(engine.evaluate(flow(any, host: nil, address: "2001:db8:1::5"), rules: [rule]) == .ask)
        let value = try #require(IPAddress.parse("2001:db8::5"))
        // Baştaki sıfırlarıyla yazılan desen de uyar.
        #expect(HostPattern.matchesAddress("2001:0db8:0000:*", value))
        #expect(HostPattern.matchesAddress("2001:db8:*:5", value))
        #expect(!HostPattern.matchesAddress("2001:db8:1:*", value))
        // "::" içeren eski desenlerin anlamı değişmez.
        #expect(HostPattern.matchesAddress("fe80::*", try #require(IPAddress.parse("fe80::1%en0"))))
        #expect(HostPattern.matchesAddress("2001:db8::*", value))
        #expect(!HostPattern.matchesAddress("fe80::*", try #require(IPAddress.parse("fe80:1::1"))))
    }

    @Test func mappedIPv4PatternIsInvalid() throws {
        #expect(!HostPattern.isValid("::ffff:10.*"))
        #expect(RemoteSpec.parse("::ffff:10.*") == nil)
        // "::" içeren yeni desen geçersizdir (üçüncü tur, B-4); tam yazımı geçerlidir.
        #expect(HostPattern.isValid("2001:db8:*") && !HostPattern.isValid("fe80::*") && HostPattern.isValid("fe80:0:*") && HostPattern.isValid("10.*"))
        // Eşlenmiş adres IPv4 desenine uyar.
        #expect(HostPattern.matchesAddress("10.*", try #require(IPAddress.parse("::ffff:10.1.2.3"))))
    }

    // MARK: - Tanımsız fabrika kuralı (L-1)

    @Test func factoryRuleWithUnknownIDBecomesAUserRule() throws {
        let forged = Rule(process: .anyProcess, action: .allow, isPriority: true, origin: .factory)
        let rule = try roundTrip(forged)
        #expect(rule.origin == .user && !rule.isLocked && !rule.isApproved)
        // İmzasız kod istisnası artık uygulanır.
        let unsigned = ProcessIdentity(path: "/tmp/u", displayName: "u", hasSignatureIssue: true, fileHash: "aa")
        #expect(RuleEngine().evaluate(flow(unsigned, host: "x.example", address: "1.2.3.4"), rules: [rule]) == .ask)
        // Tanımlı fabrika kuralları kilitli kalır.
        let factory = try RuleDocument.decode(RuleDocument.encoder().encode(FactoryRules.all)).rules
        #expect(factory.count == FactoryRules.all.count && factory.allSatisfy { $0.origin == .factory && $0.isLocked })
        #expect(FactoryRules.demotedIfUnknown(FactoryRules.all[0]) == FactoryRules.all[0])
    }

    // MARK: - İmzasız programın kapsaması (L-2)

    @Test func blanketAllowDoesNotCoverAnUnsignedProgramsAllow() {
        let unsignedTool = ProcessIdentity(path: "/opt/tool/bin/t", displayName: "t", fileHash: "abc")
        let specific = Rule(process: unsignedTool, action: .allow, remote: .host("api.example.com"), createdAt: Date(timeIntervalSince1970: 1))
        let broad = Rule(process: .anyProcess, action: .allow, remote: .any, createdAt: Date(timeIntervalSince1970: 2))
        #expect(RuleAnalysis.findings(in: [specific, broad])[specific.id] == nil)
        // Silinseydi bağlantı sorulurdu.
        let running = ProcessIdentity(path: "/opt/tool/bin/t", displayName: "t", hasSignatureIssue: true, signatureProblem: .unsigned, fileHash: "abc")
        #expect(RuleEngine().evaluate(flow(running, host: "api.example.com"), rules: [broad]) == .ask)
        // İmzalı programın kuralı kapsanmaya devam eder; fabrika kökenli toplu izin imzasızı da kapsar.
        let signed = Rule(process: identity("Tool", signing: "net.example.tool", team: "TEAM"), action: .allow, remote: .host("api.example.com"))
        #expect(RuleAnalysis.findings(in: [signed, broad])[signed.id] == [.coveredBy(broad.id)])
        var factoryBroad = broad
        factoryBroad.origin = .factory
        #expect(RuleAnalysis.covers(factoryBroad, specific, engine: RuleEngine()))
        // Yol düzeyi ve alt süreçler imzaya bakmaz.
        var pathLevel = signed
        pathLevel.identityLevel = .path
        var anyPath = broad
        anyPath.identityLevel = .path
        #expect(!RuleAnalysis.covers(anyPath, pathLevel, engine: RuleEngine()))
    }

    // MARK: - Görünen ad (L-3)

    @Test func displayNameDropsInvisibleFormatCharacters() {
        #expect(CodeSignature.sanitizedName("Sa\u{200B}fa\u{2060}ri\u{FEFF}\u{00AD}") == "Safari")
        #expect(CodeSignature.sanitizedName("Tool\u{E0041}\u{E0042}\u{E007F}") == "Tool")
        // Farsça ZWNJ ve emoji ZWJ dizisi korunur; baştaki, sondaki ve art arda gelen birleştiriciler atılır.
        #expect(CodeSignature.sanitizedName("می\u{200C}خواهم") == "می\u{200C}خواهم")
        #expect(CodeSignature.sanitizedName("👩\u{200D}💻 Code") == "👩\u{200D}💻 Code")
        #expect(CodeSignature.sanitizedName("\u{200D}a\u{200C}\u{200C}b\u{200D}") == "a\u{200C}b")
        #expect(CodeSignature.sanitizedName("a \u{200D}b") == "a b")
        #expect(CodeSignature.displayName("\u{200B}\u{200D}\u{FEFF}", fallback: "tool") == "tool")
    }

    // MARK: - Geri alınan saat (L-4)

    /// Saat geri alınınca (açılış anı da birlikte kayar) bu oturumun kuralı "gelecekte" görünür: silinmez, oluşturulma anı
    /// şimdiye çekilir. Çok ilerideki (elle yazılmış) oturum kuralı yine gider.
    @Test func sessionRuleSurvivesAClockSteppedBack() throws {
        let created = Date(timeIntervalSince1970: 1_800_000_000), boot = created.addingTimeInterval(-3600)
        let rule = Rule(process: identity("Tool", signing: "net.example.tool", team: "TEAM"), action: .allow, lifetime: .untilRestart, createdAt: created)
        let step: TimeInterval = 2 * 3600
        let now = created.addingTimeInterval(30 - step)
        let kept = RuleOperations.pruneSessionRules([rule], bootTime: boot.addingTimeInterval(-step), now: now)
        let survivor = try #require(kept.first)
        #expect(survivor.id == rule.id && survivor.createdAt == PreciseDate.rounded(now))
        // Sonraki budama aynı oturumda kuralı korur.
        #expect(RuleOperations.pruneSessionRules(kept, bootTime: boot.addingTimeInterval(-step), now: now.addingTimeInterval(5)).count == 1)
        let forged = Rule(process: rule.process, action: .allow, lifetime: .untilRestart, createdAt: now.addingTimeInterval(2 * 24 * 3600))
        #expect(RuleOperations.pruneSessionRules([forged], bootTime: boot.addingTimeInterval(-step), now: now).isEmpty)
    }
}
