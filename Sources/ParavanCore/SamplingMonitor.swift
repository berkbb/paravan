// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Ağ uzantısı yüklenemediğinde (imzasız derleme, izin verilmemiş uzantı) kullanılan yedek izleme: `lsof` açık
/// bağlantıları, `nettop` süreç başına bayt sayılarını verir. Süzme yapamaz, yalnızca gözlemler; Paravan bu kipte
/// bunu açıkça söyler.
public enum SamplingParsers {
    /// `lsof -i -n -P -F pcPnT` çıktısındaki bir bağlantı.
    public struct OpenSocket: Hashable, Sendable {
        public var pid: Int32
        public var command: String
        public var ipProtocol: IPProtocol
        public var localAddress: String
        public var localPort: UInt16?
        public var remoteAddress: String?
        public var remotePort: UInt16?
        public var state: String?
        /// Süreci çalıştıran kullanıcı (`-F ...L`).
        public var user: String? = nil

        /// Dinleyen ya da bağlı olmayan yuvalar karşı uçsuzdur.
        public var isConnected: Bool { remoteAddress != nil }
    }

    /// `-F` alan biçimi: her alan tek satır, ilk karakter alan türü (p: pid, c: komut, P: protokol, n: ad, T: TCP durumu).
    public static func parseLsof(_ text: String) -> [OpenSocket] {
        var sockets: [OpenSocket] = []
        var pid: Int32 = 0
        var command = ""
        var proto: IPProtocol = .any
        var user: String?
        for line in text.split(whereSeparator: \.isNewline) {
            guard let type = line.first else { continue }
            let value = String(line.dropFirst())
            switch type {
            case "p":
                pid = Int32(value) ?? 0
                user = nil
            case "L": user = value.isEmpty ? nil : value
            case "c": command = value
            case "P": proto = value == "TCP" ? .tcp : value == "UDP" ? .udp : .any
            case "n":
                guard var socket = socket(pid: pid, command: command, proto: proto, name: value) else { continue }
                socket.user = user
                sockets.append(socket)
            case "T":
                // `-F ...T`: TCP durumu ayrı alanda gelir ("TST=LISTEN"); son yuvaya aittir.
                if value.hasPrefix("ST="), !sockets.isEmpty, sockets[sockets.count - 1].state == nil {
                    sockets[sockets.count - 1].state = String(value.dropFirst(3))
                }
            default: continue
            }
        }
        return sockets
    }

    /// Kayda yazılabilecek TCP durumu: yalnızca bilinen durum adları (`KernelSocketList.tcpStateNames`) kabul edilir;
    /// `lsof` çıktısındaki başka her metin nil olur.
    public static func knownTCPState(_ text: String?) -> String? {
        guard let text, KernelSocketList.tcpStateNames.contains(text) else { return nil }
        return text
    }

    /// "192.168.1.5:52345->17.253.144.10:443 (ESTABLISHED)" / "*:5353" / "[fe80::1]:546->[fe80::2]:547".
    static func socket(pid: Int32, command: String, proto: IPProtocol, name: String) -> OpenSocket? {
        var text = name
        var state: String?
        if let open = text.lastIndex(of: "("), text.hasSuffix(")") {
            state = String(text[text.index(after: open)..<text.index(before: text.endIndex)])
            text = String(text[..<open]).trimmingCharacters(in: .whitespaces)
        }
        let ends = text.components(separatedBy: "->")
        guard let local = endpoint(ends[0]) else { return nil }
        let remote = ends.count > 1 ? endpoint(ends[1]) : nil
        return OpenSocket(
            pid: pid, command: command, ipProtocol: proto, localAddress: local.address, localPort: local.port,
            remoteAddress: remote?.address, remotePort: remote?.port, state: state
        )
    }

    /// "host:port" → adres ve bağlantı noktası; IPv6 köşeli ayraçlı, "*" her adres.
    static func endpoint(_ text: String) -> (address: String, port: UInt16?)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("[") {
            guard let close = trimmed.firstIndex(of: "]") else { return nil }
            let address = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
            let rest = trimmed[trimmed.index(after: close)...]
            let port = rest.hasPrefix(":") ? UInt16(rest.dropFirst()) : nil
            return (address, port)
        }
        guard let colon = trimmed.lastIndex(of: ":") else { return (trimmed, nil) }
        let address = String(trimmed[..<colon])
        let port = UInt16(trimmed[trimmed.index(after: colon)...])
        return (address.isEmpty ? "*" : address, port)
    }

    /// `nettop -P -L 1 -x -J bytes_in,bytes_out -c -s 1` çıktısı: süreç başına toplam bayt (kümülatif).
    public struct ProcessBytes: Hashable, Sendable {
        public var pid: Int32
        public var name: String
        public var bytesIn: Int64
        public var bytesOut: Int64
        public var packetsIn: Int64 = 0
        public var packetsOut: Int64 = 0
    }

    /// CSV: `time,,interface,state,bytes_in,bytes_out` başlığı; satırlar `12:00:00.000,"ad.pid",...`. Süreç adı
    /// başlığı boş olan sütundadır (yoksa ikinci sütun); ad içinde nokta olabilir, pid son noktadan sonradır.
    public static func parseNettop(_ text: String) -> [ProcessBytes] {
        var result: [ProcessBytes] = []
        var columns: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            var fields = splitCSV(String(line))
            // Satır sonundaki virgülün bıraktığı boş alan sütun sayımını bozmasın.
            if fields.count > 1, fields.last == "" { fields.removeLast() }
            if columns.isEmpty {
                if fields.contains("bytes_in") { columns = fields }
                continue
            }
            guard let inIndex = columns.firstIndex(of: "bytes_in"), let outIndex = columns.firstIndex(of: "bytes_out") else { continue }
            let nameIndex = columns.firstIndex(of: "") ?? min(1, columns.count - 1)
            // nettop adları tırnağa almaz: adında virgül olan bir süreç satırı kaydırır ve sayaç sütunlarına kendi
            // sayılarını yazabilirdi. Sütunlar bu yüzden sağdan sayılır; fazladan alanlar ada aittir.
            let extra = fields.count - columns.count
            guard extra >= 0, nameIndex + extra < fields.count else { continue }
            let name = fields[nameIndex...(nameIndex + extra)].joined(separator: ",")
            func value(_ column: Int) -> String { fields[column > nameIndex ? column + extra : column] }
            guard let dot = name.lastIndex(of: "."), let pid = Int32(name[name.index(after: dot)...]), pid >= 0 else { continue }
            // Sayaçlar eksi olamaz; okunamayan ya da eksi değer taşıyan satır atlanır.
            guard let bytesIn = Int64(value(inIndex)), let bytesOut = Int64(value(outIndex)), bytesIn >= 0, bytesOut >= 0 else { continue }
            // Paket sütunları (`-J …,packets_in,packets_out`) varsa okunur; nettop sütunları kendi sırasıyla yazar.
            let packetsIn = columns.firstIndex(of: "packets_in").flatMap { Int64(value($0)) } ?? 0
            let packetsOut = columns.firstIndex(of: "packets_out").flatMap { Int64(value($0)) } ?? 0
            result.append(ProcessBytes(
                pid: pid, name: String(name[..<dot]), bytesIn: bytesIn, bytesOut: bytesOut, packetsIn: max(0, packetsIn), packetsOut: max(0, packetsOut)
            ))
        }
        return result
    }

    /// Satırı virgüllerden böler. nettop adları tırnağa almaz ve süreç adında tırnak olabilir: tırnak bölmeyi
    /// etkilemez (eskiden tek tırnaklı bir ad satırın geri kalanını tek alana çevirip satırı düşürürdü). Yalnızca
    /// baştan sona tırnak içindeki alanın tırnakları atılır.
    static func splitCSV(_ line: String) -> [String] {
        line.split(separator: ",", omittingEmptySubsequences: false).map { field in
            field.count >= 2 && field.hasPrefix("\"") && field.hasSuffix("\"") ? String(field.dropFirst().dropLast()) : String(field)
        }
    }
}

private struct ListenKey: Hashable {
    let pid: Int32
    let port: UInt16
}

/// Dinleyen bir yuva (TCP `LISTEN` ya da karşı ucu olmayan bağlı UDP yuvası) ve onu açan süreç.
public struct ListeningSocket: Hashable, Sendable, Identifiable {
    public var id: String { process.matchKey + "|" + ipProtocol.shortName + "|" + localAddress + "|" + String(port) }
    public var process: ProcessIdentity
    public var pids: [Int32]
    public var ipProtocol: IPProtocol
    /// "*" (tüm arabirimler), "127.0.0.1", "::1" ya da belirli bir adres.
    public var localAddress: String
    public var port: UInt16

    public init(process: ProcessIdentity, pids: [Int32], ipProtocol: IPProtocol, localAddress: String, port: UInt16) {
        self.process = process
        self.pids = pids
        self.ipProtocol = ipProtocol
        self.localAddress = localAddress
        self.port = port
    }

    /// Yalnızca bu Mac'ten erişilebilir mi (geri döngü adresi)?
    public var isLoopbackOnly: Bool {
        localAddress == "127.0.0.1" || localAddress == "::1" || localAddress.hasPrefix("127.") || localAddress == "localhost"
    }

    /// Dinleyen yuvaları süreç, protokol, adres ve bağlantı noktasına göre birleştirir (IPv4 ve IPv6 "*" ayrı satır olmasın).
    public static func collect(_ sockets: [SamplingParsers.OpenSocket], identities: (Int32, String) -> ProcessIdentity) -> [ListeningSocket] {
        var byKey: [String: ListeningSocket] = [:]
        for socket in sockets {
            guard let port = socket.localPort else { continue }
            let isListening = socket.ipProtocol == .tcp ? socket.state == "LISTEN" : socket.ipProtocol == .udp && !socket.isConnected
            guard isListening else { continue }
            let address = socket.localAddress == "*" || socket.localAddress == "[::]" || socket.localAddress == "::" ? "*" : socket.localAddress
            var entry = ListeningSocket(process: identities(socket.pid, socket.command), pids: [socket.pid], ipProtocol: socket.ipProtocol, localAddress: address, port: port)
            if let existing = byKey[entry.id] {
                entry = existing
                if !entry.pids.contains(socket.pid) { entry.pids.append(socket.pid) }
            }
            byKey[entry.id] = entry
        }
        return byKey.values.sorted { lhs, rhs in
            if lhs.isLoopbackOnly != rhs.isLoopbackOnly { return !lhs.isLoopbackOnly }
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.process.displayName.localizedCaseInsensitiveCompare(rhs.process.displayName) == .orderedAscending
        }
    }
}

/// Örnekleme sonucunu izleyici kayıtlarına çevirir: açık yuvalar bağlantı kayıtlarıdır, nettop farkları trafik örneği.
public struct SamplingState: Sendable {
    public private(set) var previousBytes: [Int32: SamplingParsers.ProcessBytes] = [:]
    /// Açık yuva → kayıt kimliği (aynı bağlantı her örnekte yeni kayıt olmasın).
    public private(set) var socketIDs: [SamplingParsers.OpenSocket: UUID] = [:]
    /// Çekirdek yuva sayaçlarının son değerleri (bağlantı başına fark için).
    public private(set) var previousSocketCounters: [SamplingParsers.OpenSocket: KernelSocketList.Counters] = [:]
    /// Açık kayıtların son görülen TCP durumu (durum değişince kayda yazılır).
    public private(set) var socketStates: [UUID: String] = [:]

    public init() {}

    public struct Update: Sendable {
        public var records: [ConnectionRecord]
        public var closedIDs: [UUID]
        public var sample: TrafficSample
        public var processBytes: [Int32: (bytesIn: Int64, bytesOut: Int64)]
        /// Süreç başına paket farkları.
        public var processPackets: [Int32: (packetsIn: Int64, packetsOut: Int64)] = [:]
        /// Bağlantı başına bayt ve paket farkları (çekirdek yuva sayaçlarından; `lsof`/`nettop` yolunda boş).
        public var connectionBytes: [UUID: (bytesIn: Int64, bytesOut: Int64, packetsIn: Int64, packetsOut: Int64)] = [:]
        /// Önceki örnekte var olan kayıtların değişen TCP durumları (yeni kayıtlar durumu `records` içinde taşır).
        public var tcpStates: [UUID: String] = [:]
    }

    /// Yalnızca süreç bayt sayaçlarını uygular (soketlere dokunmaz). `deltas` true ise değerler fark, false ise toplamdır.
    public mutating func applyBytes(_ bytes: [SamplingParsers.ProcessBytes], deltas: Bool, now: Date = Date()) -> Update {
        var totalIn: Int64 = 0, totalOut: Int64 = 0, packetsIn: Int64 = 0, packetsOut: Int64 = 0
        var perProcess: [Int32: (bytesIn: Int64, bytesOut: Int64)] = [:]
        var perProcessPackets: [Int32: (packetsIn: Int64, packetsOut: Int64)] = [:]
        var nextBytes: [Int32: SamplingParsers.ProcessBytes] = [:]
        for entry in bytes {
            nextBytes[entry.pid] = entry
            let deltaIn: Int64, deltaOut: Int64, deltaPacketsIn: Int64, deltaPacketsOut: Int64
            if deltas {
                deltaIn = Counter.delta(entry.bytesIn, since: 0)
                deltaOut = Counter.delta(entry.bytesOut, since: 0)
                deltaPacketsIn = Counter.delta(entry.packetsIn, since: 0)
                deltaPacketsOut = Counter.delta(entry.packetsOut, since: 0)
            } else {
                guard let previous = previousBytes[entry.pid] else { continue }
                deltaIn = Counter.delta(entry.bytesIn, since: previous.bytesIn)
                deltaOut = Counter.delta(entry.bytesOut, since: previous.bytesOut)
                deltaPacketsIn = Counter.delta(entry.packetsIn, since: previous.packetsIn)
                deltaPacketsOut = Counter.delta(entry.packetsOut, since: previous.packetsOut)
            }
            totalIn = Counter.sum(totalIn, deltaIn)
            totalOut = Counter.sum(totalOut, deltaOut)
            packetsIn = Counter.sum(packetsIn, deltaPacketsIn)
            packetsOut = Counter.sum(packetsOut, deltaPacketsOut)
            if deltaIn > 0 || deltaOut > 0 { perProcess[entry.pid] = (deltaIn, deltaOut) }
            if deltaPacketsIn > 0 || deltaPacketsOut > 0 { perProcessPackets[entry.pid] = (deltaPacketsIn, deltaPacketsOut) }
        }
        previousBytes = nextBytes
        return Update(
            records: [], closedIDs: [], sample: TrafficSample(date: now, bytesIn: totalIn, bytesOut: totalOut, packetsIn: packetsIn, packetsOut: packetsOut),
            processBytes: perProcess, processPackets: perProcessPackets
        )
    }

    /// `socketCounters` verilirse (çekirdek listesi) bağlantı başına farklar hesaplanır ve süreç toplamları bunlardan
    /// türer; `bytes` (nettop) o zaman boş bırakılır.
    public mutating func apply(
        sockets: [SamplingParsers.OpenSocket], bytes: [SamplingParsers.ProcessBytes], identities: (Int32, String) -> ProcessIdentity,
        includeLocal: Bool, extraLocalRanges: [IPAddress.Range] = [], socketCounters: [SamplingParsers.OpenSocket: KernelSocketList.Counters] = [:],
        now: Date = Date()
    ) -> Update {
        var records: [ConnectionRecord] = []
        var liveIDs: Set<UUID> = []
        var nextSocketIDs: [SamplingParsers.OpenSocket: UUID] = [:]
        var connectionBytes: [UUID: (bytesIn: Int64, bytesOut: Int64, packetsIn: Int64, packetsOut: Int64)] = [:]
        var countedProcessBytes: [Int32: (bytesIn: Int64, bytesOut: Int64)] = [:]
        var countedProcessPackets: [Int32: (packetsIn: Int64, packetsOut: Int64)] = [:]
        var nextCounters: [SamplingParsers.OpenSocket: KernelSocketList.Counters] = [:]
        var nextStates: [UUID: String] = [:]
        var changedStates: [UUID: String] = [:]
        var totalIn: Int64 = 0, totalOut: Int64 = 0, totalPacketsIn: Int64 = 0, totalPacketsOut: Int64 = 0
        // Aynı sürecin dinlediği bir bağlantı noktasına gelen bağlı yuva gelen bağlantıdır (sunucu tarafı).
        let listening = Set(sockets.filter { $0.state == "LISTEN" }.compactMap { socket in socket.localPort.map { ListenKey(pid: socket.pid, port: $0) } })
        for socket in sockets where socket.isConnected {
            guard let remote = socket.remoteAddress, remote != "*" else { continue }
            if !includeLocal, IPAddress.isLocal(remote, extra: extraLocalRanges) { continue }
            let key = SamplingParsers.OpenSocket(
                pid: socket.pid, command: socket.command, ipProtocol: socket.ipProtocol, localAddress: socket.localAddress,
                localPort: socket.localPort, remoteAddress: remote, remotePort: socket.remotePort, state: nil
            )
            let id = socketIDs[key] ?? UUID()
            nextSocketIDs[key] = id
            liveIDs.insert(id)
            // TCP durumu yuvayı izler; bu örnekte okunamadıysa son bilinen durum korunur.
            let state = socket.ipProtocol == .tcp ? SamplingParsers.knownTCPState(socket.state) : nil
            if let state {
                if socketIDs[key] != nil, socketStates[id] != state { changedStates[id] = state }
                nextStates[id] = state
            } else if let last = socketStates[id] {
                nextStates[id] = last
            }
            if let counters = socketCounters[key] {
                nextCounters[key] = counters
                // İlk gözlem taban çizgisidir; sayaç gerilediyse (yuva yeniden kullanıldı) fark sayılmaz.
                if let previous = previousSocketCounters[key] {
                    // Tek örnekteki fark `Counter.sampleLimit` ile sınırlıdır: sonraki toplamlar taşmasın.
                    func delta(_ current: UInt64, _ previous: UInt64) -> Int64 {
                        min(Counter.sampleLimit, Int64(clamping: current >= previous ? current - previous : 0))
                    }
                    let deltaIn = delta(counters.rxBytes, previous.rxBytes)
                    let deltaOut = delta(counters.txBytes, previous.txBytes)
                    let deltaPacketsIn = delta(counters.rxPackets, previous.rxPackets)
                    let deltaPacketsOut = delta(counters.txPackets, previous.txPackets)
                    if deltaIn > 0 || deltaOut > 0 || deltaPacketsIn > 0 || deltaPacketsOut > 0 {
                        let current = connectionBytes[id] ?? (0, 0, 0, 0)
                        connectionBytes[id] = (
                            Counter.sum(current.bytesIn, deltaIn), Counter.sum(current.bytesOut, deltaOut),
                            Counter.sum(current.packetsIn, deltaPacketsIn), Counter.sum(current.packetsOut, deltaPacketsOut)
                        )
                        let process = countedProcessBytes[socket.pid] ?? (0, 0)
                        countedProcessBytes[socket.pid] = (Counter.sum(process.bytesIn, deltaIn), Counter.sum(process.bytesOut, deltaOut))
                        let packets = countedProcessPackets[socket.pid] ?? (0, 0)
                        countedProcessPackets[socket.pid] = (Counter.sum(packets.packetsIn, deltaPacketsIn), Counter.sum(packets.packetsOut, deltaPacketsOut))
                        totalIn = Counter.sum(totalIn, deltaIn)
                        totalOut = Counter.sum(totalOut, deltaOut)
                        totalPacketsIn = Counter.sum(totalPacketsIn, deltaPacketsIn)
                        totalPacketsOut = Counter.sum(totalPacketsOut, deltaPacketsOut)
                    }
                }
            }
            if socketIDs[key] == nil {
                let incoming = socket.ipProtocol == .tcp && socket.localPort.map { listening.contains(ListenKey(pid: socket.pid, port: $0)) } == true
                let flow = FlowDescriptor(
                    id: id, process: identities(socket.pid, socket.command), pid: socket.pid, direction: incoming ? .incoming : .outgoing,
                    ipProtocol: socket.ipProtocol, remoteAddress: remote, remotePort: socket.remotePort, localPort: socket.localPort, date: now,
                    user: socket.user
                )
                var record = ConnectionRecord(flow: flow, outcome: .allowed)
                record.decidedByRule = true // Gözlem kipi: karar işletim sistemine ait; "onaylanmamış" sayılmaz.
                record.tcpState = state
                record.localAddress = socket.localAddress.isEmpty || socket.localAddress == "*" ? nil : socket.localAddress
                records.append(record)
            }
        }
        let closed = socketIDs.filter { nextSocketIDs[$0.key] == nil }.map(\.value)
        socketIDs = nextSocketIDs
        previousSocketCounters = nextCounters
        socketStates = nextStates
        guard socketCounters.isEmpty else {
            return Update(
                records: records, closedIDs: closed,
                sample: TrafficSample(date: now, bytesIn: totalIn, bytesOut: totalOut, packetsIn: totalPacketsIn, packetsOut: totalPacketsOut),
                processBytes: countedProcessBytes, processPackets: countedProcessPackets, connectionBytes: connectionBytes, tcpStates: changedStates
            )
        }
        let bytesUpdate = applyBytes(bytes, deltas: false, now: now)
        return Update(
            records: records, closedIDs: closed, sample: bytesUpdate.sample, processBytes: bytesUpdate.processBytes,
            processPackets: bytesUpdate.processPackets, tcpStates: changedStates
        )
    }
}

/// Uzun ömürlü `nettop` akışı: `-L 0 -d -s <aralık>` ile her aralıkta süreç başına bayt farklarını yazar.
/// KULLANILMIYOR: nettop'un akış kipi aralıktan ve bayraklardan bağımsız olarak işlemciyi %100'ün üstünde kullanıyor
/// (2026-11-10 ölçümü). Uygulama tek seferlik `-L 1` çağrılarını arka arkaya çalıştırır (`AppModel.startNettopLoop`).
public final class NettopStream: @unchecked Sendable {
    public static let executable = URL(fileURLWithPath: "/usr/bin/nettop")

    private let process = Process()
    private let pipe = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private var currentBlock: [String] = []
    private var sawHeader = false
    /// `-d` kipinde ilk blok süreç başlangıcından bu yana toplamdır; fark değildir, atlanır.
    private var skippedFirstBlock = false
    private let onSample: @Sendable ([SamplingParsers.ProcessBytes]) -> Void
    public private(set) var isRunning = false

    /// - Parameter interval: saniye; her aralıkta bir örnek gelir (ilk örnek birkaç saniye gecikebilir).
    public init(interval: Int = 2, onSample: @escaping @Sendable ([SamplingParsers.ProcessBytes]) -> Void) {
        self.onSample = onSample
        process.executableURL = Self.executable
        process.arguments = ["-P", "-L", "0", "-x", "-d", "-s", String(max(1, interval)), "-J", "bytes_in,bytes_out,packets_in,packets_out"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.environment = ["LANG": "C", "LC_ALL": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    }

    public func start() throws {
        guard !isRunning, FileManager.default.isExecutableFile(atPath: Self.executable.path) else { return }
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.consume(data)
        }
        try process.run()
        isRunning = true
        AppLog.shared.info(.monitor, "nettop stream started (pid \(process.processIdentifier))")
    }

    public func stop() {
        guard isRunning else { return }
        pipe.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
        isRunning = false
        AppLog.shared.info(.monitor, "nettop stream stopped")
    }

    deinit { stop() }

    /// Gelen baytları satırlara böler; her başlık satırı önceki bloğu kapatır ve örnek olarak bildirir.
    func consume(_ data: Data) {
        var completed: [[String]] = []
        lock.withLock {
            buffer.append(data)
            while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...newline)
                if line.contains("bytes_in") {
                    if sawHeader, !currentBlock.isEmpty { completed.append(currentBlock) }
                    currentBlock = [line]
                    sawHeader = true
                } else if sawHeader, !line.isEmpty {
                    currentBlock.append(line)
                }
            }
        }
        for block in completed {
            let isFirst = lock.withLock { () -> Bool in
                if skippedFirstBlock { return false }
                skippedFirstBlock = true
                return true
            }
            if isFirst { continue }
            let rows = SamplingParsers.parseNettop(block.joined(separator: "\n"))
            if !rows.isEmpty { onSample(rows) }
        }
    }
}
