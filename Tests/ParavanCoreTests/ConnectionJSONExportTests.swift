// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import ParavanCore

@Suite struct ConnectionJSONExportTests {
    private static let keys: Set<String> = [
        "started", "ended", "process", "path", "pid", "direction", "protocol", "host", "address", "port", "country",
        "sent_bytes", "received_bytes", "outcome", "tcp_state",
    ]

    private func parse(_ data: Data) throws -> [[String: Any]] {
        let object = try JSONSerialization.jsonObject(with: data)
        return try #require(object as? [[String: Any]])
    }

    @Test func outputHasTheFifteenKeysWithTypedValues() throws {
        var record = ConnectionRecord(flow: flow(identity("Safari"), host: "www.apple.com", address: "17.253.144.10", port: 443), outcome: .allowed)
        record.bytesIn = 12
        record.bytesOut = 34
        let ended = record.startedAt.addingTimeInterval(5)
        record.endedAt = ended
        let objects = try parse(Insights.json([record], countryOf: { _ in "US" }))
        #expect(objects.count == 1)
        let object = objects[0]
        #expect(Set(object.keys) == Self.keys)
        #expect(object["pid"] as? Int == 100 && object["port"] as? Int == 443)
        #expect(object["sent_bytes"] as? Int == 34 && object["received_bytes"] as? Int == 12)
        #expect(object["country"] as? String == "US" && object["outcome"] as? String == "allowed")
        #expect(object["protocol"] as? String == record.ipProtocol.shortName)
        let formatter = ISO8601DateFormatter()
        let startedText = try #require(object["started"] as? String)
        let started = try #require(formatter.date(from: startedText))
        #expect(abs(started.timeIntervalSince(record.startedAt)) < 1)
        #expect(object["ended"] as? String == formatter.string(from: ended))
    }

    @Test func missingValuesAreNullAndKeysStayPresent() throws {
        let record = ConnectionRecord(flow: flow(host: nil, port: nil), outcome: .denied)
        let objects = try parse(Insights.json([record]))
        let object = try #require(objects.first)
        #expect(Set(object.keys) == Self.keys)
        for key in ["ended", "host", "port", "country", "tcp_state"] {
            #expect(object[key] is NSNull)
        }
    }

    @Test func hostileTextSurvivesUnchanged() throws {
        let names = ["=SUM(A1)", "@cmd", "-1+2", "a \"q\" \\ b", "line1\nline2\ttab\r\n", "ctrl\u{01}\u{1F}x", "🚀 Ünïcode", "日本語のプロセス", "Привет", "a/b/c"]
        let records = names.map { name in
            ConnectionRecord(flow: flow(identity(name, path: "/p/" + name), host: name, address: "1.2.3.4"), outcome: .allowed)
        }
        let data = try Insights.json(records)
        let objects = try parse(data)
        #expect(objects.count == names.count)
        for (name, object) in zip(names, objects) {
            #expect(object["process"] as? String == name)
            #expect(object["path"] as? String == "/p/" + name)
            #expect(object["host"] as? String == name)
        }
        #expect(String(decoding: data, as: UTF8.self).contains("a/b/c"))
    }

    @Test func outputIsDeterministicAndOrdered() throws {
        let records = ["B", "A", "C"].map { ConnectionRecord(flow: flow(identity($0)), outcome: .allowed) }
        let first = try Insights.json(records, countryOf: { _ in nil })
        let second = try Insights.json(records, countryOf: { _ in nil })
        #expect(first == second)
        #expect(first.last == 0x0A)
        #expect(try parse(first).compactMap { $0["process"] as? String } == ["B", "A", "C"])
    }

    @Test func emptyListIsAnEmptyArray() throws {
        let data = try Insights.json([])
        #expect(try parse(data).isEmpty)
        #expect(data.last == 0x0A)
    }

    @Test func formatFollowsTheChosenTypeThenTheExtension() {
        let json = URL(fileURLWithPath: "/tmp/x.json")
        let csv = URL(fileURLWithPath: "/tmp/x.csv")
        let none = URL(fileURLWithPath: "/tmp/x")
        #expect(ConnectionExportFormat.resolve(contentType: .json, url: csv) == .json)
        #expect(ConnectionExportFormat.resolve(contentType: .commaSeparatedText, url: json) == .csv)
        #expect(ConnectionExportFormat.resolve(contentType: nil, url: json) == .json)
        #expect(ConnectionExportFormat.resolve(contentType: nil, url: URL(fileURLWithPath: "/tmp/x.JSON")) == .json)
        #expect(ConnectionExportFormat.resolve(contentType: nil, url: csv) == .csv)
        #expect(ConnectionExportFormat.resolve(contentType: nil, url: none) == .csv)
        #expect(ConnectionExportFormat.resolve(contentType: .plainText, url: none) == .csv)
        #expect(ConnectionExportFormat.resolve(contentType: .plainText, url: json) == .json)
    }
}
