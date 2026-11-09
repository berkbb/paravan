// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// `netstat -rn` yönlendirme tablosu: bir adrese giden trafiğin hangi ağ arayüzünden (en1, utun0 …) çıktığı en uzun
/// ön ek eşleşmesiyle bulunur.
public struct RouteTable: Sendable, Equatable {
    public struct Route: Sendable, Equatable {
        public var range: IPAddress.Range
        public var interface: String
    }

    public var routes: [Route]

    public init(routes: [Route] = []) {
        self.routes = routes
    }

    /// `netstat -rn -f inet` ve `-f inet6` çıktıları (birleştirilmiş olabilir).
    public init(parsing text: String) {
        var routes: [Route] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard fields.count >= 4, let interface = fields.dropFirst(3).first(where: Self.looksLikeInterface) else { continue }
            guard let range = Self.range(fields[0], ipv6Hint: fields[1].contains(":") || fields[0].contains(":")) else { continue }
            routes.append(Route(range: range, interface: interface))
        }
        self.routes = routes
    }

    static func looksLikeInterface(_ field: String) -> Bool {
        guard let first = field.first, first.isLetter, field.last?.isNumber == true else { return false }
        return field.allSatisfy { $0.isLetter || $0.isNumber } && field.count <= 12
    }

    /// "default", "127", "192.168.50", "192.168.50.1/32", "224.0.0/4", "fe80::%lo0/64", "::1".
    static func range(_ destination: String, ipv6Hint: Bool) -> IPAddress.Range? {
        if destination == "default" {
            return ipv6Hint ? IPAddress.parseCIDR("::/0") : IPAddress.parseCIDR("0.0.0.0/0")
        }
        var text = destination
        var prefix: Int?
        if let slash = text.firstIndex(of: "/") {
            prefix = Int(text[text.index(after: slash)...])
            text = String(text[..<slash])
        }
        if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
        if text.contains(":") {
            guard let value = IPAddress.parse(text) else { return nil }
            return IPAddress.parseCIDR(text + "/" + String(prefix ?? 128)).map { _ in IPAddress.Range(network: value, prefix: prefix ?? 128) }
        }
        // Kısaltılmış IPv4: eksik sekizliler sıfırdır; ön ek yoksa verilen sekizlik sayısından gelir (sınıflı).
        let octets = text.split(separator: ".")
        guard (1...4).contains(octets.count), octets.allSatisfy({ UInt8($0) != nil }) else { return nil }
        let padded = octets.map(String.init) + Array(repeating: "0", count: 4 - octets.count)
        guard let value = IPAddress.parse(padded.joined(separator: ".")) else { return nil }
        return IPAddress.Range(network: value, prefix: prefix ?? octets.count * 8)
    }

    /// Adresin çıktığı arayüz (en uzun ön ek; eşitse ilk satır).
    public func interface(for address: String) -> String? {
        guard let value = IPAddress.parse(address) else { return nil }
        let target = IPAddress.ipv4(fromMapped: value) ?? value
        var best: Route?
        for route in routes where route.range.network.bytes.count == target.bytes.count && route.range.contains(target) {
            if best.map({ route.range.prefix > $0.range.prefix }) ?? true { best = route }
        }
        return best?.interface
    }
}

/// `arp -an` çıktısı: yerel ağdaki aygıtların IP → MAC adresi. macOS ayrıcalıksız süreçlere MAC adreslerini
/// gizleyebilir; gizlenmiş ("tamamlanmamış" ya da sıfırlanmış) adresler atlanır.
public enum ArpTable {
    public static func parse(_ text: String) -> [String: String] {
        var table: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            // "? (192.168.1.1) at 3c:22:fb:1:2:3 on en0 ifscope [ethernet]"
            guard let open = line.firstIndex(of: "("), let close = line.firstIndex(of: ")"), open < close else { continue }
            let address = String(line[line.index(after: open)..<close])
            let rest = line[line.index(after: close)...].split(separator: " ")
            guard rest.count >= 2, rest[0] == "at", IPAddress.parse(address) != nil else { continue }
            let mac = normalizedMAC(String(rest[1]))
            guard let mac else { continue }
            table[address] = mac
        }
        return table
    }

    /// "3c:22:fb:1:2:3" → "3c:22:fb:01:02:03"; gizlenmiş ya da geçersiz adresler nil.
    public static func normalizedMAC(_ text: String) -> String? {
        let parts = text.split(separator: ":")
        guard parts.count == 6, parts.allSatisfy({ (1...2).contains($0.count) && UInt8($0, radix: 16) != nil }) else { return nil }
        let bytes = parts.compactMap { UInt8($0, radix: 16) }
        guard bytes.dropFirst().contains(where: { $0 != 0 }), bytes != [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF] else { return nil }
        return bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
    }
}

/// Yerel ağda görülen bir aygıt: bağlantılardan ve ARP tablosundan.
public struct LocalDevice: Identifiable, Equatable, Sendable {
    public var id: String { address }
    public var address: String
    public var mac: String?
    public var connections: Int
    public var bytes: Int64
    public var processes: [String]
    public var lastSeen: Date?

    /// Yerel ağdaki karşı uçlar (geri döngü, çoğa gönderim ve yayın hariç) ve ARP'taki aygıtlar, son görülene göre.
    public static func collect(records: [ConnectionRecord], arp: [String: String], extraLocal: [IPAddress.Range] = [], name: (ProcessIdentity) -> String) -> [LocalDevice] {
        var devices: [String: LocalDevice] = [:]
        for record in records {
            let address = record.remoteAddress
            guard IPAddress.isLocal(address, extra: extraLocal), !IPAddress.isBroadcastOrMulticast(address), !isLoopback(address) else { continue }
            var device = devices[address] ?? LocalDevice(address: address, mac: arp[address], connections: 0, bytes: 0, processes: [], lastSeen: nil)
            device.connections += 1
            device.bytes += record.bytesIn + record.bytesOut
            let process = name(record.process)
            if !device.processes.contains(process) { device.processes.append(process) }
            let seen = record.endedAt ?? record.startedAt
            device.lastSeen = max(device.lastSeen ?? seen, seen)
            devices[address] = device
        }
        for (address, mac) in arp where devices[address] == nil && !IPAddress.isBroadcastOrMulticast(address) {
            devices[address] = LocalDevice(address: address, mac: mac, connections: 0, bytes: 0, processes: [], lastSeen: nil)
        }
        return devices.values.sorted { ($0.lastSeen ?? .distantPast, $1.address) > ($1.lastSeen ?? .distantPast, $0.address) }
    }

    static func isLoopback(_ address: String) -> Bool {
        address.hasPrefix("127.") || address == "::1"
    }
}
