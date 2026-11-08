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

    public init(flow: FlowDescriptor, outcome: Outcome, ruleID: UUID? = nil) {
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
    }

    public var isOpen: Bool { endedAt == nil && outcome == .allowed }
    public var remoteDisplay: String { remoteHost ?? remoteAddress }
    /// Alan adı özetleri için kayıtlı alan ("cdn.apple.com" → "apple.com"); ad yoksa adres.
    public var domain: String { remoteHost.map(DomainName.registrableDomain) ?? remoteAddress }
    public var totalBytes: Int64 { bytesIn + bytesOut }
}

/// Bir saniyelik toplam trafik örneği (grafik ve menü çubuğu hızları).
public struct TrafficSample: Codable, Hashable, Sendable {
    public var date: Date
    public var bytesIn: Int64
    public var bytesOut: Int64

    public init(date: Date, bytesIn: Int64, bytesOut: Int64) {
        self.date = date
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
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

    /// Son `seconds` saniyedeki ortalama hız (bayt/sn).
    public func rate(over seconds: Int = 3, now: Date = Date()) -> (inbound: Double, outbound: Double) {
        let cutoff = now.addingTimeInterval(-Double(seconds))
        let recent = samples.filter { $0.date > cutoff }
        guard !recent.isEmpty else { return (0, 0) }
        let span = Double(max(1, seconds))
        return (Double(recent.reduce(0) { $0 + $1.bytesIn }) / span, Double(recent.reduce(0) { $0 + $1.bytesOut }) / span)
    }

    /// Grafiğin çubukları: son `window` saniye, `buckets` kovaya bölünmüş toplamlar (eski → yeni).
    public func buckets(count buckets: Int, window: TimeInterval, now: Date = Date()) -> [TrafficSample] {
        let bucketLength = window / Double(max(1, buckets))
        var result = (0..<buckets).map { index in
            TrafficSample(date: now.addingTimeInterval(-window + Double(index) * bucketLength), bytesIn: 0, bytesOut: 0)
        }
        for sample in samples {
            let offset = sample.date.timeIntervalSince(now) + window
            guard offset >= 0 else { continue }
            let index = min(buckets - 1, Int(offset / bucketLength))
            result[index].bytesIn += sample.bytesIn
            result[index].bytesOut += sample.bytesOut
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
    }

    public var processCount: Int
    public var domainCount: Int
    public var bytesIn: Int64
    public var bytesOut: Int64
    public var deniedCount: Int
    /// Kuralsız (uyarıyla ya da sessiz kipte) izin verilen bağlantılar.
    public var unconfirmedCount: Int
    public var incomingCount: Int
    public var topProcesses: [Entry]
    public var topDomains: [Entry]

    public init(records: [ConnectionRecord], range: TimeRange = .all, now: Date = Date(), limit: Int = 5) {
        let visible = records.filter { range.contains($0.startedAt, now: now) }
        var byProcess: [String: Entry] = [:]
        var byDomain: [String: Entry] = [:]
        var bytesIn: Int64 = 0, bytesOut: Int64 = 0
        var denied = 0, unconfirmed = 0, incoming = 0
        for record in visible {
            bytesIn += record.bytesIn
            bytesOut += record.bytesOut
            if record.outcome == .denied { denied += 1 }
            if record.outcome == .allowed && !record.decidedByRule { unconfirmed += 1 }
            if record.direction == .incoming { incoming += 1 }
            Self.accumulate(&byProcess, key: record.process.matchKey, title: record.process.displayName, record)
            Self.accumulate(&byDomain, key: record.domain, title: record.domain, record)
        }
        processCount = byProcess.count
        domainCount = byDomain.count
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        deniedCount = denied
        unconfirmedCount = unconfirmed
        incomingCount = incoming
        let order: (Entry, Entry) -> Bool = { ($0.bytesIn + $0.bytesOut, $0.connectionCount) > ($1.bytesIn + $1.bytesOut, $1.connectionCount) }
        topProcesses = Array(byProcess.values.sorted(by: order).prefix(limit))
        topDomains = Array(byDomain.values.sorted(by: order).prefix(limit))
    }

    private static func accumulate(_ table: inout [String: Entry], key: String, title: String, _ record: ConnectionRecord) {
        let current = table[key]
        table[key] = Entry(
            key: key, title: title, bytesIn: (current?.bytesIn ?? 0) + record.bytesIn,
            bytesOut: (current?.bytesOut ?? 0) + record.bytesOut, connectionCount: (current?.connectionCount ?? 0) + 1
        )
    }
}

/// Bağlantı kayıtlarını kapasiteyle tutar; süreç ve alan adına göre gruplar.
public struct ConnectionLog: Sendable, Equatable {
    public private(set) var records: [ConnectionRecord]
    public let capacity: Int

    public init(capacity: Int = 50_000) {
        self.capacity = max(100, capacity)
        records = []
    }

    public mutating func upsert(_ record: ConnectionRecord) {
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index] = record
        } else {
            records.append(record)
            if records.count > capacity { records.removeFirst(records.count - capacity) }
        }
    }

    public mutating func update(id: UUID, _ change: (inout ConnectionRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
    }

    public mutating func removeAll() { records.removeAll() }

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
