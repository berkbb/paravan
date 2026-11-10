// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// `paravan-cli` ek komutları: tercihler, kural gruplarını güncelleme ve trafik günlüğü.
extension CommandLineTool {
    /// Uygulamanın tercih alanına erişim (testlerde sözlük).
    public struct Preferences {
        public var all: () -> [String: Any]
        public var write: (String, Any) -> Bool

        public init(all: @escaping () -> [String: Any], write: @escaping (String, Any) -> Bool) {
            self.all = all
            self.write = write
        }
    }

    /// `list-preferences`: anahtarlar ve değerleri, sıralı.
    func listPreferences() -> Int32 {
        guard let preferences else { return unsupported() }
        let all = preferences.all()
        for (key, value) in all.sorted(by: { $0.key < $1.key }) { output(key + " = " + Self.describe(value)) }
        return 0
    }

    /// `read-preference <anahtar>`.
    func readPreference(_ arguments: [String]) -> Int32 {
        guard let preferences else { return unsupported() }
        guard arguments.count == 1 else {
            output(t(.cliUsage))
            return ExitCode.usage
        }
        guard let value = preferences.all()[arguments[0]] else {
            output(t(.cliNotFound, arguments[0]))
            return ExitCode.noInput
        }
        output(Self.describe(value))
        return 0
    }

    /// `write-preference <anahtar> <değer>`: true/false, tam sayı, ondalık ya da metin. Paravan kapalıyken ve kilit
    /// izin veriyorsa.
    func writePreference(_ arguments: [String]) -> Int32 {
        guard let preferences else { return unsupported() }
        guard arguments.count == 2 else {
            output(t(.cliUsage))
            return ExitCode.usage
        }
        guard !writesLocked() else {
            output(t(.cliLocked))
            return ExitCode.failure
        }
        guard !isAppRunning() else {
            output(t(.cliQuitAppFirst))
            return ExitCode.failure
        }
        guard preferences.write(arguments[0], Self.parseValue(arguments[1])) else {
            output(t(.cliPreferenceFailed, arguments[0]))
            return ExitCode.failure
        }
        output(t(.cliSaved))
        return 0
    }

    /// `update-rule-groups`: açık engel listelerini ve kural gruplarını indirip kurallarını yeniler.
    func updateRuleGroups() -> Int32 {
        guard let fetch else { return unsupported() }
        guard var document = loadDocumentForTool() else { return ExitCode.noInput }
        var updated = 0
        for index in document.blocklists.indices where document.blocklists[index].isEnabled {
            let list = document.blocklists[index]
            guard let data = fetch(list.url) else {
                document.blocklists[index].lastError = t(.cliDownloadFailed)
                output(t(.cliDownloadFailedFor, list.name))
                continue
            }
            let result = BlocklistParser.parse(String(decoding: data, as: UTF8.self), format: list.format)
            var fresh: [Rule]
            if result.format == .paravanRules {
                fresh = result.rules.map { rule in
                    var rule = rule
                    rule.id = UUID()
                    rule.groupID = list.id
                    rule.origin = .blocklist
                    rule.isEnabled = list.blocks && !list.disabledEntries.contains(Blocklist.entryKey(of: rule) ?? "")
                    return rule
                }
                let previous = document.rules.filter { $0.groupID == list.id }
                fresh = RuleOperations.applyGroupPolicy(fresh, previous: previous, newDisabled: list.addsNewRulesDisabled, rejectAllow: list.rejectsAllowRules)
            } else {
                fresh = BlocklistParser.rules(for: result, blocklist: list, approved: true)
            }
            RuleOperations.replaceGroup(list.id, with: fresh, in: &document.rules)
            document.blocklists[index].lastUpdated = Date()
            document.blocklists[index].lastError = nil
            document.blocklists[index].entryCount = fresh.count
            output(list.name + "\t" + String(fresh.count))
            updated += 1
        }
        guard updated > 0 else { return ExitCode.failure }
        return writeDocument(document)
    }

    /// `log-traffic [--since yyyy-mm-dd] [--until yyyy-mm-dd]`: şifreli geçmişteki bağlantılar CSV olarak.
    func logTraffic(_ arguments: [String]) -> Int32 {
        guard let history else { return unsupported() }
        var since = Date.distantPast, until = Date.distantFuture
        var index = 0
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        while index < arguments.count {
            guard index + 1 < arguments.count, let date = formatter.date(from: arguments[index + 1]) else {
                output(t(.cliUsage))
                return ExitCode.usage
            }
            switch arguments[index] {
            case "--since": since = date
            case "--until": until = date.addingTimeInterval(24 * 3600)
            default:
                output(t(.cliUsage))
                return ExitCode.usage
            }
            index += 2
        }
        guard let snapshot = history() else {
            output(t(.cliNoHistory))
            return ExitCode.noInput
        }
        let records = snapshot.records.filter { $0.startedAt >= since && $0.startedAt < until }
        output(Insights.csv(records), terminator: "")
        return 0
    }

    private func unsupported() -> Int32 {
        output(t(.cliUnsupported))
        return ExitCode.failure
    }

    private func output(_ text: String, terminator: String) {
        output(text.hasSuffix("\n") ? String(text.dropLast()) : text)
    }

    static func describe(_ value: Any) -> String {
        switch value {
        case let bool as Bool: return bool ? "true" : "false"
        case let array as [Any]: return "[" + array.map(describe).joined(separator: ", ") + "]"
        case let data as Data: return "<\(data.count) bytes>"
        default: return String(describing: value)
        }
    }

    static func parseValue(_ text: String) -> Any {
        switch text.lowercased() {
        case "true", "yes": return true
        case "false", "no": return false
        default:
            if let integer = Int(text) { return integer }
            if let double = Double(text), text.contains(".") { return double }
            return text
        }
    }
}
