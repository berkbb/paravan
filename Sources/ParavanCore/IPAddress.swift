// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// IPv4/IPv6 adresleri ve CIDR aralıkları; yerel ağ ve çoğa gönderim denetimleri.
public enum IPAddress {
    /// Ayrıştırılmış adres: 4 ya da 16 bayt.
    public struct Value: Hashable, Sendable {
        public let bytes: [UInt8]
        public var isIPv4: Bool { bytes.count == 4 }
        public var isIPv6: Bool { bytes.count == 16 }
    }

    /// CIDR aralığı: ağ adresi ve ön ek uzunluğu.
    public struct Range: Hashable, Sendable {
        public let network: Value
        public let prefix: Int

        public func contains(_ address: Value) -> Bool {
            guard address.bytes.count == network.bytes.count else {
                // IPv4 ile eşlenmiş IPv6 (::ffff:a.b.c.d) IPv4 aralığına da bakılır.
                if let mapped = IPAddress.ipv4(fromMapped: address) { return contains(mapped) }
                return false
            }
            var remaining = prefix
            for (lhs, rhs) in zip(address.bytes, network.bytes) {
                if remaining <= 0 { return true }
                let bits = min(8, remaining)
                let mask: UInt8 = bits == 8 ? 0xFF : UInt8(0xFF << (8 - bits) & 0xFF)
                if lhs & mask != rhs & mask { return false }
                remaining -= bits
            }
            return true
        }
    }

    public static func parse(_ text: String) -> Value? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        // Yalnızca adres karakterleri (ve arayüz son eki): denetim karakteri, boşluk ya da NUL taşıyan metin adres
        // sayılmaz (`inet_pton` NUL'da durur, son ek ise hiç denetlenmezdi).
        guard trimmed.utf8.allSatisfy({ byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 58 || byte == 46 || byte == 37 || byte == 95 || byte == 45
        }) else { return nil }
        var v4 = in_addr()
        if inet_pton(AF_INET, trimmed, &v4) == 1 {
            return Value(bytes: withUnsafeBytes(of: v4.s_addr) { Array($0) })
        }
        // Arayüz son eki ("fe80::1%en0") atılır.
        let bare = trimmed.split(separator: "%", maxSplits: 1).first.map(String.init) ?? trimmed
        var v6 = in6_addr()
        if inet_pton(AF_INET6, bare, &v6) == 1 {
            return Value(bytes: withUnsafeBytes(of: v6) { Array($0) })
        }
        return nil
    }

    /// Ayrıştırılmış adresin kurallı metni (`inet_ntop`; arayüz son eki yok). Ayrıcalıklı komutlara giden metin girdiden
    /// kopyalanmaz, bununla yeniden yazılır.
    public static func canonicalText(_ value: Value) -> String {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let result = value.bytes.withUnsafeBytes { inet_ntop(value.isIPv4 ? AF_INET : AF_INET6, $0.baseAddress, &buffer, socklen_t(buffer.count)) }
        return result == nil ? "" : String(cString: buffer)
    }

    public static func parseCIDR(_ text: String) -> Range? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let address = parse(String(parts[0])), let prefix = Int(parts[1]) else { return nil }
        guard prefix >= 0, prefix <= address.bytes.count * 8 else { return nil }
        return Range(network: address, prefix: prefix)
    }

    /// Başlangıç–bitiş adres aralığı ("10.0.0.5-10.0.0.90"); iki uç da dahildir ve aynı ailedendir.
    public struct Span: Hashable, Sendable {
        public let low: Value
        public let high: Value

        public func contains(_ address: Value) -> Bool {
            guard address.bytes.count == low.bytes.count else {
                if let mapped = IPAddress.ipv4(fromMapped: address) { return contains(mapped) }
                return false
            }
            return !address.bytes.lexicographicallyPrecedes(low.bytes) && !high.bytes.lexicographicallyPrecedes(address.bytes)
        }

        /// Kurallı metin: "düşük-yüksek".
        public var text: String { IPAddress.canonicalText(low) + "-" + IPAddress.canonicalText(high) }

        /// İki ucun ortak ön ek uzunluğu (bit): aralığı içeren en dar CIDR'in ön eki.
        public var commonPrefix: Int {
            var bits = 0
            for (a, b) in zip(low.bytes, high.bytes) {
                if a == b {
                    bits += 8
                } else {
                    bits += (a ^ b).leadingZeroBitCount
                    break
                }
            }
            return bits
        }
    }

    /// "a-b" ya da "a - b" biçimini okur; uçlar aynı aileden ve sıralı olmalıdır.
    public static func parseSpan(_ text: String) -> Span? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let low = parse(parts[0]), let high = parse(parts[1]), low.bytes.count == high.bytes.count,
              !high.bytes.lexicographicallyPrecedes(low.bytes) else { return nil }
        return Span(low: low, high: high)
    }

    /// CIDR aralığının son adresi.
    public static func lastAddress(of range: Range) -> Value {
        var bytes = range.network.bytes
        for index in bytes.indices {
            let bits = min(8, max(0, range.prefix - index * 8))
            let mask: UInt8 = bits == 8 ? 0xFF : UInt8(0xFF << (8 - bits) & 0xFF)
            bytes[index] = (bytes[index] & mask) | ~mask
        }
        return Value(bytes: bytes)
    }

    /// `::ffff:1.2.3.4` biçimindeki adresin IPv4 karşılığı.
    public static func ipv4(fromMapped value: Value) -> Value? {
        guard value.isIPv6, value.bytes[0..<10].allSatisfy({ $0 == 0 }), value.bytes[10] == 0xFF, value.bytes[11] == 0xFF else {
            return nil
        }
        return Value(bytes: Array(value.bytes[12..<16]))
    }

    /// Yerel ağ sayılan aralıklar (RFC 1918, bağlantı-yerel, geri döngü, CGNAT, ULA).
    public static let localRanges: [Range] = [
        "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "127.0.0.0/8", "100.64.0.0/10",
        "fc00::/7", "fe80::/10", "::1/128",
    ].compactMap(parseCIDR)

    /// Adres yerel ağda mı? `extra`: kullanıcının Ayarlar › Gelişmiş'te eklediği aralıklar.
    public static func isLocal(_ text: String, extra: [Range] = []) -> Bool {
        guard let value = parse(text) else { return false }
        return (localRanges + extra).contains { $0.contains(value) }
    }

    /// Yayın ya da çoğa gönderim adresi mi? Sınırlı yayın (255.255.255.255), yerel ağlardaki alt ağ yayını (son
    /// sekizlisi 255 olan özel adresler; ör. 192.168.1.255), IPv4 çoğa gönderim (224/4) ve IPv6 çoğa gönderim (ff00::/8).
    /// Herkese açık adreslerde .255 geçerli bir ana makine olabileceğinden yayın sayılmaz.
    public static func isBroadcastOrMulticast(_ text: String) -> Bool {
        guard let value = parse(text) else { return false }
        if value.isIPv4 {
            if value.bytes[0] >= 224 && value.bytes[0] <= 239 || value.bytes == [255, 255, 255, 255] { return true }
            return value.bytes[3] == 255 && localRanges.contains { $0.contains(value) }
        }
        return value.bytes[0] == 0xFF
    }

    /// Yayın adresi: 255.255.255.255 ya da yerel bir alt ağın .255 adresi (yalnızca IPv4).
    public static func isBroadcast(_ text: String) -> Bool {
        guard let value = parse(text), value.isIPv4 else { return false }
        return value.bytes == [255, 255, 255, 255] || (value.bytes[3] == 255 && localRanges.contains { $0.contains(value) })
    }

    /// Çoğa gönderim adresi: 224.0.0.0/4 ya da ff00::/8.
    public static func isMulticast(_ text: String) -> Bool {
        guard let value = parse(text) else { return false }
        return value.isIPv4 ? (value.bytes[0] >= 224 && value.bytes[0] <= 239) : value.bytes[0] == 0xFF
    }

    /// Bonjour (mDNS) grup adresi: 224.0.0.251 ya da ff0X::fb.
    public static func isBonjour(_ text: String) -> Bool {
        guard let value = parse(text) else { return false }
        if value.isIPv4 { return value.bytes == [224, 0, 0, 251] }
        return value.bytes[0] == 0xFF && value.bytes[1] & 0x0F == 0x02 && value.bytes[2..<15].allSatisfy { $0 == 0 } && value.bytes[15] == 0xFB
    }

    /// Kullanıcının yazdığı çok satırlı/virgüllü aralık listesini okur; geçersizler atlanır.
    public static func parseRangeList(_ text: String) -> [Range] {
        text.split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == ";" })
            .compactMap { item in
                let trimmed = item.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { return nil }
                if let range = parseCIDR(trimmed) { return range }
                if let address = parse(trimmed) { return Range(network: address, prefix: address.bytes.count * 8) }
                return nil
            }
    }
}
