// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

private let resources = packageRoot.appendingPathComponent("Resources")

private func table(_ code: String, _ name: String = "Localizable") throws -> [String: String] {
    try #require(StringTable.load(contentsOf: resources.appendingPathComponent("\(code).lproj/\(name).strings")))
}

/// "%@", "%ld", "%1$@" gibi biçim belirteçleri.
private func specifiers(_ text: String) -> [String] {
    let regex = try! NSRegularExpression(pattern: "%(\\d+\\$)?(@|ld|d|lld)")
    let range = NSRange(text.startIndex..., in: text)
    return regex.matches(in: text, range: range).map { String(text[Range($0.range, in: text)!]) }.sorted()
}

@Suite struct LocalizationTests {
    @Test(arguments: AppLanguage.supportedCodes)
    func everyKeyIsTranslated(code: String) throws {
        let strings = try table(code)
        let expected = Set(LKey.allCases.map(\.rawValue))
        let actual = Set(strings.keys)
        #expect(expected.subtracting(actual).sorted() == [], "\(code) dilinde eksik anahtarlar")
        #expect(actual.subtracting(expected).sorted() == [], "\(code) dilinde fazla anahtarlar")
        #expect(strings.values.allSatisfy { !$0.isEmpty })
    }

    @Test(arguments: ["tr", "ro"])
    func formatSpecifiersMatchEnglish(code: String) throws {
        let english = try table("en")
        let other = try table(code)
        for key in LKey.allCases {
            #expect(specifiers(english[key.rawValue] ?? "") == specifiers(other[key.rawValue] ?? ""), "\(code): \(key.rawValue)")
        }
    }

    /// Çeviri yerine İngilizce bırakılmış metin yakalanır (ürün adları ve yalnızca biçim içeren metinler hariç).
    @Test(arguments: ["tr", "ro"])
    func translationsAreNotEnglishFallbacks(code: String) throws {
        let english = try table("en")
        let other = try table(code)
        let sameEverywhere: Set<String> = [
            "rangeShortTenMinutes", "rangeShortTwoMinutes", "appName", "buttonOK", "settingsDNS", "logColumnProcess", "notifySilentBody", "dnsTestResult", "rateFormat",
            "aboutCopyright", "settingsGeneral", "monitorProcessDetail", "inspectorInformation", "toolbarInspector",
            "columnProtocol", "inspectorProtocol", "columnProcess", "inspectorPID", "unknownNetworkAsk", "summaryTitle",
            "logCategoryDNS", "logCategoryMonitor", "inspectorProfile", "columnPort", "inspectorPorts", "columnRemote",
            "inspectorRemote", "optionOn", "buttonAdd", "settingsMonitor", "editorProcessSection", "inspectorProcessSection",
            "languageSystem", "appearanceSystem", "inspectorNotes", "dnsCustomURL", "dnsExceptionDomain", "profileAll",
            // Romencede İngilizceyle aynı yazılan sözcükler.
            "scopeActive", "blocklistFormat", "dnsTransport", "dnsTestSection", "listeningPIDs", "signatureAdHocFormat", "mapRouteRepeat", "chartRangeSelected", "thresholdMegabytes", "thresholdMegabytesPerSecond", "interfaceVPN", "categoryWeb", "categoryChat", "categoryMedia", "categoryMiddleware", "categoryIndustrial", "addressKindMulticast", "latencyMilliseconds", "packetsSentReceived", "ccVersionLine", "chipSimulator", "parentProcessFormat", "remoteMulticast", "remoteBonjour", "searchScopeHost", "searchScopePort", "searchScopeProto", "networksKindWiFi", "rowMeterTotal",
        ]
        let identical = LKey.allCases.map(\.rawValue).filter { key in
            guard let value = other[key], value == english[key], !sameEverywhere.contains(key) else { return false }
            return value.contains(where: \.isLetter)
        }
        #expect(identical == [], "\(code) tablosunda çevrilmemiş görünen metinler")
    }

    @Test func eachSupportedLanguageHasDedicatedFiles() throws {
        for code in AppLanguage.supportedCodes {
            for name in ["Localizable", "InfoPlist", "ServicesMenu", "InternetAccessPolicy"] {
                let url = resources.appendingPathComponent("\(code).lproj/\(name).strings")
                #expect(FileManager.default.fileExists(atPath: url.path), "\(code).lproj/\(name).strings")
                #expect(!(try Data(contentsOf: url)).isEmpty)
            }
        }
    }

    /// Paravan'ın kendi İnternet Erişim Politikası: plist'teki metin anahtarları her dilde birebir çevrilmiş olmalı.
    @Test func internetAccessPolicyIsLocalized() throws {
        let data = try Data(contentsOf: resources.appendingPathComponent("InternetAccessPolicy.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        var keys: Set<String> = [try #require(plist["ApplicationDescription"] as? String)]
        for connection in plist["Connections"] as? [[String: String]] ?? [] {
            #expect(connection["Host"] != nil && connection["Direction"] == nil)
            keys.formUnion([connection["Purpose"], connection["DenyConsequences"]].compactMap { $0 })
        }
        for service in plist["Services"] as? [[String: String]] ?? [] {
            keys.formUnion([service["Name"], service["Purpose"]].compactMap { $0 })
        }
        let english = try table("en", "InternetAccessPolicy")
        for code in AppLanguage.supportedCodes {
            let strings = try table(code, "InternetAccessPolicy")
            #expect(Set(strings.keys) == keys, "\(code) InternetAccessPolicy.strings")
            if code != "en" { #expect(keys.filter { strings[$0] == english[$0] }.isEmpty, "\(code): untranslated IAP text") }
        }
        // Reddetme sonuçları yönergedeki kalıpla başlar.
        #expect((plist["Connections"] as? [[String: String]] ?? []).compactMap { english[$0["DenyConsequences"] ?? ""] }.allSatisfy { $0.hasPrefix("If you deny these connections") })
    }

    @Test func resolvesSystemLanguage() {
        #expect(AppLanguage.system.resolvedCode(preferredLanguages: ["ro-RO", "en-US"]) == "ro")
        #expect(AppLanguage.system.resolvedCode(preferredLanguages: ["de-DE", "tr-TR"]) == "tr")
        #expect(AppLanguage.system.resolvedCode(preferredLanguages: ["de-DE"]) == "en")
        #expect(AppLanguage.tr.resolvedCode(preferredLanguages: ["en-US"]) == "tr")
    }

    @Test func stringTableFallsBackToEnglish() {
        let strings = StringTable(tables: ["en": ["appName": "Paravan", "buttonOK": "OK"], "tr": ["buttonOK": "Tamam"]])
        #expect(strings.string(.buttonOK, language: "tr") == "Tamam")
        #expect(strings.string(.appName, language: "tr") == "Paravan")
        #expect(strings.string(.buttonCancel, language: "tr") == "buttonCancel")
    }

    @Test func bundleFallsBackToSourceResources() {
        // Testlerde paket kaynakları yoktur; tablo depodan okunur.
        let strings = StringTable(bundle: .main)
        #expect(strings.string(.appName, language: "ro") == "Paravan")
        #expect(strings.string(.buttonCancel, language: "tr") == "Vazgeç")
    }

    /// Info.plist'te Finder'a görünen adlar ve servis menüsü başlıkları her dilde birebir bulunur.
    @Test func infoPlistAndServicesAreLocalized() throws {
        let data = try Data(contentsOf: packageRoot.appendingPathComponent("Support/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(Set(plist["CFBundleLocalizations"] as? [String] ?? []) == Set(AppLanguage.supportedCodes))
        let services = (plist["NSServices"] as? [[String: Any]] ?? []).compactMap { ($0["NSMenuItem"] as? [String: String])?["default"] }
        #expect(services.count == 2)
        var infoKeys: [Set<String>] = []
        for code in AppLanguage.supportedCodes {
            let info = try table(code, "InfoPlist")
            #expect(info["CFBundleDisplayName"] != nil && info["CFBundleName"] != nil && info["NSHumanReadableCopyright"] != nil)
            #expect(info["NSSystemExtensionUsageDescription"] != nil && info["NSLocationUsageDescription"] != nil)
            infoKeys.append(Set(info.keys))
            let menu = try table(code, "ServicesMenu")
            #expect(Set(menu.keys) == Set(services), "\(code) ServicesMenu.strings")
        }
        #expect(Set(infoKeys).count == 1)
    }
}
