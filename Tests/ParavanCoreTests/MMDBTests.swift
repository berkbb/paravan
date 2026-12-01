// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Testler için en küçük MaxMind DB yazıcısı (yalnızca kullanılan türler).
enum TinyMMDB {
    static func string(_ text: String) -> [UInt8] {
        let bytes = Array(text.utf8)
        // 29–284 bayt: boyut alanı 29 ve ardından (uzunluk − 29).
        return bytes.count < 29 ? [UInt8(2 << 5 | bytes.count)] + bytes : [UInt8(2 << 5 | 29), UInt8(bytes.count - 29)] + bytes
    }

    static func uint16(_ value: Int) -> [UInt8] { [UInt8(5 << 5 | 2), UInt8(value >> 8), UInt8(value & 0xFF)] }
    static func uint32(_ value: Int) -> [UInt8] { [UInt8(6 << 5 | 4)] + (0..<4).reversed().map { UInt8(value >> ($0 * 8) & 0xFF) } }
    static func uint64(_ value: Int) -> [UInt8] { [UInt8(0 << 5 | 8), 2] + (0..<8).reversed().map { UInt8(value >> ($0 * 8) & 0xFF) } }
    static func double(_ value: Double) -> [UInt8] { [UInt8(3 << 5 | 8)] + (0..<8).reversed().map { UInt8(value.bitPattern >> UInt64($0 * 8) & 0xFF) } }
    static func pointer(_ offset: Int) -> [UInt8] { [UInt8(1 << 5 | 0 << 3 | (offset >> 8 & 0x7)), UInt8(offset & 0xFF)] }
    static func array(_ items: [[UInt8]]) -> [UInt8] { [UInt8(0 << 5 | items.count), 4] + items.flatMap { $0 } }

    static func map(_ pairs: [(String, [UInt8])]) -> [UInt8] {
        [UInt8(7 << 5 | pairs.count)] + pairs.flatMap { string($0.0) + $0.1 }
    }

    /// 1.0.0.0/8 için tek kayıtlı IPv4 veritabanı (24 bit kayıt).
    static func database(record: [UInt8], type: String = "GeoLite2-City") -> Data {
        let path = (0..<8).map { 1 >> (7 - $0) & 1 } // 00000001
        let nodeCount = 8
        var tree: [UInt8] = []
        func encode(_ value: Int) -> [UInt8] { [UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
        for depth in 0..<8 {
            let next = depth == 7 ? nodeCount + 16 : depth + 1
            let left = path[depth] == 0 ? next : nodeCount, right = path[depth] == 1 ? next : nodeCount
            tree += encode(left) + encode(right)
        }
        let metadata = map([
            ("node_count", uint32(nodeCount)), ("record_size", uint16(24)), ("ip_version", uint16(4)), ("database_type", string(type)),
            ("build_epoch", uint64(1_800_000_000)), ("description", map([("en", string("Test"))])),
        ])
        return Data(tree + Array(repeating: 0, count: 16) + record + MMDBReader.marker + metadata)
    }
}

@Suite struct MMDBTests {
    let record = TinyMMDB.map([
        ("country", TinyMMDB.map([("iso_code", TinyMMDB.string("au"))])),
        ("city", TinyMMDB.map([("names", TinyMMDB.map([("en", TinyMMDB.string("Sydney")), ("tr", TinyMMDB.string("Sidney"))]))])),
        ("subdivisions", TinyMMDB.array([TinyMMDB.map([("names", TinyMMDB.map([("en", TinyMMDB.string("NSW"))]))])])),
        ("location", TinyMMDB.map([("latitude", TinyMMDB.double(-33.86)), ("longitude", TinyMMDB.double(151.2))])),
        ("autonomous_system_number", TinyMMDB.uint32(13_335)),
        ("autonomous_system_organization", TinyMMDB.string("Cloudflare")),
    ])

    @Test func readsMetadataAndLooksUpAddresses() throws {
        let reader = try MMDBReader(data: TinyMMDB.database(record: record))
        #expect(reader.metadata.nodeCount == 8 && reader.metadata.recordSize == 24 && reader.metadata.ipVersion == 4)
        #expect(reader.metadata.databaseType == "GeoLite2-City" && reader.metadata.description == "Test")
        #expect(try reader.lookup("1.2.3.4")?["city"]?["names"]?["en"]?.string == "Sydney")
        #expect(try reader.lookup("2.2.3.4") == nil)
        #expect(try reader.lookup("2001:db8::1") == nil)

        let database = CustomGeoDatabase(reader: reader, fileName: "t.mmdb")
        let result = try #require(database.lookup("1.200.0.1", language: "tr"))
        #expect(result.country == "AU" && result.city == "Sidney" && result.region == "NSW")
        #expect(result.latitude == -33.86 && result.longitude == 151.2)
        #expect(result.organization == ASNDatabase.Organization(number: 13_335, name: "Cloudflare"))
        #expect(database.lookup("192.168.1.1") == nil)
    }

    @Test func pointersAreFollowed() throws {
        // İkinci anahtarın değeri, veri bölümünün başındaki metne işaret eder.
        let shared = TinyMMDB.string("shared")
        let data = shared + TinyMMDB.map([("a", TinyMMDB.pointer(0)), ("b", TinyMMDB.string("x"))])
        var decoder = MMDBReader.Decoder(data: Data(data), base: 0, limit: data.count)
        let value = try decoder.decode(at: shared.count)
        #expect(value?["a"]?.string == "shared" && value?["b"]?.string == "x")
    }

    @Test func corruptFilesThrow() {
        #expect(throws: MMDBReader.Failure.noMetadata) { try MMDBReader(data: Data([1, 2, 3])) }
        let valid = [UInt8](TinyMMDB.database(record: record))
        for length in stride(from: 0, to: valid.count, by: 7) {
            _ = try? (try? MMDBReader(data: Data(valid.prefix(length))))?.lookup("1.2.3.4")
        }
        var truncatedTree = valid
        truncatedTree.removeFirst(40)
        #expect((try? MMDBReader(data: Data(truncatedTree)).lookup("1.2.3.4")) == nil)
    }

    /// Üst verideki aşırı büyük sayılar çökme yerine hata verir.
    @Test func oversizedMetadataIntegersThrow() {
        let huge: [UInt8] = [UInt8(0 << 5 | 8), 2] + Array(repeating: 0xFF, count: 8)
        func database(nodes: [UInt8], record: [UInt8], version: [UInt8]) -> Data {
            let metadata = TinyMMDB.map([("node_count", nodes), ("record_size", record), ("ip_version", version)])
            return Data(Array(repeating: 0, count: 64) + MMDBReader.marker + metadata)
        }
        let size = TinyMMDB.uint16(24), version = TinyMMDB.uint16(4)
        #expect(throws: MMDBReader.Failure.badMetadata) { try MMDBReader(data: database(nodes: huge, record: size, version: version)) }
        #expect(throws: MMDBReader.Failure.badMetadata) { try MMDBReader(data: database(nodes: TinyMMDB.uint32(1), record: huge, version: version)) }
        #expect(throws: MMDBReader.Failure.badMetadata) { try MMDBReader(data: database(nodes: TinyMMDB.uint32(1), record: size, version: huge)) }
        // Int'e sığan ama çarpımı taşıran düğüm sayısı.
        #expect(throws: MMDBReader.Failure.badMetadata) { try MMDBReader(data: database(nodes: TinyMMDB.uint64(Int.max / 2), record: size, version: version)) }
        #expect(throws: Never.self) { try MMDBReader(data: database(nodes: TinyMMDB.uint32(1), record: size, version: version)) }
    }

    /// İsteğe bağlı: `PARAVAN_MMDB_SAMPLE` gerçek bir dosyayı gösteriyorsa okunur (depoya dosya konmaz).
    @Test func realDatabaseIfProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["PARAVAN_MMDB_SAMPLE"] else { return }
        let database = try CustomGeoDatabase(contentsOf: URL(fileURLWithPath: path))
        let result = database.lookup("8.8.8.8")
        print("MMDB \(database.databaseType): \(String(describing: result))")
        #expect(result != nil)
    }
}
