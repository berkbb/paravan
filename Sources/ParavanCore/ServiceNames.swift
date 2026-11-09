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

/// Hizmetin genel amacı (web, e-posta, sohbet …). Eşleme `Resources/ServiceCategories.tsv` dosyasındadır (Sniffnet'ten,
/// MIT lisanslı; bkz. THIRD_PARTY_NOTICES.md).
public enum ServiceCategory: String, CaseIterable, Sendable, Codable {
    case web, email, chat, media, files, storage, database, remote, management, discovery, network, vpn, identity
    case printing, gaming, security, development, middleware, licensing, industrial

    public static let fileName = "ServiceCategories"

    /// `ad<TAB>kategori` satırları; `#` ile başlayanlar açıklamadır. Hizmet adı küçük harfe çevrilir.
    public static func parse(_ text: String) -> [String: ServiceCategory] {
        var table: [String: ServiceCategory] = [:]
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t")
            guard fields.count == 2, let category = ServiceCategory(rawValue: String(fields[1])) else { continue }
            table[fields[0].lowercased()] = category
        }
        return table
    }

    /// Paketteki (ya da paketlenmemiş çalıştırmada depodaki) tablo.
    public static let table: [String: ServiceCategory] = {
        let url = Bundle.main.url(forResource: fileName, withExtension: "tsv")
            ?? StringTable.sourceResources.appendingPathComponent(fileName + ".tsv")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        return parse(text)
    }()

    public static func category(of service: String?) -> ServiceCategory? {
        service.flatMap { table[$0.lowercased()] }
    }

    /// SF Symbols simgesi.
    public var systemImage: String {
        switch self {
        case .web: "globe"
        case .email: "envelope"
        case .chat: "bubble.left.and.bubble.right"
        case .media: "play.rectangle"
        case .files: "doc.on.doc"
        case .storage: "externaldrive"
        case .database: "cylinder.split.1x2"
        case .remote: "display.2"
        case .management: "gearshape.2"
        case .discovery: "dot.radiowaves.left.and.right"
        case .network: "network"
        case .vpn: "lock.shield"
        case .identity: "person.badge.key"
        case .printing: "printer"
        case .gaming: "gamecontroller"
        case .security: "checkmark.shield"
        case .development: "hammer"
        case .middleware: "square.stack.3d.up"
        case .licensing: "key"
        case .industrial: "gearshape.arrow.triangle.2.circlepath"
        }
    }
}
