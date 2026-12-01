// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

@Suite struct FlowExportTests {
    func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    func u32(_ v: Int) -> [UInt8] { u16(v >> 16) + u16(v) }

    /// Şablon: kaynak/hedef IPv4, kaynak/hedef bağlantı noktası, protokol, bayt (8), paket (4), değişken uzunluklu
    /// alan ve kurumsal bir alan.
    func ipfixTemplate() -> [UInt8] {
        let fields: [[UInt8]] = [
            u16(8) + u16(4), u16(12) + u16(4), u16(7) + u16(2), u16(11) + u16(2), u16(4) + u16(1), u16(1) + u16(8), u16(2) + u16(4),
            u16(82) + u16(0xFFFF), u16(0x8000 | 100) + u16(2) + u32(9),
        ]
        let record = u16(256) + u16(fields.count) + fields.flatMap { $0 }
        return u16(2) + u16(4 + record.count) + record
    }

    func ipfixData() -> [UInt8] {
        let record: [UInt8] = [192, 168, 1, 20] + [93, 184, 216, 34] + u16(51_000) + u16(443) + [6] + u32(0) + u32(1_500) + u32(3)
            + [3] + Array("en0".utf8) + u16(7)
        let padded = record + [0, 0]
        return u16(256) + u16(4 + padded.count) + padded
    }

    func ipfixMessage(_ sets: [UInt8]) -> Data {
        Data(u16(10) + u16(16 + sets.count) + u32(1_800_000_000) + u32(1) + u32(42) + sets)
    }

    @Test func ipfixTemplatesThenData() {
        var decoder = FlowExportDecoder()
        // Şablon gelmeden veri: atlanır.
        #expect(decoder.decode(ipfixMessage(ipfixData()), from: "192.168.1.1").isEmpty)
        let flows = decoder.decode(ipfixMessage(ipfixTemplate() + ipfixData()), from: "192.168.1.1")
        #expect(flows.count == 1)
        let flow = flows[0]
        #expect(flow.source == "192.168.1.20" && flow.destination == "93.184.216.34")
        #expect(flow.sourcePort == 51_000 && flow.destinationPort == 443 && flow.ipProtocol == .tcp)
        #expect(flow.bytes == 1_500 && flow.packets == 3 && flow.exporter == "192.168.1.1")
        #expect(flow.end == Date(timeIntervalSince1970: 1_800_000_000))
        // Başka dışa aktarıcının şablonu ayrıdır.
        #expect(decoder.decode(ipfixMessage(ipfixData()), from: "10.0.0.1").isEmpty)
    }

    @Test func netflow9AndV5() {
        let template = u16(0) + u16(4 + 4 + 5 * 4) + u16(300) + u16(5) + u16(27) + u16(16) + u16(28) + u16(16) + u16(1) + u16(4) + u16(22) + u16(4) + u16(21) + u16(4)
        let v6a: [UInt8] = [0x20, 0x01, 0x0d, 0xb8] + Array(repeating: 0, count: 11) + [1]
        let v6b: [UInt8] = [0x26, 0x06, 0x47, 0x00] + Array(repeating: 0, count: 11) + [0x11]
        let record = v6a + v6b + u32(900) + u32(9_000) + u32(10_000)
        let data = u16(300) + u16(4 + record.count) + record
        let header = u16(9) + u16(2) + u32(20_000) + u32(1_800_000_000) + u32(1) + u32(7)
        var decoder = FlowExportDecoder()
        let flows = decoder.decode(Data(header + template + data), from: "router")
        #expect(flows.count == 1)
        #expect(flows.first?.source == "2001:db8::1" && flows.first?.destination == "2606:4700::11" && flows.first?.bytes == 900)
        #expect(flows.first?.start == Date(timeIntervalSince1970: 1_800_000_000 - 11) && flows.first?.end == Date(timeIntervalSince1970: 1_800_000_000 - 10))

        let v5Record: [UInt8] = [10, 0, 0, 5] + [1, 1, 1, 1] + u32(0) + u16(1) + u16(2) + u32(4) + u32(640) + u32(1_000) + u32(2_000)
            + u16(5353) + u16(53) + [0, 0, 17, 0] + u16(0) + u16(0) + [0, 0] + u16(0)
        let v5 = u16(5) + u16(1) + u32(3_000) + u32(1_800_000_000) + u32(0) + u32(0) + [0, 0] + u16(0) + v5Record
        let parsed = decoder.decode(Data(v5), from: "router")
        #expect(parsed.count == 1 && parsed[0].ipProtocol == .udp && parsed[0].destinationPort == 53 && parsed[0].bytes == 640 && parsed[0].packets == 4)
    }

    @Test func malformedInputNeverCrashes() {
        var decoder = FlowExportDecoder()
        let message = [UInt8](ipfixMessage(ipfixTemplate() + ipfixData()))
        for length in 0..<message.count { _ = decoder.decode(Data(message.prefix(length)), from: "x") }
        var corrupt = message
        corrupt[18] = 0xFF // küme uzunluğu
        _ = decoder.decode(Data(corrupt), from: "x")
        _ = decoder.decode(Data([0, 9, 0xFF, 0xFF]), from: "x")
        #expect(decoder.templateCount <= FlowExportDecoder.templateLimit)
    }

    /// Dışa aktarıcının verdiği sayaçlar taşma yerine doyar (tek bir datagram uygulamayı çökertemez).
    @Test func hugeCountersSaturateInsteadOfTrapping() {
        let fields: [[UInt8]] = [u16(8) + u16(4), u16(12) + u16(4), u16(1) + u16(8), u16(85) + u16(8), u16(2) + u16(8), u16(86) + u16(8)]
        let templateRecord = u16(256) + u16(fields.count) + fields.flatMap { $0 }
        let template = u16(2) + u16(4 + templateRecord.count) + templateRecord
        let huge: [UInt8] = [0x7F] + Array(repeating: 0xFF, count: 7)
        let all: [UInt8] = Array(repeating: 0xFF, count: 8)
        let record: [UInt8] = [192, 168, 1, 20] + [93, 184, 216, 34] + huge + huge + all + all
        let data = u16(256) + u16(4 + record.count) + record
        var decoder = FlowExportDecoder()
        let flows = decoder.decode(ipfixMessage(template + data), from: "192.168.1.1")
        #expect(flows.count == 1 && flows.first?.bytes == .max && flows.first?.packets == .max)
        var table: [String: FlowAggregate] = [:]
        FlowAggregate.merge(flows + flows, into: &table)
        #expect(table.values.first?.flow.bytes == .max && table.values.first?.flow.packets == .max && table.values.first?.records == 2)
    }

    @Test func aggregatesFlows() {
        let flow = ExportedFlow(source: "a", destination: "b", sourcePort: 1, destinationPort: 2, ipProtocol: .tcp, bytes: 10, packets: 1, start: nil, end: nil, exporter: "r")
        var table: [String: FlowAggregate] = [:]
        FlowAggregate.merge([flow, flow], into: &table)
        #expect(table.count == 1 && table.values.first?.flow.bytes == 20 && table.values.first?.records == 2)
        var other = flow
        other.destination = "c"
        FlowAggregate.merge([other], into: &table, now: Date().addingTimeInterval(10), limit: 1)
        #expect(table.keys.first == FlowAggregate.key(of: other))
    }
}

@Suite struct IPFIXExportTests {
    func record(_ local: String, _ remote: String, app: String = "Safari") -> IPFIXExportRecord {
        IPFIXExportRecord(
            localAddress: local, remoteAddress: remote, localPort: 50_000, remotePort: 443, ipProtocol: .tcp, outgoing: true,
            bytesSent: 1_000, bytesReceived: 9_000, start: Date(timeIntervalSince1970: 1_800_000_000), end: Date(timeIntervalSince1970: 1_800_000_060),
            denied: false, application: app, user: "berk", host: "www.example.com"
        )
    }

    @Test func exportRoundTripsThroughTheCollector() {
        let records = [record("192.168.1.5", "93.184.216.34"), record("2001:db8::5", "2606:4700::11"), record("192.168.1.5", "2606:4700::11")]
        let result = IPFIXEncoder.messages(for: records, exportTime: Date(timeIntervalSince1970: 1_800_000_100), sequence: 0, includeTemplates: true)
        #expect(result.sent == 2) // karışık aileli kayıt atlanır
        var decoder = FlowExportDecoder()
        let flows = result.messages.flatMap { decoder.decode($0, from: "127.0.0.1") }
        #expect(flows.count == 2)
        #expect(flows[0].source == "192.168.1.5" && flows[0].destination == "93.184.216.34" && flows[0].bytes == 10_000)
        #expect(flows[1].destination == "2606:4700::11" && flows[1].destinationPort == 443)
        #expect(flows[0].start == Date(timeIntervalSince1970: 1_800_000_000) && flows[0].end == Date(timeIntervalSince1970: 1_800_000_060))
    }

    @Test func messagesStayUnderTheMTUAndCountSequence() {
        let many = (0..<200).map { record("192.168.1.5", "93.184.216.34", app: String(repeating: "A", count: 300) + "\($0)") }
        let result = IPFIXEncoder.messages(for: many, exportTime: Date(), sequence: 10, includeTemplates: false)
        #expect(result.messages.count > 10 && result.messages.allSatisfy { $0.count <= IPFIXEncoder.maximumMessageSize })
        #expect(result.sent == 210)
        #expect(IPFIXEncoder.variable(String(repeating: "x", count: 300)).prefix(3) == [255, 1, 44])
        // Yalnızca şablon iletisi.
        #expect(IPFIXEncoder.messages(for: [], exportTime: Date(), sequence: 0, includeTemplates: true).messages.count == 1)
    }
}
