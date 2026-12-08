// SPDX-License-Identifier: GPL-3.0-only
import Darwin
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
    output: { print($0) },
    isAppRunning: {
        // Bu kullanıcının "Paravan" adlı süreci (uygulama) çalışıyor mu? Başka hesabın uygulaması sayılmaz; süreç sayısı
        // önce sorulur (sabit bir üst sınır yok) ve arada yeni süreçler için pay bırakılır. Süreç listesi alınamazsa
        // uygulamanın kapalı olduğu bilinemez: açık sayılır ve yazma "önce Paravan'dan çıkın" iletisiyle reddedilir.
        let uid = getuid()
        let needed = Int(proc_listallpids(nil, 0))
        guard needed > 0 else { return true }
        var pids = [pid_t](repeating: 0, count: needed + 512)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return true }
        for pid in pids.prefix(Int(count)) where pid > 0 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == uid else { continue }
            var name = [CChar](repeating: 0, count: 256)
            if proc_name(pid, &name, UInt32(name.count)) > 0, String(cString: name) == "Paravan" { return true }
        }
        return false
    }
)
var configured = tool
configured.version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
configured.outputIsTerminal = { isatty(STDOUT_FILENO) == 1 }
configured.writesLocked = {
    func flag(_ key: String, _ fallback: Bool) -> Bool {
        (CFPreferencesCopyAppValue(key as CFString, ParavanIPC.appBundleIdentifier as CFString) as? Bool) ?? fallback
    }
    // Çağıran hesabın (ya da önceki sürümün Mac başına tek) root'a ait işaret dosyası varsa (yönetici korumalı kilit)
    // kilit komut satırını her durumda kapsar; işaret hesabın kullanıcı kimliğiyle (getuid) bulunur. Kullanıcının
    // yazabildiği "lockCoversCommandLine" ayarına bakılmaz. İşaret yoksa ayar geçerlidir.
    if EditingLockMarker().isPresent { return true }
    return flag("securityLockEditing", false) && flag("lockCoversCommandLine", true)
}
// Yönetici: root ya da "admin" grubu üyesi (uygulamadaki tanımla aynı).
configured.isAdministrator = {
    if geteuid() == 0 { return true }
    guard let admin = getgrnam("admin")?.pointee.gr_gid else { return false }
    var count: Int32 = 64
    var groups = [Int32](repeating: 0, count: Int(count))
    var result = getgrouplist(NSUserName(), Int32(bitPattern: getgid()), &groups, &count)
    if result == -1, count > 0 {
        groups = [Int32](repeating: 0, count: Int(count))
        result = getgrouplist(NSUserName(), Int32(bitPattern: getgid()), &groups, &count)
    }
    return result != -1 && groups.prefix(Int(count)).contains(Int32(bitPattern: admin))
}
let domain = ParavanIPC.appBundleIdentifier as CFString
configured.preferences = CommandLineTool.Preferences(
    all: {
        let keys = (CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]) ?? []
        var values: [String: Any] = [:]
        for key in keys { if let value = CFPreferencesCopyAppValue(key as CFString, domain) { values[key] = value } }
        return values
    },
    write: { key, value in
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList, domain)
        return CFPreferencesAppSynchronize(domain)
    }
)
configured.fetch = { url in
    // Kullanıcının açıkça istediği tek seferlik indirme (engel listeleri). Boyut indirme sürerken sınırlanır (en çok
    // 64 MB) ve toplam süre de sınırlıdır; bitmeyen bir yanıt aracı ve belleği tüketemez.
    let semaphore = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var result: Data?
    var request = URLRequest(url: url, timeoutInterval: 60)
    request.setValue("text/plain, application/json", forHTTPHeaderField: "Accept")
    Task.detached { [request] in
        let data = try? await CappedDownload.data(for: request, limit: CappedDownload.blocklistLimit, deadline: CappedDownload.blocklistDeadline)
        result = data
        semaphore.signal()
    }
    semaphore.wait()
    return result
}
configured.history = {
    let store = HistoryStore(fileURL: RuleStore.defaultDirectory.appendingPathComponent("history.paravanhistory"), keyProvider: KeychainHistoryKeyProvider())
    return try? store.load()
}
exit(configured.run(arguments))
