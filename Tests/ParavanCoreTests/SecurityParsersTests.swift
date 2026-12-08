// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Dışarıdan gelen verileri okuyan ayrıştırıcıların sertleştirme testleri: her biri düzeltmeden önce başarısız olan bir
/// girdi kullanır (üstel iş, komut enjeksiyonu, yanlış engel, sınırsız bellek, taşma).
@Suite struct SecurityParsersTests {
    // MARK: - MMDB

    /// Her düzeyi bir önceki düzeye iki işaretçiyle bakan iç içe diziler: derinlik sınırı toplam işi sınırlamaz (2^düzey).
    /// Düzey `k` ofset `6k`da başlar (2 bayt dizi başlığı + iki 2 baytlık işaretçi); en derin düzey kısa bir metindir.
    func nestedPointerRecord(levels: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        for level in 0..<levels {
            let next = 6 * (level + 1)
            bytes += [UInt8(0 << 5 | 2), 4] + TinyMMDB.pointer(next) + TinyMMDB.pointer(next)
        }
        return bytes + TinyMMDB.string("x")
    }

    @Test func nestedPointerArraysFailCleanlyInsteadOfExploding() throws {
        let record = nestedPointerRecord(levels: 20) // 2^20 değer isterdi
        var decoder = MMDBReader.Decoder(data: Data(record), base: 0, limit: record.count)
        #expect(throws: MMDBReader.Failure.corrupt) { _ = try decoder.decode(at: 0) }

        let reader = try MMDBReader(data: TinyMMDB.database(record: record))
        #expect(throws: MMDBReader.Failure.corrupt) { _ = try reader.lookup("1.2.3.4") }
        // Makul boyutta (birkaç yüz değer) kayıtlar bütçeye sığar.
        let small = nestedPointerRecord(levels: 5)
        var smallDecoder = MMDBReader.Decoder(data: Data(small), base: 0, limit: small.count)
        #expect((try smallDecoder.decode(at: 0)) != nil)
    }

    @Test func hostileCustomDatabaseIsRejectedAtImport() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-mmdb-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hostile = folder.appendingPathComponent("hostile.mmdb")
        try TinyMMDB.database(record: nestedPointerRecord(levels: 20)).write(to: hostile)
        #expect(throws: MMDBReader.Failure.corrupt) { _ = try CustomGeoDatabase(contentsOf: hostile) }

        let good = folder.appendingPathComponent("good.mmdb")
        try TinyMMDB.database(record: TinyMMDB.map([("country", TinyMMDB.map([("iso_code", TinyMMDB.string("au"))]))])).write(to: good)
        #expect((try? CustomGeoDatabase(contentsOf: good)) != nil)
    }

    // MARK: - Engel listesi

    @Test func cosmeticRulesNeverBecomeDomainBlocks() {
        let text = "example.com##.banner\nexample.org#@#.banner\nexample.net#?#div:has(a)\nexample.io#$#body { x: y }\nreal.example\n"
        for format in [Blocklist.Format.domains, .hosts, .adblock, .automatic] {
            let result = BlocklistParser.parse(text, format: format)
            #expect(!result.domains.contains { ["example.com", "example.org", "example.net", "example.io"].contains($0) })
        }
        #expect(BlocklistParser.parse(text, format: .domains).domains == ["real.example"])
        // Boşluktan sonraki # hâlâ satır içi yorumdur.
        #expect(BlocklistParser.parse("ads.example # reklam\n", format: .domains).domains == ["ads.example"])
    }

    @Test func adblockModifiersThatChangeMeaningAreSkipped() {
        let text = [
            "||plain.example^", "||third.example^$third-party", "||important.example^$important",
            "||bad.example^$badfilter", "||rewrite.example^$dnsrewrite=NOERROR;A;1.2.3.4", "||deny.example^$denyallow=x.com",
            "||redir.example^$redirect=noop.js", "||param.example^$removeparam=id", "||site.example^$domain=other.example",
        ].joined(separator: "\n")
        let result = BlocklistParser.parse(text, format: .adblock)
        #expect(result.domains == ["plain.example", "third.example", "important.example"])
        #expect(result.skippedLines == 6)
    }

    @Test func adblockExceptionsRemoveTheirDomain() {
        let result = BlocklistParser.parse("||ads.example^\n@@||ads.example^\n||keep.example^\n", format: .adblock)
        #expect(result.domains == ["keep.example"])
        // İstisna, listede sonra gelse de geçerlidir.
        #expect(BlocklistParser.parse("@@||ads.example^$important\n||ads.example^\n", format: .automatic).domains.isEmpty)
    }

    @Test func hostsLinesWithSeveralNamesYieldAll() {
        let result = BlocklistParser.parse("0.0.0.0 a.example b.example localhost c.example\n127.0.0.1 d.example\n", format: .hosts)
        #expect(result.domains == ["a.example", "b.example", "c.example", "d.example"])
    }

    @Test func broadOrLocalAddressRangesAreSkipped() {
        let rejected = [
            "0.0.0.0/0", "8.0.0.0/7", "1.0.0.0/4", "::/0", "2000::/15", "10.0.0.0/8", "10.1.2.0/24", "192.168.1.0/24", "127.0.0.1", "127.0.0.0/8",
            "169.254.0.0/16", "224.0.0.0/4", "239.1.1.1", "255.255.255.255", "100.64.0.0/10", "::1", "fe80::/10", "fc00::/7", "ff00::/16", "0.0.0.0",
        ]
        let accepted = ["8.0.0.0/8", "1.2.3.0/24", "203.0.113.7", "2001:db8::/32", "2a00::/16"]
        let result = BlocklistParser.parse((rejected + accepted).joined(separator: "\n"), format: .domains)
        #expect(result.addresses == accepted)
        #expect(result.skippedLines == rejected.count)
    }

    @Test func entryCapTruncatesAndSaysSo() {
        let names = (0..<10).map { "d\($0).example" }.joined(separator: "\n")
        let capped = BlocklistParser.parse(names, format: .domains, maxEntries: 4)
        #expect(capped.domains.count == 4 && capped.isTruncated)
        let full = BlocklistParser.parse(names, format: .domains, maxEntries: 10)
        #expect(full.domains.count == 10 && !full.isTruncated)
        let hosts = BlocklistParser.parse((0..<10).map { "0.0.0.0 h\($0).example" }.joined(separator: "\n"), format: .hosts, maxEntries: 3)
        #expect(hosts.domains.count == 3 && hosts.isTruncated)
        #expect(BlocklistParser.maxEntries >= 300_000)
    }

    // MARK: - CSV

    @Test func csvNeutralisesFormulasAndQuotesEveryNewline() {
        #expect(Insights.escape("=HYPERLINK(\"x\")") == "\"'=HYPERLINK(\"\"x\"\")\"")
        #expect(Insights.escape("+1") == "\"'+1\"" && Insights.escape("-1") == "\"'-1\"" && Insights.escape("@SUM(A1)") == "\"'@SUM(A1)\"")
        #expect(Insights.escape("\tx") == "\"'\tx\"" && Insights.escape("\rx") == "\"'\rx\"")
        #expect(Insights.escape("a\r\nb") == "\"a\r\nb\"" && Insights.escape("a\nb") == "\"a\nb\"" && Insights.escape("a\u{2028}b") == "\"a\u{2028}b\"")
        #expect(Insights.escape("plain") == "plain" && Insights.escape("a-b=c") == "a-b=c")

        var record = ConnectionRecord(flow: flow(identity("=cmd|' /C calc'!A0"), host: "x.com", address: "9.9.9.9"), outcome: .allowed)
        record.bytesOut = 7
        let csv = Insights.csv([record], countryOf: { _ in nil })
        #expect(csv.contains("\"'=cmd|' /C calc'!A0\""))
        // Sayı sütunları olduğu gibi kalır.
        #expect(csv.contains(",100,outgoing,") && csv.contains(",7,0,allowed"))
    }

    // MARK: - IPFIX

    func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    func u32(_ v: Int) -> [UInt8] { u16(v >> 16) + u16(v) }

    func templateSet(_ records: [[UInt8]]) -> [UInt8] {
        let body = records.flatMap { $0 }
        return u16(2) + u16(4 + body.count) + body
    }

    func templateRecord(id: Int, fields: [(Int, Int)]) -> [UInt8] {
        u16(id) + u16(fields.count) + fields.flatMap { u16($0.0) + u16($0.1) }
    }

    func message(_ sets: [UInt8]) -> Data {
        Data(u16(10) + u16(16 + sets.count) + u32(1_800_000_000) + u32(1) + u32(42) + sets)
    }

    @Test func zeroLengthAndOversizedTemplatesAreRejected() {
        var decoder = FlowExportDecoder()
        _ = decoder.decode(message(templateSet([templateRecord(id: 256, fields: [(8, 4), (12, 0), (7, 2)])])), from: "192.168.1.1")
        #expect(decoder.templateCount == 0)
        let many = (0...FlowExportDecoder.fieldLimit).map { _ in (1, 4) }
        _ = decoder.decode(message(templateSet([templateRecord(id: 257, fields: many)])), from: "192.168.1.1")
        #expect(decoder.templateCount == 0)
        _ = decoder.decode(message(templateSet([templateRecord(id: 258, fields: [(8, 4), (12, 4)])])), from: "192.168.1.1")
        #expect(decoder.templateCount == 1)
    }

    @Test func templatesAreBoundedPerExporterAndEvictedPerExporter() {
        var decoder = FlowExportDecoder()
        // Bir dışa aktarıcı sınırın ötesinde şablon gönderirse yalnızca kendi şablonlarını yitirir.
        _ = decoder.decode(message(templateSet([templateRecord(id: 256, fields: [(8, 4)])])), from: "10.0.0.250")
        let flood = (0..<(FlowExportDecoder.templatesPerExporterLimit + 6)).map { templateRecord(id: 300 + $0, fields: [(8, 4)]) }
        _ = decoder.decode(message(templateSet(flood)), from: "10.0.0.251")
        #expect(decoder.templates.keys.filter { $0.exporter == "10.0.0.251" }.count <= FlowExportDecoder.templatesPerExporterLimit)
        #expect(decoder.templates.keys.contains { $0.exporter == "10.0.0.250" })

        // Genel sınır dolunca en eski dışa aktarıcı düşer; herkesin şablonu silinmez.
        var busy = FlowExportDecoder()
        let records = (0..<FlowExportDecoder.templatesPerExporterLimit).map { templateRecord(id: 256 + $0, fields: [(8, 4)]) }
        for index in 0..<20 { _ = busy.decode(message(templateSet(records)), from: "10.1.0.\(index)") }
        #expect(busy.templateCount <= FlowExportDecoder.templateLimit && busy.templateCount > FlowExportDecoder.templateLimit * 8 / 10)
        #expect(busy.templates.keys.contains { $0.exporter == "10.1.0.19" })
    }

    // MARK: - nettop ve sayaçlar

    @Test func nettopRowsParseFromTheRightSoNamesCannotInjectCounters() {
        let header = "time,,interface,state,bytes_in,bytes_out,"
        // Adında virgül olan süreç: eski ayrıştırıcı 999'u bayt sütunu sanırdı.
        let injected = "12:00:00.000,x.9,,,999,999,.1,,,5,6,"
        let named = "12:00:00.000,my,proc.123,,,100,200,"
        let negative = "12:00:00.000,neg.5,,,-5,10,"
        let rows = SamplingParsers.parseNettop([header, injected, named, negative].joined(separator: "\n"))
        #expect(rows.count == 2)
        #expect(rows[0].pid == 1 && rows[0].bytesIn == 5 && rows[0].bytesOut == 6)
        #expect(rows[1].name == "my,proc" && rows[1].pid == 123 && rows[1].bytesIn == 100 && rows[1].bytesOut == 200)
        #expect(SamplingParsers.parseNettop(header + "\n12:00:00.000,short.3,,\n").isEmpty)
    }

    @Test func counterArithmeticSaturatesInsteadOfTrapping() {
        #expect(ParavanCore.Counter.sum(.max, .max) == .max && ParavanCore.Counter.sum(.min, .min) == .min && ParavanCore.Counter.sum(1, 2) == 3)
        #expect(ParavanCore.Counter.delta(.max, since: .min) == 0 && ParavanCore.Counter.delta(5, since: 9) == 0 && ParavanCore.Counter.delta(9, since: 5) == 4)
        #expect(ParavanCore.Counter.stored(-1) == 0 && ParavanCore.Counter.stored(.max) == ParavanCore.Counter.storedLimit)
        var record = ConnectionRecord(flow: flow(), outcome: .allowed)
        record.bytesIn = .max
        record.bytesOut = .max
        #expect(record.totalBytes == .max)
        let summary = TrafficSummary(records: [record, record])
        #expect(summary.bytesIn == .max)
        var history = TrafficHistory()
        let sample = TrafficSample(date: Date(timeIntervalSince1970: 1_800_000_000), bytesIn: .max, bytesOut: .max)
        history.accumulate(sample, bucket: 60)
        history.accumulate(sample, bucket: 60)
        #expect(history.samples.last?.bytesIn == .max)

        var state = SamplingState()
        let huge = [SamplingParsers.ProcessBytes(pid: 1, name: "a", bytesIn: .max, bytesOut: .max)]
        let update = state.applyBytes(huge + huge.map { _ in SamplingParsers.ProcessBytes(pid: 2, name: "b", bytesIn: .max, bytesOut: .max) }, deltas: true)
        #expect(update.sample.bytesIn <= 2 * ParavanCore.Counter.sampleLimit)
    }

    @Test func storedCountersAreClampedWhenHistoryLoads() throws {
        let snapshot = HistorySnapshot(records: [], samples: [], processBytes: ["a": [-1, .max]])
        let decoded = try JSONDecoder().decode(HistorySnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded.processBytes["a"] == [0, ParavanCore.Counter.storedLimit])
        let many = Dictionary(uniqueKeysWithValues: (0..<(HistorySnapshot.processBytesLimit + 10)).map { ("p\($0)", [Int64($0)]) })
        let bounded = HistorySnapshot(records: [], samples: [], processBytes: many).bounded(days: 30, limit: 100)
        #expect(bounded.processBytes.count == HistorySnapshot.processBytesLimit && bounded.processBytes["p\(HistorySnapshot.processBytesLimit + 9)"] != nil)
    }

    // MARK: - DB-IP okuyucuları

    @Test func lineSplitterDropsOverlongLines() {
        var splitter = LineSplitter()
        var lines: [String] = []
        func feed(_ bytes: [UInt8]) {
            bytes.withUnsafeBufferPointer { splitter.consume($0) { lines.append(String(decoding: $0, as: UTF8.self)) } }
        }
        // Satır sonu hiç gelmeyen akış: bellek tutulmaz, sonraki satır sonuna dek atlanır.
        for _ in 0..<5 { feed(Array(repeating: 0x61, count: LineSplitter.maxLineLength / 2 + 1)) }
        feed(Array("\nok\n".utf8))
        // Tek parçada aşırı uzun satır.
        feed(Array(repeating: 0x62, count: LineSplitter.maxLineLength + 1) + Array("\nnext\ntail".utf8))
        splitter.finish { lines.append(String(decoding: $0, as: UTF8.self)) }
        #expect(lines == ["ok", "next", "tail"] && splitter.oversizedLines == 2)
    }

    @Test func cityBuilderCapsEntriesAndPlaces() {
        #expect(CityDatabaseBuilder.entryLimit > 3_500_000 && CityDatabaseBuilder.placeLimit > 300_000)
        #expect(ASNDatabaseBuilder.entryLimit > 500_000 && ASNDatabaseBuilder.organizationLimit > 80_000)
    }

    // MARK: - GeoIP

    @Test func ipv6RowWithoutPrefixMatchesNothing() {
        #expect(!GeoIPDatabase.IPv6Range(start: 0, prefix: 0, country: "XX").contains(0x2001_0DB8_0000_0000))
        #expect(!GeoIPDatabase.IPv6Range(start: 0, prefix: -3, country: "XX").contains(1))
        #expect(GeoIPDatabase.IPv6Range(start: 0x2001_0DB8_0000_0000, prefix: 32, country: "XX").contains(0x2001_0DB8_1234_0000))
    }

    // MARK: - pf

    @Test func pfNeverEmitsLoopbackOrLocalAddressesFromDNS() {
        let reserved = [
            "127.0.0.1", "0.0.0.0", "10.1.2.3", "172.16.5.5", "192.168.1.5", "100.64.0.1", "169.254.1.1", "::1", "::", "fd00::1", "fe80::1%en0",
            "224.0.0.1", "ff02::1", "255.255.255.255",
        ]
        let rule = Rule(process: .anyProcess, action: .deny, remote: .domain("loop.example"))
        let onlyReserved = PacketFilter.plan(for: [rule], activeProfile: nil) { _ in reserved }
        #expect(onlyReserved.unresolvedNames == ["loop.example"] && onlyReserved.addressCount == 0)
        for fragment in ["127.", "0.0.0.0", "10.1.2.3", "192.168", "100.64", "169.254", "::1", "fd00", "fe80", "224.", "ff02", "255.255"] {
            #expect(!onlyReserved.ruleText.contains(fragment))
        }
        let mixed = PacketFilter.plan(for: [rule], activeProfile: nil) { _ in reserved + ["198.51.100.9"] }
        #expect(mixed.addressCount == 1 && mixed.ruleText.contains("198.51.100.9") && mixed.unresolvedNames.isEmpty)
    }

    // MARK: - Trafik yakalama

    @Test func captureCommandIsBoundedAndAdministratorSafe() throws {
        let command = try #require(PacketCapture.command(filter: "host 1.2.3.4", seconds: 30, owner: 501))
        // Arka planda başlar, süre dolunca durdurulur ve beklenir; kendi başına sonsuza dek açık kalmaz.
        #expect(command.contains(" & P=$!;") && command.contains("/bin/sleep 30;") && command.contains("/bin/kill -INT $P"))
        #expect(command.contains("/bin/kill -KILL $P") && command.contains("wait $P"))
        #expect(!command.contains(" -G ") && !command.contains("-W 1"))
        #expect(!command.contains("\"") && !command.contains("\\"))
        // Önce tcpdump, sonra süre sınırı, en sonda devir ve yol yazdırma.
        let order = ["tcpdump", "/bin/sleep", "kill -INT", "kill -KILL", "wait $P", "chown -h 501 $D/", "echo $D"].compactMap { command.range(of: $0)?.lowerBound }
        #expect(order.count == 7 && order == order.sorted())
        #expect(PacketFilter.administratorScript(command).hasPrefix("do shell script \""))
        #expect(PacketCapture.command(filter: "host 1.2.3.4", seconds: 100_000, owner: 501)?.contains("/bin/sleep \(PacketCapture.maxSeconds);") == true)
        #expect(PacketCapture.command(filter: "host 1.2.3.4", seconds: 0, owner: 501)?.contains("/bin/sleep 1;") == true)
        #expect(PacketCapture.command(filter: "host 1.2.3.4; reboot", seconds: 30, owner: 501) == nil)
    }
}
