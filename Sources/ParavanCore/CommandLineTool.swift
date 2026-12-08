// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// `paravan-cli` komutları. Araç kural belgesini okur; yalnızca `restore` yazar, o da Paravan kapalıyken (açıkken
/// yapılan değişikliğin üzerine yazılırdı): kuralları listeler, bir bağlantıyı kurallara göre sınar, yedek alır, dışa aktarır.
/// Çıkış kodları (sysexits): 0 başarı / izin, 1 ret, 2 kural yok (kip karar verir), 64 kullanım hatası, 66 girdi
/// (belge, profil, liste) bulunamadı, 70 işlem başarısız (kısmi başarısızlık ve "önce Paravan'dan çıkın" dahil), 77
/// reddedildi (düzenleme kilidi, yönetici kapısı, yönetilen liste). Sıfırdan farklı her çıkışta bir ileti yazılır.
public struct CommandLineTool {
    public var store: RuleStore
    public var backups: BackupStore
    public var strings: StringTable
    public var language: String
    /// Yürütülebilir dosyanın kimliği (`check --app`); testlerde sahte kimlik verilir.
    public var identify: (String) -> ProcessIdentity
    public var output: (String) -> Void
    /// Paravan uygulaması açık mı? Açıkken geri yükleme reddedilir (uygulama kapanırken belgeyi yeniden yazardı).
    public var isAppRunning: () -> Bool
    /// Uygulama sürümü (`--version`).
    public var version: String = "?"
    /// Düzenleme kilidi komut satırını da kapsıyor ve kilitli mi? Öyleyse yazan komutlar reddedilir.
    public var writesLocked: () -> Bool = { false }
    /// Tercih alanı (`list-preferences`, `read-preference`, `write-preference`); nil ise desteklenmez.
    public var preferences: Preferences?
    /// İndirme (`update-rule-groups`); nil ise desteklenmez.
    public var fetch: ((URL) -> Data?)?
    /// Şifreli trafik geçmişi (`log-traffic`); nil ise desteklenmez.
    public var history: (() -> HistorySnapshot?)?
    /// Çağıran yönetici mi (root ya da "admin" grubu üyesi)? "Herkesi etkileyen kurallar için yönetici iste" açıkken
    /// yönetici olmayan çağıran herkes / başka hesap kurallarını değiştiremez.
    public var isAdministrator: () -> Bool = { false }
    /// Çağıranın hesap adı (kural kullanıcı koşuluyla karşılaştırılır).
    public var currentUserName: () -> String = { NSUserName() }
    /// Çıktı bir uçbirime mi gidiyor? Değilse (dosya, boru) CSV verisi olduğu gibi yazılır; varsayılan güvenli taraf.
    public var outputIsTerminal: () -> Bool = { true }
    /// Kaçırma yapılmamış çıktı (yalnızca CSV verisi, uçbirim dışına).
    let rawOutput: (String) -> Void

    public init(
        store: RuleStore, backups: BackupStore, strings: StringTable, language: String,
        identify: @escaping (String) -> ProcessIdentity, output: @escaping (String) -> Void, isAppRunning: @escaping () -> Bool = { false }
    ) {
        self.isAppRunning = isAppRunning
        self.store = store
        self.backups = backups
        self.strings = strings
        self.language = language
        self.identify = identify
        // Dışarıdan gelen adlardaki denetim karakterleri (ESC, BEL...) uçbirime ulaşmaz; satır sonu ve sekme kalır.
        self.output = { output(CommandLineTool.safe($0, keepingLayout: true)) }
        self.rawOutput = output
    }

    /// Verideki denetim ve görünmez biçim karakterlerini yazılı olarak gösterir: 0xFF'e kadar `\xNN`, ötesi `\u{XXXX}`;
    /// `keepingLayout` ile sekme ve satır sonu kalır.
    static func safe(_ text: String, keepingLayout: Bool = false) -> String {
        guard text.unicodeScalars.contains(where: { isControl($0, keepingLayout) }) else { return text }
        var result = ""
        for scalar in text.unicodeScalars {
            if isControl(scalar, keepingLayout) {
                result += scalar.value <= 0xFF ? String(format: "\\x%02X", scalar.value) : String(format: "\\u{%04X}", scalar.value)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// JSON metnindeki aynı karakterler `\uXXXX` kaçışıyla yazılır (BMP dışındakiler vekil çiftiyle): JSON geçerli kalır
    /// ve çözülünce aynı adı verir. Bu karakterler JSON'da yalnızca dizgilerin içinde bulunabilir; yapının satır sonu ve
    /// sekmesi kalır.
    static func jsonSafe(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { isControl($0, true) }) else { return text }
        var result = ""
        for scalar in text.unicodeScalars {
            guard isControl(scalar, true) else {
                result.unicodeScalars.append(scalar)
                continue
            }
            for unit in String(scalar).utf16 { result += String(format: "\\u%04X", unit) }
        }
        return result
    }

    /// Uçbirimde görünmeyen ya da metni yanıltıcı gösteren karakterler: C0, DEL, C1, Unicode biçim karakterleri (Cf:
    /// yön değiştirme ve yalıtımlar, sıfır genişlikli karakterler ve birleştiriciler, BOM, etiket karakterleri) ve satır
    /// / paragraf ayırıcı (U+2028, U+2029).
    private static func isControl(_ scalar: Unicode.Scalar, _ keepingLayout: Bool) -> Bool {
        let value = scalar.value
        if keepingLayout, value == 9 || value == 10 { return false }
        return value < 0x20 || (0x7F...0x9F).contains(value) || value == 0x2028 || value == 0x2029 || scalar.properties.generalCategory == .format
    }

    public enum ExitCode {
        public static let allow: Int32 = 0
        public static let deny: Int32 = 1
        public static let noRule: Int32 = 2
        public static let usage: Int32 = 64
        public static let noInput: Int32 = 66
        public static let failure: Int32 = 70
        public static let noPermission: Int32 = 77
    }

    func t(_ key: LKey, _ arguments: any CVarArg...) -> String {
        String(format: strings.string(key, language: language), locale: Locale(identifier: language), arguments: arguments)
    }

    public func run(_ arguments: [String]) -> Int32 {
        guard let command = arguments.first else {
            output(t(.cliUsage))
            return ExitCode.usage
        }
        let rest = Array(arguments.dropFirst())
        switch command {
        case "--version", "version":
            output("Paravan " + version)
            return 0
        case "profile": return profileCommand(rest)
        case "rulegroup": return ruleGroupCommand(rest)
        case "help", "-h", "--help":
            output(t(.cliUsage))
            return 0
        case "rules": return listRules(json: rest.contains("--json"))
        case "check": return check(rest)
        case "backup": return backup()
        case "backups":
            for url in backups.backups() { output(url.path) }
            return 0
        case "users":
            guard rest.count == 1 else {
                output(t(.cliUsage))
                return ExitCode.usage
            }
            return listUsers(in: URL(fileURLWithPath: rest[0]))
        case "restore":
            return restore(rest)
        case "list-preferences": return listPreferences()
        case "read-preference": return readPreference(rest)
        case "write-preference": return writePreference(rest)
        case "update-rule-groups": return updateRuleGroups()
        case "log-traffic": return logTraffic(rest)
        case "export":
            guard rest.count == 1 else {
                output(t(.cliUsage))
                return ExitCode.usage
            }
            return export(to: URL(fileURLWithPath: rest[0]))
        default:
            output(t(.cliUnknownCommand, command))
            output(t(.cliUsage))
            return ExitCode.usage
        }
    }

    func loadDocumentForTool() -> RuleDocument? { loadDocument() }
    func writeDocument(_ document: RuleDocument) -> Int32 { write(document) }

    private func loadDocument() -> RuleDocument? {
        guard let document = store.load() else {
            output(t(.cliNoDocument, store.fileURL.path))
            return nil
        }
        return document
    }

    private func listRules(json: Bool) -> Int32 {
        guard let document = loadDocument() else { return ExitCode.noInput }
        if json {
            guard let data = try? RuleDocument.encoder().encode(document.rules), let text = String(data: data, encoding: .utf8) else {
                output(t(.cliExportFailed))
                return ExitCode.failure
            }
            output(Self.jsonSafe(text))
            return 0
        }
        for rule in document.rules {
            output(line(for: rule, profiles: document.profiles))
        }
        return 0
    }

    /// Sekmeyle ayrılmış satır: kimlik, karar, süreç, yön, karşı uç, bağlantı noktaları, durum.
    func line(for rule: Rule, profiles: [Profile]) -> String {
        let process = rule.process.isAnyProcess ? t(.processAny) : rule.process.isAnyAppleProcess ? t(.processAnyApple) : rule.process.displayName
        let direction = t(rule.direction == .outgoing ? .directionOutgoing : rule.direction == .incoming ? .directionIncoming : .directionAny)
        var fields = [
            String(rule.id.uuidString.prefix(8)), t(rule.action.titleKey), process, direction,
            rule.remotes.map { $0.valueText ?? remoteTitle($0) }.joined(separator: ", "), rule.ports == .any ? t(.portAny) : rule.ports.text,
        ]
        if !rule.isEnabled { fields.append(t(.cliDisabled)) }
        if let profile = profiles.first(where: { $0.id == rule.profileID }) { fields.append(profile.name) }
        return fields.map { Self.safe($0) }.joined(separator: "\t")
    }

    private func remoteTitle(_ remote: RemoteSpec) -> String {
        switch remote {
        case .localNetwork: t(.remoteLocalNetwork)
        case .broadcastMulticast: t(.remoteBroadcastMulticast)
        case .broadcast: t(.remoteBroadcast)
        case .multicast: t(.remoteMulticast)
        case .bonjour: t(.remoteBonjour)
        default: t(.remoteAny)
        }
    }

    /// `check --app <yol> (--host <ad> | --address <ip>) [--port n] [--protocol tcp|udp] [--incoming] [--user ad]`
    private func check(_ arguments: [String]) -> Int32 {
        var options: [String: String] = [:]
        var incoming = false
        var index = 0
        while index < arguments.count {
            let key = arguments[index]
            if key == "--incoming" {
                incoming = true
                index += 1
                continue
            }
            guard key.hasPrefix("--"), index + 1 < arguments.count else {
                output(t(.cliUsage))
                return ExitCode.usage
            }
            options[String(key.dropFirst(2))] = arguments[index + 1]
            index += 2
        }
        guard let app = options["app"], options["host"] != nil || options["address"] != nil else {
            output(t(.cliUsage))
            return ExitCode.usage
        }
        var port: UInt16?
        if let text = options["port"] {
            guard let value = UInt16(text) else {
                output(t(.validationPortInvalid))
                return ExitCode.usage
            }
            port = value
        }
        guard let document = loadDocument() else { return ExitCode.noInput }
        let flow = FlowDescriptor(
            process: identify(app), pid: 0, direction: incoming ? .incoming : .outgoing,
            ipProtocol: options["protocol"]?.lowercased() == "udp" ? .udp : .tcp,
            remoteHost: options["host"]?.lowercased(), remoteAddress: options["address"] ?? "", remotePort: incoming ? nil : port,
            localPort: incoming ? port : nil, user: options["user"]
        )
        let verdict = RuleEngine().evaluate(flow, rules: document.rules, activeProfile: document.activeProfileID)
        let rule = verdict.ruleID.flatMap { id in document.rules.first { $0.id == id } }
        switch verdict {
        case .allow:
            output(t(.cliVerdictAllow, rule.map { line(for: $0, profiles: document.profiles) } ?? "–"))
            return ExitCode.allow
        case .deny:
            output(t(.cliVerdictDeny, rule.map { line(for: $0, profiles: document.profiles) } ?? "–"))
            return ExitCode.deny
        case .ask:
            output(t(.cliVerdictNoRule))
            return ExitCode.noRule
        }
    }

    private func backup() -> Int32 {
        guard let document = loadDocument() else { return ExitCode.noInput }
        do {
            let url = try backups.write(document, prefix: "cli")
            output(t(.cliBackupWritten, url.path))
            return 0
        } catch {
            output(error.localizedDescription)
            return ExitCode.failure
        }
    }

    /// Dosyadaki kuralların kullanıcı koşulları (geri yüklemeden önce eşleme için).
    private func listUsers(in url: URL) -> Int32 {
        guard let data = try? Data(contentsOf: url), let document = try? RuleDocument.decode(data) else {
            output(t(.cliNoDocument, url.path))
            return ExitCode.noInput
        }
        for user in Set(document.rules.compactMap(\.user)).sorted() { output(Self.safe(user)) }
        return 0
    }

    /// `restore <dosya> [--map eski=yeni]…`: önce şimdiki kurallar yedeklenir; kullanıcı koşulları eşlenir.
    private func restore(_ arguments: [String]) -> Int32 {
        guard let path = arguments.first else {
            output(t(.cliUsage))
            return ExitCode.usage
        }
        var mapping: [String: String] = [:]
        var index = 1
        while index < arguments.count {
            guard arguments[index] == "--map", index + 1 < arguments.count else {
                output(t(.cliUsage))
                return ExitCode.usage
            }
            let pair = arguments[index + 1].split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty else {
                output(t(.cliUsage))
                return ExitCode.usage
            }
            mapping[pair[0]] = pair[1]
            index += 2
        }
        guard !isAppRunning() else {
            output(t(.cliQuitAppFirst))
            return ExitCode.failure
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), var document = try? RuleDocument.decode(data) else {
            output(t(.cliNoDocument, path))
            return ExitCode.noInput
        }
        document.rules = Self.mapUsers(document.rules, mapping)
        document = RuleOperations.restorable(document)
        guard !writesLocked() else {
            output(t(.cliLocked))
            return ExitCode.noPermission
        }
        do {
            // Şimdiki dosya okunamıyorsa ya da kısmen okunuyorsa özgün dosyanın kopyası saklanmadan üzerine yazılmaz.
            var current: RuleDocument?
            switch store.loadResult() {
            case .missing: break
            case .loaded(let loaded, let fromPreviousCopy):
                current = loaded
                if loaded.skippedRules > 0 {
                    guard let copy = store.keepCopyOfPartlyReadFile(fromPreviousCopy: fromPreviousCopy) else {
                        output(t(.cliCopyFailed))
                        return ExitCode.failure
                    }
                    output(t(.cliKeptCopy, copy.path))
                    output(t(.cliSkippedRules, loaded.skippedRules))
                }
            case .unreadable:
                let copies = store.keepCopiesOfUnreadable(includingPreviousCopy: true)
                guard !copies.isEmpty else {
                    output(t(.cliCopyFailed))
                    return ExitCode.failure
                }
                for copy in copies { output(t(.cliKeptCopy, copy.path)) }
            }
            guard !refusedByAdministratorGate(from: current, to: document) else {
                output(t(.cliAdminRequired))
                return ExitCode.noPermission
            }
            if let current { try backups.write(current, prefix: "before-restore") }
            try store.save(document)
            // Geri yüklenen belgenin etkin profili ağa göre değişimle etkinleşmedi.
            _ = preferences?.write(ProfileSwitching.automaticProfileKey, "")
            output(t(.cliRestored, document.rules.count))
            return 0
        } catch {
            output(error.localizedDescription)
            return ExitCode.failure
        }
    }

    /// Yönetici kapısı: ayar açık, çağıran yönetici değil ve değişiklik herkes / başka hesap kurallarına dokunuyor.
    func refusedByAdministratorGate(from old: RuleDocument?, to new: RuleDocument) -> Bool {
        guard (preferences?.all()["securityAdminForGlobalRules"] as? Bool) ?? false, !isAdministrator() else { return false }
        return GlobalRuleGate.touchesGlobalRules(from: old, to: new, currentUser: currentUserName())
    }

    /// `profile` (liste), `profile --activate <ad>`, `profile --deactivate-all`. Değiştiren komutlar Paravan kapalıyken
    /// çalışır ve önce yedek alır.
    private func profileCommand(_ arguments: [String]) -> Int32 {
        guard var document = loadDocument() else { return ExitCode.noInput }
        if arguments.isEmpty {
            for profile in document.profiles {
                output((profile.id == document.activeProfileID ? "* " : "  ") + Self.safe(profile.name))
            }
            return 0
        }
        let target: UUID?
        switch (arguments.first, arguments.count) {
        case ("--deactivate-all", 1): target = nil
        case ("--activate", 2):
            guard let profile = document.profiles.first(where: { $0.name.caseInsensitiveCompare(arguments[1]) == .orderedSame }) else {
                output(t(.cliNotFound, arguments[1]))
                return ExitCode.noInput
            }
            target = profile.id
        default:
            output(t(.cliUsage))
            return ExitCode.usage
        }
        document.activeProfileID = target
        let status = write(document)
        // Komut satırından seçilen profil elle seçilmiştir: ağa göre değişimin "kendiliğinden etkinleşti" işareti silinir
        // (aynı profil yeniden seçilse de). Yazma ancak Paravan kapalıyken olur.
        if status == 0 { _ = preferences?.write(ProfileSwitching.automaticProfileKey, "") }
        return status
    }

    /// `rulegroup` (liste), `rulegroup --enable <ad>`, `rulegroup --disable <ad>` (engel listeleri ve kural grupları).
    private func ruleGroupCommand(_ arguments: [String]) -> Int32 {
        guard var document = loadDocument() else { return ExitCode.noInput }
        if arguments.isEmpty {
            for list in document.blocklists {
                output([list.isEnabled ? "on" : "off", Self.safe(list.name), String(list.entryCount), Self.safe(list.url.absoluteString)].joined(separator: "\t"))
            }
            return 0
        }
        guard arguments.count == 2, ["--enable", "--disable"].contains(arguments[0]) else {
            output(t(.cliUsage))
            return ExitCode.usage
        }
        guard let index = document.blocklists.firstIndex(where: { $0.name.caseInsensitiveCompare(arguments[1]) == .orderedSame }) else {
            output(t(.cliNotFound, arguments[1]))
            return ExitCode.noInput
        }
        // Yönetilen (yapılandırma profiliyle gelen) liste araçtan kapatılamaz.
        if arguments[0] == "--disable", document.blocklists[index].isManaged {
            output(t(.cliManagedGroup, Self.safe(document.blocklists[index].name)))
            return ExitCode.noPermission
        }
        let enabled = arguments[0] == "--enable"
        document.blocklists[index].isEnabled = enabled
        let list = document.blocklists[index]
        let disabled = Set(list.disabledEntries)
        for ruleIndex in document.rules.indices where document.rules[ruleIndex].groupID == list.id {
            document.rules[ruleIndex].isEnabled = list.blocks && !disabled.contains(Blocklist.entryKey(of: document.rules[ruleIndex]) ?? "")
        }
        return write(document)
    }

    /// Belgeyi yazar (Paravan kapalıyken; önce yedek).
    private func write(_ document: RuleDocument) -> Int32 {
        guard !writesLocked() else {
            output(t(.cliLocked))
            return ExitCode.noPermission
        }
        guard !isAppRunning() else {
            output(t(.cliQuitAppFirst))
            return ExitCode.failure
        }
        let current = store.load()
        guard !refusedByAdministratorGate(from: current, to: document) else {
            output(t(.cliAdminRequired))
            return ExitCode.noPermission
        }
        do {
            if let current { try backups.write(current, prefix: "cli") }
            try store.save(document)
            output(t(.cliSaved))
            return 0
        } catch {
            output(error.localizedDescription)
            return ExitCode.failure
        }
    }

    static func mapUsers(_ rules: [Rule], _ mapping: [String: String]) -> [Rule] {
        guard !mapping.isEmpty else { return rules }
        return rules.map { rule in
            var copy = rule
            if let user = rule.user, let mapped = mapping[user] { copy.user = mapped }
            return copy
        }
    }

    private func export(to url: URL) -> Int32 {
        guard let document = loadDocument() else { return ExitCode.noInput }
        do {
            try Self.writePrivately(try document.encoded(), to: url)
            output(t(.cliExported, url.path))
            return 0
        } catch {
            output(error.localizedDescription)
            return ExitCode.failure
        }
    }

    /// Dosyayı oluşturulurken 0600 izniyle (başkalarının okuyabileceği bir an olmadan) yazar: aynı klasörde `O_EXCL` ile
    /// açılan geçici dosyaya yazılır ve hedefin üzerine taşınır. Geçici adın uzunluğu sabittir (hedefin adını içermez):
    /// uzun bir hedef adında ad sınırını aşmaz.
    static func writePrivately(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".paravan-\(UUID().uuidString).tmp")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path]) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
            guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path]) }
        } catch {
            unlink(temporary.path)
            throw error
        }
    }
}
