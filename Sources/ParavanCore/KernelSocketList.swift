// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Çekirdeğin yuva listesi: `net.inet.tcp.pcblist_n` ve `net.inet.udp.pcblist_n` sysctl'leri her yuvayı, sahibi süreci
/// (pid, uid), TCP durumunu ve yuva başına alınan/gönderilen bayt ve paket sayaçlarını verir. Alt süreç yok: `lsof` ve
/// `nettop` yerine saniyede bir, mikrosaniyeler içinde okunur.
///
/// Kayıt yapıları XNU'nun özel başlıklarındandır (`bsd/sys/socketvar.h`, `bsd/netinet/in_pcb.h`, `tcp_var.h`) ve SDK'da
/// yoktur; bayt konumlarıyla okunur. XNU bu yapıları `#pragma pack(4)` ile yazar: 8 baytlık alanlar 4 bayta hizalıdır
/// (konumlar 2026-11-10'da macOS 27'de ham kayıtlardan doğrulandı). Her kayıt kendi uzunluğunu taşır: beklenenden kısa
/// bir kayıt görülürse yerleşim değişmiş demektir ve okuyucu nil döndürür (uygulama `lsof`a döner). Kum havuzundaki
/// süreçlere liste boş gelir.
public enum KernelSocketList {
    /// XNU `XSO_*` kayıt türleri.
    static let kindSocket: UInt32 = 0x001
    static let kindReceiveBuffer: UInt32 = 0x002
    static let kindSendBuffer: UInt32 = 0x004
    static let kindStats: UInt32 = 0x008
    static let kindInpcb: UInt32 = 0x010
    static let kindTcpcb: UInt32 = 0x020

    /// Okunan alanların kayıt içindeki konumları ve her kayıt için gereken en küçük uzunluk.
    enum Layout {
        // xsocket_n (pack 4): len 0, kind 4, so 8, type 16, options 20, linger 24, state 26, pcb 28, protocol 36, family 40,
        // qlen 44, incqlen 46, qlimit 48, timeo 50, error 52, pgid 56, oobmark 60, uid 64, last_pid 68, e_pid 72, gencnt 76 …
        static let socketMinimumLength = 76
        static let socketUID = 64
        static let socketLastPID = 68
        static let socketEffectivePID = 72
        // xinpcb_n (pack 4): len 0, kind 4, inpp 8, fport 16, lport 18, ppcb 20, gencnt 28, flags 36, flow 40, vflag 44,
        // ttl 45, ip_p 46, faddr 48 (16 bayt; IPv4 son 4 baytta), laddr 64 (16 bayt) …
        static let inpcbMinimumLength = 80
        static let inpcbForeignPort = 16
        static let inpcbLocalPort = 18
        static let inpcbVersionFlag = 44
        static let inpcbForeignAddress = 48
        static let inpcbLocalAddress = 64
        static let tcpcbMinimumLength = 40
        static let tcpcbState = 36
        static let statsMinimumLength = 8 + 4 * 32
        static let statsClasses = 4
        static let versionFlagIPv4: UInt8 = 0x1
    }

    /// Çekirdek her kaydı 8 bayta yuvarlayarak yerleştirir (`ROUNDUP64`), uzunluk alanı ise gerçek boyuttur
    /// (ör. `xtcpcb_n` 204 bayt + 4 dolgu).
    static func roundedUp(_ length: Int) -> Int { (length + 7) & ~7 }

    /// TCP durumları (`netinet/tcp_fsm.h`), `lsof`un adlarıyla.
    public static let tcpStateNames = ["CLOSED", "LISTEN", "SYN_SENT", "SYN_RCVD", "ESTABLISHED", "CLOSE_WAIT", "FIN_WAIT_1", "CLOSING", "LAST_ACK", "FIN_WAIT_2", "TIME_WAIT"]

    public struct Counters: Hashable, Sendable {
        public var rxBytes: UInt64
        public var txBytes: UInt64
        public var rxPackets: UInt64
        public var txPackets: UInt64

        public init(rxBytes: UInt64 = 0, txBytes: UInt64 = 0, rxPackets: UInt64 = 0, txPackets: UInt64 = 0) {
            self.rxBytes = rxBytes
            self.txBytes = txBytes
            self.rxPackets = rxPackets
            self.txPackets = txPackets
        }
    }

    public struct Socket: Hashable, Sendable {
        public var pid: Int32
        public var uid: UInt32
        public var ipProtocol: IPProtocol
        public var localAddress: String
        public var localPort: UInt16
        /// Bağlı değilse nil (dinleyen ya da bağlanmamış yuva).
        public var remoteAddress: String?
        public var remotePort: UInt16
        /// TCP durumu (`tcpStateNames` dizini); UDP'de nil.
        public var tcpState: Int32?
        /// Yuva sayaçları; çekirdek vermediyse nil.
        public var counters: Counters?

        public var stateName: String? { tcpState.flatMap { $0 >= 0 && Int($0) < tcpStateNames.count ? tcpStateNames[Int($0)] : nil } }
        public var isConnected: Bool { remoteAddress != nil }
    }

    public struct Snapshot: Sendable {
        public var sockets: [Socket]
        /// En az bir yuvada sayaç var mı (bağlantı başına trafik dağıtılabilir)?
        public var hasCounters: Bool { sockets.contains { $0.counters != nil } }
    }

    /// Her iki listeyi okur; sysctl başarısızsa ya da bir kayıt beklenen yerleşime uymuyorsa nil.
    public static func read() -> Snapshot? {
        guard let tcp = readList("net.inet.tcp.pcblist_n"), let udp = readList("net.inet.udp.pcblist_n") else { return nil }
        guard let tcpSockets = parse(tcp, tcp: true), let udpSockets = parse(udp, tcp: false) else { return nil }
        return Snapshot(sockets: tcpSockets + udpSockets)
    }

    static func readList(_ name: String) -> Data? {
        var length = 0
        guard sysctlbyname(name, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        // Liste iki çağrı arasında büyüyebilir: pay bırakılır.
        length += 64 << 10
        var buffer = Data(count: length)
        let result = buffer.withUnsafeMutableBytes { raw -> Int32 in
            sysctlbyname(name, raw.baseAddress, &length, nil, 0)
        }
        guard result == 0 else { return nil }
        return buffer.prefix(length)
    }

    /// Kayıtlar gruplar hâlinde gelir (INPCB, [TCPCB], SOCKET, RCVBUF, SNDBUF, [STATS]); her grup bir yuvadır. Grup sınırı
    /// yeni bir INPCB ya da ikinci bir SOCKET kaydıdır. Yerleşim uyuşmazlığında nil.
    static func parse(_ data: Data, tcp: Bool) -> [Socket]? {
        data.withUnsafeBytes { raw -> [Socket]? in
            guard raw.count >= 8 else { return [] }
            func u8(_ offset: Int) -> UInt8 { raw.loadUnaligned(fromByteOffset: offset, as: UInt8.self) }
            func u16(_ offset: Int) -> UInt16 { raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self) }
            func u32(_ offset: Int) -> UInt32 { raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
            func u64(_ offset: Int) -> UInt64 { raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self) }
            var sockets: [Socket] = []
            struct Pending {
                var hasInpcb = false, hasSocket = false
                var pid: Int32 = 0, uid: UInt32 = 0
                var localAddress = "*", localPort: UInt16 = 0
                var remoteAddress: String?, remotePort: UInt16 = 0
                var tcpState: Int32?
                var counters: Counters?
            }
            var pending: Pending?
            func flush() {
                guard let entry = pending, entry.hasInpcb, entry.hasSocket else {
                    pending = nil
                    return
                }
                sockets.append(Socket(
                    pid: entry.pid, uid: entry.uid, ipProtocol: tcp ? .tcp : .udp, localAddress: entry.localAddress, localPort: entry.localPort,
                    remoteAddress: entry.remoteAddress, remotePort: entry.remotePort, tcpState: entry.tcpState, counters: entry.counters
                ))
                pending = nil
            }
            // Baş: xinpgen (uzunluğu ilk 4 bayt).
            let generationLength = Int(u32(0))
            guard generationLength >= 8, generationLength <= raw.count else { return nil }
            var offset = generationLength
            while offset + 8 <= raw.count {
                let length = Int(u32(offset)), kind = u32(offset + 4)
                guard length >= 8, offset + length <= raw.count else { break }
                switch kind {
                case kindInpcb:
                    guard length >= Layout.inpcbMinimumLength else { return nil }
                    if pending?.hasInpcb == true { flush() }
                    var entry = pending ?? Pending()
                    entry.hasInpcb = true
                    entry.remotePort = UInt16(bigEndian: u16(offset + Layout.inpcbForeignPort))
                    entry.localPort = UInt16(bigEndian: u16(offset + Layout.inpcbLocalPort))
                    let isIPv4 = u8(offset + Layout.inpcbVersionFlag) & Layout.versionFlagIPv4 != 0
                    let foreign = address(raw, at: offset + Layout.inpcbForeignAddress, ipv4: isIPv4)
                    let local = address(raw, at: offset + Layout.inpcbLocalAddress, ipv4: isIPv4)
                    entry.localAddress = local ?? "*"
                    entry.remoteAddress = entry.remotePort == 0 ? nil : foreign
                    pending = entry
                case kindTcpcb:
                    guard length >= Layout.tcpcbMinimumLength else { return nil }
                    var entry = pending ?? Pending()
                    entry.tcpState = Int32(bitPattern: u32(offset + Layout.tcpcbState))
                    pending = entry
                case kindSocket:
                    guard length >= Layout.socketMinimumLength else { return nil }
                    if pending?.hasSocket == true { flush() }
                    var entry = pending ?? Pending()
                    entry.hasSocket = true
                    entry.uid = u32(offset + Layout.socketUID)
                    // `lsof` dosya tanıtıcısını tutan süreci gösterir: yuvayı son kullanan süreç (`so_last_pid`). Yetkili
                    // süreç (`so_e_pid`) yalnızca o yoksa.
                    let last = Int32(bitPattern: u32(offset + Layout.socketLastPID))
                    let effective = Int32(bitPattern: u32(offset + Layout.socketEffectivePID))
                    entry.pid = last > 0 ? last : effective
                    pending = entry
                case kindStats:
                    guard length >= Layout.statsMinimumLength else { return nil }
                    var counters = Counters()
                    for index in 0..<Layout.statsClasses {
                        let base = offset + 8 + index * 32
                        counters.rxPackets &+= u64(base)
                        counters.rxBytes &+= u64(base + 8)
                        counters.txPackets &+= u64(base + 16)
                        counters.txBytes &+= u64(base + 24)
                    }
                    var entry = pending ?? Pending()
                    entry.counters = counters
                    pending = entry
                default:
                    break
                }
                offset += Self.roundedUp(length)
            }
            flush()
            return sockets
        }
    }

    /// 16 baytlık adres birleşimi: IPv4'te son 4 bayt (`in_addr_4in6`), IPv6'da tamamı. Belirtilmemiş adres nil.
    static func address(_ raw: UnsafeRawBufferPointer, at offset: Int, ipv4: Bool) -> String? {
        if ipv4 {
            let bytes = (0..<4).map { raw.loadUnaligned(fromByteOffset: offset + 12 + $0, as: UInt8.self) }
            guard bytes.contains(where: { $0 != 0 }) else { return nil }
            return bytes.map(String.init).joined(separator: ".")
        }
        var bytes = (0..<16).map { raw.loadUnaligned(fromByteOffset: offset + $0, as: UInt8.self) }
        guard bytes.contains(where: { $0 != 0 }) else { return nil }
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let formatted = bytes.withUnsafeMutableBytes { source in
            inet_ntop(AF_INET6, source.baseAddress, &text, socklen_t(INET6_ADDRSTRLEN)) != nil
        }
        return formatted ? String(cString: text) : nil
    }

    /// Tanı: listenin ilk `count` kaydının türü, uzunluğu ve ham baytları (onaltılık). Yerleşim doğrulamak için.
    public static func debugDump(_ name: String = "net.inet.tcp.pcblist_n", records count: Int = 6) -> String {
        guard let data = readList(name) else { return "unavailable" }
        return data.withUnsafeBytes { raw -> String in
            guard raw.count >= 8 else { return "empty" }
            var lines: [String] = []
            var offset = Int(raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self))
            while offset + 8 <= raw.count, lines.count < count {
                let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)), kind = raw.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self)
                guard length >= 8, offset + length <= raw.count else { break }
                let hex = (0..<min(length, 160)).map { String(format: "%02x", raw.loadUnaligned(fromByteOffset: offset + $0, as: UInt8.self)) }.joined()
                lines.append("kind 0x\(String(kind, radix: 16)) len \(length): \(hex)")
                offset += Self.roundedUp(length)
            }
            return lines.joined(separator: "\n")
        }
    }

    /// Tanı: liste boyutu ve tür başına kayıt sayıları.
    public static func recordCounts(_ name: String) -> String {
        guard let data = readList(name) else { return name + ": unavailable" }
        return data.withUnsafeBytes { raw -> String in
            var counts: [UInt32: Int] = [:]
            var offset = raw.count >= 4 ? Int(raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)) : raw.count
            while offset + 8 <= raw.count {
                let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)), kind = raw.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self)
                guard length >= 8, offset + length <= raw.count else { break }
                counts[kind, default: 0] += 1
                offset += Self.roundedUp(length)
            }
            return name + ": \(raw.count) bytes, ended at \(offset); " + counts.keys.sorted().map { "0x\(String($0, radix: 16))=\(counts[$0] ?? 0)" }.joined(separator: " ")
        }
    }

    /// Sürecin kısa adı (`proc_name`); bilinmiyorsa nil.
    public static func processName(pid: Int32) -> String? {
        var name = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &name, UInt32(name.count)) > 0 else { return nil }
        let text = String(cString: name)
        return text.isEmpty ? nil : text
    }

    /// Kullanıcı kimliğinin oturum adı.
    public static func userName(uid: UInt32) -> String? {
        guard let entry = getpwuid(uid) else { return nil }
        return String(cString: entry.pointee.pw_name)
    }

    /// `lsof` biçimindeki açık yuva; `names` süreç adlarını (pid başka bir sürece geçince yeniden okunur) ve `users`
    /// kullanıcı adlarını önbellekler.
    public static func openSockets(
        _ snapshot: Snapshot, names: inout ProcessKeyedCache<String>, users: inout [UInt32: String]
    ) -> [SamplingParsers.OpenSocket] {
        snapshot.sockets.map { socket in
            let name = names.value(for: socket.pid) { processName(pid: socket.pid) ?? "" }
            let user: String
            if let cached = users[socket.uid] {
                user = cached
            } else {
                user = userName(uid: socket.uid) ?? ""
                users[socket.uid] = user
            }
            return SamplingParsers.OpenSocket(
                pid: socket.pid, command: name, ipProtocol: socket.ipProtocol, localAddress: socket.localAddress, localPort: socket.localPort,
                remoteAddress: socket.remoteAddress, remotePort: socket.isConnected ? socket.remotePort : nil, state: socket.stateName,
                user: user.isEmpty ? nil : user
            )
        }
    }

    /// Yuva sayaçları, `SamplingState`in anahtarıyla (durumsuz açık yuva). `names`, aynı görüntü için az önce
    /// `openSockets` ile doldurulmuş önbellektir.
    public static func counters(_ snapshot: Snapshot, names: ProcessKeyedCache<String>) -> [SamplingParsers.OpenSocket: Counters] {
        var result: [SamplingParsers.OpenSocket: Counters] = [:]
        for socket in snapshot.sockets where socket.isConnected {
            guard let counters = socket.counters, let remote = socket.remoteAddress else { continue }
            let key = SamplingParsers.OpenSocket(
                pid: socket.pid, command: names.stored(socket.pid) ?? "", ipProtocol: socket.ipProtocol, localAddress: socket.localAddress,
                localPort: socket.localPort, remoteAddress: remote, remotePort: socket.remotePort, state: nil
            )
            // Aynı anahtarla birden çok yuva (ör. iki dosya tanıtıcısı): sayaçlar toplanır.
            var total = result[key] ?? Counters()
            total.rxBytes &+= counters.rxBytes
            total.txBytes &+= counters.txBytes
            total.rxPackets &+= counters.rxPackets
            total.txPackets &+= counters.txPackets
            result[key] = total
        }
        return result
    }

    /// İki kaynağın bağlı yuva kümeleri ne kadar örtüşüyor (0…1)? Çekirdek listesine güvenmeden önce `lsof` ile sınanır.
    public static func agreement(kernel: [SamplingParsers.OpenSocket], lsof: [SamplingParsers.OpenSocket]) -> Double {
        func keys(_ sockets: [SamplingParsers.OpenSocket]) -> Set<String> {
            Set(sockets.filter(\.isConnected).map { "\($0.pid)|\($0.ipProtocol.rawValue)|\($0.localPort ?? 0)|\($0.remoteAddress ?? "")|\($0.remotePort ?? 0)" })
        }
        let a = keys(kernel), b = keys(lsof)
        guard !b.isEmpty else { return a.isEmpty ? 1 : 0 }
        return Double(a.intersection(b).count) / Double(b.count)
    }
}
