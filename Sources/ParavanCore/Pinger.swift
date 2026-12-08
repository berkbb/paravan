// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Bir adrese gecikme ölçümü (ICMP yankı). macOS'un yetkisiz ICMP soketi (`SOCK_DGRAM` + `IPPROTO_ICMP`) kullanılır;
/// root gerekmez. Yalnızca kullanıcı isteyince çağrılır, engelleyen bir çağrıdır (arka planda çalıştırılmalıdır).
public enum Pinger {
    public enum Failure: Error, Equatable, Sendable {
        case invalidAddress, socket(Int32), noReply
    }

    /// `count` yankının ortalaması (milisaniye). Her yankı en çok `timeout` bekler, bütün ölçüm en çok
    /// `count × timeout` sürer: eşleşmeyen ICMP paketleri bekleme süresini yeniden başlatmaz.
    public static func measure(_ address: String, count: Int = 3, timeout: TimeInterval = 2) -> Result<Double, Failure> {
        guard let value = IPAddress.parse(address) else { return .failure(.invalidAddress) }
        let target = IPAddress.ipv4(fromMapped: value) ?? value
        let isV4 = target.isIPv4
        let fd = socket(isV4 ? AF_INET : AF_INET6, SOCK_DGRAM, isV4 ? IPPROTO_ICMP : IPPROTO_ICMPV6)
        guard fd >= 0 else { return .failure(.socket(errno)) }
        defer { close(fd) }
        let deadline = DispatchTime.now() + timeout * Double(max(1, count))

        var storage = sockaddr_storage()
        let length: socklen_t
        if isV4 {
            var sin = sockaddr_in()
            sin.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sin.sin_family = sa_family_t(AF_INET)
            sin.sin_addr = in_addr(s_addr: target.bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            withUnsafeBytes(of: sin) { raw in withUnsafeMutableBytes(of: &storage) { $0.copyMemory(from: raw) } }
            length = socklen_t(MemoryLayout<sockaddr_in>.size)
        } else {
            var sin6 = sockaddr_in6()
            sin6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            sin6.sin6_family = sa_family_t(AF_INET6)
            withUnsafeMutableBytes(of: &sin6.sin6_addr) { $0.copyBytes(from: target.bytes) }
            withUnsafeBytes(of: sin6) { raw in withUnsafeMutableBytes(of: &storage) { $0.copyMemory(from: raw) } }
            length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        }

        let identifier = UInt16(truncatingIfNeeded: getpid())
        var total = 0.0
        var received = 0
        for sequence in 0..<UInt16(max(1, count)) {
            guard DispatchTime.now() < deadline else { break }
            let packet = echoRequest(identifier: identifier, sequence: sequence, ipv6: !isV4)
            let start = DispatchTime.now()
            let sent = packet.withUnsafeBytes { bytes in
                withUnsafePointer(to: &storage) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, bytes.baseAddress, bytes.count, 0, $0, length) }
                }
            }
            guard sent == packet.count else { continue }
            var buffer = [UInt8](repeating: 0, count: 1500)
            // Bu yankının son anı gönderimde bir kez belirlenir; eşleşmeyen paketler onu ertelemez.
            let replied = awaitReply(until: min(start + timeout, deadline), receive: { remaining in
                var tv = timeval(tv_sec: Int(remaining), tv_usec: Int32((remaining - floor(remaining)) * 1_000_000))
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                let count = recv(fd, &buffer, buffer.count, 0)
                return count > 0 ? Array(buffer.prefix(count)) : nil // zaman aşımı
            }, isReply: { isEchoReply($0, sequence: sequence, ipv6: !isV4) })
            if replied {
                total += Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
                received += 1
            }
        }
        return received > 0 ? .success(total / Double(received)) : .failure(.noReply)
    }

    /// Eşleşen yanıt gelene ya da `deadline` geçene dek paket alır. `receive` kalan süreyle (saniye) çağrılır ve zaman
    /// aşımında nil döndürür; kalan süre her turda son andan yeniden hesaplanır (en az 1 ms: sıfır süre soketi süresiz
    /// bekletirdi).
    static func awaitReply(until deadline: DispatchTime, receive: (TimeInterval) -> [UInt8]?, isReply: ([UInt8]) -> Bool) -> Bool {
        while true {
            let now = DispatchTime.now()
            guard now < deadline else { return false }
            let remaining = max(0.001, Double(deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000_000)
            guard let packet = receive(remaining) else { return false }
            if isReply(packet) { return true }
        }
    }

    /// Yankı isteği: tür (8 ya da IPv6'da 128), kod 0, sağlama, kimlik, sıra, 8 bayt yük.
    static func echoRequest(identifier: UInt16, sequence: UInt16, ipv6: Bool) -> [UInt8] {
        var packet: [UInt8] = [ipv6 ? 128 : 8, 0, 0, 0, UInt8(identifier >> 8), UInt8(identifier & 0xFF), UInt8(sequence >> 8), UInt8(sequence & 0xFF)]
        packet += Array(repeating: 0x50, count: 8)
        if !ipv6 { // IPv6'da sağlamayı çekirdek hesaplar.
            let sum = checksum(packet)
            packet[2] = UInt8(sum >> 8)
            packet[3] = UInt8(sum & 0xFF)
        }
        return packet
    }

    /// Gelen veri IPv4'te IP üstbilgisiyle başlar; yankı yanıtı (tür 0 / 129) ve aynı sıra numarası aranır.
    static func isEchoReply(_ bytes: [UInt8], sequence: UInt16, ipv6: Bool) -> Bool {
        var icmp = bytes[...]
        if !ipv6, let first = bytes.first, first >> 4 == 4 { icmp = bytes.dropFirst(Int(first & 0x0F) * 4) }
        guard icmp.count >= 8 else { return false }
        let start = icmp.startIndex
        let type = icmp[start]
        let replySequence = UInt16(icmp[start + 6]) << 8 | UInt16(icmp[start + 7])
        return type == (ipv6 ? 129 : 0) && replySequence == sequence
    }

    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var index = 0
        while index + 1 < bytes.count {
            sum += UInt32(bytes[index]) << 8 | UInt32(bytes[index + 1])
            index += 2
        }
        if index < bytes.count { sum += UInt32(bytes[index]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return ~UInt16(sum)
    }
}
