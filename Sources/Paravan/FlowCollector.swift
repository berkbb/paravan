// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Network
import ParavanCore

/// IPFIX / NetFlow toplayıcı: verilen UDP bağlantı noktasını dinler, yalnızca yerel ağdaki (ya da bu Mac'teki)
/// göndericilerin datagramlarını kabul eder ve çözülen akışları ana iş parçacığına iletir.
///
/// Akışlar datagram başına ana iş parçacığına gönderilmez: toplayıcı kuyruğunda bir bekleme tablosunda toplanır ve en
/// çok `flushInterval` aralıkla tek parti olarak iletilir. Bekleme tablosu doluysa yeni satırlar düşürülür ve sayılır
/// (geri basınç); datagramlar da ancak öncekiler çözüldükten sonra okunur, fazlası çekirdeğin UDP arabelleğinde düşer.
nonisolated final class FlowCollector: @unchecked Sendable {
    /// Bir parti: önceden toplanmış satırlar, göndericilerin son görülme anı ve son bildirimden beri düşürülen kayıt sayısı.
    struct Batch: Sendable {
        var aggregates: [String: FlowAggregate]
        var senders: [String: Date]
        var dropped: Int
    }

    static let flushInterval: DispatchTimeInterval = .milliseconds(500)
    /// Bekleme tablosunun en çok satırı: görünümün sınırından fazlası ana iş parçacığında zaten atılırdı.
    static let pendingCapacity = FlowAggregate.tableLimit

    private let queue = DispatchQueue(label: "com.babadogantech.paravan.flow-collector")
    private var listener: NWListener?
    private var decoder = FlowExportDecoder()
    private let extraLocal: [ParavanCore.IPAddress.Range]
    private let handler: @Sendable (Batch) -> Void
    private let stateHandler: @Sendable (String?) -> Void
    // Yalnızca `queue` üzerinde kullanılır.
    private var pending: [String: FlowAggregate] = [:]
    private var pendingSenders: [String: Date] = [:]
    private var pendingDropped = 0
    private var flushScheduled = false
    private var lastDropReport: Date?
    private var stopped = false

    init(extraLocal: [ParavanCore.IPAddress.Range], handler: @escaping @Sendable (Batch) -> Void, state: @escaping @Sendable (String?) -> Void) {
        self.extraLocal = extraLocal
        self.handler = handler
        stateHandler = state
    }

    func start(port: UInt16) {
        guard let port = NWEndpoint.Port(rawValue: port) else {
            stateHandler("invalid port")
            return
        }
        do {
            let listener = try NWListener(using: .udp, on: port)
            listener.stateUpdateHandler = { [stateHandler] state in
                switch state {
                case .ready: stateHandler(nil)
                case .failed(let error): stateHandler(error.localizedDescription)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            stateHandler(error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        queue.async { [self] in
            for entry in connections.values { entry.connection.cancel() }
            connections.removeAll()
            stopped = true
            pending.removeAll()
            pendingSenders.removeAll()
        }
    }

    /// Çözülen akışları bekleme tablosuna ekler ve gerekirse partinin gönderimini zamanlar. `queue` üzerinde çağrılır.
    private func enqueue(_ flows: [ExportedFlow], from sender: String, now: Date = Date()) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !stopped else { return }
        pendingDropped += FlowAggregate.accumulate(flows, into: &pending, now: now, capacity: Self.pendingCapacity)
        pendingSenders[sender] = now
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + Self.flushInterval) { [weak self] in self?.flush() }
    }

    private func flush(now: Date = Date()) {
        flushScheduled = false
        // Düşürülen kayıtlar en çok dakikada bir bildirilir (günlük, yük sürdükçe her partide yazılmasın).
        let reportsDrops = pendingDropped > 0 && (lastDropReport.map { now.timeIntervalSince($0) >= 60 } ?? true)
        guard !stopped, !pending.isEmpty || reportsDrops else { return }
        let batch = Batch(aggregates: pending, senders: pendingSenders, dropped: reportsDrops ? pendingDropped : 0)
        pending = [:]
        pendingSenders = [:]
        if reportsDrops {
            pendingDropped = 0
            lastDropReport = now
        }
        handler(batch)
    }

    /// Her gönderici adresi ve bağlantı noktası için ayrı bir UDP bağlantısı açılır. Açık bağlantılar sayıca sınırlıdır ve
    /// bir süredir veri göndermeyenler kapatılır; yoksa yerel ağdaki bir aygıt kaynak bağlantı noktasını değiştirerek
    /// bağlantıları ve dosya tanımlayıcılarını tüketebilirdi.
    private var connections: [ObjectIdentifier: (connection: NWConnection, lastActive: Date)] = [:]
    static let connectionLimit = 64
    static let idleInterval: TimeInterval = 120

    private func accept(_ connection: NWConnection) {
        guard case .hostPort(let host, _) = connection.endpoint else {
            connection.cancel()
            return
        }
        let sender = Self.text(host)
        // İnternetten gelen datagramlar kabul edilmez: sahte akış kayıtları görünümü kirletebilirdi.
        guard ParavanCore.IPAddress.isLocal(sender, extra: extraLocal) else {
            connection.cancel()
            return
        }
        let now = Date()
        for key in Self.connectionsToClose(connections.mapValues(\.lastActive), now: now) {
            connections.removeValue(forKey: key)?.connection.cancel()
        }
        connections[ObjectIdentifier(connection)] = (connection, now)
        connection.start(queue: queue)
        receive(on: connection, sender: sender)
    }

    /// Yeni bağlantıya yer açmak için kapatılacaklar: boşta kalanlar ve sınır doluysa en eski etkinliği olanlar.
    static func connectionsToClose<Key: Hashable>(_ lastActive: [Key: Date], now: Date) -> [Key] {
        var closing = lastActive.filter { now.timeIntervalSince($0.value) > idleInterval }.map(\.key)
        let remaining = lastActive.count - closing.count
        if remaining >= connectionLimit {
            let idle = Set(closing)
            closing += lastActive.filter { !idle.contains($0.key) }.sorted { $0.value < $1.value }.prefix(remaining - connectionLimit + 1).map(\.key)
        }
        return closing
    }

    private func receive(on connection: NWConnection, sender: String) {
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            let key = ObjectIdentifier(connection)
            // Kapatılmış (sınır ya da boşta kalma nedeniyle) bağlantıdan gelen geç ileti işlenmez.
            guard self.connections[key] != nil else { return }
            if let data, !data.isEmpty, data.count <= 65_535 {
                self.connections[key]?.lastActive = Date()
                let flows = self.decoder.decode(data, from: sender)
                if !flows.isEmpty { self.enqueue(flows, from: sender) }
            }
            if error == nil {
                self.receive(on: connection, sender: sender)
            } else {
                self.connections.removeValue(forKey: key)
                connection.cancel()
            }
        }
    }

    static func text(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let address): "\(address)"
        case .ipv6(let address): "\(address)".split(separator: "%").first.map(String.init) ?? "\(address)"
        case .name(let name, _): name
        @unknown default: "\(host)"
        }
    }
}
