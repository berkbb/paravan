// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import Paravan
@testable import ParavanCore

@MainActor
private func makeSignatureModel() throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanRoundThreeSignature")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanR3Sig-\(UUID().uuidString)")
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem())
    return (model, defaults, folder)
}

/// Üçüncü inceleme turu: imza aramaları ana iş parçacığını bekletmez, açıklama kodun kendi paketinden gelir, Paravan'ın
/// kendi süreçleri taklit edilemeyen özelliklerle tanınır.
@MainActor
@Suite struct RoundThreeSignatureAppTests {
    // MARK: D-3

    @Test func accessPolicyLookupDoesNotBlockAndArrivesLater() async throws {
        let (model, defaults, folder) = try makeSignatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let path = "/usr/libexec/trustd"
        let trustd = ProcessIdentity(path: path, signingIdentifier: "com.apple.trustd", displayName: "trustd", isAppleSystem: true)
        // İlk çağrı imzayı doğrulamaz, aramayı başlatıp hemen döner; aynı arama ikinci kez başlatılmaz.
        let lookups = SignatureLookups.shared
        let alreadyKnown = lookups.policies[path + "|" + model.settings.languageCode]?.isCurrent == true
        let first = model.accessPolicy(for: trustd)
        #expect(alreadyKnown || first == nil)
        _ = model.accessPolicy(for: trustd)
        await lookups.settle()
        let policy = try #require(model.accessPolicy(for: trustd))
        #expect(policy.developerName == model.t(.iapBuiltinSource))
        #expect(lookups.policies[path + "|" + model.settings.languageCode]?.isCurrent == true)
    }

    @Test func staleResultsAreLookedUpAgainWhenTheFileChanges() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanR3Stamp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tool = folder.appendingPathComponent("tool")
        try Data("#!/bin/sh\necho one\n".utf8).write(to: tool)
        let lookups = SignatureLookups.shared
        #expect(lookups.diskIdentity(path: tool.path) == nil)
        await lookups.settle()
        let first = try #require(lookups.diskIdentity(path: tool.path))
        try Data("#!/bin/sh\necho two\n".utf8).write(to: tool)
        // Dosya değişti: eski sonuç verilmez, yeniden aranır.
        #expect(lookups.diskIdentity(path: tool.path) == nil)
        await lookups.settle()
        let second = try #require(lookups.diskIdentity(path: tool.path))
        #expect(first.fileHash != nil && second.fileHash != nil && first.fileHash != second.fileHash)
    }

    @Test func identityMismatchListFillsInWhenLookupsArrive() async throws {
        let (model, defaults, folder) = try makeSignatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        // Diskteki /usr/bin/true Apple imzalıdır; kural başka bir takım bekler.
        let rule = Rule(process: ProcessIdentity(path: "/usr/bin/true", signingIdentifier: "com.apple.true", teamIdentifier: "OTHERTEAM", displayName: "true"), action: .allow)
        model.rules.append(rule)
        _ = model.identityMismatchIDs
        await SignatureLookups.shared.settle()
        #expect(model.identityMismatchIDs.contains(rule.id))
    }

    // MARK: D-4

    @Test func policyAndNameDoNotComeFromAnUnsignedOuterBundle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanR3Outer-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Updater.app")
        let helpers = app.appendingPathComponent("Contents/Helpers"), resources = app.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let tool = helpers.appendingPathComponent("tool")
        try FileManager.default.copyItem(atPath: "/usr/bin/xmllint", toPath: tool.path)
        let info: [String: Any] = ["CFBundleIdentifier": "example.updater", "CFBundleDisplayName": "Software Update"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        let policy: [String: Any] = [
            "ApplicationDescription": "macOS security updates.", "DeveloperName": "Paravan (explanation for an Apple service)",
            "Connections": [["Host": "*", "IsIncoming": false, "Purpose": "Downloads critical security updates.", "Relevance": "Essential"]],
        ]
        try PropertyListSerialization.data(fromPropertyList: policy, format: .xml, options: 0).write(to: resources.appendingPathComponent("InternetAccessPolicy.plist"))
        let signature = try #require(CodeSignature.info(path: tool.path))
        let identity = CodeSignature.identity(from: signature, fallbackPath: tool.path)
        #expect(identity.isAppleSystem && identity.displayName != "Software Update")
        #expect(AppModel.loadAccessPolicy(path: tool.path, languages: ["en"]) == nil)
    }

    @Test func developerNameCannotImitateTheBuiltinLabel() throws {
        let (model, defaults, folder) = try makeSignatureModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.isBuiltinSourceLabel("  PARAVAN (explanation for an Apple   service)\u{200B} "))
        #expect(model.isBuiltinSourceLabel(model.settings.strings.string(.iapBuiltinSource, language: "tr").uppercased()))
        #expect(model.isBuiltinSourceLabel(model.settings.strings.string(.iapBuiltinSource, language: "ro")))
        #expect(!model.isBuiltinSourceLabel("Example Software Ltd."))
    }

    // MARK: D-10

    @Test func ownProcessesAreRecognisedOnlyByWhatCannotBeClaimed() throws {
        let app = "/Applications/Paravan.app"
        let id = ParavanIPC.appBundleIdentifier
        let inside = ProcessIdentity(path: app + "/Contents/MacOS/paravan-cli", signingIdentifier: id + ".cli", teamIdentifier: "TEAM123456", displayName: "cli")
        // Ad-hoc derleme (takım yok): yalnızca paketin içindeki yol.
        #expect(AppModel.isOwnProcess(inside, appBundlePath: app, appTeam: nil))
        #expect(AppModel.isOwnProcess(ProcessIdentity(path: app, displayName: "Paravan"), appBundlePath: app, appTeam: nil))
        #expect(!AppModel.isOwnProcess(ProcessIdentity(path: "/tmp/x/Paravan.app/Contents/MacOS/Paravan", displayName: "P"), appBundlePath: app, appTeam: nil))
        #expect(!AppModel.isOwnProcess(ProcessIdentity(path: app + "/../../tmp/evil", displayName: "e"), appBundlePath: app, appTeam: nil))
        #expect(!AppModel.isOwnProcess(
            ProcessIdentity(path: "/tmp/evil", bundleIdentifier: id + ".helper", signingIdentifier: id + ".helper", displayName: "e"), appBundlePath: app, appTeam: nil
        ))
        // Takımlı derleme: paketin içinde olmak da yetmez, aynı takım ve Paravan'ın tanımlayıcısı gerekir.
        #expect(AppModel.isOwnProcess(inside, appBundlePath: app, appTeam: "TEAM123456"))
        var otherTeam = inside
        otherTeam.teamIdentifier = "OTHER"
        #expect(!AppModel.isOwnProcess(otherTeam, appBundlePath: app, appTeam: "TEAM123456"))
        var unsigned = inside
        unsigned.signingIdentifier = nil
        unsigned.teamIdentifier = nil
        unsigned.bundleIdentifier = id + ".cli"
        #expect(!AppModel.isOwnProcess(unsigned, appBundlePath: app, appTeam: "TEAM123456"))
        var foreign = inside
        foreign.signingIdentifier = "com.example.tool"
        #expect(!AppModel.isOwnProcess(foreign, appBundlePath: app, appTeam: "TEAM123456"))
        // Testlerin kendi paketinde olmayan yol Paravan sayılmaz.
        #expect(!AppModel.isOwnProcess(ProcessIdentity(path: "/x/Paravan.app/Contents/MacOS/paravan-cli")))
    }
}
