// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct GeoIPTests {
    static let delegated = """
    2|apnic|20261108|1|19830613|20261107|+1000
    apnic|*|ipv4|*|1|summary
    apnic|AU|ipv4|1.0.0.0|256|20110811|assigned|A1
    apnic|CN|ipv4|1.0.1.0|256|20110414|allocated|A2
    apnic|JP|ipv4|1.0.16.0|4096|20110412|allocated|A3
    ripencc|TR|ipv4|5.2.64.0|16384|20120131|allocated|A4
    ripencc|TR|ipv6|2a02:4e0::|32|20061219|allocated|A5
    apnic|JP|ipv6|2001:200::|35|19990813|allocated|A6
    apnic||ipv4|1.1.1.0|256|20110811|reserved|A7
    arin|US|ipv4|8.8.8.0|256|19920101|assigned|A8
    """

    @Test func compactAndLookup() {
        let compacted = GeoIPDatabase.compact(delegated: Self.delegated)
        #expect(compacted.ipv4Count == 5 && compacted.ipv6Count == 2)
        let database = GeoIPDatabase(ipv4: GeoIPDatabase.parseIPv4CSV(compacted.ipv4), ipv6: GeoIPDatabase.parseIPv6CSV(compacted.ipv6))
        #expect(database.countryCode(for: "1.0.0.5") == "AU")
        #expect(database.countryCode(for: "1.0.1.255") == "CN")
        #expect(database.countryCode(for: "1.0.17.1") == "JP")
        #expect(database.countryCode(for: "5.2.100.1") == "TR")
        #expect(database.countryCode(for: "8.8.8.8") == "US")
        #expect(database.countryCode(for: "1.0.2.1") == nil)
        #expect(database.countryCode(for: "::ffff:8.8.8.8") == "US")
        #expect(database.countryCode(for: "2a02:4e0:1::1") == "TR")
        #expect(database.countryCode(for: "2001:200:1::1") == "JP")
        #expect(database.countryCode(for: "2001:200:dead::1") == nil)
        #expect(database.countryCode(for: "2001:4860::1") == nil)
        // Yerel ve çoğa gönderim adresleri ülke almaz.
        #expect(database.countryCode(for: "192.168.1.1") == nil)
        #expect(database.countryCode(for: "224.0.0.251") == nil)
        #expect(database.countryCode(for: "not-an-ip") == nil)
    }

    @Test func csvRoundTripAndSourceDate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanGeo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let compacted = GeoIPDatabase.compact(delegated: Self.delegated)
        try compacted.ipv4.write(to: folder.appendingPathComponent("ipv4.csv"), atomically: true, encoding: .utf8)
        try compacted.ipv6.write(to: folder.appendingPathComponent("ipv6.csv"), atomically: true, encoding: .utf8)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try GeoIPDatabase.sourceText(downloadedAt: date).write(to: folder.appendingPathComponent("SOURCE.txt"), atomically: true, encoding: .utf8)
        let database = GeoIPDatabase.load(directory: folder)
        #expect(database.ipv4.count == 5 && database.ipv6.count == 2)
        #expect(database.downloadedAt == date)
        #expect(GeoIPDatabase.load(directory: folder.appendingPathComponent("missing")).isEmpty)
    }

    @Test func bundledDataIsPresentWhenDownloaded() {
        // Veri betikle indirilir; varsa biçimi ve bilinen bir adres denetlenir.
        let directory = packageRoot.appendingPathComponent("Resources/GeoIP")
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("ipv4.csv").path) else { return }
        let database = GeoIPDatabase.load(directory: directory)
        #expect(database.ipv4.count > 100_000 && database.ipv6.count > 10_000)
        #expect(database.countryCode(for: "8.8.8.8") == "US")
        #expect(database.countryCode(for: "193.140.100.1") == "TR")
        #expect(database.downloadedAt != nil)
    }

    @Test func countries() {
        #expect(Countries.flag("TR") == "🇹🇷")
        #expect(Countries.name(for: "TR", locale: Locale(identifier: "en")) == "Türkiye" || Countries.name(for: "TR", locale: Locale(identifier: "en")) == "Turkey")
        #expect(Countries.name(for: "DE", locale: Locale(identifier: "tr")) == "Almanya")
        #expect(Countries.coordinate(for: "tr")?.latitude == 39)
        #expect(Countries.coordinate(for: "XX") == nil)
        #expect(Countries.centroids.count > 240)
    }

    @Test func summaryCountsCountries() {
        var a = ConnectionRecord(flow: flow(host: "a.com", address: "8.8.8.8"), outcome: .allowed)
        a.bytesIn = 10
        let b = ConnectionRecord(flow: flow(host: "b.com", address: "1.0.0.1"), outcome: .allowed)
        let summary = TrafficSummary(records: [a, b], countryOf: { $0.remoteAddress == "8.8.8.8" ? "US" : "AU" })
        #expect(summary.topCountries.map(\.key) == ["US", "AU"])
        #expect(TrafficSummary(records: [a, b]).topCountries.isEmpty)
    }
}
