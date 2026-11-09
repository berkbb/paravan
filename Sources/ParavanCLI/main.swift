// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

// Araç uygulama paketinin içinden (ya da bir bağlantıdan) çalışır: metinler paketteki tablolardan okunur.
let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let appURL = sequence(first: executable.deletingLastPathComponent()) { url in
    url.path == "/" ? nil : url.deletingLastPathComponent()
}.first { $0.pathExtension == "app" }
let bundle = appURL.flatMap(Bundle.init(url:)) ?? .main
var arguments = Array(CommandLine.arguments.dropFirst())
// Uygulamanın dil ayarı (paket içinden çalışırken kendi alanı olduğundan UserDefaults takımı kullanılmaz).
let savedLanguage = CFPreferencesCopyAppValue("language" as CFString, ParavanIPC.appBundleIdentifier as CFString) as? String
var languageChoice = AppLanguage(rawValue: savedLanguage ?? "") ?? .system
if let index = arguments.firstIndex(of: "--language"), index + 1 < arguments.count {
    languageChoice = AppLanguage(rawValue: arguments[index + 1]) ?? languageChoice
    arguments.removeSubrange(index...(index + 1))
}
let store = RuleStore(fileURL: RuleStore.defaultURL)
let tool = CommandLineTool(
    store: store,
    backups: BackupStore(directory: RuleStore.defaultDirectory.appendingPathComponent("Backups", isDirectory: true)),
    strings: StringTable(bundle: bundle), language: languageChoice.resolvedCode(),
    identify: { path in
        let info = CodeSignature.info(path: path)
        return CodeSignature.identity(from: info, fallbackPath: info?.path ?? path)
    },
    output: { print($0) }
)
exit(tool.run(arguments))
