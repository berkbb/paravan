// SPDX-License-Identifier: GPL-3.0-only
import AppIntents
import Foundation
import ParavanCore

// Kestirmeler eylemleri: "Bağlantıyı Sına" ve "Kuralları Listele". Kestirmeler eylemleri
// `Contents/Resources/Metadata.appintents`'ten tanır; bu klasörü `Scripts/build_app.sh` derleyicinin çıkardığı sabit
// değerlerden `appintentsmetadataprocessor` ile üretir. Başlıklar, açıklamalar ve parametre adları düz dizgelerdir: her biri
// `Localizable.strings`'teki bir LKey anahtarıdır (Kestirmeler onu uygulamanın dil tablosunda arar).
// Eylemler salt okunurdur (sahibin 2026-12-21 kararı yalnızca okuyan eylemler içindir): `paravan-cli`'nin `check` ve
// `rules` komutlarını aynı çekirdek yoldan (`CommandLineTool.run`) aynı kural dosyasıyla çalıştırır. Hiçbir kural, kip,
// ayar ya da süzgeç durumu değişmez; uzantı kurulmaz, izin istenmez; sonuç yalnızca Kestirmeler'e değer olarak verilir.

/// Eylemlerin test edilebilir gövdesi.
enum ShortcutActions {
    /// "Kuralları Listele" sonucundaki en çok satır; fazlası için not eklenir.
    static let ruleLineLimit = 200

    /// Kestirmenin göstereceği hata (komut satırı aracının iletisi).
    struct Failure: Error, Equatable {
        let message: String
    }

    /// Komut satırı aracının kimlik bulma yolu (`paravan-cli check --app`): yürütülebilir dosyanın kod imzası.
    nonisolated static func identify(_ path: String) -> ProcessIdentity {
        let info = CodeSignature.info(path: path)
        return CodeSignature.identity(from: info, fallbackPath: info?.path ?? path)
    }

    /// Komut satırı aracını uygulamanın dili ve tablolarıyla çalıştırır; her `output` çağrısı bir satırdır.
    static func run(
        _ arguments: [String], store: RuleStore, settings: AppSettings, identify: @escaping (String) -> ProcessIdentity
    ) -> (code: Int32, lines: [String]) {
        final class Lines { var items: [String] = [] }
        let lines = Lines()
        let tool = CommandLineTool(
            store: store, backups: BackupStore(directory: store.fileURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)),
            strings: settings.strings, language: settings.languageCode, identify: identify,
            output: { lines.items.append($0) }
        )
        let code = tool.run(arguments)
        return (code, lines.items)
    }

    /// `paravan-cli check`: bağlantıyı kurallara göre sınar. Adres biçimindeki karşı uç `--address`, ad `--host` olarak verilir.
    static func check(
        app: String, host: String, port: Int?, ipProtocol: ShortcutProtocol?, direction: ShortcutDirection?,
        store: RuleStore, settings: AppSettings, identify: @escaping (String) -> ProcessIdentity = identify
    ) throws -> (verdict: ShortcutVerdict, message: String) {
        let remote = host.trimmingCharacters(in: .whitespaces)
        var arguments = ["check", "--app", (app as NSString).expandingTildeInPath, IPAddress.parse(remote) == nil ? "--host" : "--address", remote]
        if let port { arguments += ["--port", String(port)] }
        if ipProtocol == .udp { arguments += ["--protocol", "udp"] }
        if direction == .incoming { arguments.append("--incoming") }
        let result = run(arguments, store: store, settings: settings, identify: identify)
        let message = result.lines.joined(separator: "\n")
        switch result.code {
        case CommandLineTool.ExitCode.allow: return (.allow, message)
        case CommandLineTool.ExitCode.deny: return (.deny, message)
        case CommandLineTool.ExitCode.noRule: return (.noRule, message)
        default: throw Failure(message: message)
        }
    }

    /// `paravan-cli rules`: kurallar komut satırı aracının satırlarıyla; en çok `limit` satır.
    static func rules(store: RuleStore, settings: AppSettings, limit: Int = ruleLineLimit) throws -> (lines: [String], message: String) {
        let result = run(["rules"], store: store, settings: settings, identify: identify)
        guard result.code == 0 else { throw Failure(message: result.lines.joined(separator: "\n")) }
        let shown = Array(result.lines.prefix(limit))
        var message = settings.t(.intentRulesSummary, result.lines.count)
        if shown.count < result.lines.count {
            message += "\n" + settings.t(.intentRulesCapped, shown.count, result.lines.count)
        }
        return (shown, message)
    }
}

/// Kestirmenin gösterdiği hata: uygulamanın dilindeki ileti.
nonisolated struct ShortcutIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource("\(message)") }
}

/// "Bağlantıyı Sına" sonucu; Kestirmeler bu değere göre dallanabilir (komut satırı aracının 0 / 1 / 2 çıkış kodları).
nonisolated enum ShortcutVerdict: String, AppEnum {
    case allow
    case deny
    case noRule

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "intentVerdictType")
    static let caseDisplayRepresentations: [ShortcutVerdict: DisplayRepresentation] = [
        .allow: "intentVerdictAllow",
        .deny: "intentVerdictDeny",
        .noRule: "intentVerdictNoRule",
    ]
}

/// Sınanan bağlantının iletişim kuralı (`--protocol tcp|udp`).
nonisolated enum ShortcutProtocol: String, AppEnum {
    case tcp
    case udp

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "columnProtocol")
    static let caseDisplayRepresentations: [ShortcutProtocol: DisplayRepresentation] = [
        .tcp: "TCP",
        .udp: "UDP",
    ]
}

/// Sınanan bağlantının yönü (`--incoming`).
nonisolated enum ShortcutDirection: String, AppEnum {
    case outgoing
    case incoming

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "intentDirectionParameter")
    static let caseDisplayRepresentations: [ShortcutDirection: DisplayRepresentation] = [
        .outgoing: "directionOutgoing",
        .incoming: "directionIncoming",
    ]
}

struct CheckConnectionIntent: AppIntent {
    static let title: LocalizedStringResource = "intentCheckTitle"
    static let description = IntentDescription("intentCheckDescription")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "intentAppParameter")
    var app: String

    @Parameter(title: "intentHostParameter")
    var host: String

    @Parameter(title: "columnPort")
    var port: Int?

    @Parameter(title: "columnProtocol")
    var ipProtocol: ShortcutProtocol?

    @Parameter(title: "intentDirectionParameter")
    var direction: ShortcutDirection?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<ShortcutVerdict> & ProvidesDialog {
        do {
            let result = try ShortcutActions.check(
                app: app, host: host, port: port, ipProtocol: ipProtocol, direction: direction,
                store: RuleStore(fileURL: RuleStore.defaultURL), settings: AppSettings()
            )
            return .result(value: result.verdict, dialog: IntentDialog(LocalizedStringResource("\(result.message)")))
        } catch let failure as ShortcutActions.Failure {
            throw ShortcutIntentError(message: failure.message)
        }
    }
}

struct ListRulesIntent: AppIntent {
    static let title: LocalizedStringResource = "intentRulesTitle"
    static let description = IntentDescription("intentRulesDescription")
    static let supportedModes: IntentModes = .background

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        do {
            let result = try ShortcutActions.rules(store: RuleStore(fileURL: RuleStore.defaultURL), settings: AppSettings())
            return .result(value: result.lines, dialog: IntentDialog(LocalizedStringResource("\(result.message)")))
        } catch let failure as ShortcutActions.Failure {
            throw ShortcutIntentError(message: failure.message)
        }
    }
}
