// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import UniformTypeIdentifiers

/// Paravan'a özgü çözümlemeler: gözlem kipinde "gölge süzme", gözlemden kural önerileri ve bağlantı dışa aktarımı.
public enum Insights {
    // MARK: - Gölge süzme

    /// Gözlemlenen (gerçekte süzülmeyen) bir bağlantıya kurallar uygulansaydı ne olurdu? `.ask` → kip kararı.
    public static func shadowOutcome(for record: ConnectionRecord, rules: [Rule], engine: RuleEngine, mode: OperationMode, activeProfile: UUID?, now: Date = Date()) -> ConnectionRecord.Outcome {
        outcome(of: shadowVerdict(for: record, rules: rules, engine: engine, activeProfile: activeProfile, now: now), mode: mode)
    }

    /// Dizinli sürüm (büyük engel listelerinde).
    public static func shadowOutcome(for record: ConnectionRecord, index: RuleIndex, engine: RuleEngine, mode: OperationMode, activeProfile: UUID?, now: Date = Date()) -> ConnectionRecord.Outcome {
        outcome(of: engine.evaluate(flow(for: record), index: index, activeProfile: activeProfile, now: now), mode: mode)
    }

    public static func shadowVerdict(for record: ConnectionRecord, index: RuleIndex, engine: RuleEngine, activeProfile: UUID?, now: Date = Date()) -> Verdict {
        engine.evaluate(flow(for: record), index: index, activeProfile: activeProfile, now: now)
    }

    /// Kararın gölge sonucu: kural yoksa çalışma kipinin kararı.
    public static func outcome(of verdict: Verdict, mode: OperationMode) -> ConnectionRecord.Outcome {
        switch verdict {
        case .allow: return .allowed
        case .deny: return .denied
        case .ask: return mode == .silentDeny ? .denied : mode == .alert ? .pending : .allowed
        }
    }

    /// Kayda kurallar uygulansaydı kural motorunun kararı (kararı veren kuralın kimliğiyle).
    public static func shadowVerdict(for record: ConnectionRecord, rules: [Rule], engine: RuleEngine, activeProfile: UUID?, now: Date = Date()) -> Verdict {
        engine.evaluate(flow(for: record), rules: rules, activeProfile: activeProfile, now: now)
    }

    /// Kayıttan kural motorunun beklediği akış.
    public static func flow(for record: ConnectionRecord) -> FlowDescriptor {
        FlowDescriptor(
            id: record.id, process: record.process, pid: record.pid, direction: record.direction, ipProtocol: record.ipProtocol,
            remoteHost: record.remoteHost, remoteAddress: record.remoteAddress, remotePort: record.remotePort, localPort: record.localPort,
            date: record.startedAt, via: record.via, user: record.user
        )
    }

    // MARK: - Öneriler

    /// Hiçbir kuralı olmayan bir süreç ve gözlemlenen alan adları.
    public struct Suggestion: Identifiable, Equatable, Sendable {
        public var id: String { process.matchKey }
        public let process: ProcessIdentity
        public let connectionCount: Int
        public let bytes: Int64
        /// En sık görülen alan adları (çok → az).
        public let domains: [String]
        public let lastSeen: Date
    }

    /// Önerileri alan adına göre toplar: her alan adı ve ona bağlanan süreçlerin önerileri (çok süreçli önce, sonra ada göre).
    public static func groupByDomain(_ suggestions: [Suggestion]) -> [(domain: String, suggestions: [Suggestion])] {
        var groups: [String: [Suggestion]] = [:]
        for suggestion in suggestions {
            for domain in suggestion.domains where DomainName.isValid(domain) && IPAddress.parse(domain) == nil {
                groups[domain, default: []].append(suggestion)
            }
        }
        return groups.map { (domain: $0.key, suggestions: $0.value) }
            .sorted { $0.suggestions.count != $1.suggestions.count ? $0.suggestions.count > $1.suggestions.count : $0.domain < $1.domain }
    }

    /// İzleyicide görülen ama hiçbir kuralın (fabrika kuralları dışında) kapsamadığı süreçler.
    public static func suggestions(records: [ConnectionRecord], rules: [Rule], limitDomains: Int = 5, extraLocalRanges: [IPAddress.Range] = []) -> [Suggestion] {
        let covered = Set(rules.filter { $0.origin != .factory && !$0.process.isAnyProcess && !$0.process.isAnyAppleProcess }.map(\.process.matchKey))
        var groups: [String: (process: ProcessIdentity, count: Int, bytes: Int64, domains: [String: Int], last: Date)] = [:]
        for record in records where !record.process.isAppleSystem && !covered.contains(record.process.matchKey) && !IPAddress.isLocal(record.remoteAddress, extra: extraLocalRanges) {
            var group = groups[record.process.matchKey] ?? (record.process, 0, 0, [:], .distantPast)
            group.count += 1
            group.bytes += record.totalBytes
            group.domains[record.domain, default: 0] += 1
            group.last = max(group.last, record.endedAt ?? record.startedAt)
            groups[record.process.matchKey] = group
        }
        return groups.values.map { group in
            Suggestion(
                process: group.process, connectionCount: group.count, bytes: group.bytes,
                domains: group.domains.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(limitDomains).map(\.key),
                lastSeen: group.last
            )
        }
        .sorted { ($0.connectionCount, $0.bytes) > ($1.connectionCount, $1.bytes) }
    }

    // MARK: - Dışa aktarma

    /// Bağlantı kayıtlarını CSV'ye yazar (RFC 4180: tırnak içinde, tırnaklar çiftlenir).
    public static func csv(_ records: [ConnectionRecord], countryOf: ((ConnectionRecord) -> String?)? = nil) -> String {
        let formatter = ISO8601DateFormatter()
        var lines = ["started,ended,process,path,pid,direction,protocol,host,address,port,country,sent_bytes,received_bytes,outcome,tcp_state"]
        for record in records {
            // Sayı sütunları (pid, kapı, baytlar) olduğu gibi yazılır; metin sütunları `escape` ile etkisizleştirilir.
            let fields: [String] = [
                escape(formatter.string(from: record.startedAt)), escape(record.endedAt.map(formatter.string(from:)) ?? ""),
                escape(record.process.displayName), escape(record.process.path), String(record.pid), escape(record.direction.rawValue),
                escape(record.ipProtocol.shortName), escape(record.remoteHost ?? ""), escape(record.remoteAddress),
                record.remotePort.map(String.init) ?? "", escape(countryOf?(record) ?? ""), String(record.bytesOut), String(record.bytesIn),
                escape(record.outcome.rawValue), escape(record.tcpState ?? ""),
            ]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Bağlantı kayıtlarını JSON'a yazar: CSV ile aynı 15 alan ve aynı başlık adları, kayıt başına bir nesne.
    /// Eksik değerler `null` olur (anahtar her zaman vardır). Metin olduğu gibi yazılır: CSV'nin formül
    /// etkisizleştirmesi (`escape`) burada uygulanmaz, tek kaçış JSON'un kendi kaçışıdır.
    /// Çıktı belirlidir: girintili, anahtarlar sıralı, eğik çizgi kaçışsız, UTF-8, sonda satır sonu.
    public static func json(_ records: [ConnectionRecord], countryOf: ((ConnectionRecord) -> String?)? = nil) throws -> Data {
        let formatter = ISO8601DateFormatter()
        let objects: [[String: Any]] = records.map { record in
            [
                "started": formatter.string(from: record.startedAt),
                "ended": record.endedAt.map(formatter.string(from:)) ?? NSNull(),
                "process": record.process.displayName,
                "path": record.process.path,
                "pid": Int(record.pid),
                "direction": record.direction.rawValue,
                "protocol": record.ipProtocol.shortName,
                "host": record.remoteHost ?? NSNull(),
                "address": record.remoteAddress,
                "port": record.remotePort.map { Int($0) } ?? NSNull(),
                "country": countryOf?(record) ?? NSNull(),
                "sent_bytes": record.bytesOut,
                "received_bytes": record.bytesIn,
                "outcome": record.outcome.rawValue,
                "tcp_state": record.tcpState ?? NSNull(),
            ]
        }
        var data = try JSONSerialization.data(withJSONObject: objects, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        return data
    }

    /// Metin alanını CSV'ye hazırlar. Süreç ve ana makine adları dışarıdan gelir:
    /// - Satır sonu (tek `Character` sayılan CRLF dahil), virgül ya da tırnak içeren alan tırnağa alınır.
    /// - `=`, `+`, `-`, `@`, sekme ya da satır başı ile başlayan alan hesap tablosunda formül sayılır; başına kesme imi
    ///   konur ve tırnağa alınır, böylece metin olarak kalır.
    static func escape(_ field: String) -> String {
        var text = field
        var quoted = text.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline })
        if let first = text.unicodeScalars.first, ["=", "+", "-", "@", "\t", "\r"].contains(first) {
            text = "'" + text
            quoted = true
        }
        guard quoted else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// Bağlantı dışa aktarmasının dosya biçimi.
public enum ConnectionExportFormat: Sendable {
    case csv, json

    /// Kaydetme panelinde seçilen türden belirlenir; tür belirsizse dosya uzantısı (`.json` JSON, gerisi CSV) karar verir.
    public static func resolve(contentType: UTType?, url: URL) -> ConnectionExportFormat {
        if let contentType {
            if contentType.conforms(to: .json) { return .json }
            if contentType.conforms(to: .commaSeparatedText) { return .csv }
        }
        return url.pathExtension.lowercased() == "json" ? .json : .csv
    }
}
