// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct EnrichmentTests {
    @Test func servicesParseAndSystemTableKnowsCommonPorts() {
        let names = ServiceNames(parsing: "# comment\nhttps 443/tcp # HTTP over TLS\nhttps 443/udp\nmdns 5353/udp\nweird 70000/tcp\nnbp 2/ddp\n")
        #expect(names.name(port: 443, ipProtocol: .tcp) == "https")
        #expect(names.name(port: 5353, ipProtocol: .any) == "mdns")
        #expect(names.name(port: 5353, ipProtocol: .tcp) == nil)
        #expect(names.table.count == 3)
        #expect(ServiceNames.system.name(port: 22, ipProtocol: .tcp) == "ssh")
    }

    @Test func asnDatabaseRoundTripAndLookup() throws {
        var builder = ASNDatabaseBuilder()
        builder.add(csv: """
        1.0.0.0,1.0.0.255,13335,"Cloudflare, Inc."
        1.0.1.0,1.0.3.255,13335,"Cloudflare, Inc."
        8.8.8.0,8.8.8.255,15169,Google LLC
        2606:4700::,2606:4700:ffff:ffff:ffff:ffff:ffff:ffff,13335,"Cloudflare, Inc."
        bad,line
        """)
        #expect(builder.ipv4Count == 2 && builder.ipv6Count == 1 && builder.organizationCount == 2 && builder.skippedLines == 1)
        let database = try ASNDatabase(data: builder.encoded())
        #expect(database.organization(for: "1.0.2.9")?.label == "AS13335 Cloudflare, Inc.")
        #expect(database.organization(for: "8.8.8.8")?.name == "Google LLC")
        #expect(database.organization(for: "2606:4700::1111")?.number == 13335)
        #expect(database.organization(for: "9.9.9.9") == nil)
        #expect(database.organization(for: "192.168.1.1") == nil)
        #expect(throws: (any Error).self) { try ASNDatabase(data: Data("PVCT".utf8)) }
        #expect(ASNDatabase.sourceURL(for: Date(timeIntervalSince1970: 1_800_000_000)).lastPathComponent == "dbip-asn-lite-2027-01.csv.gz")
    }

    @Test func reverseDNSForLoopback() {
        #expect(ReverseDNS.name(for: "127.0.0.1") == "localhost")
        #expect(ReverseDNS.name(for: "not-an-ip") == nil)
    }

    @Test func searchScopesForServiceAndOrganization() {
        let fields = ["service": ["https"], "org": ["AS15169 Google LLC"]]
        #expect(SearchQuery("service:https").matches(fields))
        #expect(SearchQuery("org:google").matches(fields))
        #expect(!SearchQuery("org:cloudflare").matches(fields))
    }
}

@Suite struct WatchlistTests {
    @Test func flagsOnlyEnabledEntriesOfWatchLists() {
        let watch = Blocklist(name: "Watch", url: URL(string: "https://example.com/w")!, disabledEntries: ["off.example"], isWatchlist: true)
        let blocking = Blocklist(name: "Block", url: URL(string: "https://example.com/b")!)
        let result = BlocklistParser.Result(format: .domains, domains: ["tracker.example", "off.example"], addresses: ["203.0.113.0/24"], rules: [], skippedLines: 0)
        let watchRules = BlocklistParser.rules(for: result, blocklist: watch, approved: true)
        #expect(watchRules.allSatisfy { !$0.isEnabled }) // işaretleme listesi engellemez
        let blockRules = BlocklistParser.rules(for: BlocklistParser.Result(format: .domains, domains: ["ads.example"], rules: [], skippedLines: 0), blocklist: blocking, approved: true)
        let list = Watchlist(blocklists: [watch, blocking], rules: watchRules + blockRules)
        #expect(list.match(host: "cdn.tracker.example", address: "1.1.1.1") == watch.id)
        #expect(list.match(host: nil, address: "203.0.113.9") == watch.id)
        #expect(list.match(host: "off.example", address: "1.1.1.1") == nil)
        #expect(list.match(host: "ads.example", address: "1.1.1.1") == nil)
        var disabledWatch = watch
        disabledWatch.isEnabled = false
        #expect(Watchlist(blocklists: [disabledWatch], rules: watchRules).isEmpty)
    }
}

@Suite struct NetworkTableTests {
    let netstat = """
    Routing tables

    Internet:
    Destination        Gateway            Flags               Netif Expire
    default            192.168.50.1       UGScg                 en1
    10.8               10.8.0.1           UGSc                utun3
    127                127.0.0.1          UCS                   lo0
    127.0.0.1          127.0.0.1          UH                    lo0
    192.168.50         link#12            UCS                   en1      !
    192.168.50.1/32    link#12            UCS                   en1      !
    224.0.0/4          link#12            UmCS                  en1      !

    Internet6:
    Destination                             Gateway                                 Flags               Netif Expire
    default                                 fe80::%utun0                            UGcIg               utun0
    ::1                                     ::1                                     UHL                   lo0
    fe80::%lo0/64                           fe80::1%lo0                             UcI                   lo0
    """

    @Test func longestPrefixPicksTheInterface() {
        let table = RouteTable(parsing: netstat)
        #expect(table.interface(for: "93.184.216.34") == "en1")
        #expect(table.interface(for: "10.8.1.2") == "utun3")
        #expect(table.interface(for: "127.0.0.1") == "lo0")
        #expect(table.interface(for: "192.168.50.7") == "en1")
        #expect(table.interface(for: "2606:4700::1111") == "utun0")
        #expect(table.interface(for: "::1") == "lo0")
        #expect(table.interface(for: "nonsense") == nil)
    }

    @Test func arpSkipsIncompleteAndMaskedAddresses() {
        let arp = """
        ? (192.168.50.1) at 3c:22:fb:1:2:3 on en1 ifscope [ethernet]
        ? (192.168.50.9) at (incomplete) on en1 ifscope [ethernet]
        ? (192.168.50.10) at 2:0:0:0:0:0 on en1 ifscope [ethernet]
        ? (192.168.50.255) at ff:ff:ff:ff:ff:ff on en1 ifscope [ethernet]
        """
        #expect(ArpTable.parse(arp) == ["192.168.50.1": "3c:22:fb:01:02:03"])
    }

    @Test func devicesComeFromLocalConnectionsAndArp() {
        var printer = ConnectionRecord(flow: flow(identity("Print"), host: nil, address: "192.168.50.20", port: 631), outcome: .allowed)
        printer.bytesIn = 10
        let internet = ConnectionRecord(flow: flow(identity("Web"), host: "example.com", address: "93.184.216.34"), outcome: .allowed)
        let loop = ConnectionRecord(flow: flow(identity("Loop"), host: nil, address: "127.0.0.1"), outcome: .allowed)
        let devices = LocalDevice.collect(records: [printer, internet, loop], arp: ["192.168.50.1": "3c:22:fb:01:02:03"]) { $0.displayName }
        #expect(devices.map(\.address) == ["192.168.50.20", "192.168.50.1"])
        #expect(devices[0].processes == ["Print"] && devices[0].bytes == 10 && devices[1].mac == "3c:22:fb:01:02:03")
    }
}

@Suite struct ServiceCategoryTests {
    @Test func categoriesParseAndBundledTableCoversCommonServices() {
        let table = ServiceCategory.parse("# note\nHTTPS\tweb\nssh\tremote\nfoo\tunknownkind\nbad line\n")
        #expect(table == ["https": .web, "ssh": .remote])
        #expect(ServiceCategory.category(of: "https") == .web)
        #expect(ServiceCategory.category(of: "ssh") == .remote)
        #expect(ServiceCategory.category(of: nil) == nil)
        #expect(ServiceCategory.table.count > 3_000)
    }
}

@Suite struct AddressKindTests {
    @Test func classifiesSpecialRangesAndWarnsAboutUnusualOnes() {
        #expect(AddressKind.classify("100.72.1.1")?.kind == .carrierGradeNAT)
        #expect(AddressKind.classify("192.0.2.10")?.kind == .documentation)
        #expect(AddressKind.classify("2001:db8::1")?.range == "2001:db8::/32")
        #expect(AddressKind.classify("fd12::1")?.kind == .uniqueLocal)
        #expect(AddressKind.classify("255.255.255.255")?.kind == .broadcast)
        #expect(AddressKind.classify("93.184.216.34") == nil)
        #expect(AlertWarning.warnings(processPath: "/x", host: nil, address: "198.18.0.5") == [.unusualAddress(address: "198.18.0.5", kind: .benchmarking, range: "198.18.0.0/15")])
        #expect(AlertWarning.warnings(processPath: "/x", host: nil, address: "192.168.1.1").isEmpty)
    }
}

@Suite struct PingerTests {
    @Test func checksumAndPacketShape() {
        let packet = Pinger.echoRequest(identifier: 0x1234, sequence: 1, ipv6: false)
        #expect(packet.count == 16 && packet[0] == 8)
        #expect(Pinger.checksum(packet) == 0) // sağlama doğruysa toplam sıfırlanır
        #expect(Pinger.isEchoReply([0x45] + Array(repeating: 0, count: 19) + [0, 0, 0, 0, 0x12, 0x34, 0, 1], sequence: 1, ipv6: false))
        #expect(!Pinger.isEchoReply([129, 0, 0, 0, 0, 0, 0, 2], sequence: 1, ipv6: true))
    }

    @Test func loopbackAnswers() {
        guard case .success(let milliseconds) = Pinger.measure("127.0.0.1", count: 2, timeout: 1) else {
            Issue.record("loopback did not answer")
            return
        }
        #expect(milliseconds >= 0 && milliseconds < 1_000)
        #expect(Pinger.measure("nope") == .failure(.invalidAddress))
    }
}

@Suite struct NotificationLogTests {
    @Test func storeRoundTripsAndKeepsTheNewest() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-notify-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = NotificationLogStore(fileURL: url)
        #expect(store.load().isEmpty)
        let entries = (0..<(NotificationLogStore.limit + 5)).map { LoggedNotification(title: "T\($0)", body: "B") }
        try store.save(entries)
        let loaded = store.load()
        #expect(loaded.count == NotificationLogStore.limit && loaded.last?.title == "T\(NotificationLogStore.limit + 4)")
    }

    @Test func webhookAcceptsOnlyHTTPSAndSendsJSON() throws {
        #expect(Webhook.isAcceptable("http://example.com/x") == nil)
        #expect(Webhook.isAcceptable("https://") == nil)
        let url = try #require(Webhook.isAcceptable(" https://ntfy.example/topic "))
        let request = try Webhook.request(for: LoggedNotification(date: Date(timeIntervalSince1970: 0), title: "Hi", body: "There"), url: url, version: "1.0")
        #expect(request.httpMethod == "POST" && request.value(forHTTPHeaderField: "User-Agent") == "Paravan/1.0")
        let body = try #require(request.httpBody)
        let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(payload == ["app": "Paravan", "title": "Hi", "message": "There", "date": "1970-01-01T00:00:00Z"])
    }
}

@Suite struct PacketCountTests {
    @Test func nettopPacketColumnsAreReadInAnyOrder() {
        let rows = SamplingParsers.parseNettop(",packets_in,bytes_in,packets_out,bytes_out,\napsd.425,250,26487,312,162660,\n")
        #expect(rows.first.map { [$0.packetsIn, $0.bytesIn, $0.packetsOut, $0.bytesOut] } == [250, 26487, 312, 162660])
        let legacy = SamplingParsers.parseNettop(",bytes_in,bytes_out,\napsd.425,10,20,\n")
        #expect(legacy.first?.packetsIn == 0 && legacy.first?.bytesOut == 20)
    }

    @Test func packetsReachSamplesAndOldHistoryStillDecodes() throws {
        var state = SamplingState()
        let update = state.applyBytes([SamplingParsers.ProcessBytes(pid: 1, name: "a", bytesIn: 100, bytesOut: 50, packetsIn: 4, packetsOut: 2)], deltas: true)
        #expect(update.sample.packetsIn == 4 && update.processPackets[1]?.packetsOut == 2)
        var history = TrafficHistory()
        history.accumulate(update.sample, bucket: 60)
        history.accumulate(update.sample, bucket: 60)
        #expect(history.samples.last?.packetsIn == 8)
        let old = try JSONDecoder().decode(TrafficSample.self, from: Data(#"{"date":0,"bytesIn":1,"bytesOut":2}"#.utf8))
        #expect(old.packetsIn == 0 && old.bytesOut == 2)
        let encoded = try JSONEncoder().encode(TrafficSample(date: Date(timeIntervalSince1970: 0), bytesIn: 1, bytesOut: 2))
        #expect(String(decoding: encoded, as: UTF8.self).contains("packets") == false)
    }
}

@Suite struct RemainingCandDTests {
    @Test func clustersByZoom() {
        let points = [
            MapClustering.Point(id: "paris", latitude: 48.85, longitude: 2.35),
            MapClustering.Point(id: "brussels", latitude: 50.85, longitude: 4.35),
            MapClustering.Point(id: "tokyo", latitude: 35.68, longitude: 139.7),
        ]
        let world = MapClustering.clusters(points, span: 360)
        #expect(world.count == 2 && world[0].ids == ["paris", "brussels"] && world[1].ids == ["tokyo"])
        #expect(world[0].minLatitude == 48.85 && world[0].maxLongitude == 4.35)
        #expect(MapClustering.clusters(points, span: 5).count == 3)
    }

    @Test func appleServiceExplanationsOnlyForAppleCode() {
        let apple = ProcessIdentity(path: "/usr/libexec/trustd", signingIdentifier: "com.apple.trustd", displayName: "trustd", isAppleSystem: true)
        let impostor = ProcessIdentity(path: "/tmp/trustd", signingIdentifier: "evil.trustd", teamIdentifier: "EVIL", displayName: "trustd")
        #expect(AppleServices.explanation(for: apple) == .appleServiceTrust)
        #expect(AppleServices.explanation(for: impostor) == nil)
        #expect(AppleServices.explanations.count == 30)
    }

    @Test func syntheticInputClassification() {
        #expect(!SyntheticInput.isSynthetic(sourceStateID: SyntheticInput.hidSystemState, voiceOverRunning: false))
        #expect(SyntheticInput.isSynthetic(sourceStateID: -1, voiceOverRunning: false))
        #expect(SyntheticInput.isSynthetic(sourceStateID: 0, voiceOverRunning: true))
        #expect(SyntheticInput.isSynthetic(sourceStateID: nil, voiceOverRunning: false))
        #expect(!SyntheticInput.isSynthetic(sourceStateID: nil, voiceOverRunning: true))
    }
}

@Suite struct NetworkKeepCurrentTests {
    @Test func keepCurrentLeavesTheActiveProfile() throws {
        let work = UUID(), home = UUID()
        let switching = ProfileSwitching(isEnabled: true, assignments: [
            NetworkAssignment(id: "cafe", displayName: "Cafe", profileID: nil, keepsCurrentProfile: true),
            NetworkAssignment(id: "office", displayName: "Office", profileID: work),
        ])
        #expect(switching.profile(forNetwork: "cafe", current: home) == .some(home))
        #expect(switching.profile(forNetwork: "office", current: home) == .some(work))
        // Eski dosyalarda alan yoktur.
        let legacy = try JSONDecoder().decode(NetworkAssignment.self, from: Data(#"{"id":"x","displayName":"X","lastSeen":0}"#.utf8))
        #expect(legacy.keepsCurrentProfile == nil)
    }
}

@Suite struct UpdateListTests {
    @Test func prereleasesOnlyWhenAsked() throws {
        let json = #"[{"tag_name":"v2.0-beta","html_url":"https://github.com/o/r/releases/tag/v2.0-beta","prerelease":true,"draft":false},{"tag_name":"v1.9","html_url":"https://github.com/o/r/releases/tag/v1.9","prerelease":false,"draft":false}]"#
        #expect(try AppUpdateChecker.parseList(Data(json.utf8), repository: "o/r", allowPrerelease: true).version.hasPrefix("2.0"))
        #expect(try AppUpdateChecker.parseList(Data(json.utf8), repository: "o/r", allowPrerelease: false).version == "1.9")
    }
}

@Suite struct ProcessTreeAndCaptureTests {
    @Test func parentOfThisProcessIsKnown() {
        let parent = ProcessTree.parentPID(of: getpid())
        #expect(parent == getppid())
        #expect(ProcessTree.parentPID(of: -1) == nil)
    }

    @Test func captureCommandIsSafe() {
        #expect(PacketCapture.filter(address: "93.184.216.34", port: 443) == "host 93.184.216.34 and port 443")
        #expect(PacketCapture.filter(address: "2001:db8::1", port: nil) == "ip6 host 2001:db8::1")
        #expect(PacketCapture.filter(address: "1.2.3.4; rm -rf /", port: nil) == nil)
        let command = PacketCapture.command(filter: "host 1.2.3.4", file: "/Users/x/Downloads/Paravan-1.pcap", seconds: 30, owner: 501)
        #expect(command == "/usr/sbin/tcpdump -i any -n -G 30 -W 1 -w '/Users/x/Downloads/Paravan-1.pcap' host 1.2.3.4 2>/dev/null ; /usr/sbin/chown 501 '/Users/x/Downloads/Paravan-1.pcap'")
        #expect(PacketCapture.command(filter: "host 1.2.3.4", file: "/tmp/a'b.pcap", seconds: 30, owner: 501) == nil)
        #expect(PacketCapture.command(filter: "host 1.2.3.4; reboot", file: "/tmp/a.pcap", seconds: 30, owner: 501) == nil)
    }
}

@Suite struct ChartPagingTests {
    @Test func bucketsEndAtAPastMoment() {
        var history = TrafficHistory(capacity: 100)
        let now = Date()
        history.append(TrafficSample(date: now.addingTimeInterval(-3_000), bytesIn: 7, bytesOut: 0))
        history.append(TrafficSample(date: now.addingTimeInterval(-10), bytesIn: 9, bytesOut: 0))
        let past = history.buckets(count: 10, window: 600, now: now.addingTimeInterval(-2_700))
        #expect(past.reduce(0) { $0 + $1.bytesIn } == 7)
        let current = history.buckets(count: 10, window: 600, now: now)
        #expect(current.reduce(0) { $0 + $1.bytesIn } == 9)
    }
}

@Suite struct InterfaceCounterTests {
    @Test func readsTotalsAndHandlesWrap() {
        // Bu Mac'in arayüzleri okunabilir; lo0 dışarıda kalır.
        let counters = InterfaceCounters.read()
        #expect(counters != nil)
        let previous = InterfaceCounters(bytesIn: UInt64(UInt32.max) - 10, bytesOut: 100, packetsIn: 5, packetsOut: 5)
        let current = InterfaceCounters(bytesIn: 20, bytesOut: 150, packetsIn: 7, packetsOut: 5)
        let delta = InterfaceCounters.delta(from: previous, to: current)
        #expect(delta.bytesIn == 31 && delta.bytesOut == 50 && delta.packetsIn == 2 && delta.packetsOut == 0)
        let sample = delta.sample(at: Date(timeIntervalSince1970: 1))
        #expect(sample.bytesIn == 31 && sample.bytesOut == 50 && sample.packetsIn == 2)
    }
}
