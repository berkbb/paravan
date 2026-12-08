// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// IP adresi → kurum (otonom sistem numarası ve adı) veritabanı (isteğe bağlı). Kaynak DB-IP'nin ücretsiz "IP to ASN
/// Lite" CSV'sidir (CC BY 4.0; atıf zorunlu); şehir veritabanı gibi bu Mac'te ikili biçime çevrilir ve bellek eşlemeli
/// okunur.
///
/// İkili biçim (küçük uçlu): başlık (32 bayt: "PVAS", sürüm, IPv4 sayısı, IPv6 sayısı, kurum sayısı, oluşturulma Int64,
/// ayrılmış); IPv4 kayıtları (başlangıç, bitiş, kurum: 12 bayt); IPv6 kayıtları (üst 64 bit başlangıç ve bitiş, kurum:
/// 20 bayt); kurumlar (ASN UInt32, ad uzunluğu UInt16, UTF-8 ad).
public struct ASNDatabase: Sendable {
    public struct Organization: Sendable, Hashable {
        public let number: UInt32
        public let name: String

        public init(number: UInt32, name: String) {
            self.number = number
            self.name = name
        }

        /// "AS13335 Cloudflare, Inc."
        public var label: String { "AS\(number) " + name }
    }

    public static let magic: [UInt8] = Array("PVAS".utf8)
    public static let version: UInt32 = 1
    static let headerSize = 32
    static let ipv4EntrySize = 12
    static let ipv6EntrySize = 20
    public static let approximateDownloadMegabytes = 7

    /// Aylık yayımlanan dosya: `dbip-asn-lite-YYYY-MM.csv.gz`.
    public static func sourceURL(for date: Date, monthsBack: Int = 0) -> URL {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let shifted = calendar.date(byAdding: .month, value: -monthsBack, to: date) ?? date
        let components = calendar.dateComponents([.year, .month], from: shifted)
        let name = String(format: "dbip-asn-lite-%04d-%02d.csv.gz", components.year ?? 2026, components.month ?? 1)
        return URL(string: "https://download.db-ip.com/free/" + name)!
    }

    let data: Data
    public let organizations: [Organization]
    public let ipv4Count: Int
    public let ipv6Count: Int
    public let builtAt: Date?

    public init(contentsOf url: URL) throws {
        try self.init(data: try Data(contentsOf: url, options: .alwaysMapped))
    }

    public init(data: Data) throws {
        guard data.count >= Self.headerSize else { throw CityDatabase.LoadError.truncated }
        guard Array(data.prefix(4)) == Self.magic else { throw CityDatabase.LoadError.badMagic }
        let version: UInt32 = data.load(at: 4)
        guard version == Self.version else { throw CityDatabase.LoadError.unsupportedVersion }
        let v4: UInt32 = data.load(at: 8), v6: UInt32 = data.load(at: 12), count: UInt32 = data.load(at: 16)
        let built: Int64 = data.load(at: 20)
        ipv4Count = Int(v4)
        ipv6Count = Int(v6)
        builtAt = built > 0 ? Date(timeIntervalSince1970: TimeInterval(built)) : nil
        var offset = Self.headerSize + ipv4Count * Self.ipv4EntrySize + ipv6Count * Self.ipv6EntrySize
        guard data.count >= offset else { throw CityDatabase.LoadError.truncated }
        var organizations: [Organization] = []
        // Sayı dosyadan gelir: ayırma, kalan baytların alabileceği kayıt sayısıyla sınırlıdır (bir kayıt en az 6 bayt).
        organizations.reserveCapacity(min(Int(count), (data.count - offset) / 6))
        for _ in 0..<Int(count) {
            guard data.count >= offset + 6 else { throw CityDatabase.LoadError.truncated }
            let number: UInt32 = data.load(at: offset)
            let length = Int(data.load(at: offset + 4) as UInt16)
            offset += 6
            guard data.count >= offset + length else { throw CityDatabase.LoadError.truncated }
            organizations.append(Organization(number: number, name: String(decoding: data[(data.startIndex + offset)..<(data.startIndex + offset + length)], as: UTF8.self)))
            offset += length
        }
        self.organizations = organizations
        self.data = data
    }

    public var isEmpty: Bool { ipv4Count == 0 && ipv6Count == 0 }

    public func organization(for address: String) -> Organization? {
        guard let value = IPAddress.parse(address), !IPAddress.isLocal(address), !IPAddress.isBroadcastOrMulticast(address) else { return nil }
        let v4 = IPAddress.ipv4(fromMapped: value) ?? value
        if v4.isIPv4 {
            let number = v4.bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            return lookup(number, count: ipv4Count, base: Self.headerSize, size: Self.ipv4EntrySize)
        }
        let number = value.bytes.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return lookup(number, count: ipv6Count, base: Self.headerSize + ipv4Count * Self.ipv4EntrySize, size: Self.ipv6EntrySize)
    }

    private func lookup<T: FixedWidthInteger>(_ number: T, count: Int, base: Int, size: Int) -> Organization? {
        guard count > 0 else { return nil }
        var low = 0, high = count - 1, candidate = -1
        while low <= high {
            let mid = (low + high) / 2
            let start: T = data.load(at: base + mid * size)
            if start <= number {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard candidate >= 0 else { return nil }
        let entry = base + candidate * size
        let end: T = data.load(at: entry + MemoryLayout<T>.size)
        guard number <= end else { return nil }
        let index: UInt32 = data.load(at: entry + 2 * MemoryLayout<T>.size)
        return Int(index) < organizations.count ? organizations[Int(index)] : nil
    }
}

/// DB-IP ASN Lite CSV'sinden (`başlangıç,bitiş,asn,kurum`) ikili veritabanı.
public struct ASNDatabaseBuilder: Sendable {
    struct Entry4 { var start: UInt32; var end: UInt32; var org: UInt32 }
    struct Entry6 { var start: UInt64; var end: UInt64; var org: UInt32 }

    var ipv4: [Entry4] = []
    var ipv6: [Entry6] = []
    var organizations: [ASNDatabase.Organization] = []
    var index: [UInt32: UInt32] = [:]
    public private(set) var skippedLines = 0
    /// Aralık ve kurum sayısı sınırları (gerçek dosya: birkaç yüz bin aralık, ~80 bin kurum); aşan satırlar atlanır.
    static let entryLimit = 16_000_000
    static let organizationLimit = 1_000_000

    public init() {}

    public var ipv4Count: Int { ipv4.count }
    public var ipv6Count: Int { ipv6.count }
    public var organizationCount: Int { organizations.count }

    public mutating func add(csv text: String) {
        for line in text.split(whereSeparator: \.isNewline) {
            var bytes = Array(line.utf8)
            bytes.withUnsafeMutableBufferPointer { add(line: UnsafeBufferPointer($0)) }
        }
    }

    public mutating func add(line: UnsafeBufferPointer<UInt8>) {
        var line = line
        if let last = line.last, last == 0x0D { line = UnsafeBufferPointer(rebasing: line[..<(line.count - 1)]) }
        guard !line.isEmpty else { return }
        let fields = CityDatabaseBuilder.splitCSV(line)
        guard fields.count >= 4, let number = UInt32(String(decoding: fields[2], as: UTF8.self)), number > 0 else {
            skippedLines += 1
            return
        }
        let org: UInt32
        if let existing = index[number] {
            org = existing
        } else {
            guard organizations.count < Self.organizationLimit else {
                skippedLines += 1
                return
            }
            org = UInt32(organizations.count)
            let name = String(decoding: fields[3], as: UTF8.self)
            organizations.append(ASNDatabase.Organization(number: number, name: String(name.prefix(200))))
            index[number] = org
        }
        if let start = CityDatabaseBuilder.parseIPv4(fields[0]), let end = CityDatabaseBuilder.parseIPv4(fields[1]), start <= end {
            if let last = ipv4.last, last.org == org, last.end &+ 1 == start, last.end < UInt32.max {
                ipv4[ipv4.count - 1].end = end
            } else if ipv4.count >= Self.entryLimit {
                skippedLines += 1
            } else {
                ipv4.append(Entry4(start: start, end: end, org: org))
            }
        } else if let start = CityDatabaseBuilder.parseIPv6High(fields[0]), let end = CityDatabaseBuilder.parseIPv6High(fields[1]), start <= end {
            if let last = ipv6.last, last.org == org, last.end &+ 1 == start, last.end < UInt64.max {
                ipv6[ipv6.count - 1].end = end
            } else if ipv6.count >= Self.entryLimit {
                skippedLines += 1
            } else {
                ipv6.append(Entry6(start: start, end: end, org: org))
            }
        } else {
            skippedLines += 1
        }
    }

    public func encoded(builtAt: Date = Date()) -> Data {
        let sorted4 = ipv4.sorted { $0.start < $1.start }, sorted6 = ipv6.sorted { $0.start < $1.start }
        var data = Data()
        data.append(contentsOf: ASNDatabase.magic)
        data.appendLittleEndian(ASNDatabase.version)
        data.appendLittleEndian(UInt32(sorted4.count))
        data.appendLittleEndian(UInt32(sorted6.count))
        data.appendLittleEndian(UInt32(organizations.count))
        data.appendLittleEndian(Int64(builtAt.timeIntervalSince1970))
        data.appendLittleEndian(UInt32(0))
        for entry in sorted4 {
            data.appendLittleEndian(entry.start)
            data.appendLittleEndian(entry.end)
            data.appendLittleEndian(entry.org)
        }
        for entry in sorted6 {
            data.appendLittleEndian(entry.start)
            data.appendLittleEndian(entry.end)
            data.appendLittleEndian(entry.org)
        }
        for organization in organizations {
            let name = Array(organization.name.utf8.prefix(Int(UInt16.max)))
            data.appendLittleEndian(organization.number)
            data.appendLittleEndian(UInt16(name.count))
            data.append(contentsOf: name)
        }
        return data
    }

    public static func build(fromGzipCSV source: URL, to destination: URL, builtAt: Date = Date()) throws -> ASNDatabaseBuilder {
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        let reader = try GzipStreamReader()
        var builder = ASNDatabaseBuilder()
        var splitter = LineSplitter()
        while true {
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            let done = try reader.feed(chunk) { output in splitter.consume(output) { builder.add(line: $0) } }
            if done { break }
        }
        if !reader.isFinished { try reader.finish { output in splitter.consume(output) { builder.add(line: $0) } } }
        splitter.finish { builder.add(line: $0) }
        guard builder.ipv4Count > 0 else { throw GzipStreamReader.ReaderError.corrupt }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try builder.encoded(builtAt: builtAt).write(to: destination, options: .atomic)
        return builder
    }
}
