// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Yalnızca işaretleyen listelerin (`Blocklist.isWatchlist`) açık girdilerinden hızlı eşleştirici: alan adları ve ana
/// makineler kümede, adresler ve aralıklar listede. Kurallar süzgece katılmaz (kapalı tutulur); burada yalnızca
/// "bu bağlantı izlenen bir listede mi?" sorusu yanıtlanır.
public struct Watchlist: Sendable {
    public private(set) var domains: [String: UUID] = [:]
    public private(set) var hosts: [String: UUID] = [:]
    public private(set) var ranges: [(range: IPAddress.Range, list: UUID)] = []

    public init(blocklists: [Blocklist], rules: [Rule]) {
        let active = Dictionary(uniqueKeysWithValues: blocklists.filter { $0.isWatchlist && $0.isEnabled }.map { ($0.id, Set($0.disabledEntries)) })
        guard !active.isEmpty else { return }
        for rule in rules {
            guard let list = rule.groupID, let disabled = active[list], !disabled.contains(Blocklist.entryKey(of: rule) ?? "") else { continue }
            switch rule.remote {
            case .domain(let name): domains[name.lowercased()] = list
            case .host(let name): hosts[name.lowercased()] = list
            case .address(let text): if let value = IPAddress.parse(text) { ranges.append((IPAddress.Range(network: value, prefix: value.isIPv4 ? 32 : 128), list)) }
            case .addressRange(let text): if let range = IPAddress.parseCIDR(text) { ranges.append((range, list)) }
            default: continue
            }
        }
    }

    public var isEmpty: Bool { domains.isEmpty && hosts.isEmpty && ranges.isEmpty }

    /// Eşleşen listenin kimliği.
    public func match(host: String?, address: String) -> UUID? {
        if let host = host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) {
            if let list = hosts[host] { return list }
            var labels = host.split(separator: ".")
            while !labels.isEmpty {
                if let list = domains[labels.joined(separator: ".")] { return list }
                labels.removeFirst()
            }
        }
        guard !ranges.isEmpty, let value = IPAddress.parse(address) else { return nil }
        return ranges.first { $0.range.contains(value) }?.list
    }
}
