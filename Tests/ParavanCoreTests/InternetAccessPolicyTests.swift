// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct InternetAccessPolicyTests {
    nonisolated(unsafe) static let dictionary: [String: Any] = [
        "ApplicationDescription": "AppDesc", "DeveloperName": "Example Ltd", "Website": "https://example.com",
        "Connections": [
            ["Host": "sw-update.example.com", "Purpose": "Updates", "DenyConsequences": "No updates", "Port": "443", "NetworkProtocol": "TCP"],
            ["Host": "*.example.com", "Purpose": "News", "Relevance": "Essential"],
            ["Host": "api?.example.org, sync*.example.net", "Purpose": "Sync"],
            ["Host": "10.0.0.0/24, 192.168.5.1-192.168.5.9", "Purpose": "Office"],
            ["Host": "local-net", "Purpose": "Local", "IsIncoming": true, "Port": "8000-8080"],
            ["Host": "*", "Purpose": "Fallback"],
            ["Purpose": "No host"],
        ],
        "Services": [["Identifier": "com.apple.MapKit", "Name": "MapKit", "Purpose": "Maps for %APPNAME%"], ["Name": "Missing purpose"]],
    ]

    var policy: InternetAccessPolicy {
        InternetAccessPolicy.parse(Self.dictionary, strings: ["AppDesc": "Edits files."], appName: "Editor")!
    }

    @Test func parsesKeysStringsAndServices() throws {
        #expect(policy.applicationDescription == "Edits files.")
        #expect(policy.developerName == "Example Ltd" && policy.website?.host == "example.com")
        #expect(policy.connections.count == 6)
        #expect(policy.connections[0].ports == .single(443) && policy.connections[0].ipProtocol == .tcp)
        #expect(policy.connections[2].hosts == ["api?.example.org", "sync*.example.net"])
        #expect(policy.services == [.init(identifier: "com.apple.MapKit", name: "MapKit", purpose: "Maps for Editor")])
        #expect(InternetAccessPolicy.parse(["Connections": []]) == nil)
        #expect(InternetAccessPolicy.parse(["ApplicationDescription": "x", "Website": "javascript:alert(1)"])?.website == nil)
    }

    @Test func choosesExactThenMatchingThenFallback() {
        func purposes(_ host: String?, _ address: String = "93.184.216.34", port: UInt16? = 443, incoming: Bool = false) -> [String] {
            policy.descriptions(host: host, address: address, port: port, ipProtocol: .tcp, incoming: incoming).map(\.purpose)
        }
        #expect(purposes("sw-update.example.com") == ["Updates"])
        #expect(purposes("www.example.com") == ["News"])
        #expect(purposes("example.com") == ["News"])
        #expect(purposes("api1.example.org") == ["Sync"] && purposes("api12.example.org") == ["Fallback"])
        #expect(purposes("sync-eu.example.net") == ["Sync"])
        #expect(purposes(nil, "10.0.0.7") == ["Office"] && purposes(nil, "192.168.5.4") == ["Office"])
        #expect(purposes(nil, "192.168.5.10") == ["Fallback"])
        #expect(purposes(nil, "192.168.1.3", port: 8080, incoming: true) == ["Local"])
        #expect(purposes(nil, "192.168.1.3", port: 22, incoming: true).isEmpty)
        #expect(purposes("other.net") == ["Fallback"])
    }

    @Test func loadsBundleWithLocalizationAndNestedServices() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-iap-\(UUID().uuidString)/Editor.app")
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let resources = app.appendingPathComponent("Contents/Resources")
        let xpc = app.appendingPathComponent("Contents/XPCServices/Helper.xpc/Contents/Resources")
        try FileManager.default.createDirectory(at: resources.appendingPathComponent("tr.lproj"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: xpc, withIntermediateDirectories: true)
        let plist = { (dictionary: [String: Any]) in try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0) }
        try plist(["ApplicationDescription": "Desc", "Connections": [["Host": "a.example", "Purpose": "P"]]]).write(to: resources.appendingPathComponent("InternetAccessPolicy.plist"))
        try Data("\"Desc\" = \"Açıklama\";\n\"P\" = \"Amaç\";\n".utf8).write(to: resources.appendingPathComponent("tr.lproj/InternetAccessPolicy.strings"))
        try plist(["ApplicationDescription": "x", "Connections": [["Host": "b.example", "Purpose": "Helper for %APPNAME%"]]]).write(to: xpc.appendingPathComponent("InternetAccessPolicy.plist"))
        let loaded = try #require(InternetAccessPolicy.load(bundle: app, languages: ["tr"]))
        #expect(loaded.applicationDescription == "Açıklama")
        #expect(loaded.connections.map(\.purpose) == ["Amaç", "Helper for Editor"])
        #expect(InternetAccessPolicy.load(bundle: app, languages: ["ro"])?.applicationDescription == "Desc")
    }

    @Test func paravansOwnPolicyParses() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/InternetAccessPolicy.plist"))
        let dictionary = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let policy = try #require(InternetAccessPolicy.parse(dictionary))
        #expect(!policy.connections.isEmpty)
        #expect(policy.descriptions(host: "api.github.com", address: "140.82.112.6", port: 443, ipProtocol: .tcp, incoming: false).count == 1)
    }
}
