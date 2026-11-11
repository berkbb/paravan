// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct CityGeoTests {
    /// DB-IP City Lite biçimi: başlangıç,bitiş,kıta,ülke,bölge,şehir,enlem,boylam (tırnaklı alanlar olabilir).
    static let csv = """
    0.0.0.0,0.255.255.255,ZZ,ZZ,,,0,0
    1.0.0.0,1.0.0.255,OC,AU,Queensland,"South Brisbane",-27.4767,153.017
    1.0.1.0,1.0.3.255,AS,CN,Fujian,Wenquan,26.0998,119.297
    1.0.4.0,1.0.7.255,OC,AU,Victoria,"Narre Warren",-38.0268,145.301
    1.0.8.0,1.0.9.255,AS,CN,Guangdong,Guangzhou,23.1317,113.266
    1.0.10.0,1.0.15.255,AS,CN,Guangdong,Guangzhou,23.1317,113.266
    5.2.64.0,5.2.127.255,EU,TR,Ankara,"Keçiören, Ankara",39.9833,32.85
    2001:200::,2001:200:ffff:ffff:ffff:ffff:ffff:ffff,AS,JP,Tokyo,Chiyoda,35.6938,139.753
    2a02:4e0::,2a02:4e0:ffff:ffff:ffff:ffff:ffff:ffff,EU,TR,İstanbul,Istanbul,41.0138,28.9497
    broken line without fields
    9.9.9.0,9.9.9.255,NA,US,,,12.5,-70.1
    """

    @Test func builderParsesQuotedFieldsAndMergesRanges() throws {
        var builder = CityDatabaseBuilder()
        builder.add(csv: Self.csv)
        // "ZZ" ve bozuk satır atlanır; ardışık Guangzhou aralıkları birleşir.
        #expect(builder.skippedLines == 2)
        #expect(builder.ipv4Count == 6)
        #expect(builder.ipv6Count == 2)
        #expect(builder.placeCount == 8)
        let database = try CityDatabase(data: builder.encoded(builtAt: Date(timeIntervalSince1970: 1_800_000_000)))
        #expect(database.ipv4Count == 6 && database.ipv6Count == 2 && database.placeCount == 8)
        #expect(database.place(at: 7) != nil && database.place(at: 8) == nil && database.place(at: -1) == nil)
        #expect(database.builtAt == Date(timeIntervalSince1970: 1_800_000_000))
        let brisbane = try #require(database.place(for: "1.0.0.9"))
        #expect(brisbane.city == "South Brisbane" && brisbane.country == "AU" && brisbane.region == "Queensland")
        #expect(abs(brisbane.latitude - -27.4767) < 0.001 && abs(brisbane.longitude - 153.017) < 0.001)
        #expect(database.place(for: "1.0.12.1")?.city == "Guangzhou")
        #expect(database.place(for: "5.2.100.1")?.city == "Keçiören, Ankara")
        #expect(database.place(for: "::ffff:1.0.1.7")?.city == "Wenquan")
        #expect(database.place(for: "2001:200:1::1")?.city == "Chiyoda")
        #expect(database.place(for: "2a02:4e0:1::1")?.country == "TR")
        #expect(database.place(for: "2001:4860::1") == nil)
        #expect(database.place(for: "1.0.16.1") == nil)
        #expect(database.place(for: "9.9.9.9")?.city == "")
        // Yerel ve çoğa gönderim adresleri yer almaz.
        #expect(database.place(for: "192.168.1.1") == nil)
        #expect(database.place(for: "224.0.0.251") == nil)
        #expect(database.place(for: "nope") == nil)
        // Ada göre arama: başlangıç eşleşmesi, ASCII büyük/küçük harf duyarsız, aynı ülke-şehir bir kez; boş sorgu boş.
        #expect(database.places(named: "guang").map(\.city) == ["Guangzhou"])
        #expect(database.places(named: "KEÇ").first?.city == "Keçiören, Ankara")
        #expect(database.places(named: "s", limit: 1).count == 1)
        #expect(database.places(named: "  ").isEmpty && database.places(named: "zzz").isEmpty)
    }

    @Test func rejectsForeignOrTruncatedFiles() {
        #expect(throws: CityDatabase.LoadError.truncated) { try CityDatabase(data: Data([1, 2, 3])) }
        var bad = Data(repeating: 0, count: 40)
        bad.replaceSubrange(0..<4, with: Array("NOPE".utf8))
        #expect(throws: CityDatabase.LoadError.badMagic) { try CityDatabase(data: bad) }
        var builder = CityDatabaseBuilder()
        builder.add(csv: Self.csv)
        let full = builder.encoded()
        #expect(throws: CityDatabase.LoadError.truncated) { try CityDatabase(data: full.prefix(full.count - 3)) }
    }

    @Test func gzipStreamBuildsDatabaseAcrossChunkBoundaries() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanCity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Sıkıştırmanın parçalara bölünmesi için satırlar çoğaltılır (~1 MB'yi aşan açık metin).
        var text = ""
        for index in 0..<40_000 {
            let third = index % 256, fourth = (index / 256) % 256
            text += "10.\(fourth).\(third).0,10.\(fourth).\(third).255,EU,DE,Berlin,Berlin,52.52,13.405\n"
        }
        text += Self.csv + "\n"
        let source = folder.appendingPathComponent("city.csv.gz")
        try GzipStreamReader.gzip(Data(text.utf8)).write(to: source)
        let destination = folder.appendingPathComponent("city.bin")
        var progressValues: [Double] = []
        let builder = try CityDatabaseBuilder.build(fromGzipCSV: source, to: destination) { progressValues.append($0) }
        #expect(builder.skippedLines == 2)
        #expect(progressValues.last == 1)
        let database = try CityDatabase(contentsOf: destination)
        // 10.x.y.z yerel sayılır ve aranmaz; ama kayıtlar dosyadadır.
        #expect(database.ipv4Count >= 7)
        #expect(database.place(for: "1.0.0.9")?.city == "South Brisbane")
        #expect(database.place(for: "2a02:4e0::5")?.city == "Istanbul")
    }

    @Test func gzipHeaderAndLineSplitter() {
        // FNAME bayraklı başlık: 10 bayt + "a.csv\0".
        var header: [UInt8] = [0x1F, 0x8B, 8, 0x08, 0, 0, 0, 0, 0, 3]
        header += Array("a.csv".utf8) + [0]
        #expect(GzipStreamReader.gzipHeaderLength(header) == 16)
        #expect(GzipStreamReader.gzipHeaderLength(Array(header.prefix(12))) == nil)
        #expect(GzipStreamReader.gzipHeaderLength([0x50, 0x4B, 3, 4, 0, 0, 0, 0, 0, 0]) == nil)

        var splitter = LineSplitter()
        var lines: [String] = []
        let chunks = ["ab", "c\nde", "f\n\ngh", "i"]
        for chunk in chunks {
            let bytes = Array(chunk.utf8)
            bytes.withUnsafeBufferPointer { buffer in splitter.consume(buffer) { lines.append(String(decoding: $0, as: UTF8.self)) } }
        }
        splitter.finish { lines.append(String(decoding: $0, as: UTF8.self)) }
        #expect(lines == ["abc", "def", "", "ghi"])
    }

    @Test func csvSplittingAndAddressParsing() {
        let line = Array("1.2.3.4,\"a, \"\"b\"\"\",x,,end".utf8)
        let fields = line.withUnsafeBufferPointer { CityDatabaseBuilder.splitCSV($0) }
        #expect(fields.map { String(decoding: $0, as: UTF8.self) } == ["1.2.3.4", "a, \"b\"", "x", "", "end"])
        #expect(CityDatabaseBuilder.parseIPv4(Array("1.0.0.255".utf8)) == 0x0100_00FF)
        #expect(CityDatabaseBuilder.parseIPv4(Array("256.0.0.1".utf8)) == nil)
        #expect(CityDatabaseBuilder.parseIPv4(Array("1.2.3".utf8)) == nil)
        #expect(CityDatabaseBuilder.parseIPv4(Array("2001::".utf8)) == nil)
        #expect(CityDatabaseBuilder.parseIPv6High(Array("2a02:4e0::".utf8)) == 0x2A02_04E0_0000_0000)
        #expect(CityDatabaseBuilder.parseIPv6High(Array("1.2.3.4".utf8)) == nil)
    }

    @Test func monthlySourceURL() {
        let date = Date(timeIntervalSince1970: 1_794_000_000) // 2026-11-06 UTC
        #expect(CityDatabase.sourceURL(for: date).lastPathComponent == "dbip-city-lite-2026-11.csv.gz")
        #expect(CityDatabase.sourceURL(for: date, monthsBack: 1).lastPathComponent == "dbip-city-lite-2026-10.csv.gz")
        #expect(CityDatabase.sourceURL(for: date, monthsBack: 11).lastPathComponent == "dbip-city-lite-2025-12.csv.gz")
        #expect(CityDatabase.sourceURL(for: date).host == "download.db-ip.com")
    }

    /// Gerçek DB-IP dosyasıyla uçtan uca deneme; yalnızca `PARAVAN_CITY_SOURCE` ortam değişkeni bir .csv.gz gösteriyorsa çalışır.
    @Test func realDatabaseWhenProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["PARAVAN_CITY_SOURCE"], FileManager.default.fileExists(atPath: path) else { return }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanCity-real-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: destination) }
        let started = Date()
        let builder = try CityDatabaseBuilder.build(fromGzipCSV: URL(fileURLWithPath: path), to: destination)
        let elapsed = Date().timeIntervalSince(started)
        let size = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int) ?? 0
        print("City database: \(builder.ipv4Count) IPv4, \(builder.ipv6Count) IPv6, \(builder.placeCount) places, \(builder.skippedLines) skipped, \(size / 1_048_576) MB, \(Int(elapsed)) s")
        #expect(builder.ipv4Count > 1_000_000 && builder.ipv6Count > 100_000 && builder.placeCount > 50_000)
        let database = try CityDatabase(contentsOf: destination)
        #expect(database.place(for: "8.8.8.8")?.country == "US")
        #expect(database.place(for: "193.140.100.1")?.country == "TR")
        #expect(database.place(for: "2a00:1450:4001:80b::200e")?.country != nil)
    }
}

@Suite struct ConnectionFilterTests {
    private func record(_ direction: ConnectionDirection = .outgoing, outcome: ConnectionRecord.Outcome = .allowed, byRule: Bool = true, open: Bool = true, shadow: ConnectionRecord.Outcome? = nil, started: Date = Date()) -> ConnectionRecord {
        var record = ConnectionRecord(flow: flow(direction: direction, address: "203.0.113.\(Int.random(in: 1...200))"), outcome: outcome, ruleID: byRule ? UUID() : nil)
        record.startedAt = started
        if !open { record.endedAt = started.addingTimeInterval(1) }
        record.shadowOutcome = shadow
        return record
    }

    @Test func filtersMatchRecords() {
        let allowed = record()
        let denied = record(outcome: .denied, open: false)
        let unconfirmed = record(byRule: false)
        let incoming = record(.incoming)
        let shadow = record(shadow: .denied)
        #expect(ConnectionFilter.denied.matches(denied) && !ConnectionFilter.denied.matches(allowed))
        #expect(ConnectionFilter.unconfirmed.matches(unconfirmed) && !ConnectionFilter.unconfirmed.matches(allowed) && !ConnectionFilter.unconfirmed.matches(denied))
        #expect(ConnectionFilter.incoming.matches(incoming) && !ConnectionFilter.incoming.matches(allowed))
        #expect(ConnectionFilter.outgoing.matches(allowed) && !ConnectionFilter.outgoing.matches(incoming))
        #expect(ConnectionFilter.active.matches(allowed) && !ConnectionFilter.active.matches(denied))
        #expect(ConnectionFilter.shadowDenied.matches(shadow) && !ConnectionFilter.shadowDenied.matches(allowed))
        #expect(ConnectionFilter.incoming.exclusiveWith == .outgoing && ConnectionFilter.denied.exclusiveWith == .allowed && ConnectionFilter.active.exclusiveWith == nil)
    }

    @Test func applyCombinesFiltersSinceAndRange() {
        let now = Date()
        var old = record(started: now.addingTimeInterval(-3600))
        old.endedAt = now.addingTimeInterval(-3000)
        // Bir saat önce başlayıp hâlâ açık olan bağlantı aralıkta etkindir, sayılır.
        let longLived = record(started: now.addingTimeInterval(-3600))
        #expect(ConnectionFilter.apply([], since: nil, range: .lastTwoMinutes, to: [longLived], now: now).count == 1)
        let before = record(outcome: .denied, started: now.addingTimeInterval(-30))
        let after = record(outcome: .denied, started: now.addingTimeInterval(-5))
        let recent = record(.incoming, started: now.addingTimeInterval(-2))
        let all = [old, before, after, recent]
        #expect(ConnectionFilter.apply([], since: nil, range: .all, to: all, now: now).count == 4)
        #expect(ConnectionFilter.apply([], since: nil, range: .lastTwoMinutes, to: all, now: now).count == 3)
        #expect(ConnectionFilter.apply([.denied], since: nil, range: .all, to: all, now: now).map(\.id) == [before.id, after.id])
        #expect(ConnectionFilter.apply([.denied], since: now.addingTimeInterval(-10), range: .all, to: all, now: now).map(\.id) == [after.id])
        #expect(ConnectionFilter.apply([.denied, .incoming], since: nil, range: .all, to: all, now: now).isEmpty)
        #expect(ConnectionFilter.apply([.incoming, .active], since: nil, range: .all, to: all, now: now).map(\.id) == [recent.id])
    }
}
