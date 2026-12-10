// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Security
import Testing
@testable import ParavanCore

/// Geçici klasörde sahte kayıt dosyaları ve uygulama paketleri; gerçek `/Library/SystemExtensions` okunmaz.
private struct ExtensionSandbox {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanSystemExtensions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func write(_ object: Any, name: String = "db.plist", format: PropertyListSerialization.PropertyListFormat = .binary) throws -> URL {
        let url = root.appendingPathComponent(name)
        try PropertyListSerialization.data(fromPropertyList: object, format: format, options: 0).write(to: url)
        return url
    }

    /// Info.plist'i olan sahte uygulama paketi.
    func app(_ name: String, displayName: String) throws -> String {
        let contents = root.appendingPathComponent(name + ".app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "test.example." + name, "CFBundleDisplayName": displayName, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        return root.appendingPathComponent(name + ".app").path
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

private let uuid = "1A2B3C4D-0000-4000-8000-00000000ABCD"
private let stagedBundle = "/Library/SystemExtensions/\(uuid)/test.example.vpn.extension.systemextension"

private func entry(identifier: Any? = "test.example.vpn.extension", staged: Any? = "file://\(stagedBundle)/", app: Any? = "/Applications/Example VPN.app") -> [String: Any] {
    var item: [String: Any] = ["state": "activated_enabled", "teamID": "ABCDE12345", "originPath": "/Applications/Example VPN.app/Contents/Library/SystemExtensions"]
    if let identifier { item["identifier"] = identifier }
    if let staged { item["stagedBundleURL"] = ["relative": staged] }
    if let app { item["container"] = ["bundlePath": app] }
    return item
}

@Suite struct DeveloperNameTests {
    @Test func nameIsShownOnlyWhenTheUnitIsTheTeam() {
        let shown = CodeSignature.developerName(organization: "Example Software Ltd", organizationalUnit: "ABCDE12345", team: "ABCDE12345", valid: true, appleAnchored: true)
        #expect(shown == "Example Software Ltd")
        // Farklı ya da eksik birim, takımsız imza, Apple'a dayanmayan zincir, geçersiz imza: ad yok.
        #expect(CodeSignature.developerName(organization: "Example", organizationalUnit: "ZZZZZ99999", team: "ABCDE12345", valid: true, appleAnchored: true) == nil)
        #expect(CodeSignature.developerName(organization: "Example", organizationalUnit: nil, team: "ABCDE12345", valid: true, appleAnchored: true) == nil)
        #expect(CodeSignature.developerName(organization: "Example", organizationalUnit: "ABCDE12345", team: nil, valid: true, appleAnchored: true) == nil)
        #expect(CodeSignature.developerName(organization: "Example", organizationalUnit: "", team: "", valid: true, appleAnchored: true) == nil)
        #expect(CodeSignature.developerName(organization: "Example", organizationalUnit: "ABCDE12345", team: "ABCDE12345", valid: true, appleAnchored: false) == nil)
        #expect(CodeSignature.developerName(organization: "Example", organizationalUnit: "ABCDE12345", team: "ABCDE12345", valid: false, appleAnchored: true) == nil)
        #expect(CodeSignature.developerName(organization: nil, organizationalUnit: "ABCDE12345", team: "ABCDE12345", valid: true, appleAnchored: true) == nil)
        // Apple'ın kendi kodu ve "Apple" adı bu yoldan hiç gösterilmez.
        #expect(CodeSignature.developerName(
            organization: "Example", organizationalUnit: "ABCDE12345", team: "ABCDE12345", valid: true, appleAnchored: true, isApplePlatform: true
        ) == nil)
        #expect(CodeSignature.developerName(organization: "Apple Inc.", organizationalUnit: "ABCDE12345", team: "ABCDE12345", valid: true, appleAnchored: true) == nil)
        #expect(CodeSignature.developerName(organization: " APPLE ", organizationalUnit: "ABCDE12345", team: "ABCDE12345", valid: true, appleAnchored: true) == nil)
    }

    @Test func hostileAndOverlongNamesAreCleanedAndCapped() throws {
        let hostile = "Evil\nCorp\u{202E}\u{0007}\u{200B} \u{2028}Ltd"
        let cleaned = try #require(CodeSignature.developerName(organization: hostile, organizationalUnit: "ABCDE12345", team: "ABCDE12345", valid: true, appleAnchored: true))
        #expect(cleaned == "Evil Corp Ltd")
        let long = String(repeating: "A", count: 10_000)
        let capped = try #require(CodeSignature.developerName(organization: long, organizationalUnit: "ABCDE12345", team: "ABCDE12345", valid: true, appleAnchored: true))
        #expect(capped.count == CodeSignature.maxDeveloperNameLength)
        #expect(CodeSignature.maxDeveloperNameLength == 128)
        // Temizlenince bir şey kalmayan ad gösterilmez.
        #expect(CodeSignature.developerName(organization: "\u{202E}\n\u{200B}", organizationalUnit: "ABCDE12345", team: "ABCDE12345", valid: true, appleAnchored: true) == nil)
    }

    @Test func appleSystemProgramYieldsNoDeveloperName() throws {
        let info = try #require(CodeSignature.info(path: "/usr/bin/true", validation: .basic, includeDeveloper: true))
        #expect(info.isValid)
        #expect(info.isApplePlatform)
        #expect(info.developerName == nil)
        // Konu alanları herkese açık arayüzle okunuyor: Apple'ın sertifikasının kuruluşu Apple'dır ve yine de ad çıkmaz.
        var created: SecStaticCode?
        #expect(SecStaticCodeCreateWithPath(URL(fileURLWithPath: "/usr/bin/true") as CFURL, [], &created) == errSecSuccess)
        let staticCode = try #require(created)
        var signing: CFDictionary?
        #expect(SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess)
        let certificates = try #require((signing as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate])
        let subject = CodeSignature.subjectNames(of: try #require(certificates.first))
        #expect(subject.organization == "Apple Inc.")
        // Varsayılan okuma (süzgecin yolu) geliştirici adına hiç bakmaz.
        #expect(CodeSignature.info(path: "/usr/bin/true", validation: .basic)?.developerName == nil)
    }
}

@Suite struct SystemExtensionPathTests {
    @Test func onlyBundlesDirectlyUnderAUUIDFolderCount() {
        #expect(SystemExtensions.bundlePath(containing: stagedBundle + "/Contents/MacOS/test.example.vpn.extension") == stagedBundle)
        #expect(SystemExtensions.bundlePath(containing: stagedBundle) == stagedBundle)
        #expect(SystemExtensions.bundlePath(containing: stagedBundle + "/") == stagedBundle)
        let lower = "/Library/SystemExtensions/\(uuid.lowercased())/a.systemextension"
        #expect(SystemExtensions.bundlePath(containing: lower + "/Contents/MacOS/a") == lower)

        // Dışarıda, benzer adlı klasörde, UUID'siz, UUID klasöründen derinde ya da başka yerdeki `.systemextension`.
        #expect(SystemExtensions.bundlePath(containing: "/Applications/Example VPN.app/Contents/MacOS/Example VPN") == nil)
        #expect(SystemExtensions.bundlePath(containing: "/Library/SystemExtensionsX/\(uuid)/a.systemextension/Contents/MacOS/a") == nil)
        #expect(SystemExtensions.bundlePath(containing: "/Library/SystemExtensions/a.systemextension/Contents/MacOS/a") == nil)
        #expect(SystemExtensions.bundlePath(containing: "/Library/SystemExtensions/EndpointSecurity/a.systemextension/Contents/MacOS/a") == nil)
        #expect(SystemExtensions.bundlePath(containing: "/Library/SystemExtensions/\(uuid)/sub/a.systemextension/Contents/MacOS/a") == nil)
        #expect(SystemExtensions.bundlePath(containing: "/Library/SystemExtensions/\(uuid)/a.app/Contents/MacOS/a") == nil)
        #expect(SystemExtensions.bundlePath(containing: "/Library/SystemExtensions/\(uuid)/.systemextension/Contents/MacOS/a") == nil)
        #expect(SystemExtensions.bundlePath(containing: "/System/Library/Frameworks/X.framework/Versions/A/Resources/a.systemextension/Contents/MacOS/a") == nil)
        #expect(SystemExtensions.bundlePath(containing: "/usr/libexec/a.systemextension/Contents/MacOS/a") == nil)
        #expect(SystemExtensions.bundlePath(containing: "/tmp/Library/SystemExtensions/\(uuid)/a.systemextension/Contents/MacOS/a") == nil)
        #expect(SystemExtensions.bundlePath(containing: "Library/SystemExtensions/\(uuid)/a.systemextension") == nil)
        #expect(SystemExtensions.bundlePath(containing: "/Library/SystemExtensions/\(uuid)/a.systemextension/../../../../usr/bin/evil") == nil)
        #expect(SystemExtensions.bundlePath(containing: "") == nil)
    }
}

@Suite struct SystemExtensionDatabaseTests {
    @Test func wellFormedDatabaseIsParsed() throws {
        let other = "/Library/SystemExtensions/\(UUID().uuidString)/test.example.filter.systemextension"
        let root: [String: Any] = [
            "version": 1, "developerMode": false, "extensionPolicies": [Any](),
            "extensions": [entry(), entry(identifier: "test.example.filter", staged: "file://\(other)/", app: "/Applications/Example Filter.app")],
        ]
        for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
            let data = try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0)
            let entries = SystemExtensions.parse(data)
            #expect(entries == [
                SystemExtensions.Entry(identifier: "test.example.vpn.extension", stagedBundlePath: stagedBundle, appPath: "/Applications/Example VPN.app", appName: "Example VPN"),
                SystemExtensions.Entry(identifier: "test.example.filter", stagedBundlePath: other, appPath: "/Applications/Example Filter.app", appName: "Example Filter"),
            ])
        }
    }

    @Test func missingKeysAndWrongTypesAreSkipped() throws {
        let items: [Any] = [
            "not a dictionary",
            entry(app: nil), // uygulama yok: kayıt işe yaramaz
            entry(app: 42),
            entry(app: "relative/Example.app"),
            entry(app: "/Applications/Example.txt"),
            entry(app: "/Applications/../tmp/Example.app"),
            ["identifier": "test.only", "container": "not a dictionary"],
            entry(identifier: ["array"], staged: 7, app: "/Applications/Wrong Types.app"), // tanımlayıcı ve adres yanlış türde
            entry(identifier: nil, staged: "https://example.com/a.systemextension", app: "/Applications/Remote.app"),
            entry(identifier: "test.inside", staged: "file://\(stagedBundle)/Contents/", app: "/Applications/Inside.app"),
            entry(identifier: "test.elsewhere", staged: "file:///tmp/a.systemextension/", app: "/Applications/Elsewhere.app"),
            entry(identifier: String(repeating: "x", count: 5_000), staged: nil, app: "/Applications/Long.app"),
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: ["extensions": items], format: .binary, options: 0)
        let entries = SystemExtensions.parse(data)
        #expect(entries.map(\.appPath) == ["/Applications/Wrong Types.app", "/Applications/Remote.app", "/Applications/Inside.app", "/Applications/Elsewhere.app", "/Applications/Long.app"])
        #expect(entries.allSatisfy { $0.stagedBundlePath == nil })
        #expect(entries.map(\.identifier) == [nil, nil, "test.inside", "test.elsewhere", nil])

        // Kök beklenen biçimde değil.
        for root in [["extensions": ["a": 1]] as Any, ["other": [Any]()] as Any, [entry()] as Any] {
            #expect(SystemExtensions.parse(try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)).isEmpty)
        }
    }

    @Test func entriesAreCapped() throws {
        let many = (0..<1_000).map { entry(identifier: "test.n\($0)", staged: nil, app: "/Applications/N\($0).app") }
        let data = try PropertyListSerialization.data(fromPropertyList: ["extensions": many], format: .binary, options: 0)
        #expect(SystemExtensions.parse(data).count == SystemExtensions.maxEntries)
    }

    @Test func emptyOversizedAndForeignFilesYieldNothing() throws {
        let sandbox = try ExtensionSandbox()
        defer { sandbox.remove() }
        #expect(SystemExtensions.parse(Data()).isEmpty)
        #expect(SystemExtensions.parse(Data("this is not a property list\n".utf8)).isEmpty)
        #expect(SystemExtensions.parse(Data(repeating: 0x41, count: SystemExtensions.maxDatabaseSize + 1)).isEmpty)

        let empty = sandbox.root.appendingPathComponent("empty.plist")
        try Data().write(to: empty)
        #expect(SystemExtensions.load(databaseURL: empty).isEmpty)
        let text = sandbox.root.appendingPathComponent("text.plist")
        try Data("{ not: plist".utf8).write(to: text)
        #expect(SystemExtensions.load(databaseURL: text).isEmpty)
        // Sınırı aşan dosya okunmaz (geçerli plist olsa bile).
        let padding = String(repeating: "x", count: SystemExtensions.maxDatabaseSize)
        let oversized = try sandbox.write(["extensions": [entry()], "padding": padding], name: "big.plist")
        #expect(SystemExtensions.load(databaseURL: oversized).isEmpty)
        #expect(SystemExtensions.load(databaseURL: sandbox.root.appendingPathComponent("missing.plist")).isEmpty)
        #expect(SystemExtensions.load(databaseURL: sandbox.root).isEmpty) // klasör
    }

    @Test func loadReadsTheApplicationsDisplayName() throws {
        let sandbox = try ExtensionSandbox()
        defer { sandbox.remove() }
        let named = try sandbox.app("Example", displayName: "Example\n\u{202E}VPN")
        let url = try sandbox.write(["extensions": [entry(app: named), entry(identifier: "test.gone", staged: nil, app: sandbox.root.path + "/Gone App.app")]])
        let entries = SystemExtensions.load(databaseURL: url)
        #expect(entries.map(\.appName) == ["Example VPN", "Gone App"])
    }
}

@Suite struct SystemExtensionMatchingTests {
    private let process = stagedBundle + "/Contents/MacOS/test.example.vpn.extension"

    @Test func matchesByStagedBundleFirst() throws {
        let entries = [
            SystemExtensions.Entry(identifier: "test.example.vpn.extension", stagedBundlePath: stagedBundle, appPath: "/Applications/Example VPN.app", appName: "Example VPN"),
            // Aynı tanımlayıcıyla eski bir kopya: yol farklı, eşleşmez.
            SystemExtensions.Entry(
                identifier: "test.example.vpn.extension", stagedBundlePath: "/Library/SystemExtensions/\(UUID().uuidString)/test.example.vpn.extension.systemextension",
                appPath: "/Applications/Old VPN.app", appName: "Old VPN"
            ),
        ]
        let owner = try #require(SystemExtensions.owner(ofProcessAt: process, identifiers: [nil, "test.example.vpn.extension"], in: entries))
        #expect(owner.appPath == "/Applications/Example VPN.app")
        #expect(SystemExtensions.owner(ofProcessAt: stagedBundle, identifiers: [], in: entries)?.appName == "Example VPN")
        // Sistem uzantısı olmayan süreç hiç eşleşmez.
        #expect(SystemExtensions.owner(ofProcessAt: "/Applications/Example VPN.app", identifiers: ["test.example.vpn.extension"], in: entries) == nil)
    }

    @Test func identifierIsUsedOnlyWhenTheStagedPathIsMissing() {
        let withoutPath = SystemExtensions.Entry(identifier: "test.example.vpn.extension", stagedBundlePath: nil, appPath: "/Applications/Example VPN.app", appName: "Example VPN")
        #expect(SystemExtensions.owner(ofProcessAt: process, identifiers: [nil, "test.example.vpn.extension"], in: [withoutPath])?.appName == "Example VPN")
        #expect(SystemExtensions.owner(ofProcessAt: process, identifiers: ["test.example.vpn.extension", nil], in: [withoutPath])?.appName == "Example VPN")
        #expect(SystemExtensions.owner(ofProcessAt: process, identifiers: [nil, nil], in: [withoutPath]) == nil)
        #expect(SystemExtensions.owner(ofProcessAt: process, identifiers: ["test.other"], in: [withoutPath]) == nil)
        // Başka bir kopyanın yolunu taşıyan kayıt tanımlayıcıyla eşleşmez.
        let elsewhere = SystemExtensions.Entry(
            identifier: "test.example.vpn.extension", stagedBundlePath: "/Library/SystemExtensions/\(UUID().uuidString)/x.systemextension",
            appPath: "/Applications/Elsewhere.app", appName: "Elsewhere"
        )
        #expect(SystemExtensions.owner(ofProcessAt: process, identifiers: ["test.example.vpn.extension"], in: [elsewhere]) == nil)
        // Aynı tanımlayıcı iki ayrı uygulamada: belirsiz, uygulama bilinmez.
        var second = withoutPath
        second.appPath = "/Applications/Second.app"
        #expect(SystemExtensions.owner(ofProcessAt: process, identifiers: ["test.example.vpn.extension"], in: [withoutPath, second]) == nil)
        #expect(SystemExtensions.owner(ofProcessAt: process, identifiers: ["test.example.vpn.extension"], in: []) == nil)
    }
}
