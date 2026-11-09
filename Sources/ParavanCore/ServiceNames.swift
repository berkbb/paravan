// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Bağlantı noktası → hizmet adı ("443/tcp" → "https"). Kaynak macOS'un IANA kaydından gelen `/etc/services`
/// dosyasıdır: hiçbir şey indirilmez ve dağıtılmaz.
public struct ServiceNames: Sendable {
    public let table: [String: String]

    public init(table: [String: String]) {
        self.table = table
    }

    /// `ad port/protokol [takma adlar] [# açıklama]` satırları; ilk ad kazanır.
    public init(parsing text: String) {
        var table: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let content = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let fields = content.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 2 else { continue }
            let pair = fields[1].split(separator: "/")
            guard pair.count == 2, let port = UInt16(pair[0]), ["tcp", "udp"].contains(pair[1].lowercased()) else { continue }
            let key = "\(port)/\(pair[1].lowercased())"
            if table[key] == nil { table[key] = String(fields[0]) }
        }
        self.table = table
    }

    public static let system: ServiceNames = {
        guard let text = try? String(contentsOfFile: "/etc/services", encoding: .utf8) else { return ServiceNames(table: [:]) }
        return ServiceNames(parsing: text)
    }()

    /// Protokol bilinmiyorsa önce TCP, sonra UDP denenir.
    public func name(port: UInt16?, ipProtocol: IPProtocol) -> String? {
        guard let port else { return nil }
        switch ipProtocol {
        case .udp: return table["\(port)/udp"]
        case .tcp: return table["\(port)/tcp"]
        default: return table["\(port)/tcp"] ?? table["\(port)/udp"]
        }
    }
}

/// Adresin ters DNS adı (PTR). Engelleyen bir çağrıdır; arka planda ve önbellekle kullanılır.
public enum ReverseDNS {
    public static func name(for address: String) -> String? {
        guard let value = IPAddress.parse(address) else { return nil }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let status: Int32
        if value.isIPv4 {
            var socket = sockaddr_in()
            socket.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            socket.sin_family = sa_family_t(AF_INET)
            guard inet_pton(AF_INET, address, &socket.sin_addr) == 1 else { return nil }
            status = withUnsafePointer(to: &socket) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD) }
            }
        } else {
            var socket = sockaddr_in6()
            socket.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            socket.sin6_family = sa_family_t(AF_INET6)
            guard inet_pton(AF_INET6, address, &socket.sin6_addr) == 1 else { return nil }
            status = withUnsafePointer(to: &socket) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in6>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD) }
            }
        }
        guard status == 0 else { return nil }
        let name = String(cString: host).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return name.isEmpty || name == address ? nil : name
    }
}
