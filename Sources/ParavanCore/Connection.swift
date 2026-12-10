// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Ağ izleyicisinde gösterilen tek bağlantı: akış açılırken oluşur, kapanınca bayt sayıları kesinleşir.
public struct ConnectionRecord: Codable, Identifiable, Hashable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case allowed, denied
        /// Uyarı kipinde kullanıcıdan yanıt bekleniyor.
        case pending
    }

    public var id: UUID
    public var process: ProcessIdentity
    public var pid: Int32
    public var direction: ConnectionDirection
    public var ipProtocol: IPProtocol
    public var remoteHost: String?
    public var remoteAddress: String
    public var remotePort: UInt16?
    public var localPort: UInt16?
    public var startedAt: Date
    public var endedAt: Date?
    public var bytesIn: Int64
    public var bytesOut: Int64
    public var outcome: Outcome
    /// Kararı veren kural; sessiz kipte ya da uyarıda kural oluşturulmadıysa nil.
    public var ruleID: UUID?
    /// Karar uyarı kipinde kullanıcıdan mı geldi? (İzleyicideki "onaylanmamış" sayısı: kuralsız izinler.)
    public var decidedByRule: Bool
    /// Gözlem kipinde kurallar uygulansaydı verilecek karar ("gölge süzme"); gerçek süzgeç karar verdiyse nil.
    public var shadowOutcome: Outcome?
    /// Aracı (yardımcı) süreç ve süreci çalıştıran kullanıcı (`FlowDescriptor`).
    public var via: ProcessIdentity?
    public var user: String?
    /// Paket sayıları (gözlem kipinde sürecin paketleri açık bağlantılarına bölünür; süzgeç kipinde 0).
    public var packetsIn: Int64 = 0
    public var packetsOut: Int64 = 0
    /// TCP durumu (`ESTABLISHED`, `CLOSE_WAIT` …; çevrilmez). Yalnızca gözlem kipinde yuva listesinden gelir; UDP'de ve
    /// bilinmediğinde nil. Bağlantı açıkken yuvayı izler, kapanınca son durumu kalır.
    public var tcpState: String? = nil
    /// Yerel adres (gözlem kipinde yuva listesinden); bilinmediğinde nil.
    public var localAddress: String? = nil

    public init(flow: FlowDescriptor, outcome: Outcome, ruleID: UUID? = nil) {
        via = flow.via
        user = flow.user
        id = flow.id
        process = flow.process
        pid = flow.pid
        direction = flow.direction
        ipProtocol = flow.ipProtocol
        remoteHost = flow.remoteHost
        remoteAddress = flow.remoteAddress
        remotePort = flow.remotePort
        localPort = flow.localPort
        startedAt = flow.date
        endedAt = nil
        bytesIn = 0
        bytesOut = 0
        self.outcome = outcome
        self.ruleID = ruleID
        decidedByRule = ruleID != nil
        shadowOutcome = nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, process, pid, direction, ipProtocol, remoteHost, remoteAddress, remotePort, localPort, startedAt, endedAt
        case bytesIn, bytesOut, outcome, ruleID, decidedByRule, shadowOutcome, via, user, packetsIn, packetsOut
        case tcpState, localAddress
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        process = try container.decode(ProcessIdentity.self, forKey: .process)
        pid = try container.decodeIfPresent(Int32.self, forKey: .pid) ?? 0
        direction = try container.decodeIfPresent(ConnectionDirection.self, forKey: .direction) ?? .outgoing
        ipProtocol = try container.decodeIfPresent(IPProtocol.self, forKey: .ipProtocol) ?? .any
        remoteHost = try container.decodeIfPresent(String.self, forKey: .remoteHost)
        remoteAddress = try container.decodeIfPresent(String.self, forKey: .remoteAddress) ?? ""
        remotePort = try container.decodeIfPresent(UInt16.self, forKey: .remotePort)
        localPort = try container.decodeIfPresent(UInt16.self, forKey: .localPort)
        startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
        endedAt = try container.decodeIfPresent(Date.self, forKey: .endedAt)
        // Saklanan sayaçlar okunurken sınırlanır: bozuk bir değer sonraki toplamları taşırmasın.
        bytesIn = Counter.stored(try container.decodeIfPresent(Int64.self, forKey: .bytesIn) ?? 0)
        bytesOut = Counter.stored(try container.decodeIfPresent(Int64.self, forKey: .bytesOut) ?? 0)
        outcome = try container.decodeIfPresent(Outcome.self, forKey: .outcome) ?? .allowed
        ruleID = try container.decodeIfPresent(UUID.self, forKey: .ruleID)
        decidedByRule = try container.decodeIfPresent(Bool.self, forKey: .decidedByRule) ?? (ruleID != nil)
        shadowOutcome = try container.decodeIfPresent(Outcome.self, forKey: .shadowOutcome)
        via = try container.decodeIfPresent(ProcessIdentity.self, forKey: .via)
        user = try container.decodeIfPresent(String.self, forKey: .user)
        packetsIn = Counter.stored(try container.decodeIfPresent(Int64.self, forKey: .packetsIn) ?? 0)
        packetsOut = Counter.stored(try container.decodeIfPresent(Int64.self, forKey: .packetsOut) ?? 0)
        // Bu iki alandan önce yazılmış geçmiş dosyaları ve XPC yükleri anahtarsızdır: nil kalır.
        tcpState = try container.decodeIfPresent(String.self, forKey: .tcpState)
        localAddress = try container.decodeIfPresent(String.self, forKey: .localAddress)
    }

    public var isOpen: Bool { endedAt == nil && outcome == .allowed }
    public var remoteDisplay: String { remoteHost ?? remoteAddress }
    /// Alan adı özetleri için kayıtlı alan ("cdn.apple.com" → "apple.com"); ad yoksa adres.
    public var domain: String { remoteHost.map(DomainName.registrableDomain) ?? remoteAddress }
    public var totalBytes: Int64 { Counter.sum(bytesIn, bytesOut) }
    /// Yerel uç: "adres:kapı" (IPv6 köşeli ayraçlı); adres bilinmiyorsa nil, kapı bilinmiyorsa yalnızca adres.
    public var localEndpoint: String? {
        guard let localAddress else { return nil }
        guard let localPort else { return localAddress }
        return localAddress.contains(":") ? "[" + localAddress + "]:" + String(localPort) : localAddress + ":" + String(localPort)
    }
}

/// Bayt ve paket sayaçlarının aritmetiği. Sayaçlar dışarıdan gelir (sistem araçlarının çıktısı, akış kayıtları, eski
/// geçmiş dosyaları): toplam taşarsa tuzağa düşmek yerine sınırda kalır, fark hiçbir zaman eksi olmaz.
public enum Counter {
    /// Tek bir örnekte akla yatkın en büyük fark (1 TB); üstü bozuk ya da uydurma sayaç sayılır.
    public static let sampleLimit: Int64 = 1 << 40

    /// Saklanan tek bir sayacın en büyük değeri (16 TB): yüz binlerce kaydın toplamı bile Int64'e sığar.
    public static let storedLimit: Int64 = 1 << 44

    /// Dosyadan okunan sayaç: eksi değer 0, aşırı değer `storedLimit` olur.
    public static func stored(_ value: Int64) -> Int64 { min(max(0, value), storedLimit) }

    public static func sum(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? (rhs < 0 ? .min : .max) : sum
    }

    /// `current - previous`; sayaç gerilediyse, taştıysa ya da fark `sampleLimit`i aşıyorsa 0.
    public static func delta(_ current: Int64, since previous: Int64) -> Int64 {
        let (difference, overflow) = current.subtractingReportingOverflow(previous)
        guard !overflow, difference > 0, difference <= sampleLimit else { return 0 }
        return difference
    }
}

/// Bir saniyelik toplam trafik örneği (grafik ve menü çubuğu hızları).
public struct TrafficSample: Codable, Hashable, Sendable {
    public var date: Date
    public var bytesIn: Int64
    public var bytesOut: Int64
    /// Paket sayıları (gözlem kipinde `nettop`'tan; süzgeç raporlarında yoktur ve 0 kalır).
    public var packetsIn: Int64
    public var packetsOut: Int64

    public init(date: Date, bytesIn: Int64, bytesOut: Int64, packetsIn: Int64 = 0, packetsOut: Int64 = 0) {
        self.date = date
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.packetsIn = packetsIn
        self.packetsOut = packetsOut
    }

    private enum CodingKeys: String, CodingKey { case date, bytesIn, bytesOut, packetsIn, packetsOut }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(Date.self, forKey: .date)
        bytesIn = try container.decodeIfPresent(Int64.self, forKey: .bytesIn) ?? 0
        bytesOut = try container.decodeIfPresent(Int64.self, forKey: .bytesOut) ?? 0
        packetsIn = try container.decodeIfPresent(Int64.self, forKey: .packetsIn) ?? 0
        packetsOut = try container.decodeIfPresent(Int64.self, forKey: .packetsOut) ?? 0
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(date, forKey: .date)
        try container.encode(bytesIn, forKey: .bytesIn)
        try container.encode(bytesOut, forKey: .bytesOut)
        if packetsIn != 0 { try container.encode(packetsIn, forKey: .packetsIn) }
        if packetsOut != 0 { try container.encode(packetsOut, forKey: .packetsOut) }
    }
}

/// Son dakikaların saniyelik trafik geçmişi; halka tampon.
public struct TrafficHistory: Sendable, Equatable {
    public private(set) var samples: [TrafficSample]
    public let capacity: Int

    public init(capacity: Int = 600) {
        self.capacity = max(1, capacity)
        samples = []
    }

    public mutating func append(_ sample: TrafficSample) {
        samples.append(sample)
        if samples.count > capacity { samples.removeFirst(samples.count - capacity) }
    }

    /// Örneği `bucket` saniyelik kovaya ekler: son kova aynı dilimdeyse toplanır, değilse yeni kova açılır (uzun süreli,
    /// dakikalık geçmiş için).
    public mutating func accumulate(_ sample: TrafficSample, bucket: TimeInterval) {
        let start = Date(timeIntervalSince1970: (sample.date.timeIntervalSince1970 / bucket).rounded(.down) * bucket)
        if let last = samples.last, last.date == start {
            samples[samples.count - 1].bytesIn = Counter.sum(last.bytesIn, sample.bytesIn)
            samples[samples.count - 1].bytesOut = Counter.sum(last.bytesOut, sample.bytesOut)
            samples[samples.count - 1].packetsIn = Counter.sum(last.packetsIn, sample.packetsIn)
            samples[samples.count - 1].packetsOut = Counter.sum(last.packetsOut, sample.packetsOut)
        } else {
            append(TrafficSample(date: start, bytesIn: sample.bytesIn, bytesOut: sample.bytesOut, packetsIn: sample.packetsIn, packetsOut: sample.packetsOut))
        }
    }

    /// Son `seconds` saniyedeki ortalama hız (bayt/sn).
    public func rate(over seconds: Int = 3, now: Date = Date()) -> (inbound: Double, outbound: Double) {
        let cutoff = now.addingTimeInterval(-Double(seconds))
        let recent = samples.filter { $0.date > cutoff }
        guard !recent.isEmpty else { return (0, 0) }
        let span = Double(max(1, seconds))
        return (recent.reduce(0.0) { $0 + Double($1.bytesIn) } / span, recent.reduce(0.0) { $0 + Double($1.bytesOut) } / span)
    }

    /// Son `seconds` saniyedeki ortalama paket hızı (paket/sn); paket bilgisi yoksa 0.
    public func packetRate(over seconds: Int = 3, now: Date = Date()) -> (inbound: Double, outbound: Double) {
        let cutoff = now.addingTimeInterval(-Double(seconds))
        let recent = samples.filter { $0.date > cutoff }
        let span = Double(max(1, seconds))
        return (recent.reduce(0.0) { $0 + Double($1.packetsIn) } / span, recent.reduce(0.0) { $0 + Double($1.packetsOut) } / span)
    }

    /// Grafiğin çubukları: son `window` saniye, `buckets` kovaya bölünmüş toplamlar (eski → yeni).
    public func buckets(count buckets: Int, window: TimeInterval, now: Date = Date()) -> [TrafficSample] {
        let bucketLength = window / Double(max(1, buckets))
        var result = (0..<buckets).map { index in
            TrafficSample(date: now.addingTimeInterval(-window + Double(index) * bucketLength), bytesIn: 0, bytesOut: 0)
        }
        for sample in samples {
            let offset = sample.date.timeIntervalSince(now) + window
            // Pencerenin dışındaki örnekler (öncesi ya da geçmiş bir sayfada sonrası) sayılmaz.
            guard offset >= 0, offset <= window else { continue }
            let index = min(buckets - 1, Int(offset / bucketLength))
            result[index].bytesIn = Counter.sum(result[index].bytesIn, sample.bytesIn)
            result[index].bytesOut = Counter.sum(result[index].bytesOut, sample.bytesOut)
            result[index].packetsIn = Counter.sum(result[index].packetsIn, sample.packetsIn)
            result[index].packetsOut = Counter.sum(result[index].packetsOut, sample.packetsOut)
        }
        return result
    }
}

/// Ağ izleyicisinin zaman aralığı süzgeci.
public enum TimeRange: String, CaseIterable, Codable, Sendable, Identifiable {
    case lastTwoMinutes, lastTenMinutes, lastHour, lastFiveHours, lastDay, lastThreeDays, lastWeek, lastMonth, all

    public var id: String { rawValue }

    public var seconds: TimeInterval? {
        switch self {
        case .lastTwoMinutes: 120
        case .lastTenMinutes: 600
        case .lastHour: 3600
        case .lastFiveHours: 5 * 3600
        case .lastDay: 24 * 3600
        case .lastThreeDays: 3 * 24 * 3600
        case .lastWeek: 7 * 24 * 3600
        case .lastMonth: 30 * 24 * 3600
        case .all: nil
        }
    }

    /// Bağlantı aralık içinde etkin miydi: aralıkta başladı, aralıkta bitti ya da hâlâ açık.
    public func overlaps(_ record: ConnectionRecord, now: Date = Date()) -> Bool {
        contains(record.startedAt, now: now) || contains(record.endedAt ?? (record.isOpen ? now : record.startedAt), now: now)
    }

    public func contains(_ date: Date, now: Date = Date()) -> Bool {
        guard let seconds else { return true }
        return date >= now.addingTimeInterval(-seconds)
    }
}

/// İzleyicideki bağlantı listesinin özeti ve istatistikleri.
public struct TrafficSummary: Equatable, Sendable {
    public struct Entry: Equatable, Identifiable, Sendable {
        public var id: String { key }
        public let key: String
        public let title: String
        public let bytesIn: Int64
        public let bytesOut: Int64
        public let connectionCount: Int

        public init(key: String, title: String, bytesIn: Int64, bytesOut: Int64, connectionCount: Int) {
            self.key = key
            self.title = title
            self.bytesIn = bytesIn
            self.bytesOut = bytesOut
            self.connectionCount = connectionCount
        }
    }

    public var processCount: Int
    public var domainCount: Int
    public var bytesIn: Int64
    public var bytesOut: Int64
    public var deniedCount: Int
    /// Kuralsız (uyarıyla ya da sessiz kipte) izin verilen bağlantılar.
    public var unconfirmedCount: Int
    public var incomingCount: Int
    /// Gözlem kipinde kurallar uygulansaydı reddedilecek bağlantılar (gölge süzme).
    public var shadowDeniedCount: Int
    public var topProcesses: [Entry]
    public var topDomains: [Entry]
    /// Ülke kodu anahtarlı; `countryOf` verilmezse boş.
    public var topCountries: [Entry]

    public init(
        records: [ConnectionRecord], range: TimeRange = .all, now: Date = Date(), limit: Int = 5,
        countryOf: ((ConnectionRecord) -> String?)? = nil
    ) {
        let visible = records.filter { range.overlaps($0, now: now) }
        var byProcess: [String: Entry] = [:]
        var byDomain: [String: Entry] = [:]
        var byCountry: [String: Entry] = [:]
        var bytesIn: Int64 = 0, bytesOut: Int64 = 0
        var denied = 0, unconfirmed = 0, incoming = 0, shadowDenied = 0
        for record in visible {
            if record.shadowOutcome == .denied { shadowDenied += 1 }
            bytesIn = Counter.sum(bytesIn, record.bytesIn)
            bytesOut = Counter.sum(bytesOut, record.bytesOut)
            if record.outcome == .denied { denied += 1 }
            if record.outcome == .allowed && !record.decidedByRule { unconfirmed += 1 }
            if record.direction == .incoming { incoming += 1 }
            Self.accumulate(&byProcess, key: record.process.matchKey, title: record.process.displayName, record)
            Self.accumulate(&byDomain, key: record.domain, title: record.domain, record)
            if let code = countryOf?(record) { Self.accumulate(&byCountry, key: code, title: code, record) }
        }
        processCount = byProcess.count
        domainCount = byDomain.count
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        deniedCount = denied
        unconfirmedCount = unconfirmed
        incomingCount = incoming
        shadowDeniedCount = shadowDenied
        let order: (Entry, Entry) -> Bool = { (Counter.sum($0.bytesIn, $0.bytesOut), $0.connectionCount) > (Counter.sum($1.bytesIn, $1.bytesOut), $1.connectionCount) }
        topProcesses = Array(byProcess.values.sorted(by: order).prefix(limit))
        topDomains = Array(byDomain.values.sorted(by: order).prefix(limit))
        topCountries = Array(byCountry.values.sorted(by: order).prefix(limit))
    }

    private static func accumulate(_ table: inout [String: Entry], key: String, title: String, _ record: ConnectionRecord) {
        let current = table[key]
        table[key] = Entry(
            key: key, title: title, bytesIn: Counter.sum(current?.bytesIn ?? 0, record.bytesIn),
            bytesOut: Counter.sum(current?.bytesOut ?? 0, record.bytesOut), connectionCount: (current?.connectionCount ?? 0) + 1
        )
    }
}

/// Bağlantı kayıtlarını kapasiteyle tutar; süreç ve alan adına göre gruplar.
public struct ConnectionLog: Sendable, Equatable {
    public private(set) var records: [ConnectionRecord]
    public let capacity: Int
    /// Kimlik → sıra numarası. Kaydın `records` içindeki konumu `sıra - dropped`tır; baştan düşen kayıtlar yalnızca
    /// `dropped`ı artırır, kalanların numarası değişmez. Böylece güncelleme, dolu bir günlükte de baştan sona
    /// taramaz (50 000 kayıtta bir örnekleme turu 13 ms sürüyordu).
    private var sequence: [UUID: Int] = [:]
    private var dropped = 0

    public static func == (lhs: ConnectionLog, rhs: ConnectionLog) -> Bool {
        lhs.capacity == rhs.capacity && lhs.records == rhs.records
    }

    public init(capacity: Int = 50_000) {
        self.capacity = max(100, capacity)
        records = []
    }

    private func index(of id: UUID) -> Int? { sequence[id].map { $0 - dropped } }

    private mutating func reindex() {
        dropped = 0
        sequence.removeAll(keepingCapacity: true)
        for (index, record) in records.enumerated() { sequence[record.id] = index }
    }

    private mutating func dropOldest(_ count: Int) {
        for record in records.prefix(count) { sequence[record.id] = nil }
        records.removeFirst(count)
        dropped += count
    }

    /// Toplu yükleme (kayıtlı geçmiş): aynı kimlik birden çok kez geçerse sonuncusu kalır; sıra korunur, kapasiteyi
    /// aşan en eski kayıtlar düşer. Kayıt başına `upsert`ün doğrusal aramasından kaçınır.
    public init(records: [ConnectionRecord], capacity: Int = 50_000) {
        self.capacity = max(100, capacity)
        var latest: [UUID: Int] = [:]
        for (index, record) in records.enumerated() { latest[record.id] = index }
        var unique = records.enumerated().filter { latest[$0.element.id] == $0.offset }.map(\.element)
        if unique.count > self.capacity { unique.removeFirst(unique.count - self.capacity) }
        self.records = unique
        reindex()
    }

    public mutating func upsert(_ record: ConnectionRecord) {
        if let index = index(of: record.id) {
            records[index] = record
        } else {
            sequence[record.id] = dropped + records.count
            records.append(record)
            if records.count > capacity { dropOldest(records.count - capacity) }
        }
    }

    public mutating func update(id: UUID, _ change: (inout ConnectionRecord) -> Void) {
        guard let index = index(of: id) else { return }
        change(&records[index])
        // Kimlik değişirse dizin de izler (çağıranlar değiştirmez; yine de tutarlı kalsın).
        if records[index].id != id {
            sequence[id] = nil
            sequence[records[index].id] = dropped + index
        }
    }

    public mutating func removeAll() {
        records.removeAll()
        reindex()
    }

    /// Tek kaydı listeden çıkarır (izleyicide "Listeden Kaldır").
    public mutating func remove(id: UUID) {
        guard sequence[id] != nil else { return }
        records.removeAll { $0.id == id }
        reindex()
    }

    /// Açık kayıtların kimlikleri, süreç numarasına göre (kayıt sırasıyla). Süreç başına bayt ve paket dağıtımı
    /// her süreç için bütün günlüğü süzmek yerine tek geçişte bunu kullanır.
    public func openIDsByPID() -> [Int32: [UUID]] {
        var result: [Int32: [UUID]] = [:]
        for record in records where record.isOpen { result[record.pid, default: []].append(record.id) }
        return result
    }

    /// Son `limit` farklı süreç (en yeni önce) — durum menüsündeki "Son Ağ Etkinliği".
    public func recentProcesses(limit: Int = 5, now: Date = Date()) -> [ProcessIdentity] {
        var seen: Set<String> = []
        var result: [ProcessIdentity] = []
        for record in records.reversed() where seen.insert(record.process.matchKey).inserted {
            result.append(record.process)
            if result.count == limit { break }
        }
        return result
    }

    /// Son reddedilen bağlantılar (en yeni önce).
    public func recentlyDenied(limit: Int = 10) -> [ConnectionRecord] {
        Array(records.reversed().filter { $0.outcome == .denied }.prefix(limit))
    }
}

/// İzleyicinin bağlantı süzgeçleri; seçilenlerin tümü birden uygulanır (VE). Yön süzgeçleri birbirini dışlar.
public enum ConnectionFilter: String, CaseIterable, Codable, Sendable, Identifiable {
    case denied, shadowDenied, unconfirmed, incoming, outgoing, active, allowed

    public var id: String { rawValue }

    public func matches(_ record: ConnectionRecord) -> Bool {
        switch self {
        case .denied: record.outcome == .denied
        case .shadowDenied: record.shadowOutcome == .denied && record.outcome != .denied
        case .unconfirmed: record.outcome == .allowed && !record.decidedByRule
        case .incoming: record.direction == .incoming
        case .outgoing: record.direction != .incoming
        case .active: record.isOpen
        case .allowed: record.outcome == .allowed && record.shadowOutcome != .denied
        }
    }

    /// Bir yön seçilince öteki yön bırakılır.
    public var exclusiveWith: ConnectionFilter? {
        switch self {
        case .incoming: .outgoing
        case .outgoing: .incoming
        case .allowed: .denied
        case .denied: .allowed
        default: nil
        }
    }

    /// Süzgeçler, "şu andan itibaren" kesimi ve zaman aralığı birlikte uygulanır.
    public static func apply(_ filters: Set<ConnectionFilter>, since: Date?, range: TimeRange, to records: [ConnectionRecord], now: Date = Date()) -> [ConnectionRecord] {
        records.filter { record in
            range.overlaps(record, now: now)
                && (since.map { record.startedAt >= $0 } ?? true)
                && filters.allSatisfy { $0.matches(record) }
        }
    }
}
