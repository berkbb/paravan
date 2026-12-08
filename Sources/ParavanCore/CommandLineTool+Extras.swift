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
            return ExitCode.noPermission
        }
        guard !isAppRunning() else {
            output(t(.cliQuitAppFirst))
            return ExitCode.failure
        }
        // "Herkesi etkileyen kurallar için yönetici iste" ayarını yalnızca yönetici kapatabilir: açık ayara true dışında
        // her değer (uygulama Bool olmayan değeri "kapalı" okur) yönetici olmayan kullanıcıda reddedilir. Açmak serbesttir.
        let value = Self.parseValue(arguments[1])
        if arguments[0] == ManagedConfiguration.adminForGlobalRules, (preferences.all()[ManagedConfiguration.adminForGlobalRules] as? Bool) == true, (value as? Bool) != true, !isAdministrator() {
            output(t(.cliAdminRequired))
            return ExitCode.noPermission
        }
        guard preferences.write(arguments[0], value) else {
            output(t(.cliPreferenceFailed, arguments[0]))
            return ExitCode.failure
        }
        output(t(.cliSaved))
        return 0
    }

    /// `update-rule-groups`: açık engel listelerini ve kural gruplarını indirip kurallarını yeniler. Uygulamanın
    /// güncelleme kuralları geçerlidir (`BlocklistUpdate`): yalnızca https kaynakları, "engel listesi girdilerini
    /// onaysız işaretle" ayarı, kapatılmış girdiler, grup politikası ve biçimin sabitlenmesi.
    func updateRuleGroups() -> Int32 {
        guard let fetch else { return unsupported() }
        guard var document = loadDocumentForTool() else { return ExitCode.noInput }
        // Ayar okunamıyorsa güvenli taraf: girdiler onaysız gelir (uygulamanın varsayılanı da budur).
        let approved = !((preferences?.all()["markBlocklistEntriesUnapproved"] as? Bool) ?? true)
        var updated = 0, failed = 0
        for index in document.blocklists.indices where document.blocklists[index].isEnabled {
            let list = document.blocklists[index]
            guard BlocklistUpdate.isFetchable(list.url), let data = fetch(list.url),
                  let parsed = try? BlocklistUpdate.parse(data, blocklist: list, approved: approved) else {
                document.blocklists[index].lastError = t(.cliDownloadFailed)
                output(t(.cliDownloadFailedFor, Self.safe(list.name)))
                failed += 1
                continue
            }
            let previous = document.rules.filter { $0.groupID == list.id }
            let fresh = BlocklistUpdate.applied(parsed, blocklist: list, previous: previous)
            RuleOperations.replaceGroup(list.id, with: fresh, in: &document.rules)
            BlocklistUpdate.record(parsed, on: &document.blocklists[index])
            if parsed.isTruncated { document.blocklists[index].lastError = t(.errorBlocklistTruncated, BlocklistParser.maxEntries) }
            output(Self.safe(list.name) + "\t" + String(parsed.rules.count))
            updated += 1
        }
        guard updated > 0 else {
            output(failed > 0 ? t(.cliUpdatePartial, failed) : t(.cliNothingToUpdate))
            return ExitCode.failure
        }
        let status = writeDocument(document)
        // Bir kısmı güncellenemediyse başarı bildirilmez (güncellenenler yine de kaydedilir).
        if status == 0, failed > 0 {
            output(t(.cliUpdatePartial, failed))
            return ExitCode.failure
        }
        return status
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
        let csv = Insights.csv(records)
        // Dosyaya ya da boruya giden CSV olduğu gibi yazılır (alanlar özgün veriyle aynı kalır; CSV'nin denetim
        // karakteri için kaçış biçimi yoktur). Uçbirime giderken denetim karakterleri görünür kaçışla yazılır.
        if outputIsTerminal() { output(csv, terminator: "") } else { rawOutput(csv.hasSuffix("\n") ? String(csv.dropLast()) : csv) }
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
