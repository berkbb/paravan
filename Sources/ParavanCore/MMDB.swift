// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// MaxMind DB (`.mmdb`) okuyucusu: kullanıcının kendi indirdiği MaxMind GeoLite2 / GeoIP2 ya da DB-IP veritabanını
/// konum ve kurum bilgisi için kullanmaya yarar. Biçim açık bir belirtimdir (MaxMind DB File Format 2.0): ikili arama
/// ağacı, ardından 16 baytlık ayraç ve veri bölümü, en sonda "\xAB\xCD\xEFMaxMind.com" işaretinden sonra metaveri.
/// Dosya bellek eşlemeli okunur; her okuma sınır denetimlidir ve bozuk dosya hata verir, çökertmez.
public struct MMDBReader: Sendable {
    public indirect enum Value: Equatable, Sendable {
        case string(String)
        case double(Double)
        case bytes([UInt8])
        case unsigned(UInt64)
        case signed(Int64)
        case map([String: Value])
        case array([Value])
        case bool(Bool)

        public subscript(key: String) -> Value? {
            if case .map(let map) = self { return map[key] }
            return nil
        }

        public subscript(index: Int) -> Value? {
            if case .array(let list) = self, list.indices.contains(index) { return list[index] }
            return nil
        }

        public var string: String? { if case .string(let value) = self { value } else { nil } }

        public var double: Double? {
            switch self {
            case .double(let value): value
            case .unsigned(let value): Double(value)
            case .signed(let value): Double(value)
            default: nil
            }
        }

        public var unsigned: UInt64? {
            switch self {
            case .unsigned(let value): value
            case .signed(let value) where value >= 0: UInt64(value)
            default: nil
            }
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        case noMetadata, badMetadata, unsupportedRecordSize(Int), corrupt
    }

    public struct Metadata: Sendable {
        public var nodeCount: Int
        public var recordSize: Int
        public var ipVersion: Int
        public var databaseType: String
        public var buildDate: Date?
        public var description: String?
    }

    static let marker: [UInt8] = [0xAB, 0xCD, 0xEF] + Array("MaxMind.com".utf8)

    let data: Data
    public let metadata: Metadata
    let treeSize: Int
    let dataStart: Int
    let ipv4Start: Int

    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url, options: .alwaysMapped))
    }

    public init(data: Data) throws {
        self.data = data
        // Metaveri işareti dosyanın son 128 KB'ında, en son geçtiği yerde aranır.
        let searchStart = max(0, data.count - 128 * 1024)
        guard let markerRange = data.range(of: Data(Self.marker), options: .backwards, in: (data.startIndex + searchStart)..<data.endIndex) else {
            throw Failure.noMetadata
        }
        var decoder = Decoder(data: data, base: markerRange.upperBound - data.startIndex, limit: data.count)
        guard case .map(let map)? = try decoder.decode(at: markerRange.upperBound - data.startIndex) else { throw Failure.badMetadata }
        // Sayılar dosyadan gelir: Int'e sığmayan ya da dosyadan büyük bir ağaç bildiren üst veri reddedilir (dönüşüm ve
        // çarpma tuzağa düşmesin).
        guard let nodes = map["node_count"]?.unsigned.flatMap(Int.init(exactly:)), let record = map["record_size"]?.unsigned.flatMap(Int.init(exactly:)),
              let version = map["ip_version"]?.unsigned.flatMap(Int.init(exactly:)), nodes <= data.count else {
            throw Failure.badMetadata
        }
        guard [24, 28, 32].contains(record) else { throw Failure.unsupportedRecordSize(record) }
        let description = map["description"]?["en"]?.string
        metadata = Metadata(
            nodeCount: nodes, recordSize: record, ipVersion: version, databaseType: map["database_type"]?.string ?? "",
            buildDate: map["build_epoch"]?.unsigned.map { Date(timeIntervalSince1970: TimeInterval($0)) }, description: description
        )
        treeSize = nodes * record / 4
        dataStart = treeSize + 16
        guard dataStart <= markerRange.lowerBound - data.startIndex else { throw Failure.corrupt }
        // IPv6 ağacında IPv4 adresleri ::/96 altındadır: 96 kez sol dal izlenir.
        var node = 0
        if version == 6 {
            for _ in 0..<96 where node < nodes { node = try Self.record(in: data, node: node, bit: 0, recordSize: record) }
        }
        ipv4Start = node
    }

    /// İkili ağaçtaki bir kaydın değeri (sol: 0, sağ: 1).
    static func record(in data: Data, node: Int, bit: Int, recordSize: Int) throws -> Int {
        let base = node * recordSize / 4
        func byte(_ offset: Int) throws -> Int {
            guard base + offset < data.count else { throw Failure.corrupt }
            return Int(data[data.startIndex + base + offset])
        }
        switch recordSize {
        case 24:
            let start = bit * 3
            return try byte(start) << 16 | byte(start + 1) << 8 | byte(start + 2)
        case 28:
            if bit == 0 { return try (byte(3) & 0xF0) << 20 | byte(0) << 16 | byte(1) << 8 | byte(2) }
            return try (byte(3) & 0x0F) << 24 | byte(4) << 16 | byte(5) << 8 | byte(6)
        default:
            let start = bit * 4
            return try byte(start) << 24 | byte(start + 1) << 16 | byte(start + 2) << 8 | byte(start + 3)
        }
    }

    /// Adresin kaydı; ağaçta yoksa nil.
    public func lookup(_ address: String) throws -> Value? {
        guard let parsed = IPAddress.parse(address) else { return nil }
        let value = IPAddress.ipv4(fromMapped: parsed) ?? parsed
        if metadata.ipVersion == 4, !value.isIPv4 { return nil }
        var node = value.isIPv4 ? ipv4Start : 0
        let bits = value.bytes.count * 8
        var index = 0
        while index < bits, node < metadata.nodeCount {
            let bit = Int(value.bytes[index / 8] >> (7 - UInt8(index % 8)) & 1)
            node = try Self.record(in: data, node: node, bit: bit, recordSize: metadata.recordSize)
            index += 1
        }
        guard node > metadata.nodeCount else { return nil } // == düğüm sayısı: bulunamadı
        let offset = node - metadata.nodeCount - 16
        var decoder = Decoder(data: data, base: dataStart, limit: data.count)
        return try decoder.decode(at: dataStart + offset)
    }

    /// Dosya açılırken birkaç örnek adres çözülür: kayıtları bozuk (ya da çözme bütçesini aşacak biçimde hazırlanmış)
    /// bir veritabanı içe aktarılırken reddedilir, her arama sessizce boş dönmez.
    static let sampleAddresses = ["1.1.1.1", "8.8.8.8", "93.184.216.34", "203.0.113.1", "2001:4860:4860::8888", "2606:4700:4700::1111"]

    func validateSamples() throws {
        for address in Self.sampleAddresses { _ = try lookup(address) }
    }

    /// Veri bölümü çözücüsü. `base`: işaretçilerin göreli olduğu başlangıç.
    struct Decoder {
        let data: Data
        let base: Int
        let limit: Int
        var depth = 0
        /// Tek bir çözme işinin bütçesi: işaretçiler aynı veriyi defalarca gösterebildiğinden (iç içe diziler her düzeyde
        /// katlanır) derinlik sınırı toplam işi sınırlamaz. Gerçek kayıtlar birkaç yüz değer ve birkaç KB tutar.
        var remainingValues = Decoder.valueBudget
        var remainingBytes = Decoder.byteBudget

        static let valueBudget = 20_000
        static let byteBudget = 1 << 20

        func byte(_ offset: Int) throws -> UInt8 {
            guard offset >= 0, offset < limit else { throw Failure.corrupt }
            return data[data.startIndex + offset]
        }

        mutating func bytes(_ offset: Int, _ count: Int) throws -> [UInt8] {
            guard offset >= 0, count >= 0, count <= limit, offset <= limit - count else { throw Failure.corrupt }
            remainingBytes -= count
            guard remainingBytes >= 0 else { throw Failure.corrupt }
            return [UInt8](data[(data.startIndex + offset)..<(data.startIndex + offset + count)])
        }

        mutating func decode(at offset: Int) throws -> Value? {
            var cursor = offset
            return try decode(&cursor)
        }

        mutating func decode(_ cursor: inout Int) throws -> Value? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 64 else { throw Failure.corrupt }
            remainingValues -= 1
            guard remainingValues >= 0 else { throw Failure.corrupt }
            let control = try byte(cursor)
            cursor += 1
            var type = Int(control >> 5)
            if type == 1 { // işaretçi: hedef çözülür, imleç işaretçinin ardında kalır
                let size = Int(control >> 3) & 0x3, low = Int(control & 0x7)
                let raw = try bytes(cursor, size + 1)
                cursor += size + 1
                let pointer: Int
                switch size {
                case 0: pointer = low << 8 | Int(raw[0])
                case 1: pointer = (low << 16 | Int(raw[0]) << 8 | Int(raw[1])) + 2_048
                case 2: pointer = (low << 24 | Int(raw[0]) << 16 | Int(raw[1]) << 8 | Int(raw[2])) + 526_336
                default: pointer = Int(raw[0]) << 24 | Int(raw[1]) << 16 | Int(raw[2]) << 8 | Int(raw[3])
                }
                var target = base + pointer
                return try decode(&target)
            }
            if type == 0 {
                type = Int(try byte(cursor)) + 7
                cursor += 1
            }
            var size = Int(control & 0x1F)
            if size >= 29 {
                let extra = size - 28
                let raw = try bytes(cursor, extra)
                cursor += extra
                switch size {
                case 29: size = 29 + Int(raw[0])
                case 30: size = 285 + (Int(raw[0]) << 8 | Int(raw[1]))
                default: size = 65_821 + (Int(raw[0]) << 16 | Int(raw[1]) << 8 | Int(raw[2]))
                }
            }
            switch type {
            case 2: // UTF-8 metin
                let raw = try bytes(cursor, size)
                cursor += size
                return .string(String(decoding: raw, as: UTF8.self))
            case 3: // double
                guard size == 8 else { throw Failure.corrupt }
                let raw = try bytes(cursor, 8)
                cursor += 8
                return .double(Double(bitPattern: raw.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }))
            case 4:
                let raw = try bytes(cursor, size)
                cursor += size
                return .bytes(raw)
            case 5, 6, 9, 10: // uint16, uint32, uint64, uint128 (128 bitin alt 64 biti)
                let raw = try bytes(cursor, size)
                cursor += size
                return .unsigned(raw.suffix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
            case 8: // int32
                let raw = try bytes(cursor, size)
                cursor += size
                let value = raw.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                return .signed(Int64(Int32(bitPattern: value)))
            case 7: // eşlem
                var map: [String: Value] = [:]
                for _ in 0..<size {
                    guard case .string(let key)? = try decode(&cursor) else { throw Failure.corrupt }
                    map[key] = try decode(&cursor)
                }
                return .map(map)
            case 11: // dizi
                var list: [Value] = []
                for _ in 0..<size {
                    if let value = try decode(&cursor) { list.append(value) }
                }
                return .array(list)
            case 14: return .bool(size != 0)
            case 15: // float
                guard size == 4 else { throw Failure.corrupt }
                let raw = try bytes(cursor, 4)
                cursor += 4
                return .double(Double(Float(bitPattern: raw.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })))
            case 12, 13: return nil
            default: throw Failure.corrupt
            }
        }
    }
}

/// Kullanıcının `.mmdb` dosyası: GeoIP2/GeoLite2 ve DB-IP şemalarından ülke, şehir, konum ve kurum okunur.
public struct CustomGeoDatabase: Sendable {
    public let reader: MMDBReader
    public let fileName: String

    public init(contentsOf url: URL) throws {
        reader = try MMDBReader(contentsOf: url)
        fileName = url.lastPathComponent
        try reader.validateSamples()
    }

    public init(reader: MMDBReader, fileName: String) {
        self.reader = reader
        self.fileName = fileName
    }

    public var databaseType: String { reader.metadata.databaseType }

    public struct Result: Equatable, Sendable {
        public var country: String?
        public var city: String?
        public var region: String?
        public var latitude: Double?
        public var longitude: Double?
        public var organization: ASNDatabase.Organization?
    }

    /// Adresin bilgileri; yerel adresler ve bilinmeyenler için nil.
    public func lookup(_ address: String, language: String = "en") -> Result? {
        guard !IPAddress.isLocal(address), !IPAddress.isBroadcastOrMulticast(address), let value = try? reader.lookup(address) else { return nil }
        func name(_ node: MMDBReader.Value?) -> String? {
            node?["names"]?[language]?.string ?? node?["names"]?["en"]?.string
        }
        let country = (value["country"]?["iso_code"]?.string ?? value["registered_country"]?["iso_code"]?.string)?.uppercased()
        var organization: ASNDatabase.Organization?
        if let number = value["autonomous_system_number"]?.unsigned {
            organization = ASNDatabase.Organization(number: UInt32(truncatingIfNeeded: number), name: value["autonomous_system_organization"]?.string ?? "")
        }
        let result = Result(
            country: country, city: name(value["city"]), region: name(value["subdivisions"]?[0]),
            latitude: value["location"]?["latitude"]?.double, longitude: value["location"]?["longitude"]?.double, organization: organization
        )
        return result == Result() ? nil : result
    }
}

