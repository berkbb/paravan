// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct RuleDocumentTests {
    @Test func roundTrip() throws {
        let rule = Rule(process: identity("Safari", signing: "com.apple.Safari"), action: .deny, ports: .range(80...443), remote: .domain("example.com"), lifetime: .oneDay, notes: "test")
        let document = RuleDocument(rules: [rule], profiles: [Profile(name: "Home")], blocklists: [Blocklist(name: "L", url: URL(string: "https://example.com/hosts")!)])
        let decoded = try RuleDocument.decode(try document.encoded())
        #expect(decoded.rules == [rule])
        #expect(decoded.profiles.first?.name == "Home")
        #expect(decoded.blocklists.first?.name == "L")
        #expect(decoded.version == RuleDocument.currentVersion)
    }

    @Test func decodesMinimalLegacyRule() throws {
        let json = """
        {"rules":[{"process":{"path":"/bin/x","displayName":"x","isAppleSystem":false},"action":"allow"}]}
        """
        let document = try RuleDocument.decode(Data(json.utf8))
        let rule = try #require(document.rules.first)
        #expect(rule.direction == .outgoing && rule.ports == .any && rule.remote == .any && rule.isEnabled && rule.isApproved)
    }

    @Test func decodesBareRuleArray() throws {
        let rule = Rule(process: .anyProcess, action: .allow)
        let data = try RuleDocument.encoder().encode([rule])
        #expect(try RuleDocument.decode(data).rules == [rule])
    }

    @Test func storeSavesAtomicallyAndKeepsBackup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanStore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        #expect(store.load() == nil)
        try store.save(RuleDocument(rules: [Rule(process: .anyProcess, action: .allow)]))
        try store.save(RuleDocument(rules: [Rule(process: .anyProcess, action: .deny), Rule(process: .anyProcess, action: .allow)]))
        #expect(store.load()?.rules.count == 2)
        #expect(FileManager.default.fileExists(atPath: store.fileURL.appendingPathExtension("bak").path))
        // Bozuk ana dosya: yedekten okunur.
        try Data("garbage".utf8).write(to: store.fileURL)
        #expect(store.load()?.rules.count == 1)
        let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
    }

    @Test func operations() {
        let a = Rule(process: .anyProcess, action: .allow, remote: .domain("a.com"))
        var b = a
        b.id = UUID()
        #expect(RuleOperations.duplicates(in: [a, b]).count == 1)
        var rules = [a]
        #expect(RuleOperations.merge([b, Rule(process: .anyProcess, action: .deny)], into: &rules, approved: false) == 1)
        #expect(rules.count == 2 && rules.last?.isApproved == false)
        let quit = Rule(process: identity("X"), action: .allow, lifetime: .untilQuit)
        #expect(RuleOperations.pruneExpired([quit], runningProcessKeys: []).isEmpty)
        #expect(RuleOperations.pruneExpired([quit], runningProcessKeys: [quit.process.matchKey]).count == 1)
        // Oturum kuralları yalnızca Mac son açıldığından önce oluşturulduysa gider (uygulama yeniden başlayınca kalır).
        #expect(RuleOperations.pruneSessionRules([quit, a], bootTime: quit.createdAt.addingTimeInterval(1)) == [a])
        #expect(RuleOperations.pruneSessionRules([quit, a], bootTime: quit.createdAt.addingTimeInterval(-1)) == [quit, a])
        #expect(RuleOperations.pruneSessionRules([quit, a], bootTime: nil) == [a])
        #expect(RuleOperations.pruneAtLogout([quit, a]) == [a])
        // Oturum kapanınca "oturum kapanana dek" gider, "yeniden başlatılana dek" kalır; açılışta ikisi de gider.
        let logout = Rule(process: identity("Y"), action: .allow, lifetime: .untilLogout)
        let restart = Rule(process: identity("Z"), action: .allow, lifetime: .untilRestart)
        #expect(RuleOperations.pruneAtLogout([logout, restart]) == [restart])
        #expect(RuleOperations.pruneSessionRules([logout, restart], bootTime: nil).isEmpty)
        // Süzgeç kipinde çalışan süreçler yolla verilir.
        #expect(RuleOperations.pruneExpired([quit], runningPaths: []).isEmpty)
        #expect(RuleOperations.pruneExpired([quit], runningPaths: [quit.process.path]).count == 1)
        #expect(SystemClock.bootTime().map { $0 < Date() } == true)
        #expect(!SystemClock.runningExecutablePaths().isEmpty)
        RuleOperations.recordUse(of: a.id, in: &rules)
        #expect(rules[0].useCount == 1 && rules[0].lastUsedAt != nil)
    }

    @Test func replaceGroupKeepsApproval() {
        let group = UUID()
        var old = Rule(process: .anyProcess, action: .deny, remote: .domain("ads.com"), isApproved: true, groupID: group, origin: .blocklist)
        old.isApproved = true
        var rules = [old]
        let fresh = [
            Rule(process: .anyProcess, action: .deny, remote: .domain("ads.com"), isApproved: false, groupID: group, origin: .blocklist),
            Rule(process: .anyProcess, action: .deny, remote: .domain("new.com"), isApproved: false, groupID: group, origin: .blocklist),
        ]
        RuleOperations.replaceGroup(group, with: fresh, in: &rules)
        #expect(rules.count == 2)
        #expect(rules.first { $0.remote == .domain("ads.com") }?.isApproved == true)
        #expect(rules.first { $0.remote == .domain("new.com") }?.isApproved == false)
    }
}

@Suite struct BlocklistParserTests {
    @Test func hostsFormat() {
        let text = """
        # comment
        127.0.0.1 localhost
        0.0.0.0 ads.example.com # inline
        0.0.0.0 Tracker.Example.net
        ::1 ip6-localhost
        garbage line here
        """
        let result = BlocklistParser.parse(text, format: .automatic)
        #expect(result.format == .hosts)
        #expect(result.domains == ["ads.example.com", "tracker.example.net"])
        // localhost satırları ve çöp satır atlanır.
        #expect(result.skippedLines == 3)
    }

    @Test func domainsAndAdblock() {
        #expect(BlocklistParser.parse("a.com\nb.org\n\n! note\na.com", format: .automatic).domains == ["a.com", "b.org"])
        let adblock = BlocklistParser.parse("||ads.com^\n||tracker.net^$third-party\n||bad.com/path\n! comment", format: .automatic)
        #expect(adblock.format == .adblock)
        #expect(adblock.domains == ["ads.com", "tracker.net"])
    }

    @Test func paravanRulesFormat() throws {
        let data = try RuleDocument(rules: [Rule(process: .anyProcess, action: .deny, remote: .domain("x.com"))]).encoded()
        let result = BlocklistParser.parse(String(decoding: data, as: UTF8.self), format: .automatic)
        #expect(result.format == .paravanRules && result.rules.count == 1)
    }

    @Test func rulesFromDomains() {
        let list = Blocklist(name: "L", url: URL(string: "https://example.com/l")!)
        let rules = BlocklistParser.rules(for: ["a.com"], blocklist: list, approved: false)
        #expect(rules.first?.groupID == list.id && rules.first?.origin == .blocklist && rules.first?.action == .deny)
        #expect(!Blocklist.isAcceptableSource(URL(string: "http://example.com/l")!))
        #expect(list.needsUpdate())
        var updated = list
        updated.lastUpdated = Date()
        #expect(!updated.needsUpdate())
    }
}

@Suite struct SamplingParserTests {
    @Test func lsofFields() {
        let text = """
        p123
        cSafari
        PTCP
        n192.168.1.5:52345->17.253.144.10:443 (ESTABLISHED)
        PUDP
        n*:5353
        p456
        ccurl
        PTCP
        n[fe80::1]:5000->[2a00::1]:443 (SYN_SENT)
        """
        let sockets = SamplingParsers.parseLsof(text)
        #expect(sockets.count == 3)
        #expect(sockets[0].pid == 123 && sockets[0].remoteAddress == "17.253.144.10" && sockets[0].remotePort == 443 && sockets[0].state == "ESTABLISHED")
        #expect(!sockets[1].isConnected && sockets[1].localPort == 5353)
        #expect(sockets[2].remoteAddress == "2a00::1" && sockets[2].ipProtocol == .tcp)
    }

    @Test func nettopCSV() {
        let text = """
        time,,interface,state,bytes_in,bytes_out
        12:00:00.000,"Google Chrome Helper.1234",,,1000,2000
        12:00:00.000,curl.77,,,5,6
        """
        let rows = SamplingParsers.parseNettop(text)
        #expect(rows.count == 2)
        #expect(rows[0].pid == 1234 && rows[0].name == "Google Chrome Helper" && rows[0].bytesIn == 1000)
        #expect(rows[1].pid == 77 && rows[1].bytesOut == 6)
    }

    @Test func samplingStateProducesRecordsAndDeltas() {
        var state = SamplingState()
        let socket = SamplingParsers.OpenSocket(pid: 1, command: "x", ipProtocol: .tcp, localAddress: "10.0.0.2", localPort: 1, remoteAddress: "1.1.1.1", remotePort: 443, state: "ESTABLISHED")
        let first = state.apply(sockets: [socket], bytes: [.init(pid: 1, name: "x", bytesIn: 100, bytesOut: 50)], identities: { _, name in ProcessIdentity(path: "/bin/" + name) }, includeLocal: false)
        #expect(first.records.count == 1 && first.sample.bytesIn == 0)
        let second = state.apply(sockets: [socket], bytes: [.init(pid: 1, name: "x", bytesIn: 300, bytesOut: 60)], identities: { _, name in ProcessIdentity(path: "/bin/" + name) }, includeLocal: false)
        #expect(second.records.isEmpty && second.sample.bytesIn == 200 && second.sample.bytesOut == 10)
        let third = state.apply(sockets: [], bytes: [], identities: { _, name in ProcessIdentity(path: "/bin/" + name) }, includeLocal: false)
        #expect(third.closedIDs.count == 1)
    }

    @Test func trafficHistoryAndSummary() {
        var history = TrafficHistory(capacity: 5)
        let now = Date()
        for index in 0..<8 { history.append(TrafficSample(date: now.addingTimeInterval(Double(index - 8)), bytesIn: 10, bytesOut: 5)) }
        #expect(history.samples.count == 5)
        let buckets = history.buckets(count: 4, window: 8, now: now)
        #expect(buckets.count == 4 && buckets.reduce(0) { $0 + $1.bytesIn } == 50)
        var records = [ConnectionRecord(flow: flow(), outcome: .allowed)]
        records[0].bytesIn = 100
        var denied = ConnectionRecord(flow: flow(identity("Chrome"), host: "ads.com"), outcome: .denied)
        denied.decidedByRule = true
        records.append(denied)
        let summary = TrafficSummary(records: records)
        #expect(summary.processCount == 2 && summary.deniedCount == 1 && summary.unconfirmedCount == 1 && summary.bytesIn == 100)
        #expect(summary.topDomains.first?.title == "apple.com")
        #expect(TimeRange.lastHour.contains(now.addingTimeInterval(-100), now: now))
        #expect(!TimeRange.lastTwoMinutes.contains(now.addingTimeInterval(-500), now: now))
    }
}

@Suite struct NettopStreamTests {
    @Test func blocksAreSplitAtHeaders() {
        final class Sink: @unchecked Sendable {
            let lock = NSLock()
            var samples: [[SamplingParsers.ProcessBytes]] = []
        }
        let sink = Sink()
        let stream = NettopStream(interval: 1) { rows in sink.lock.withLock { sink.samples.append(rows) } }
        // İlk blok (süreç başlangıcından bu yana toplam) atlanır; sonraki bloklar fark örnekleridir.
        let text = ",bytes_in,bytes_out,\nlaunchd.1,999,999,\n,bytes_in,bytes_out,\nlaunchd.1,0,0,\nMail.42,100,20,\n,bytes_in,bytes_out,\nMail.42,5,6,\ncurl.7,1,2,\n,bytes_in,bytes_out,\n"
        // Parça parça gelir; satır ve blok sınırları korunmalı.
        for chunk in [text.prefix(17), text.dropFirst(17).prefix(30), text.dropFirst(47)] { stream.consume(Data(String(chunk).utf8)) }
        let samples = sink.lock.withLock { sink.samples }
        #expect(samples.count == 2)
        #expect(samples[0].count == 2 && samples[0][1].name == "Mail" && samples[0][1].bytesIn == 100)
        #expect(samples[1].count == 2 && samples[1][1].pid == 7 && samples[1][1].bytesOut == 2)
    }

    @Test func deltaModeUsesValuesDirectly() {
        var state = SamplingState()
        let first = state.applyBytes([.init(pid: 1, name: "x", bytesIn: 10, bytesOut: 5)], deltas: true)
        #expect(first.sample.bytesIn == 10 && first.sample.bytesOut == 5 && first.processBytes[1]?.bytesIn == 10)
        let cumulative = state.applyBytes([.init(pid: 1, name: "x", bytesIn: 40, bytesOut: 9)], deltas: false)
        #expect(cumulative.sample.bytesIn == 30 && cumulative.sample.bytesOut == 4)
    }
}

@Suite struct BlocklistEntryStateTests {
    let list = Blocklist(name: "Test", url: URL(string: "https://example.com/list.txt")!)

    @Test func hostsAreExactAndAddressesBecomeAddressRules() {
        let hosts = BlocklistParser.parse("0.0.0.0 ads.example.com\n0.0.0.0 cdn.tracker.net", format: .hosts)
        let hostRules = BlocklistParser.rules(for: hosts, blocklist: list, approved: true)
        #expect(hostRules.map(\.remote) == [.host("ads.example.com"), .host("cdn.tracker.net")])
        let engine = RuleEngine()
        // Tam ana makine: alt alan adı engellenmez.
        #expect(!engine.matches(hostRules[0], flow(host: "img.ads.example.com")))
        #expect(engine.matches(hostRules[0], flow(host: "ads.example.com")))
        let mixed = BlocklistParser.parse("bad.example\n203.0.113.9\n198.51.100.0/24\n0.0.0.0\n2001:db8::1", format: .domains)
        #expect(mixed.domains == ["bad.example"])
        #expect(mixed.addresses == ["203.0.113.9", "198.51.100.0/24", "2001:db8::1"])
        let rules = BlocklistParser.rules(for: mixed, blocklist: list, approved: true)
        #expect(rules.map(\.remote) == [.domain("bad.example"), .address("203.0.113.9"), .addressRange("198.51.100.0/24"), .address("2001:db8::1")])
        #expect(engine.matches(rules[2], flow(host: nil, address: "198.51.100.77")))
    }

    @Test func refreshKeepsUsageAndUserDisabledEntries() {
        var disabledList = list
        disabledList.disabledEntries = ["t.co"]
        let first = BlocklistParser.rules(for: BlocklistParser.parse("t.co\nads.example", format: .domains), blocklist: disabledList, approved: false)
        #expect(first.first { $0.remote == .domain("t.co") }?.isEnabled == false)
        var rules = first
        rules[1].useCount = 7
        rules[1].isApproved = true
        let originalID = rules[1].id
        let fresh = BlocklistParser.rules(for: BlocklistParser.parse("t.co\nads.example\nnew.example", format: .domains), blocklist: disabledList, approved: false)
        RuleOperations.replaceGroup(list.id, with: fresh, in: &rules)
        let kept = rules.first { $0.remote == .domain("ads.example") }
        #expect(kept?.useCount == 7 && kept?.isApproved == true && kept?.id == originalID)
        #expect(rules.first { $0.remote == .domain("t.co") }?.isEnabled == false)
        #expect(rules.count == 3)
    }

    @Test func olderBlocklistsDecodeWithoutDisabledEntries() throws {
        let json = Data(#"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Old","url":"https://example.com/a","format":"hosts","updateInterval":"weekly","isEnabled":true,"entryCount":3,"isRuleGroup":false,"isBuiltin":false}"#.utf8)
        let decoded = try RuleDocument.decoder().decode(Blocklist.self, from: json)
        #expect(decoded.disabledEntries.isEmpty && decoded.entryCount == 3)
    }
}

@Suite struct BackupStoreTests {
    @Test func dailyBackupsAreWrittenOnceAndPruned() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-backups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = BackupStore(directory: folder, keep: 2)
        let document = RuleDocument(rules: FactoryRules.all)
        #expect(try store.backupIfDue(document) != nil)
        #expect(try store.backupIfDue(document) == nil)
        try store.write(document, prefix: "before-restore", now: Date().addingTimeInterval(1))
        try store.write(document, prefix: "before-restore", now: Date().addingTimeInterval(2))
        // Her türün kendi sınırı var: günlük yedek, geri yüklemeden önceki yedeklerle budanmaz.
        #expect(store.backups().count == 3)
        let restored = try RuleDocument.decode(Data(contentsOf: try #require(store.backups().first)))
        #expect(restored.rules == FactoryRules.all)
    }
}
