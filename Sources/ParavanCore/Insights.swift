// SPDX-License-Identifier: GPL-3.0-only
import Foundation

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
        var lines = ["started,ended,process,path,pid,direction,protocol,host,address,port,country,sent_bytes,received_bytes,outcome"]
        for record in records {
            let fields: [String] = [
                formatter.string(from: record.startedAt), record.endedAt.map(formatter.string(from:)) ?? "", record.process.displayName,
                record.process.path, String(record.pid), record.direction.rawValue, record.ipProtocol.shortName, record.remoteHost ?? "",
                record.remoteAddress, record.remotePort.map(String.init) ?? "", countryOf?(record) ?? "", String(record.bytesOut),
                String(record.bytesIn), record.outcome.rawValue,
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
