// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// 1970 öncesi tarihler (fabrika kurallarındaki `distantPast`) eskiden saniye sanılıp her kaydetmede 1000 katına
/// çıkıyor, üçüncü kaydetmede Int64 taşıp uygulamayı kapanırken çökertiyordu (2026-11-09).
@Suite struct PreciseDateTests {
    @Test func preEpochDatesSurviveRepeatedSaves() throws {
        var document = RuleDocument(rules: FactoryRules.all)
        for _ in 0..<5 {
            document = try RuleDocument.decode(document.encoded())
        }
        #expect(document.rules.allSatisfy { $0.createdAt == Date.distantPast })
        #expect(document.rules == FactoryRules.all)
    }

    @Test func corruptedValuesFromEarlierVersionsAreRepaired() throws {
        // Bozuk dosyalarda görülen değer (distantPast × 1000 × 1000 ms) ve taşma sınırındaki değerler.
        for value in ["-62135769600000000", "-62135769600000000000", "1e30", "-1e30"] {
            let json = Data(("{\"process\":{\"path\":\"\",\"displayName\":\"\",\"isAppleSystem\":false},\"action\":\"allow\",\"createdAt\":" + value + "}").utf8)
            let rule = try RuleDocument.decoder().decode(Rule.self, from: json)
            #expect(rule.createdAt >= Date.distantPast && rule.createdAt <= Date.distantFuture)
            // Yeniden yazmak çökmez.
            _ = try RuleDocument.encoder().encode(rule)
        }
    }

    @Test func encodingNeverTraps() throws {
        let extreme = [Date(timeIntervalSince1970: -1e300), Date(timeIntervalSince1970: 1e300), Date(timeIntervalSince1970: .nan), Date(timeIntervalSince1970: -.infinity)]
        for date in extreme {
            #expect(PreciseDate.milliseconds(date) == PreciseDate.milliseconds(date))
            _ = try JSONEncoder.preciseTest.encode([date])
        }
        #expect(PreciseDate.milliseconds(.distantPast) == -62_135_769_600_000)
    }

    @Test func millisecondsAndLegacySecondsStillDecode() {
        let now = PreciseDate.rounded(Date())
        #expect(PreciseDate.date(fromNumber: now.timeIntervalSince1970 * 1000) == now)
        #expect(PreciseDate.date(fromNumber: 1_700_000_000) == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(PreciseDate.date(fromNumber: -62_135_769_600_000) == Date.distantPast)
    }
}

private extension JSONEncoder {
    static var preciseTest: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = PreciseDate.encoding
        return encoder
    }
}
