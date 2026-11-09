// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Paravan'ın gördüğü bağlantıları IPFIX (RFC 7011) iletilerine çevirir: süreç adı, kullanıcı, sunucu adı ve karar
/// dahil, yalnızca IANA'nın standart bilgi öğeleriyle (kurumsal numara gerekmez). İletiler MTU altında tutulur;
/// şablonlar ilk iletide ve belirli aralıklarla yeniden gönderilir (UDP'de kaybolabilirler).
public struct IPFIXExportRecord: Equatable, Sendable {
    public var localAddress: String
    public var remoteAddress: String
    public var localPort: UInt16
    public var remotePort: UInt16
    public var ipProtocol: IPProtocol
    public var outgoing: Bool
    public var bytesSent: UInt64
    public var bytesReceived: UInt64
    public var start: Date
    public var end: Date
    public var denied: Bool
    public var application: String
    public var user: String
    public var host: String

    public init(
        localAddress: String, remoteAddress: String, localPort: UInt16, remotePort: UInt16, ipProtocol: IPProtocol, outgoing: Bool,
        bytesSent: UInt64, bytesReceived: UInt64, start: Date, end: Date, denied: Bool, application: String, user: String, host: String
    ) {
        self.localAddress = localAddress
        self.remoteAddress = remoteAddress
        self.localPort = localPort
        self.remotePort = remotePort
        self.ipProtocol = ipProtocol
        self.outgoing = outgoing
        self.bytesSent = bytesSent
        self.bytesReceived = bytesReceived
        self.start = start
        self.end = end
        self.denied = denied
        self.application = application
        self.user = user
        self.host = host
    }
}

public enum IPFIXEncoder {
    public static let ipv4Template: UInt16 = 256
    public static let ipv6Template: UInt16 = 257
    public static let maximumMessageSize = 1_400

    /// (IE kimliği, uzunluk); 0xFFFF değişken uzunluk.
    static func fields(ipv6: Bool) -> [(UInt16, UInt16)] {
        [
            (ipv6 ? 27 : 8, ipv6 ? 16 : 4), // sourceIPv{4,6}Address: bu Mac
            (ipv6 ? 28 : 12, ipv6 ? 16 : 4), // destinationIPv{4,6}Address: karşı uç
            (7, 2), (11, 2), (4, 1), // sourceTransportPort, destinationTransportPort, protocolIdentifier
            (61, 1), // flowDirection: 0 gelen, 1 giden
            (231, 8), (232, 8), // initiatorOctets (bu Mac'in gönderdiği), responderOctets (aldığı)
            (152, 8), (153, 8), // flowStartMilliseconds, flowEndMilliseconds
            (233, 1), // firewallEvent: 1 oluşturuldu, 3 reddedildi
            (96, 0xFFFF), (371, 0xFFFF), (460, 0xFFFF), // applicationName, userName, httpRequestHost
        ]
    }

    static func templateSet() -> [UInt8] {
        var body: [UInt8] = []
        for (id, ipv6) in [(ipv4Template, false), (ipv6Template, true)] {
            let list = fields(ipv6: ipv6)
            body += be16(Int(id)) + be16(list.count)
            for (element, length) in list { body += be16(Int(element)) + be16(Int(length)) }
        }
        return be16(2) + be16(4 + body.count) + body
    }

    static func encode(_ record: IPFIXExportRecord, ipv6: Bool) -> [UInt8]? {
        guard let local = IPAddress.parse(record.localAddress), let remote = IPAddress.parse(record.remoteAddress),
              local.isIPv6 == ipv6, remote.isIPv6 == ipv6 else { return nil }
        var bytes = local.bytes + remote.bytes
        bytes += be16(Int(record.localPort)) + be16(Int(record.remotePort)) + [UInt8(clamping: max(0, record.ipProtocol.rawValue))]
        bytes += [record.outgoing ? 1 : 0]
        bytes += be64(record.bytesSent) + be64(record.bytesReceived)
        bytes += be64(UInt64(max(0, record.start.timeIntervalSince1970 * 1000))) + be64(UInt64(max(0, record.end.timeIntervalSince1970 * 1000)))
        bytes += [record.denied ? 3 : 1]
        for text in [record.application, record.user, record.host] { bytes += variable(text) }
        return bytes
    }

    /// Değişken uzunluklu metin (RFC 7011 §7): 255'ten kısaysa tek bayt uzunluk, değilse 255 + iki bayt.
    static func variable(_ text: String) -> [UInt8] {
        let utf8 = Array(text.utf8.prefix(1_000))
        return utf8.count < 255 ? [UInt8(utf8.count)] + utf8 : [255] + be16(utf8.count) + utf8
    }

    /// Kayıtları iletilere böler. `sequence`: bu oturumda daha önce gönderilen veri kaydı sayısı (her iletide artar).
    public static func messages(
        for records: [IPFIXExportRecord], exportTime: Date, sequence: UInt32, domain: UInt32 = 1, includeTemplates: Bool
    ) -> (messages: [Data], sent: UInt32) {
        var messages: [Data] = []
        var sent = sequence
        var pendingTemplates = includeTemplates
        var groups: [(UInt16, [[UInt8]])] = []
        let v4 = records.compactMap { encode($0, ipv6: false) }, v6 = records.compactMap { encode($0, ipv6: true) }
        if !v4.isEmpty { groups.append((ipv4Template, v4)) }
        if !v6.isEmpty { groups.append((ipv6Template, v6)) }
        if groups.isEmpty, includeTemplates { groups.append((ipv4Template, [])) }
        for (template, encoded) in groups {
            var index = 0
            repeat {
                var sets: [UInt8] = pendingTemplates ? templateSet() : []
                pendingTemplates = false
                var data: [UInt8] = []
                var count = 0
                while index < encoded.count, 16 + sets.count + 4 + data.count + encoded[index].count <= maximumMessageSize || count == 0 {
                    data += encoded[index]
                    index += 1
                    count += 1
                }
                if count > 0 { sets += be16(Int(template)) + be16(4 + data.count) + data }
                guard !sets.isEmpty else { break }
                let header = be16(10) + be16(16 + sets.count) + be32(UInt32(max(0, exportTime.timeIntervalSince1970))) + be32(sent) + be32(domain)
                messages.append(Data(header + sets))
                sent &+= UInt32(count)
            } while index < encoded.count
        }
        return (messages, sent)
    }

    static func be16(_ value: Int) -> [UInt8] { [UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
    static func be32(_ value: UInt32) -> [UInt8] { [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
    static func be64(_ value: UInt64) -> [UInt8] { be32(UInt32(value >> 32)) + be32(UInt32(value & 0xFFFF_FFFF)) }
}
