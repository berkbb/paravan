// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Bir yönlendiricinin (ya da başka bir aygıtın) dışa aktardığı akış kaydı: IPFIX (RFC 7011), NetFlow v9 (RFC 3954)
/// ya da NetFlow v5. Süreç bilgisi taşımaz; yalnızca uçlar, bağlantı noktaları, protokol ve sayaçlar.
public struct ExportedFlow: Equatable, Sendable {
    public var source: String
    public var destination: String
    public var sourcePort: UInt16?
    public var destinationPort: UInt16?
    public var ipProtocol: IPProtocol
    public var bytes: Int64
    public var packets: Int64
    public var start: Date?
    public var end: Date?
    /// Kaydı gönderen aygıtın adresi.
    public var exporter: String

    public init(
        source: String, destination: String, sourcePort: UInt16?, destinationPort: UInt16?, ipProtocol: IPProtocol,
        bytes: Int64, packets: Int64, start: Date?, end: Date?, exporter: String
    ) {
        self.source = source
        self.destination = destination
        self.sourcePort = sourcePort
        self.destinationPort = destinationPort
        self.ipProtocol = ipProtocol
        self.bytes = bytes
        self.packets = packets
        self.start = start
        self.end = end
        self.exporter = exporter
    }
}

/// Şablonlu akış biçimlerinin çözücüsü. Şablonlar dışa aktarıcı, gözlem alanı ve şablon kimliğine göre saklanır;
/// şablonu henüz gelmemiş veri kümeleri atlanır (şablon sonraki iletide gelince okunur). Bozuk ya da kısa veri hiçbir
/// zaman çökmeye yol açmaz: okuma sınırların dışına taşarsa ileti bırakılır.
public struct FlowExportDecoder: Sendable {
    struct Field: Equatable, Sendable {
        var id: UInt16
        var length: UInt16
        var enterprise: UInt32?
    }

    struct TemplateKey: Hashable, Sendable {
        var exporter: String
        var domain: UInt32
        var id: UInt16
    }

    private(set) var templates: [TemplateKey: [Field]] = [:]
    public static let templateLimit = 1_024
    /// Bir şablondaki en çok alan. Gerçek şablonlar onlarca alan taşır; binlerce alanlı şablon tek veri iletisinin
    /// çözülmesini saniyelerce sürdürürdü.
    public static let fieldLimit = 256
    /// Bir dışa aktarıcının saklanan en çok şablonu; aşan dışa aktarıcının kendi şablonları boşaltılır.
    public static let templatesPerExporterLimit = 64
    /// Dışa aktarıcı başına şablon sayısı ve son şablon sırası (en uzun süredir şablon göndermeyen ilk boşaltılır).
    private var exporterCounts: [String: Int] = [:]
    private var exporterSequence: [String: UInt64] = [:]
    private var sequence: UInt64 = 0

    public init() {}

    public var templateCount: Int { templates.count }

    public mutating func decode(_ data: Data, from exporter: String, now: Date = Date()) -> [ExportedFlow] {
        let bytes = [UInt8](data)
        var reader = ByteReader(bytes: bytes)
        guard let version = reader.u16() else { return [] }
        switch version {
        case 10: return decodeIPFIX(&reader, exporter: exporter, now: now)
        case 9: return decodeNetFlow9(&reader, exporter: exporter, now: now)
        case 5: return decodeNetFlow5(&reader, exporter: exporter)
        default: return []
        }
    }

    // MARK: - IPFIX

    private mutating func decodeIPFIX(_ reader: inout ByteReader, exporter: String, now: Date) -> [ExportedFlow] {
        guard let length = reader.u16(), let exportTime = reader.u32(), reader.skip(4), let domain = reader.u32(),
              Int(length) <= reader.bytes.count, length >= 16 else { return [] }
        let end = Int(length)
        let exportDate = Date(timeIntervalSince1970: TimeInterval(exportTime))
        var flows: [ExportedFlow] = []
        while reader.offset + 4 <= end {
            let setStart = reader.offset
            guard let setID = reader.u16(), let setLength = reader.u16(), setLength >= 4, setStart + Int(setLength) <= end else { break }
            let setEnd = setStart + Int(setLength)
            if setID == 2 {
                readTemplates(&reader, until: setEnd, exporter: exporter, domain: domain, ipfix: true)
            } else if setID >= 256, let fields = templates[TemplateKey(exporter: exporter, domain: domain, id: setID)] {
                flows += readData(&reader, until: setEnd, fields: fields, exporter: exporter, base: .ipfix(exportDate))
            }
            reader.offset = setEnd
        }
        return flows
    }

    // MARK: - NetFlow v9

    private mutating func decodeNetFlow9(_ reader: inout ByteReader, exporter: String, now: Date) -> [ExportedFlow] {
        guard reader.skip(2), let uptime = reader.u32(), let seconds = reader.u32(), reader.skip(4), let source = reader.u32() else { return [] }
        let base = FlowTimeBase.netflow9(unixSeconds: seconds, uptime: uptime)
        var flows: [ExportedFlow] = []
        while reader.offset + 4 <= reader.bytes.count {
            let setStart = reader.offset
            guard let setID = reader.u16(), let setLength = reader.u16(), setLength >= 4, setStart + Int(setLength) <= reader.bytes.count else { break }
            let setEnd = setStart + Int(setLength)
            if setID == 0 {
                readTemplates(&reader, until: setEnd, exporter: exporter, domain: source, ipfix: false)
            } else if setID >= 256, let fields = templates[TemplateKey(exporter: exporter, domain: source, id: setID)] {
                flows += readData(&reader, until: setEnd, fields: fields, exporter: exporter, base: base)
            }
            reader.offset = setEnd
        }
        return flows
    }

    // MARK: - NetFlow v5

    private func decodeNetFlow5(_ reader: inout ByteReader, exporter: String) -> [ExportedFlow] {
        guard let count = reader.u16(), let uptime = reader.u32(), let seconds = reader.u32(), reader.skip(12), count <= 30 else { return [] }
        var flows: [ExportedFlow] = []
        for _ in 0..<count {
            guard let source = reader.take(4), let destination = reader.take(4), reader.skip(8), let packets = reader.u32(), let octets = reader.u32(),
                  let first = reader.u32(), let last = reader.u32(), let sourcePort = reader.u16(), let destinationPort = reader.u16(),
                  reader.skip(2), let proto = reader.u8(), reader.skip(9) else { break }
            let base = FlowTimeBase.netflow9(unixSeconds: seconds, uptime: uptime)
            flows.append(ExportedFlow(
                source: Self.ipv4(source), destination: Self.ipv4(destination), sourcePort: sourcePort, destinationPort: destinationPort,
                ipProtocol: IPProtocol.from(number: Int32(proto)) ?? .any, bytes: Int64(octets), packets: Int64(packets),
                start: base.date(uptimeMilliseconds: first), end: base.date(uptimeMilliseconds: last), exporter: exporter
            ))
        }
        return flows
    }

    // MARK: - Şablonlar ve veri kayıtları

    private mutating func readTemplates(_ reader: inout ByteReader, until end: Int, exporter: String, domain: UInt32, ipfix: Bool) {
        while reader.offset + 4 <= end {
            guard let id = reader.u16(), let count = reader.u16() else { return }
            let key = TemplateKey(exporter: exporter, domain: domain, id: id)
            if count == 0 { // geri çekme
                remove(key)
                continue
            }
            // Aşırı alanlı şablon okunmaz; kümenin kalanı da bırakılır (çağıran küme sonuna atlar).
            guard Int(count) <= Self.fieldLimit else { return }
            var fields: [Field] = []
            var valid = true
            for _ in 0..<count {
                guard let rawID = reader.u16(), let length = reader.u16() else { return }
                var field = Field(id: rawID, length: length, enterprise: nil)
                if ipfix, rawID & 0x8000 != 0 {
                    guard let number = reader.u32() else { return }
                    field.id = rawID & 0x7FFF
                    field.enterprise = number
                }
                // Sıfır uzunluklu sabit alan yer kaplamaz: binlerce kaydın her birinde boşuna dönülürdü.
                if length == 0 { valid = false }
                fields.append(field)
            }
            guard reader.offset <= end, id >= 256 else { return }
            guard valid else {
                remove(key)
                continue
            }
            store(fields, for: key)
        }
    }

    private mutating func remove(_ key: TemplateKey) {
        guard templates.removeValue(forKey: key) != nil else { return }
        exporterCounts[key.exporter, default: 1] -= 1
        if exporterCounts[key.exporter, default: 0] <= 0 { forget(key.exporter) }
    }

    private mutating func forget(_ exporter: String) {
        templates = templates.filter { $0.key.exporter != exporter }
        exporterCounts.removeValue(forKey: exporter)
        exporterSequence.removeValue(forKey: exporter)
    }

    /// Şablonu saklar. Sınırlar dışa aktarıcı başınadır: çok şablon gönderen yalnızca kendi şablonlarını yitirir; toplam
    /// sınır dolunca en uzun süredir şablon göndermeyen başka bir dışa aktarıcı boşaltılır (herkesinki değil).
    private mutating func store(_ fields: [Field], for key: TemplateKey) {
        if templates[key] == nil {
            if exporterCounts[key.exporter, default: 0] >= Self.templatesPerExporterLimit { forget(key.exporter) }
            while templates.count >= Self.templateLimit {
                let before = templates.count
                let oldest = exporterSequence.filter { $0.key != key.exporter }.min { $0.value < $1.value }?.key
                forget(oldest ?? key.exporter)
                if templates.count == before { // tutarsız durum: baştan başla
                    templates.removeAll()
                    exporterCounts.removeAll()
                    exporterSequence.removeAll()
                }
            }
            exporterCounts[key.exporter, default: 0] += 1
        }
        sequence &+= 1
        exporterSequence[key.exporter] = sequence
        templates[key] = fields
    }

    enum FlowTimeBase {
        case ipfix(Date)
        case netflow9(unixSeconds: UInt32, uptime: UInt32)

        func date(uptimeMilliseconds value: UInt32) -> Date? {
            guard case .netflow9(let seconds, let uptime) = self else { return nil }
            let delta = Double(Int64(uptime) - Int64(value)) / 1000
            return Date(timeIntervalSince1970: TimeInterval(seconds) - delta)
        }
    }

    private func readData(_ reader: inout ByteReader, until end: Int, fields: [Field], exporter: String, base: FlowTimeBase) -> [ExportedFlow] {
        let minimum = fields.reduce(0) { $0 + ($1.length == 0xFFFF ? 1 : Int($1.length)) }
        // Her alan en az bir bayt tutmalı (şablon okunurken de denetlenir): kayıt başına iş, kaydın boyuyla sınırlı kalır.
        guard minimum >= fields.count, !fields.isEmpty, fields.count <= Self.fieldLimit else { return [] }
        var flows: [ExportedFlow] = []
        while reader.offset + minimum <= end {
            var source: String?, destination: String?, sourcePort: UInt16?, destinationPort: UInt16?
            var proto = IPProtocol.any, bytes: Int64 = 0, packets: Int64 = 0, start: Date?, finish: Date?
            for field in fields {
                var length = Int(field.length)
                if field.length == 0xFFFF {
                    guard let short = reader.u8() else { return flows }
                    if short == 255 {
                        guard let long = reader.u16() else { return flows }
                        length = Int(long)
                    } else {
                        length = Int(short)
                    }
                }
                guard reader.offset + length <= end, let value = reader.take(length) else { return flows }
                guard field.enterprise == nil else { continue }
                switch field.id {
                case 8 where length == 4: source = Self.ipv4(value) // sourceIPv4Address
                case 12 where length == 4: destination = Self.ipv4(value) // destinationIPv4Address
                case 27 where length == 16: source = Self.ipv6(value)
                case 28 where length == 16: destination = Self.ipv6(value)
                case 7: sourcePort = UInt16(truncatingIfNeeded: Self.number(value))
                case 11: destinationPort = UInt16(truncatingIfNeeded: Self.number(value))
                case 4: proto = IPProtocol.from(number: Int32(truncatingIfNeeded: Self.number(value))) ?? .any
                // Sayaçlar gönderenden gelir ve bir kayıtta birden çok kez bulunabilir: taşma yerine doyar.
                case 1, 85, 231, 232: bytes = Self.saturatingSum(bytes, Int64(clamping: Self.number(value))) // octet delta/total, initiator/responder octets
                case 2, 86: packets = Self.saturatingSum(packets, Int64(clamping: Self.number(value)))
                case 150: start = Date(timeIntervalSince1970: TimeInterval(Self.number(value)))
                case 151: finish = Date(timeIntervalSince1970: TimeInterval(Self.number(value)))
                case 152: start = Date(timeIntervalSince1970: TimeInterval(Self.number(value)) / 1000)
                case 153: finish = Date(timeIntervalSince1970: TimeInterval(Self.number(value)) / 1000)
                case 22: start = base.date(uptimeMilliseconds: UInt32(truncatingIfNeeded: Self.number(value))) // FIRST_SWITCHED
                case 21: finish = base.date(uptimeMilliseconds: UInt32(truncatingIfNeeded: Self.number(value))) // LAST_SWITCHED
                default: continue
                }
            }
            if let source, let destination {
                if case .ipfix(let exported) = base, finish == nil { finish = exported }
                flows.append(ExportedFlow(
                    source: source, destination: destination, sourcePort: sourcePort, destinationPort: destinationPort, ipProtocol: proto,
                    bytes: bytes, packets: packets, start: start, end: finish, exporter: exporter
                ))
            }
        }
        return flows
    }

    // MARK: - Yardımcılar

    /// Taşmada tuzağa düşmek yerine sınırda kalan toplam.
    static func saturatingSum(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? (rhs < 0 ? .min : .max) : sum
    }

    static func number(_ bytes: [UInt8]) -> UInt64 {
        bytes.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }

    static func ipv4(_ bytes: [UInt8]) -> String {
        bytes.map(String.init).joined(separator: ".")
    }

    static func ipv6(_ bytes: [UInt8]) -> String {
        var address = in6_addr()
        withUnsafeMutableBytes(of: &address) { $0.copyBytes(from: bytes.prefix(16)) }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil else { return "" }
        return String(cString: buffer)
    }
}

/// Sınır denetimli büyük uçlu okuyucu.
struct ByteReader: Sendable {
    let bytes: [UInt8]
    var offset = 0

    mutating func u8() -> UInt8? {
        guard offset < bytes.count else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func u16() -> UInt16? {
        guard let high = u8(), let low = u8() else { return nil }
        return UInt16(high) << 8 | UInt16(low)
    }

    mutating func u32() -> UInt32? {
        guard let high = u16(), let low = u16() else { return nil }
        return UInt32(high) << 16 | UInt32(low)
    }

    mutating func skip(_ count: Int) -> Bool {
        guard count >= 0, offset + count <= bytes.count else { return false }
        offset += count
        return true
    }

    mutating func take(_ count: Int) -> [UInt8]? {
        guard count >= 0, offset + count <= bytes.count else { return nil }
        defer { offset += count }
        return Array(bytes[offset ..< offset + count])
    }
}

/// Yerel uçlara göre toplanmış akışlar (toplayıcı görünümü): aynı uçlar, bağlantı noktası ve protokol tek satırda.
public struct FlowAggregate: Identifiable, Equatable, Sendable {
    public var id: String
    public var flow: ExportedFlow
    public var records: Int
    public var lastSeen: Date

    public static func key(of flow: ExportedFlow) -> String {
        [flow.source, flow.sourcePort.map(String.init) ?? "", flow.destination, flow.destinationPort.map(String.init) ?? "", String(flow.ipProtocol.rawValue)]
            .joined(separator: "|")
    }

    /// Görünümdeki en çok satır.
    public static let tableLimit = 5_000

    /// Yeni kayıtları ekler; en çok `limit` satır, en eski görülen düşer.
    public static func merge(_ flows: [ExportedFlow], into table: inout [String: FlowAggregate], now: Date = Date(), limit: Int = tableLimit) {
        for flow in flows {
            add(FlowAggregate(id: Self.key(of: flow), flow: flow, records: 1, lastSeen: now), into: &table)
        }
        trim(&table, limit: limit)
    }

    /// Toplayıcının biriktirdiği (önceden toplanmış) satırları ekler; en çok `limit` satır, en eski görülen düşer.
    public static func merge(_ batch: [String: FlowAggregate], into table: inout [String: FlowAggregate], limit: Int = tableLimit) {
        for aggregate in batch.values { add(aggregate, into: &table) }
        trim(&table, limit: limit)
    }

    /// Toplayıcı kuyruğunda biriktirir: bilinen satır güncellenir, yeni satır yalnızca `capacity` dolmadıysa eklenir.
    /// Dolu kuyruğa gelen yeni satırlar düşürülür ve sayıları döner (ana iş parçacığı yetişemezse bellek büyümez).
    @discardableResult
    public static func accumulate(_ flows: [ExportedFlow], into pending: inout [String: FlowAggregate], now: Date = Date(), capacity: Int = tableLimit) -> Int {
        var dropped = 0
        for flow in flows {
            let key = Self.key(of: flow)
            guard pending[key] != nil || pending.count < capacity else {
                dropped += 1
                continue
            }
            add(FlowAggregate(id: key, flow: flow, records: 1, lastSeen: now), into: &pending)
        }
        return dropped
    }

    static func add(_ aggregate: FlowAggregate, into table: inout [String: FlowAggregate]) {
        guard var existing = table[aggregate.id] else {
            table[aggregate.id] = aggregate
            return
        }
        existing.flow.bytes = FlowExportDecoder.saturatingSum(existing.flow.bytes, aggregate.flow.bytes)
        existing.flow.packets = FlowExportDecoder.saturatingSum(existing.flow.packets, aggregate.flow.packets)
        existing.flow.end = aggregate.flow.end ?? existing.flow.end
        existing.records += aggregate.records
        existing.lastSeen = max(existing.lastSeen, aggregate.lastSeen)
        table[aggregate.id] = existing
    }

    /// Sınır aşılınca en eski görülenler düşer. Tablo sınırın onda biri kadar daha boşaltılır: sınırdaki bir tabloya
    /// her yeni satırda bütün tabloyu yeniden sıralamak gerekmez.
    static func trim(_ table: inout [String: FlowAggregate], limit: Int) {
        guard table.count > limit else { return }
        let target = limit - limit / 10
        for (key, _) in table.sorted(by: { $0.value.lastSeen < $1.value.lastSeen }).prefix(table.count - target) { table.removeValue(forKey: key) }
    }
}
