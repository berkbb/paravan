// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

@MainActor
private func makeRoundTwoModel() throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanRoundTwo")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanRoundTwo-\(UUID().uuidString)")
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem(), historyKeys: InMemoryHistoryKeyProvider())
    return (model, defaults, folder)
}

/// IPFIX iletisi: kaynak ve hedef IPv4 adreslerinden oluşan şablon ve `count` kayıt (her biri ayrı bir hedef).
private func ipfixDatagram(first: Int, count: Int) -> [UInt8] {
    func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    func u32(_ v: Int) -> [UInt8] { u16(v >> 16) + u16(v) }
    let template = u16(2) + u16(16) + u16(256) + u16(2) + u16(8) + u16(4) + u16(12) + u16(4)
    var records: [UInt8] = []
    for index in first ..< first + count { records += [192, 168, 1, 5] + u32(0x0A00_0000 | index) }
    let body = template + u16(256) + u16(4 + records.count) + records
    return u16(10) + u16(16 + body.count) + u32(1_800_000_000) + u32(1) + u32(42) + body
}

/// Bağlantısız UDP yuvası ile 127.0.0.1'e gönderir (gerçek ağ kullanılmaz).
private func sendLoopback(_ datagrams: [[UInt8]], port: UInt16) {
    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    defer { close(fd) }
    var size: Int32 = 1 << 20
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = port.bigEndian
    for datagram in datagrams {
        _ = datagram.withUnsafeBytes { bytes in
            withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
        }
    }
}

/// Boş bir UDP bağlantı noktası (çekirdeğe seçtirilir, sonra bırakılır).
private func freeUDPPort() -> UInt16 {
    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
    return UInt16(bigEndian: address.sin_port)
}

private final class BatchBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [FlowCollector.Batch] = []
    var batches: [FlowCollector.Batch] { lock.withLock { stored } }
    func append(_ batch: FlowCollector.Batch) { lock.withLock { stored.append(batch) } }
}

@MainActor
@Suite struct NetworkRoundTwoAppTests {
    // MARK: - M-6 Doğrulanamayan ağ

    @Test func unidentifiedNetworkDoesNotKeepTheAutomaticProfile() throws {
        let (model, defaults, folder) = try makeRoundTwoModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.addProfile(named: "Home")
        model.addProfile(named: "Strict")
        let home = try #require(model.profiles.first { $0.name == "Home" })
        let strict = try #require(model.profiles.first { $0.name == "Strict" })
        model.setProfileSwitchingEnabled(true)
        model.assignNetwork("net-home", name: "Home Wi-Fi", to: home.id)
        model.networkChanged(id: "net-home", name: "Home Wi-Fi")
        #expect(model.activeProfileID == home.id)

        // "Sor" (varsayılan): karar kaydedilemez, kendiliğinden etkinleşen profil kapatılır ve kullanıcıya bildirilir.
        model.networkChanged(id: nil, name: "Cafe")
        #expect(model.activeProfileID == nil)
        #expect(model.notificationLog.last?.title == model.t(.notifyProfileUnidentifiedTitle))
        #expect(model.notificationLog.last?.body.contains("Home") == true)
        // Kullanıcı aynı ağda profili elle yeniden seçebilir; aynı ağ yeniden bildirilmediğinden bu seçim kalır.
        model.activateProfile(home.id)
        #expect(model.activeProfileID == home.id)

        // "Belirli profil" politikası doğrulanamayan ağda da uygulanır.
        model.networkChanged(id: "net-home", name: "Home Wi-Fi")
        model.setUnknownNetworkPolicy(.activateProfile, profileID: strict.id)
        model.networkChanged(id: nil, name: "Airport")
        #expect(model.activeProfileID == strict.id)

        // "Koru" politikası kullanıcının bilinçli seçimidir: profil kalır.
        model.networkChanged(id: "net-home", name: "Home Wi-Fi")
        model.setUnknownNetworkPolicy(.keepCurrent)
        model.networkChanged(id: nil, name: "Hotel")
        #expect(model.activeProfileID == home.id)
    }

    @Test func unidentifiedNetworkLeavesAHandPickedProfileWhenSwitchingIsOff() throws {
        let (model, defaults, folder) = try makeRoundTwoModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.addProfile(named: "Work")
        let work = try #require(model.profiles.first)
        model.activateProfile(work.id)
        // Otomatik değişim kapalıyken etkin profil yalnızca elle seçilmiş olabilir: dokunulmaz.
        model.networkChanged(id: nil, name: "Cafe")
        #expect(model.activeProfileID == work.id)
    }

    // MARK: - L-17 Ağ geçidinin MAC adresi

    @Test func gatewayMACIsTakenOnlyForTheCurrentGatewayAndInterface() async {
        final class GatewaySequence: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [NetworkObserver.Gateway?]
            init(_ values: [NetworkObserver.Gateway?]) { self.values = values }
            func next() -> NetworkObserver.Gateway? { lock.withLock { values.count > 1 ? values.removeFirst() : values.first ?? nil } }
        }
        let old = NetworkObserver.Gateway(router: "192.168.1.1", interface: "en0")
        let new = NetworkObserver.Gateway(router: "10.0.0.1", interface: "en0")
        let arp: @Sendable (String, String) async -> String? = { router, _ in router == "192.168.1.1" ? "aa:aa:aa:aa:aa:aa" : "bb:bb:bb:bb:bb:bb" }
        let delays: [Duration] = [.zero, .zero, .zero]

        // Okuma sırasında geçit değişti: eski ağın girdisi atılır, yeni geçidin girdisi okunur.
        let changing = GatewaySequence([old, new, new, new])
        let resolved = await NetworkObserver.resolveGatewayMAC(interface: "en0", delays: delays, isCurrent: { true }, gateway: changing.next, arp: arp)
        #expect(resolved?.router == "10.0.0.1" && resolved?.mac == "bb:bb:bb:bb:bb:bb")

        // Geçit başka arayüzden gidiyorsa (yol güncellemesi en0, birincil arayüz en5) MAC kabul edilmez: eski değer değil nil.
        let elsewhere = GatewaySequence([NetworkObserver.Gateway(router: "192.168.1.1", interface: "en5")])
        let refused = await NetworkObserver.resolveGatewayMAC(interface: "en0", delays: delays, isCurrent: { true }, gateway: elsewhere.next, arp: arp)
        #expect(refused != nil && refused?.mac == nil)

        // Daha yeni bir yol güncellemesi geldiyse sonuç atılır.
        let stale = await NetworkObserver.resolveGatewayMAC(interface: "en0", delays: delays, isCurrent: { false }, gateway: { old }, arp: arp)
        #expect(stale == nil)
    }

    // MARK: - L-24 IPFIX toplayıcı

    @Test func collectorBatchesDatagramsAndDropsOverflow() async throws {
        let box = BatchBox()
        let collector = FlowCollector(extraLocal: [], handler: { box.append($0) }, state: { _ in })
        let port = freeUDPPort()
        collector.start(port: port)
        defer { collector.stop() }
        try await Task.sleep(for: .milliseconds(300))

        // Altı datagram, 6.000 ayrı akış: tek partide gelir; bekleme tablosu 5.000 satırda durur, fazlası sayılır.
        let datagrams = (0..<6).map { ipfixDatagram(first: $0 * 1_000, count: 1_000) }
        sendLoopback(datagrams, port: port)
        for _ in 0..<40 where box.batches.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(200))
        let batches = box.batches
        #expect(batches.count == 1)
        let batch = try #require(batches.first)
        #expect(batch.aggregates.count == FlowCollector.pendingCapacity)
        #expect(batch.dropped == 6_000 - FlowCollector.pendingCapacity)
        #expect(batch.senders.keys.sorted() == ["127.0.0.1"])
    }

    @Test func batchIsMergedIntoTheView() throws {
        let (model, defaults, folder) = try makeRoundTwoModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let flow = ExportedFlow(source: "192.168.1.5", destination: "10.0.0.9", sourcePort: 1, destinationPort: 443, ipProtocol: .tcp,
                                bytes: 100, packets: 2, start: nil, end: nil, exporter: "192.168.1.1")
        var pending: [String: FlowAggregate] = [:]
        FlowAggregate.accumulate([flow, flow], into: &pending)
        let seen = Date()
        model.receiveFlowBatch(FlowCollector.Batch(aggregates: pending, senders: ["192.168.1.1": seen], dropped: 0))
        model.receiveFlowBatch(FlowCollector.Batch(aggregates: pending, senders: ["192.168.1.1": seen.addingTimeInterval(-60)], dropped: 3))
        #expect(model.flowAggregates.count == 1 && model.flowAggregates.values.first?.records == 4 && model.flowAggregates.values.first?.flow.bytes == 400)
        // Gönderici zamanı geri gitmez.
        #expect(model.flowExporters["192.168.1.1"] == seen)
    }

    // MARK: - L-26 Şifresiz izler

    @Test func notificationHistoryIsClearedAtOnce() throws {
        let (model, defaults, folder) = try makeRoundTwoModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.notificationsMuted = true
        model.notify(title: "Title", body: "Program → host.example")
        #expect(model.notificationLog.count == 1)
        model.clearNotificationLog()
        #expect(model.notificationLog.isEmpty && model.notificationSaveTask == nil)
    }

    @Test func deletingSavedHistoryAlsoClearsTheNotificationHistory() throws {
        let (model, defaults, folder) = try makeRoundTwoModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.notificationsMuted = true
        model.notify(title: "Title", body: "Program → host.example")
        #expect(model.notificationLog.count == 1)
        model.eraseSavedHistory()
        #expect(model.notificationLog.isEmpty && model.notificationSaveTask == nil)
    }

    @Test func answeredAlertDoesNotLogTheRemote() throws {
        let (model, defaults, folder) = try makeRoundTwoModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let host = "trace-\(UUID().uuidString.lowercased()).example"
        let process = ProcessIdentity(path: "/Applications/Trace.app/Contents/MacOS/Trace", bundleIdentifier: "test.trace", signingIdentifier: "test.trace", teamIdentifier: "TEAM", displayName: "Trace")
        let flow = FlowDescriptor(process: process, pid: 7, direction: .outgoing, ipProtocol: .tcp, remoteHost: host, remoteAddress: "203.0.113.8", remotePort: 443)
        model.decide(flow, action: .deny, template: nil, once: true, presentNext: false)
        let entries = AppLog.shared.entries.filter { $0.message.hasPrefix("Alert answered") }
        #expect(!entries.isEmpty)
        #expect(!entries.contains { ($0.detail ?? "").contains(host) || $0.message.contains(host) || $0.message.contains("/Applications/Trace.app") })
    }
}
