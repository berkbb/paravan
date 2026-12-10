// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// TCP durumu ve yerel adres: yuvalardan kayda taşınma, durum değişimi, eski kayıtların okunması, dışa aktarma ve
/// `state:` / `pid:` / `local:` arama kapsamları.
@Suite struct TCPStateSearchTests {
    private let identities = { (_: Int32, command: String) in identity(command) }

    private func lsof(state: String) -> String {
        "p321\ncCurl\nPTCP\nn192.168.1.5:52345->203.0.113.7:443\nTST=\(state)\n"
    }

    // MARK: - lsof metni

    @Test func lsofStateAndLocalAddressReachTheRecordAndFollowTheSocket() throws {
        var state = SamplingState()
        let first = state.apply(sockets: SamplingParsers.parseLsof(lsof(state: "ESTABLISHED")), bytes: [], identities: identities, includeLocal: true)
        let record = try #require(first.records.first)
        #expect(record.tcpState == "ESTABLISHED" && record.localAddress == "192.168.1.5" && record.localPort == 52345)
        #expect(record.localEndpoint == "192.168.1.5:52345")
        #expect(first.tcpStates.isEmpty)

        // Aynı durum: değişiklik bildirilmez; farklı durum: aynı kayıt için bildirilir.
        let same = state.apply(sockets: SamplingParsers.parseLsof(lsof(state: "ESTABLISHED")), bytes: [], identities: identities, includeLocal: true)
        #expect(same.records.isEmpty && same.tcpStates.isEmpty)
        let changed = state.apply(sockets: SamplingParsers.parseLsof(lsof(state: "CLOSE_WAIT")), bytes: [], identities: identities, includeLocal: true)
        #expect(changed.records.isEmpty && changed.tcpStates == [record.id: "CLOSE_WAIT"])

        // Okunamayan durum son bilinen durumu silmez; sonra gelen değişiklik yine bildirilir.
        let unknown = state.apply(sockets: SamplingParsers.parseLsof(lsof(state: "WEIRD")), bytes: [], identities: identities, includeLocal: true)
        #expect(unknown.tcpStates.isEmpty)
        let lastAck = state.apply(sockets: SamplingParsers.parseLsof(lsof(state: "LAST_ACK")), bytes: [], identities: identities, includeLocal: true)
        #expect(lastAck.tcpStates == [record.id: "LAST_ACK"])
    }

    @Test func recordKeepsItsLastStateWhenTheConnectionEnds() throws {
        var state = SamplingState()
        var log = ConnectionLog(capacity: 10)
        func run(_ text: String) {
            let update = state.apply(sockets: SamplingParsers.parseLsof(text), bytes: [], identities: identities, includeLocal: true)
            for record in update.records { log.upsert(record) }
            for id in update.closedIDs { log.update(id: id) { $0.endedAt = Date() } }
            for (id, value) in update.tcpStates { log.update(id: id) { $0.tcpState = value } }
        }
        run(lsof(state: "ESTABLISHED"))
        run(lsof(state: "FIN_WAIT_2"))
        run("")
        let record = try #require(log.records.first)
        #expect(log.records.count == 1 && record.endedAt != nil && record.tcpState == "FIN_WAIT_2")
    }

    @Test func unknownLsofStateTextAndUDPHaveNoState() throws {
        var state = SamplingState()
        let text = "p321\ncCurl\nPTCP\nn10.0.0.2:5000->203.0.113.7:443 (<script>)\nPUDP\nn10.0.0.2:5353->203.0.113.8:53\n"
        let update = state.apply(sockets: SamplingParsers.parseLsof(text), bytes: [], identities: identities, includeLocal: true)
        #expect(update.records.count == 2)
        let tcp = try #require(update.records.first { $0.ipProtocol == .tcp })
        let udp = try #require(update.records.first { $0.ipProtocol == .udp })
        #expect(tcp.tcpState == nil && tcp.localAddress == "10.0.0.2")
        #expect(udp.tcpState == nil && udp.localAddress == "10.0.0.2")
        #expect(SamplingParsers.knownTCPState("established") == nil && SamplingParsers.knownTCPState(nil) == nil)
        #expect(SamplingParsers.knownTCPState("SYN_SENT") == "SYN_SENT")
        // UDP yuvasında durum metni olsa bile kayda yazılmaz.
        var other = SamplingState()
        let udpWithText = SamplingParsers.OpenSocket(
            pid: 5, command: "x", ipProtocol: .udp, localAddress: "*", localPort: 5000, remoteAddress: "203.0.113.9", remotePort: 53, state: "ESTABLISHED"
        )
        let record = try #require(other.apply(sockets: [udpWithText], bytes: [], identities: identities, includeLocal: true).records.first)
        #expect(record.tcpState == nil && record.localAddress == nil && record.localEndpoint == nil)
    }

    // MARK: - Çekirdek yuva listesi

    @Test func kernelListStateAndLocalAddressReachTheRecordAndFollowTheSocket() throws {
        func snapshot(state: Int32) -> KernelSocketList.Snapshot {
            KernelSocketList.Snapshot(sockets: [
                KernelSocketList.Socket(
                    pid: Int32(getpid()), uid: UInt32(getuid()), ipProtocol: .tcp, localAddress: "fe80::1", localPort: 50_000,
                    remoteAddress: "2001:db8::7", remotePort: 443, tcpState: state, counters: KernelSocketList.Counters(rxBytes: 1, txBytes: 1, rxPackets: 1, txPackets: 1)
                ),
            ])
        }
        var names = ProcessKeyedCache<String>(), users: [UInt32: String] = [:]
        var state = SamplingState()
        func apply(_ snapshot: KernelSocketList.Snapshot) -> SamplingState.Update {
            let open = KernelSocketList.openSockets(snapshot, names: &names, users: &users)
            return state.apply(sockets: open, bytes: [], identities: identities, includeLocal: true, socketCounters: KernelSocketList.counters(snapshot, names: names))
        }
        let established = try #require(KernelSocketList.tcpStateNames.firstIndex(of: "ESTABLISHED"))
        let closeWait = try #require(KernelSocketList.tcpStateNames.firstIndex(of: "CLOSE_WAIT"))
        let first = apply(snapshot(state: Int32(established)))
        let record = try #require(first.records.first)
        #expect(record.tcpState == "ESTABLISHED" && record.localAddress == "fe80::1")
        #expect(record.localEndpoint == "[fe80::1]:50000")
        let second = apply(snapshot(state: Int32(closeWait)))
        #expect(second.records.isEmpty && second.tcpStates == [record.id: "CLOSE_WAIT"])
        // Bilinmeyen durum dizini: son durum korunur, değişiklik yok.
        let third = apply(snapshot(state: 99))
        #expect(third.tcpStates.isEmpty && state.socketStates[record.id] == "CLOSE_WAIT")
        let closed = state.apply(sockets: [], bytes: [], identities: identities, includeLocal: true)
        #expect(closed.closedIDs == [record.id] && state.socketStates.isEmpty)
    }

    // MARK: - Kayıt biçimi

    @Test func recordsEncodedWithoutTheNewKeysStillDecode() throws {
        var record = ConnectionRecord(flow: flow(), outcome: .allowed)
        record.tcpState = "ESTABLISHED"
        record.localAddress = "192.0.2.10"
        let full = try JSONSerialization.jsonObject(with: ParavanIPC.encoder.encode(record)) as? [String: Any]
        #expect(full?["tcpState"] as? String == "ESTABLISHED" && full?["localAddress"] as? String == "192.0.2.10")
        let roundTrip = try ParavanIPC.decoder.decode(ConnectionRecord.self, from: ParavanIPC.encoder.encode(record))
        #expect(roundTrip.id == record.id && roundTrip.tcpState == "ESTABLISHED" && roundTrip.localAddress == "192.0.2.10")

        // Eski geçmiş dosyası ya da XPC yükü: iki anahtar yok.
        var object = try #require(full)
        object.removeValue(forKey: "tcpState")
        object.removeValue(forKey: "localAddress")
        let legacy = try ParavanIPC.decoder.decode(ConnectionRecord.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(legacy.id == record.id && legacy.tcpState == nil && legacy.localAddress == nil)

        // Bilinmeyen alanlar yazılmaz: yeni anahtarlar yalnızca değer varken eklenir.
        let plain = ConnectionRecord(flow: flow(), outcome: .allowed)
        let plainObject = try #require(try JSONSerialization.jsonObject(with: ParavanIPC.encoder.encode(plain)) as? [String: Any])
        #expect(plainObject["tcpState"] == nil && plainObject["localAddress"] == nil)

        // Geçmiş anlık görüntüsü de aynı kaydı taşır.
        let snapshot = HistorySnapshot(records: [record], samples: [])
        let decoded = try JSONDecoder().decode(HistorySnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded.records.first?.tcpState == "ESTABLISHED" && decoded.records.first?.localAddress == "192.0.2.10")
    }

    @Test func localEndpointFormatsAddressAndPort() {
        var record = ConnectionRecord(flow: flow(), outcome: .allowed)
        #expect(record.localEndpoint == nil)
        record.localAddress = "192.0.2.10"
        #expect(record.localEndpoint == "192.0.2.10")
        record.localPort = 5000
        #expect(record.localEndpoint == "192.0.2.10:5000")
        record.localAddress = "::1"
        #expect(record.localEndpoint == "[::1]:5000")
    }

    // MARK: - Dışa aktarma

    @Test func exportsCarryTheStateAtTheEnd() throws {
        var record = ConnectionRecord(flow: flow(), outcome: .allowed)
        record.tcpState = "TIME_WAIT"
        let csv = Insights.csv([record, ConnectionRecord(flow: flow(), outcome: .denied)])
        let lines = csv.split(separator: "\n")
        #expect(lines[0] == "started,ended,process,path,pid,direction,protocol,host,address,port,country,sent_bytes,received_bytes,outcome,tcp_state")
        #expect(lines[1].hasSuffix(",allowed,TIME_WAIT") && lines[2].hasSuffix(",denied,"))
        let objects = try #require(try JSONSerialization.jsonObject(with: Insights.json([record])) as? [[String: Any]])
        #expect(objects.first?.count == 15 && objects.first?["tcp_state"] as? String == "TIME_WAIT")
    }

    // MARK: - Arama kapsamları

    @Test func newScopesParseAndMatchWithoutOverMatching() {
        #expect(SearchQuery.scopes.isSuperset(of: ["state", "pid", "local"]))
        let fields: [String: [String]] = ["state": ["ESTABLISHED"], "pid": ["123"], "local": ["192.168.1.5", "52345"], "port": ["443"]]
        #expect(SearchQuery("state:established").matches(fields))
        #expect(SearchQuery("STATE:Established").matches(fields))
        #expect(!SearchQuery("state:close_wait").matches(fields))
        #expect(SearchQuery("pid:123").matches(fields))
        #expect(!SearchQuery("pid:12").matches(fields))
        #expect(!SearchQuery("pid:1234").matches(fields))
        #expect(SearchQuery("local:192.168.1.5").matches(fields))
        #expect(SearchQuery("local:52345").matches(fields))
        #expect(!SearchQuery("local:443").matches(fields))
        #expect(!SearchQuery("local:10.0.0.1").matches(fields))
        #expect(!SearchQuery("state:established").matches(["state": [""]]))
        #expect(SearchQuery.applyingScope("pid", to: "x local:5") == "x pid:5")
        // IPv6 yerel adres: ilk iki nokta kapsamı ayırır.
        #expect(SearchQuery("local:fe80::1").matches(["local": ["fe80::1", "546"]]))
    }

    @Test func unscopedTermsSkipTheScopedOnlyFields() {
        #expect(SearchQuery.scopedOnlyFields == ["state", "pid", "local"])
        let fields: [String: [String]] = [
            "app": ["Curl"], "ip": ["203.0.113.7"], "port": ["443"],
            "state": ["ESTABLISHED"], "pid": ["321"], "local": ["192.168.1.5", "52345"],
        ]
        // Kapsamsız terim yalnızca bu alanlardaki değerle eşleşmez…
        #expect(!SearchQuery("192.168").matches(fields))
        #expect(!SearchQuery("192.168.1.5").matches(fields))
        #expect(!SearchQuery("52345").matches(fields))
        #expect(!SearchQuery("est").matches(fields))
        #expect(!SearchQuery("established").matches(fields))
        #expect(!SearchQuery("321").matches(fields))
        // …kapsamlı terim aynı değerleri bulur.
        #expect(SearchQuery("local:192.168.1.5").matches(fields))
        #expect(SearchQuery("local:52345").matches(fields))
        #expect(SearchQuery("state:est").matches(fields))
        #expect(SearchQuery("pid:321").matches(fields))
        // Öteki alanlarda kapsamsız arama değişmez.
        #expect(SearchQuery("curl 443 203.0.113.7").matches(fields))
    }
}
