// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// IANA'nın özel amaçlı adres kayıtlarındaki aralıklar (RFC 6890 ve ilgili RFC'ler): adresin internette yönlendirilen
/// olağan bir adres değil, ne tür bir adres olduğu. "Belgelendirme", "deneme" ve "ayrılmış" aralıklar internette
/// görülmemelidir; bunlara giden bağlantı ipucu olarak işaretlenir.
public enum AddressKind: String, CaseIterable, Sendable {
    case thisNetwork, privateUse, carrierGradeNAT, loopback, linkLocal, protocolAssignments, documentation, benchmarking
    case multicast, reserved, broadcast, unspecified, ipv4Mapped, nat64, discardOnly, orchid, uniqueLocal, siteLocal

    /// İnternette görülmemesi gereken türler.
    public var isUnusual: Bool {
        [.thisNetwork, .documentation, .benchmarking, .reserved, .discardOnly, .orchid, .siteLocal, .unspecified].contains(self)
    }

    static let table: [(cidr: String, kind: AddressKind)] = [
        ("0.0.0.0/8", .thisNetwork), ("10.0.0.0/8", .privateUse), ("100.64.0.0/10", .carrierGradeNAT), ("127.0.0.0/8", .loopback),
        ("169.254.0.0/16", .linkLocal), ("172.16.0.0/12", .privateUse), ("192.0.0.0/24", .protocolAssignments),
        ("192.0.2.0/24", .documentation), ("192.168.0.0/16", .privateUse), ("198.18.0.0/15", .benchmarking),
        ("198.51.100.0/24", .documentation), ("203.0.113.0/24", .documentation), ("224.0.0.0/4", .multicast),
        ("255.255.255.255/32", .broadcast), ("240.0.0.0/4", .reserved),
        ("::/128", .unspecified), ("::1/128", .loopback), ("::ffff:0:0/96", .ipv4Mapped), ("64:ff9b::/96", .nat64),
        ("100::/64", .discardOnly), ("2001:10::/28", .orchid), ("2001:db8::/32", .documentation), ("fc00::/7", .uniqueLocal),
        ("fe80::/10", .linkLocal), ("fec0::/10", .siteLocal), ("ff00::/8", .multicast),
    ]

    static let ranges: [(range: IPAddress.Range, cidr: String, kind: AddressKind)] = table.compactMap { entry in
        IPAddress.parseCIDR(entry.cidr).map { ($0, entry.cidr, entry.kind) }
    }

    /// Adresin türü ve aralığı (en dar eşleşme); olağan bir internet adresiyse nil.
    public static func classify(_ address: String) -> (kind: AddressKind, range: String)? {
        guard let value = IPAddress.parse(address) else { return nil }
        let best = ranges.filter { $0.range.network.bytes.count == value.bytes.count && $0.range.contains(value) }.max { $0.range.prefix < $1.range.prefix }
        return best.map { ($0.kind, $0.cidr) }
    }
}
