// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Kural belgesinin okunması: eksik dosya, okunamayan dosya ve çözülemeyen tek kural birbirinden ayrılır.
@Suite struct SecurityDocumentTests {
    private func temporaryStore() -> (RuleStore, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanDocument-\(UUID().uuidString)")
        return (RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules")), folder)
    }

    private let deny = Rule(process: identity("Tracker", signing: "test.tracker", team: "TEAM"), action: .deny, remote: .domain("ads.example"))
    private let allow = Rule(process: identity("Mail", signing: "test.mail", team: "TEAM"), action: .allow, remote: .host("mail.example"))

    /// İki iyi kuralın arasına bu sürümün tanımadığı süre türünü taşıyan bir kural koyar.
    private func documentWithOneUnknownRule() throws -> Data {
        let encoded = try RuleDocument(rules: [deny, allow]).encoded()
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var rules = try #require(object["rules"] as? [[String: Any]])
        var unknown = rules[0]
        unknown["id"] = UUID().uuidString
        unknown["lifetime"] = "untilTheNextEclipse"
        rules.insert(unknown, at: 1)
        object["rules"] = rules
        return try JSONSerialization.data(withJSONObject: object)
    }

    @Test func missingFileIsNotAnUnreadableFile() {
        let (store, folder) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(store.loadResult() == .missing)
        #expect(store.load() == nil)
    }

    @Test func corruptFileIsReportedAndItsCopiesSurviveLaterSaves() throws {
        let (store, folder) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let garbage = Data("{ this is not a rule document".utf8)
        try garbage.write(to: store.fileURL)
        try garbage.write(to: store.fileURL.appendingPathExtension("bak"))
        #expect(store.loadResult() == .unreadable)
        #expect(store.load() == nil)
        let kept = store.keepCopiesOfUnreadable(includingPreviousCopy: true)
        #expect(kept.count == 2 && Set(kept).count == 2)
        #expect(kept.allSatisfy { (try? Data(contentsOf: $0)) == garbage })
        // Özgün dosya yerinde kalır: karar verilmeden kapanırsa sonraki açılışta yine okunamaz olarak bulunur.
        #expect(try Data(contentsOf: store.fileURL) == garbage && store.loadResult() == .unreadable)
        // Aynı içerik yeniden kopyalanmaz: var olan kopya döner (üzerine de yazılmaz).
        let again = store.keepCopiesOfUnreadable(includingPreviousCopy: false)
        #expect(again.count == 1 && again[0] == kept[0])
        // Sonra yazılan belgeler kopyalara dokunmaz.
        try store.save(RuleDocument(rules: [allow]))
        try store.save(RuleDocument(rules: [allow, deny]))
        #expect((kept + again).allSatisfy { (try? Data(contentsOf: $0)) == garbage })
        #expect(store.load()?.rules == [allow, deny])
    }

    @Test func validDocumentsLoadExactlyAsBefore() throws {
        let (store, folder) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        var expired = Rule(process: identity("Old", signing: "test.old", team: "TEAM"), action: .allow, lifetime: .oneHour)
        expired.expiresAt = Date(timeIntervalSinceNow: -60)
        let document = RuleDocument(rules: [deny, allow], profiles: [Profile(name: "Work")], expiredRules: [expired])
        try store.save(document)
        guard case .loaded(let loaded, let fromPreviousCopy) = store.loadResult() else {
            Issue.record("the document should have been loaded")
            return
        }
        #expect(!fromPreviousCopy && loaded.skippedRules == 0)
        #expect(loaded.rules == [deny, allow] && loaded.expiredRules.map(\.id) == [expired.id] && loaded.profiles.map(\.name) == ["Work"])
        #expect(try loaded.encoded() == document.encoded())
    }

    @Test func previousCopyIsUsedWhenTheMainFileIsCorrupt() throws {
        let (store, folder) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try store.save(RuleDocument(rules: [deny]))
        try store.save(RuleDocument(rules: [deny, allow]))
        try Data("garbage".utf8).write(to: store.fileURL)
        guard case .loaded(let document, let fromPreviousCopy) = store.loadResult() else {
            Issue.record("the previous copy should have been loaded")
            return
        }
        #expect(fromPreviousCopy && document.rules == [deny])
    }

    @Test func oneUndecodableRuleIsSkippedAndCounted() throws {
        let data = try documentWithOneUnknownRule()
        let document = try RuleDocument.decode(data)
        #expect(document.rules == [deny, allow])
        #expect(document.skippedRules == 1)
        // Atlanan kural sayısı belgeye yazılmaz.
        let again = try RuleDocument.decode(document.encoded())
        #expect(again.skippedRules == 0 && again.rules == [deny, allow])
    }

    @Test func bareRuleArraysAreLenientButArraysOfOtherThingsAreRejected() throws {
        let rules = try RuleDocument.encoder().encode([deny, allow])
        var array = try #require(JSONSerialization.jsonObject(with: rules) as? [[String: Any]])
        array.append(["action": "explode"])
        let decoded = try RuleDocument.decode(JSONSerialization.data(withJSONObject: array))
        #expect(decoded.rules == [deny, allow] && decoded.skippedRules == 1)
        #expect(throws: (any Error).self) { try RuleDocument.decode(Data(#"[{"name":"not a rule"},{"name":"neither"}]"#.utf8)) }
        #expect(try RuleDocument.decode(Data("[]".utf8)).rules.isEmpty)
    }

    @Test func partlyReadFileKeepsACopyOfTheOriginal() throws {
        let (store, folder) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try documentWithOneUnknownRule()
        try data.write(to: store.fileURL)
        guard case .loaded(let document, let fromPreviousCopy) = store.loadResult() else {
            Issue.record("the document should have been loaded")
            return
        }
        #expect(!fromPreviousCopy && document.skippedRules == 1)
        // Okuduğunu geri yazan araçlar (komut satırı) kısmen okunan belgeyi almaz: atlanan kurallar silinirdi.
        #expect(store.load() == nil)
        let copy = try #require(store.keepCopyOfPartlyReadFile(fromPreviousCopy: false))
        try store.save(document)
        #expect(try Data(contentsOf: copy) == data)
    }
}
