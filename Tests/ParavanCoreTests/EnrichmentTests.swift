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
