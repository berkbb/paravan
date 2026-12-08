// SPDX-License-Identifier: GPL-3.0-only
import Compression
import Foundation

/// IP adresi → şehir/koordinat veritabanı (isteğe bağlı). Kaynak, DB-IP'nin ücretsiz "IP to City Lite" CSV'sidir
/// (CC BY 4.0; atıf zorunlu). Uygulama dosyayı indirir, `CityDatabaseBuilder` ile Paravan'ın ikili biçimine çevirir ve
/// bu dosya bellek eşlemeli (mmap) okunur; arama ikili aramadır, ağ erişimi yoktur.
///
/// İkili biçim (küçük uçlu):
/// - başlık (32 bayt): "PVCT", sürüm, IPv4 kayıt sayısı, IPv6 kayıt sayısı, yer sayısı, oluşturulma (Unix sn, Int64), ayrılmış
/// - IPv4 kayıtları: başlangıç UInt32, bitiş UInt32, yer UInt32 (12 bayt; başlangıca göre sıralı)
/// - IPv6 kayıtları: başlangıcın üst 64 biti, bitişin üst 64 biti, yer UInt32 (20 bayt; sıralı)
/// - yerler: enlem Float32, boylam Float32, ülke (2 bayt), bölge (uzunluk UInt8 + UTF-8), şehir (uzunluk UInt8 + UTF-8)
public struct CityDatabase: Sendable {
    public struct Place: Sendable, Hashable {
        public let country: String
        public let region: String
        public let city: String
        public let latitude: Double
        public let longitude: Double

        public init(country: String, region: String, city: String, latitude: Double, longitude: Double) {
            self.country = country
            self.region = region
            self.city = city
            self.latitude = latitude
            self.longitude = longitude
        }

        /// Harita düğümü anahtarı: aynı şehir/koordinat tek düğümde toplanır.
        public var key: String { "\(country)|\(city)|\(latitude)|\(longitude)" }
    }

    public static let magic: [UInt8] = Array("PVCT".utf8)
    public static let version: UInt32 = 1
    static let headerSize = 32
    static let ipv4EntrySize = 12
    static let ipv6EntrySize = 20

    /// Atıf (CC BY 4.0 gereği arayüzde gösterilir).
    public static let attributionText = "IP Geolocation by DB-IP"
    public static let attributionURL = URL(string: "https://db-ip.com")!
    public static let licenseURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    /// Sıkıştırılmış indirme yaklaşık boyutu (MB; arayüzdeki uyarı için).
    public static let approximateDownloadMegabytes = 85

    /// Aylık yayımlanan dosya: `dbip-city-lite-YYYY-MM.csv.gz`.
    public static func sourceURL(for date: Date, monthsBack: Int = 0) -> URL {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let shifted = calendar.date(byAdding: .month, value: -monthsBack, to: date) ?? date
        let components = calendar.dateComponents([.year, .month], from: shifted)
        let name = String(format: "dbip-city-lite-%04d-%02d.csv.gz", components.year ?? 2026, components.month ?? 1)
        return URL(string: "https://download.db-ip.com/free/" + name)!
    }

    let data: Data
    /// Her yerin dosya içindeki konumu; yerin kendisi yalnızca bir adres ona düştüğünde çözülür (açılışta 558 bin
    /// yerin adını Swift dizgisine çevirmek saniyeler ve onlarca MB tutuyordu; konum tablosu 2 MB'tır).
    let placeOffsets: [UInt32]
    public var placeCount: Int { placeOffsets.count }
    public let ipv4Count: Int
    public let ipv6Count: Int
    public let builtAt: Date?

    public var isEmpty: Bool { ipv4Count == 0 && ipv6Count == 0 }

    public enum LoadError: Error, Equatable, Sendable {
        case badMagic, unsupportedVersion, truncated
    }

    /// Dosyayı bellek eşlemeli açar ve yer tablosunu okur.
    public init(contentsOf url: URL) throws {
        try self.init(data: try Data(contentsOf: url, options: .alwaysMapped))
    }

    public init(data: Data) throws {
        guard data.count >= Self.headerSize else { throw LoadError.truncated }
        guard Array(data.prefix(4)) == Self.magic else { throw LoadError.badMagic }
        let version: UInt32 = data.load(at: 4)
        guard version == Self.version else { throw LoadError.unsupportedVersion }
        let v4: UInt32 = data.load(at: 8)
        let v6: UInt32 = data.load(at: 12)
        let placeCount: UInt32 = data.load(at: 16)
        let built: Int64 = data.load(at: 20)
        ipv4Count = Int(v4)
        ipv6Count = Int(v6)
        builtAt = built > 0 ? Date(timeIntervalSince1970: TimeInterval(built)) : nil
        let tableEnd = Self.headerSize + ipv4Count * Self.ipv4EntrySize + ipv6Count * Self.ipv6EntrySize
        guard data.count >= tableEnd else { throw LoadError.truncated }
        // Yer kayıtları değişken uzunluktadır (enlem, boylam, ülke, uzunluk + bölge, uzunluk + şehir); yalnızca
        // başlangıç konumları çıkarılır. Tek geçiş, dizgi çözülmez.
        var offsets: [UInt32] = []
        // Sayı dosyadan gelir: ayırma, kalan baytların alabileceği kayıt sayısıyla sınırlıdır (bir kayıt en az 12 bayt).
        offsets.reserveCapacity(min(Int(placeCount), (data.count - tableEnd) / 12))
        let scanned = data.withUnsafeBytes { raw -> Int? in
            var offset = tableEnd
            for _ in 0..<Int(placeCount) {
                guard raw.count >= offset + 11, let position = UInt32(exactly: offset) else { return nil }
                offsets.append(position)
                let regionLength = Int(raw[offset + 10])
                offset += 11 + regionLength
                guard raw.count >= offset + 1 else { return nil }
                let cityLength = Int(raw[offset])
                offset += 1 + cityLength
                guard raw.count >= offset else { return nil }
            }
            return offset
        }
        guard scanned != nil else { throw LoadError.truncated }
        placeOffsets = offsets
        self.data = data
    }

    /// Yer kaydını çözer; dizin tablonun dışındaysa nil.
    public func place(at index: Int) -> Place? {
        guard index >= 0, index < placeOffsets.count else { return nil }
        let offset = Int(placeOffsets[index])
        let latitude: Float = data.load(at: offset)
        let longitude: Float = data.load(at: offset + 4)
        let start = data.startIndex + offset
        let country = String(decoding: data[(start + 8)..<(start + 10)], as: UTF8.self)
        let regionLength = Int(data[start + 10])
        let region = String(decoding: data[(start + 11)..<(start + 11 + regionLength)], as: UTF8.self)
        let cityStart = start + 11 + regionLength
        let cityLength = Int(data[cityStart])
        let city = String(decoding: data[(cityStart + 1)..<(cityStart + 1 + cityLength)], as: UTF8.self)
        return Place(country: country, region: region, city: city, latitude: Double(latitude), longitude: Double(longitude))
    }

    /// Adı verilen metinle başlayan şehirler (ASCII büyük/küçük harf duyarsız; "Konumum" seçimi için). Baytlar
    /// üzerinde tarama yapılır, yalnızca eşleşen yerler çözülür; aynı ülke-şehir bir kez listelenir.
    public func places(named query: String, limit: Int = 8) -> [Place] {
        let needle = Array(query.trimmingCharacters(in: .whitespaces).lowercased().utf8)
        guard !needle.isEmpty else { return [] }
        var matches: [Place] = []
        var seen: Set<String> = []
        data.withUnsafeBytes { raw in
            for (index, start) in placeOffsets.enumerated() {
                let offset = Int(start)
                let regionLength = Int(raw[offset + 10])
                let cityStart = offset + 11 + regionLength
                let cityLength = Int(raw[cityStart])
                guard cityLength >= needle.count else { continue }
                var matched = true
                for i in 0..<needle.count {
                    var byte = raw[cityStart + 1 + i]
                    if byte >= 65, byte <= 90 { byte += 32 }
                    if byte != needle[i] { matched = false; break }
                }
                guard matched, let place = place(at: index) else { continue }
                let key = place.country + "|" + place.city
                guard seen.insert(key).inserted else { continue }
                matches.append(place)
                if matches.count >= limit { return }
            }
        }
        return matches
    }

    // MARK: - Arama

    /// Adresin yeri; yerel, çoğa gönderim ve bilinmeyen adresler nil.
    public func place(for address: String) -> Place? {
        guard let value = IPAddress.parse(address) else { return nil }
        if IPAddress.isLocal(address) || IPAddress.isBroadcastOrMulticast(address) { return nil }
        if let mapped = IPAddress.ipv4(fromMapped: value) { return lookup4(mapped) }
        return value.isIPv4 ? lookup4(value) : lookup6(value)
    }

    private func lookup4(_ value: IPAddress.Value) -> Place? {
        guard ipv4Count > 0 else { return nil }
        let number = value.bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        var low = 0, high = ipv4Count - 1, candidate = -1
        while low <= high {
            let mid = (low + high) / 2
            let start: UInt32 = data.load(at: Self.headerSize + mid * Self.ipv4EntrySize)
            if start <= number {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard candidate >= 0 else { return nil }
        let base = Self.headerSize + candidate * Self.ipv4EntrySize
        let end: UInt32 = data.load(at: base + 4)
        guard number <= end else { return nil }
        let place: UInt32 = data.load(at: base + 8)
        return self.place(at: Int(place))
    }

    private func lookup6(_ value: IPAddress.Value) -> Place? {
        guard ipv6Count > 0 else { return nil }
        let number = value.bytes.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let tableStart = Self.headerSize + ipv4Count * Self.ipv4EntrySize
        var low = 0, high = ipv6Count - 1, candidate = -1
        while low <= high {
            let mid = (low + high) / 2
            let start: UInt64 = data.load(at: tableStart + mid * Self.ipv6EntrySize)
            if start <= number {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard candidate >= 0 else { return nil }
        let base = tableStart + candidate * Self.ipv6EntrySize
        let end: UInt64 = data.load(at: base + 8)
        guard number <= end else { return nil }
        let place: UInt32 = data.load(at: base + 16)
        return self.place(at: Int(place))
    }
}

extension Data {
    /// Hizasız küçük uçlu okuma (eşlenmiş dosyadan).
    func load<T: FixedWidthInteger>(at offset: Int) -> T {
        withUnsafeBytes { buffer in T(littleEndian: buffer.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }

    func load(at offset: Int) -> Float {
        let bits: UInt32 = load(at: offset)
        return Float(bitPattern: bits)
    }

    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}

/// DB-IP City Lite CSV satırlarını (`başlangıç,bitiş,kıta,ülke,bölge,şehir,enlem,boylam`) ikili veritabanına çevirir.
/// Satırlar bayt düzeyinde ayrıştırılır (6 milyonun üzerinde satır vardır); ardışık ve aynı yere giden aralıklar birleştirilir.
public struct CityDatabaseBuilder: Sendable {
    struct Entry4 { var start: UInt32; var end: UInt32; var place: UInt32 }
    struct Entry6 { var start: UInt64; var end: UInt64; var place: UInt32 }

    var ipv4: [Entry4] = []
    var ipv6: [Entry6] = []
    var places: [CityDatabase.Place] = []
    var placeIndex: [String: UInt32] = [:]
    public private(set) var skippedLines = 0
    /// Aralık ve yer sayısı sınırları (gerçek dosya: aile başına ~3,5 milyon aralık, ~300 bin yer). Sınırı aşan satırlar
    /// atlanır; bozuk ya da kötü niyetli bir kaynak belleği tüketemez.
    static let entryLimit = 16_000_000
    static let placeLimit = 2_000_000

    public init() {
        ipv4.reserveCapacity(3_500_000)
        ipv6.reserveCapacity(3_500_000)
        placeIndex.reserveCapacity(300_000)
    }

    public var ipv4Count: Int { ipv4.count }
    public var ipv6Count: Int { ipv6.count }
    public var placeCount: Int { places.count }

    /// Metin (testler ve küçük dosyalar için); satır satır ekler.
    public mutating func add(csv text: String) {
        var bytes = Array(text.utf8)
        bytes.withUnsafeMutableBufferPointer { buffer in
            var lineStart = 0
            for index in 0..<buffer.count where buffer[index] == 0x0A {
                add(line: UnsafeBufferPointer(rebasing: buffer[lineStart..<index]))
                lineStart = index + 1
            }
            if lineStart < buffer.count { add(line: UnsafeBufferPointer(rebasing: buffer[lineStart..<buffer.count])) }
        }
    }

    /// Tek satır (satır sonu olmadan). Geçersiz satırlar sayılır ve atlanır.
    public mutating func add(line: UnsafeBufferPointer<UInt8>) {
        var line = line
        if let last = line.last, last == 0x0D { line = UnsafeBufferPointer(rebasing: line[..<(line.count - 1)]) }
        guard !line.isEmpty else { return }
        let fields = Self.splitCSV(line)
        guard fields.count >= 8 else {
            skippedLines += 1
            return
        }
        let country = String(decoding: fields[3], as: UTF8.self).uppercased()
        guard country.count == 2, country != "ZZ" else {
            skippedLines += 1
            return
        }
        guard let latitude = Double(String(decoding: fields[6], as: UTF8.self)), let longitude = Double(String(decoding: fields[7], as: UTF8.self)),
              latitude.isFinite, longitude.isFinite, abs(latitude) <= 90, abs(longitude) <= 180 else {
            skippedLines += 1
            return
        }
        // Adlar dosyada en çok 255 bayt tutar; burada da kısaltılır ki yer tablosunun anahtarları sınırlı kalsın.
        let region = String(decoding: fields[4].prefix(255), as: UTF8.self)
        let city = String(decoding: fields[5].prefix(255), as: UTF8.self)
        let place = CityDatabase.Place(country: country, region: region, city: city, latitude: latitude, longitude: longitude)
        let placeID: UInt32
        if let existing = placeIndex[place.key] {
            placeID = existing
        } else {
            guard places.count < Self.placeLimit else {
                skippedLines += 1
                return
            }
            placeID = UInt32(places.count)
            places.append(place)
            placeIndex[place.key] = placeID
        }
        if let start = Self.parseIPv4(fields[0]), let end = Self.parseIPv4(fields[1]) {
            guard start <= end else {
                skippedLines += 1
                return
            }
            if let last = ipv4.last, last.place == placeID, last.end &+ 1 == start, last.end < UInt32.max {
                ipv4[ipv4.count - 1].end = end
            } else if ipv4.count >= Self.entryLimit {
                skippedLines += 1
            } else {
                ipv4.append(Entry4(start: start, end: end, place: placeID))
            }
        } else if let start = Self.parseIPv6High(fields[0]), let end = Self.parseIPv6High(fields[1]) {
            guard start <= end else {
                skippedLines += 1
                return
            }
            if let last = ipv6.last, last.place == placeID, last.end &+ 1 == start, last.end < UInt64.max {
                ipv6[ipv6.count - 1].end = end
            } else if ipv6.count >= Self.entryLimit {
                skippedLines += 1
            } else {
                ipv6.append(Entry6(start: start, end: end, place: placeID))
            }
        } else {
            skippedLines += 1
        }
    }

    /// Virgülle ayrılmış alanlar; tırnaklı alanlar (`"a, b"`, içte `""`) desteklenir.
    static func splitCSV(_ line: UnsafeBufferPointer<UInt8>) -> [[UInt8]] {
        var fields: [[UInt8]] = []
        var current: [UInt8] = []
        var index = 0
        var quoted = false
        while index < line.count {
            let byte = line[index]
            if quoted {
                if byte == 0x22 {
                    if index + 1 < line.count, line[index + 1] == 0x22 {
                        current.append(0x22)
                        index += 1
                    } else {
                        quoted = false
                    }
                } else {
                    current.append(byte)
                }
            } else if byte == 0x22 {
                quoted = true
            } else if byte == 0x2C {
                fields.append(current)
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(byte)
            }
            index += 1
        }
        fields.append(current)
        return fields
    }

    /// Noktalı IPv4 metni (bayt dizisi) → sayı.
    static func parseIPv4(_ bytes: [UInt8]) -> UInt32? {
        var result: UInt32 = 0
        var octet: UInt32 = 0
        var digits = 0
        var octets = 0
        for byte in bytes {
            if byte >= 0x30, byte <= 0x39 {
                octet = octet * 10 + UInt32(byte - 0x30)
                digits += 1
                guard octet <= 255, digits <= 3 else { return nil }
            } else if byte == 0x2E {
                guard digits > 0 else { return nil }
                result = result << 8 | octet
                octet = 0
                digits = 0
                octets += 1
                guard octets < 4 else { return nil }
            } else {
                return nil
            }
        }
        guard digits > 0, octets == 3 else { return nil }
        return result << 8 | octet
    }

    /// IPv6 metni → üst 64 bit.
    static func parseIPv6High(_ bytes: [UInt8]) -> UInt64? {
        guard bytes.contains(0x3A), let value = IPAddress.parse(String(decoding: bytes, as: UTF8.self)), value.isIPv6 else { return nil }
        return value.bytes.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }

    /// İkili dosya içeriği.
    public func encoded(builtAt: Date = Date()) -> Data {
        let sorted4 = ipv4.sorted { $0.start < $1.start }
        let sorted6 = ipv6.sorted { $0.start < $1.start }
        var data = Data(capacity: CityDatabase.headerSize + sorted4.count * CityDatabase.ipv4EntrySize + sorted6.count * CityDatabase.ipv6EntrySize + places.count * 40)
        data.append(contentsOf: CityDatabase.magic)
        data.appendLittleEndian(CityDatabase.version)
        data.appendLittleEndian(UInt32(sorted4.count))
        data.appendLittleEndian(UInt32(sorted6.count))
        data.appendLittleEndian(UInt32(places.count))
        data.appendLittleEndian(Int64(builtAt.timeIntervalSince1970))
        data.appendLittleEndian(UInt32(0))
        for entry in sorted4 {
            data.appendLittleEndian(entry.start)
            data.appendLittleEndian(entry.end)
            data.appendLittleEndian(entry.place)
        }
        for entry in sorted6 {
            data.appendLittleEndian(entry.start)
            data.appendLittleEndian(entry.end)
            data.appendLittleEndian(entry.place)
        }
        for place in places {
            data.appendLittleEndian(Float(place.latitude).bitPattern)
            data.appendLittleEndian(Float(place.longitude).bitPattern)
            var country = Array(place.country.utf8.prefix(2))
            while country.count < 2 { country.append(0x20) }
            data.append(contentsOf: country)
            let region = Array(place.region.utf8.prefix(255))
            data.append(UInt8(region.count))
            data.append(contentsOf: region)
            let city = Array(place.city.utf8.prefix(255))
            data.append(UInt8(city.count))
            data.append(contentsOf: city)
        }
        return data
    }

    /// Dosyaya atomik yazar.
    public func write(to url: URL, builtAt: Date = Date()) throws {
        try encoded(builtAt: builtAt).write(to: url, options: .atomic)
    }
}

/// gzip akışını parça parça açar (Compression çerçevesi, ham DEFLATE); büyük CSV belleğe tek parça alınmaz.
public final class GzipStreamReader {
    public enum ReaderError: Error, Equatable, Sendable {
        case notGzip, corrupt
        /// Açılan veri `outputLimit` sınırını aştı (sıkıştırma bombası).
        case tooLarge
    }

    /// Açılan toplam bayt sınırı. Küçük bir gzip dosyası gigabaytlarca veriye açılabilir; gerçek dosyalar 1–2 GB'ı geçmez.
    public var outputLimit = 8 << 30
    private var producedTotal = 0

    private let stream: UnsafeMutablePointer<compression_stream>
    private let outputCapacity = 1 << 20
    private let output: UnsafeMutablePointer<UInt8>
    private var headerParsed = false
    private var pending: [UInt8] = []
    private var finished = false

    public init() throws {
        output = UnsafeMutablePointer<UInt8>.allocate(capacity: outputCapacity)
        stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            output.deallocate()
            stream.deallocate()
            throw ReaderError.corrupt
        }
    }

    deinit {
        compression_stream_destroy(stream)
        stream.deallocate()
        output.deallocate()
    }

    public var isFinished: Bool { finished }

    /// Sıkıştırılmış parçayı verir; açılan her parça için `handler` çağrılır. Akış bitince `true` döner.
    @discardableResult
    public func feed(_ chunk: Data, handler: (UnsafeBufferPointer<UInt8>) throws -> Void) throws -> Bool {
        guard !finished else { return true }
        var bytes = pending + Array(chunk)
        pending.removeAll()
        if !headerParsed {
            guard let headerLength = Self.gzipHeaderLength(bytes) else {
                // Başlık henüz tam gelmediyse bekletilir; 64 KB'yi aşan başlık yoktur.
                guard bytes.count < 65_536 else { throw ReaderError.notGzip }
                pending = bytes
                return false
            }
            bytes.removeFirst(headerLength)
            headerParsed = true
        }
        guard !bytes.isEmpty else { return false }
        return try bytes.withUnsafeBufferPointer { buffer -> Bool in
            stream.pointee.src_ptr = buffer.baseAddress!
            stream.pointee.src_size = buffer.count
            return try drain(flags: 0, handler: handler)
        }
    }

    /// Girdi bittiğinde çağrılır: çözücünün içinde kalan çıktı boşaltılır.
    public func finish(handler: (UnsafeBufferPointer<UInt8>) throws -> Void) throws {
        guard !finished, headerParsed else { return }
        stream.pointee.src_size = 0
        _ = try drain(flags: Int32(COMPRESSION_STREAM_FINALIZE.rawValue), handler: handler)
    }

    /// Çözücü her çağrıda sınırlı çıktı verir ve girdiyi içeride tamponlar; çıktı gelmeyene dek döngü sürer.
    private func drain(flags: Int32, handler: (UnsafeBufferPointer<UInt8>) throws -> Void) throws -> Bool {
        var produced = 0
        repeat {
            stream.pointee.dst_ptr = output
            stream.pointee.dst_size = outputCapacity
            let status = compression_stream_process(stream, flags)
            produced = outputCapacity - stream.pointee.dst_size
            producedTotal += produced
            guard producedTotal <= outputLimit else { throw ReaderError.tooLarge }
            if produced > 0 { try handler(UnsafeBufferPointer(start: output, count: produced)) }
            switch status {
            case COMPRESSION_STATUS_END:
                finished = true
                return true
            case COMPRESSION_STATUS_ERROR:
                throw ReaderError.corrupt
            default:
                break
            }
        } while produced > 0 || stream.pointee.src_size > 0
        return false
    }

    /// gzip üyesinin başlık uzunluğu (RFC 1952); başlık eksikse nil, gzip değilse hata.
    static func gzipHeaderLength(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 10 else { return nil }
        guard bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var offset = 10
        if flags & 0x04 != 0 {
            guard bytes.count >= offset + 2 else { return nil }
            let extra = Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
            offset += 2 + extra
        }
        if flags & 0x08 != 0 {
            guard let end = bytes[min(offset, bytes.count)...].firstIndex(of: 0) else { return nil }
            offset = end + 1
        }
        if flags & 0x10 != 0 {
            guard let end = bytes[min(offset, bytes.count)...].firstIndex(of: 0) else { return nil }
            offset = end + 1
        }
        if flags & 0x02 != 0 { offset += 2 }
        return bytes.count >= offset ? offset : nil
    }

    /// Veriyi gzip olarak paketler (testler için; CRC yazılmaz, okuyucu doğrulamaz).
    public static func gzip(_ data: Data) throws -> Data {
        let deflated = try (data as NSData).compressed(using: .zlib) as Data
        var result = Data([0x1F, 0x8B, 0x08, 0x00, 0, 0, 0, 0, 0x00, 0x03])
        result.append(deflated)
        result.append(Data(count: 8))
        return result
    }
}

/// Satır tabanlı tüketici: açılan parçalardan tam satırları çıkarır; yarım satır bir sonraki parçaya devreder.
public struct LineSplitter: Sendable {
    private var remainder: [UInt8] = []
    /// En uzun satır. Daha uzunu (satır sonu hiç gelmeyen bir akış bekleyen satırı sınırsız büyütürdü) atlanır:
    /// sonraki satır sonuna dek gelen baytlar tutulmaz.
    public static let maxLineLength = 1 << 16
    private var skipping = false
    public private(set) var oversizedLines = 0

    public init() {}

    public mutating func consume(_ chunk: UnsafeBufferPointer<UInt8>, line: (UnsafeBufferPointer<UInt8>) -> Void) {
        var start = 0
        var index = 0
        if skipping || !remainder.isEmpty {
            // Önceki yarım satırı tamamla (ya da atlanan aşırı uzun satırın sonunu bul).
            while index < chunk.count, chunk[index] != 0x0A { index += 1 }
            if !skipping {
                if remainder.count + index > Self.maxLineLength {
                    skipping = true
                    oversizedLines += 1
                    remainder.removeAll()
                } else {
                    remainder.append(contentsOf: UnsafeBufferPointer(rebasing: chunk[0..<index]))
                }
            }
            if index == chunk.count { return }
            if skipping {
                skipping = false
            } else {
                remainder.withUnsafeBufferPointer { line($0) }
            }
            remainder.removeAll(keepingCapacity: true)
            index += 1
            start = index
        }
        while index < chunk.count {
            if chunk[index] == 0x0A {
                if index - start <= Self.maxLineLength {
                    line(UnsafeBufferPointer(rebasing: chunk[start..<index]))
                } else {
                    oversizedLines += 1
                }
                start = index + 1
            }
            index += 1
        }
        guard start < chunk.count else { return }
        if chunk.count - start > Self.maxLineLength {
            skipping = true
            oversizedLines += 1
        } else {
            remainder.append(contentsOf: UnsafeBufferPointer(rebasing: chunk[start..<chunk.count]))
        }
    }

    /// Akış bitince kalan son satır.
    public mutating func finish(line: (UnsafeBufferPointer<UInt8>) -> Void) {
        skipping = false
        guard !remainder.isEmpty else { return }
        remainder.withUnsafeBufferPointer { line($0) }
        remainder.removeAll()
    }
}

extension CityDatabaseBuilder {
    /// gzip'li CSV dosyasını akış halinde okuyup ikili veritabanını yazar; `progress` 0…1 (sıkıştırılmış bayt oranı).
    public static func build(fromGzipCSV source: URL, to destination: URL, builtAt: Date = Date(), progress: ((Double) -> Void)? = nil) throws -> CityDatabaseBuilder {
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        let total = (try? FileManager.default.attributesOfItem(atPath: source.path)[.size] as? Int) ?? 0
        let reader = try GzipStreamReader()
        var builder = CityDatabaseBuilder()
        var splitter = LineSplitter()
        var consumed = 0
        while true {
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            consumed += chunk.count
            let done = try reader.feed(chunk) { output in
                splitter.consume(output) { line in builder.add(line: line) }
            }
            if total > 0 { progress?(min(1, Double(consumed) / Double(total))) }
            if done { break }
        }
        if !reader.isFinished {
            try reader.finish { output in
                splitter.consume(output) { line in builder.add(line: line) }
            }
        }
        splitter.finish { line in builder.add(line: line) }
        guard builder.ipv4Count > 0 else { throw GzipStreamReader.ReaderError.corrupt }
        try builder.write(to: destination, builtAt: builtAt)
        return builder
    }
}
