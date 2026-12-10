// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Bir programı kendiliğinden başlatmak üzere kurulmuş launchd işi (bir başlatma aracısı ya da hizmet plist'i).
/// Yalnızca bilgi içindir: işin launchd'de yüklü ya da çalışıyor olup olmadığı bilinmez (bunun için `launchctl` gerekir).
public struct LaunchJob: Sendable, Hashable {
    /// İşin bulunduğu klasörün türü.
    public enum Kind: Int, Sendable, Hashable, CaseIterable {
        /// `~/Library/LaunchAgents`: bu kullanıcının başlatma aracısı.
        case userAgent
        /// `/Library/LaunchAgents`: tüm kullanıcılar için başlatma aracısı.
        case globalAgent
        /// `/Library/LaunchDaemons`: sistem başlatma hizmeti.
        case daemon
    }

    /// İşin ne zaman başladığı (plist anahtarlarından, öncelik sırasıyla tek bir değer).
    public enum Trigger: Int, Sendable, Hashable, CaseIterable {
        /// `KeepAlive` true ya da sözlük, veya eski `OnDemand` false: sürekli çalışır tutulur.
        case keepAlive
        /// `RunAtLoad` true: aracı oturum açılışında, hizmet sistem açılışında başlar.
        case atStart
        /// `StartInterval` ya da `StartCalendarInterval`: zamanlanmış.
        case scheduled
        /// `Sockets`, `MachServices`, `WatchPaths`, `QueueDirectories`, `StartOnMount` ya da `LaunchEvents`: biri
        /// bağlanınca ya da bir olay olunca başlar.
        case onDemand
    }

    /// İşin adı (`Label`, yoksa dosya adı); temizlenmiş, tek satır ve sınırlı uzunlukta görünen metin.
    public let label: String
    /// plist dosyasının yolu (klasördeki adıyla; dosya sembolik bağ olsa da çözülmeden).
    public let plistPath: String
    /// Programın sembolik bağları çözülmüş gerçek yolu; süreçle yalnızca bu yolun tam eşitliğiyle eşleşir.
    public let programPath: String
    public let kind: Kind
    /// İşin ne zaman başladığı; anahtarların hiçbiri yoksa nil.
    public let trigger: Trigger?
    /// launchd'nin devre dışı bırakma kaydı ya da (kayıt yoksa) plist'in `Disabled` anahtarı işi devre dışı sayıyor mu.
    /// false, işin etkin ya da çalışıyor olduğu anlamına gelmez.
    public let isDisabled: Bool

    public init(label: String, plistPath: String, programPath: String, kind: Kind, trigger: Trigger? = nil, isDisabled: Bool = false) {
        self.label = label
        self.plistPath = plistPath
        self.programPath = programPath
        self.kind = kind
        self.trigger = trigger
        self.isDisabled = isDisabled
    }

    /// plist yolunun ekranda (ipucu olarak) gösterilecek biçimi: dosya adı da dışarıdan geldiği için tek satıra
    /// indirilir ve sınırlanır.
    public var plistDisplayPath: String {
        CodeSignature.sanitizedText(plistPath, limit: LaunchJobs.maxDisplayPathLength)
    }
}

/// launchd iş tanımlarını (plist) okuyan tarayıcı. Herkesin (ve her programın) yazabildiği klasörlerden okur; bu yüzden
/// her dosya düşmanca girdi sayılır: yalnızca `.plist` uzantılı düzenli dosyalar (sembolik bağ ancak düzenli bir
/// dosyaya çıkıyorsa izlenir), boyut ve dosya sayısı sınırlı, çözümlenemeyen ya da türleri yanlış dosyalar sessizce
/// atlanır. plist'ten gelen hiçbir şey çalıştırılmaz, açılmaz, kural kararında kullanılmaz ya da günlüğe yazılmaz.
public enum LaunchJobs {
    /// Taranan bir klasör ve içindeki işlerin türü.
    public struct Folder: Sendable, Hashable {
        public let url: URL
        public let kind: LaunchJob.Kind

        public init(url: URL, kind: LaunchJob.Kind) {
            self.url = url
            self.kind = kind
        }
    }

    /// launchd'nin devre dışı bırakma kayıt dosyaları (belgelenmemiş): kök sözlük, iş adından (`Label`) Boolean'a
    /// (true = devre dışı, false = açıkça etkinleştirilmiş). Hizmetler sistem dosyasına, iki tür aracı da bu
    /// kullanıcının dosyasına bakar.
    public struct OverrideFiles: Sendable, Hashable {
        /// Sistem alanı (`disabled.plist`): hizmetler için.
        public let system: URL
        /// Bu kullanıcının alanı (`disabled.<uid>.plist`): aracılar için.
        public let user: URL

        public init(system: URL, user: URL) {
            self.system = system
            self.user = user
        }

        /// Bu Mac'teki iki dosya; `uid` geçerli kullanıcının sayısal kimliğidir.
        public static func standard(uid: uid_t = getuid()) -> OverrideFiles {
            let folder = URL(fileURLWithPath: "/private/var/db/com.apple.xpc.launchd", isDirectory: true)
            return OverrideFiles(
                system: folder.appendingPathComponent("disabled.plist"), user: folder.appendingPathComponent("disabled.\(uid).plist")
            )
        }
    }

    /// Okunmuş devre dışı bırakma kayıtları. Anahtarlar `Label`ın ham UTF-8 baytlarıdır (launchd gibi bayt bayt
    /// karşılaştırılır; Unicode eşdeğerliğiyle eşleşmez). Ekranda gösterilmez, günlüğe yazılmaz.
    public struct Overrides: Sendable, Equatable {
        private var system: [[UInt8]: Bool] = [:]
        private var user: [[UInt8]: Bool] = [:]

        /// Hiç kayıt yok: yalnızca plist'in `Disabled` anahtarı sayılır.
        public static let none = Overrides()

        private init() {}

        public init(system: [String: Bool], user: [String: Bool]) {
            self.system = Overrides.entries(system)
            self.user = Overrides.entries(user)
        }

        /// İki dosyanın kayıtları; okunamayan, düzenli olmayan, çok büyük ya da biçimi yanlış dosya "kayıt yok" sayılır.
        public static func read(_ files: OverrideFiles?) -> Overrides {
            guard let files else { return .none }
            var overrides = Overrides()
            overrides.system = entries(boundedContents(of: files.system.path, limit: maxFileSize))
            overrides.user = entries(boundedContents(of: files.user.path, limit: maxFileSize))
            return overrides
        }

        /// İşin kaydı (`rawLabel` plist'teki ham `Label`); kayıt yoksa ya da ad çok uzunsa nil.
        func value(rawLabel: String?, kind: LaunchJob.Kind) -> Bool? {
            guard let rawLabel, rawLabel.utf8.count <= maxRawLabelLength else { return nil }
            return (kind == .daemon ? system : user)[Array(rawLabel.utf8)]
        }

        /// Kök sözlüğün String → Boolean girdileri; başka her girdi (ve fazla uzun ad) yok sayılır. Sözlük Swift
        /// sözlüğüne çevrilmeden dolaşılır: çevirme, Unicode'ca eşdeğer ama baytları farklı adları birleştirirdi.
        static func entries(_ data: Data?) -> [[UInt8]: Bool] {
            guard let data, !data.isEmpty, data.count <= maxFileSize,
                  let root = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? NSDictionary
            else { return [:] }
            var result: [[UInt8]: Bool] = [:]
            root.enumerateKeysAndObjects { key, value, _ in
                guard let label = key as? String, label.utf8.count <= maxRawLabelLength, let flag = LaunchJobs.boolean(value) else { return }
                result[Array(label.utf8)] = flag
            }
            return result
        }

        private static func entries(_ values: [String: Bool]) -> [[UInt8]: Bool] {
            var result: [[UInt8]: Bool] = [:]
            for (label, value) in values where label.utf8.count <= maxRawLabelLength { result[Array(label.utf8)] = value }
            return result
        }
    }

    /// Okunacak en büyük plist (bayt); daha büyükleri atlanır.
    public static let maxFileSize = 1 << 20
    /// Bir klasörde bakılacak en çok girdi.
    public static let maxFilesPerFolder = 2_000
    /// Görünen iş adının en çok uzunluğu (karakter).
    public static let maxLabelLength = 128
    /// Devre dışı bırakma kaydında aranacak ham `Label`ın en çok uzunluğu (UTF-8 bayt); daha uzun adlar için kayda
    /// bakılmaz.
    public static let maxRawLabelLength = 1_024
    /// Gösterilen plist yolunun en çok uzunluğu (karakter).
    public static let maxDisplayPathLength = 1_024
    /// Programı bu klasörlerde olan işler yok sayılır: `/bin/sh -c …` çalıştıran bir iş sistemdeki her kabuğu
    /// etiketlememelidir (sarmalayıcı işler çözülmez; bu sınır bilerek kabul edildi).
    public static let systemPrefixes = ["/bin/", "/sbin/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/", "/System/"]

    /// Taranan üç klasör: bu kullanıcının aracıları, tüm kullanıcıların aracıları, sistem hizmetleri. Apple'ın kendi
    /// işleri (`/System/Library/…`), uygulamaların içindeki aracılar ve giriş öğeleri bilerek dışarıda kalır.
    public static func standardFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Folder] {
        [
            Folder(url: home.appendingPathComponent("Library/LaunchAgents", isDirectory: true), kind: .userAgent),
            Folder(url: URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true), kind: .globalAgent),
            Folder(url: URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true), kind: .daemon),
        ]
    }

    /// Klasörlerdeki işler; tür, ad ve plist yoluna göre kararlı sırada. `overrideFiles` nil ise devre dışı bırakma
    /// kayıtları okunmaz (yalnızca plist'in `Disabled` anahtarı sayılır).
    public static func scan(_ folders: [Folder], overrideFiles: OverrideFiles? = nil, fileLimit: Int = maxFilesPerFolder) -> [LaunchJob] {
        let overrides = Overrides.read(overrideFiles)
        var jobs: [LaunchJob] = []
        for folder in folders {
            guard let entries = FileManager.default.enumerator(
                at: folder.url, includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants, .skipsPackageDescendants],
                errorHandler: { _, _ in true }
            ) else { continue }
            var examined = 0
            for case let url as URL in entries {
                examined += 1
                guard examined <= fileLimit else { break }
                guard url.pathExtension == "plist", let job = job(at: url, kind: folder.kind, overrides: overrides) else { continue }
                jobs.append(job)
            }
        }
        return jobs.sorted { ($0.kind.rawValue, $0.label, $0.plistPath) < ($1.kind.rawValue, $1.label, $1.plistPath) }
    }

    /// Tek bir plist dosyasındaki iş; dosya düzenli değilse, çok büyükse, çözümlenemiyorsa ya da kullanılabilir bir
    /// program yolu yoksa nil.
    public static func job(at url: URL, kind: LaunchJob.Kind, overrides: Overrides = .none) -> LaunchJob? {
        guard let data = boundedContents(of: url.path, limit: maxFileSize) else { return nil }
        let fileName = url.deletingPathExtension().lastPathComponent
        return job(from: data, fileName: fileName, plistPath: url.path, kind: kind, overrides: overrides)
    }

    /// plist verisindeki iş. Kök sözlük olmalıdır; program `Program`, yoksa `ProgramArguments`ın ilk öğesidir ve
    /// mutlak bir yol olmalıdır. Başlama zamanı `trigger(in:)` ile bulunur; devre dışı durumu için önce launchd'nin
    /// ham `Label` için kaydına (iki yönde de), kayıt yoksa `Disabled` anahtarına bakılır. Ham ad yalnızca bu arama
    /// için kullanılır, saklanmaz.
    public static func job(from data: Data, fileName: String, plistPath: String, kind: LaunchJob.Kind, overrides: Overrides = .none) -> LaunchJob? {
        guard !data.isEmpty, data.count <= maxFileSize,
              let root = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              let program = programPath(in: root),
              let resolved = resolvedPath(program), !isSystemPath(resolved)
        else { return nil }
        let rawLabel = root["Label"] as? String
        let label = displayLabel(rawLabel, fileName: fileName)
        guard !label.isEmpty else { return nil }
        let disabled = overrides.value(rawLabel: rawLabel, kind: kind) ?? (boolean(root["Disabled"]) == true)
        return LaunchJob(label: label, plistPath: plistPath, programPath: resolved, kind: kind, trigger: trigger(in: root), isDisabled: disabled)
    }

    /// İşin başlama zamanı, öncelik sırasıyla: sürekli çalışır, açılışta, zamanlanmış, gerektiğinde. Türü yanlış bir
    /// anahtar yok sayılır; sözlük ve dizilerin yalnızca varlığına bakılır, içerikleri yorumlanmaz.
    static func trigger(in root: [String: Any]) -> LaunchJob.Trigger? {
        if boolean(root["KeepAlive"]) == true || root["KeepAlive"] is NSDictionary || boolean(root["OnDemand"]) == false { return .keepAlive }
        if boolean(root["RunAtLoad"]) == true { return .atStart }
        if integer(root["StartInterval"]) || root["StartCalendarInterval"] is NSDictionary || root["StartCalendarInterval"] is NSArray {
            return .scheduled
        }
        let onDemand = root["Sockets"] is NSDictionary || root["MachServices"] is NSDictionary || root["WatchPaths"] is NSArray
            || root["QueueDirectories"] is NSArray || boolean(root["StartOnMount"]) == true || root["LaunchEvents"] is NSDictionary
        return onDemand ? .onDemand : nil
    }

    /// plist Boolean'ı (`<true/>`, `<false/>`); sayı, metin ya da başka bir tür için nil (1 true sayılmaz).
    static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// Değer plist tamsayısı mı (Boolean ya da ondalıklı sayı değil).
    static func integer(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID() else { return false }
        return !CFNumberIsFloatType(number)
    }

    /// İşin programı (çözülmemiş): `Program` varsa o (metin değilse iş geçersizdir), yoksa `ProgramArguments`ın ilk öğesi.
    static func programPath(in root: [String: Any]) -> String? {
        if let value = root["Program"] { return value as? String }
        guard let arguments = root["ProgramArguments"] as? [Any] else { return nil }
        return arguments.first as? String
    }

    /// Mutlak yolun sembolik bağları çözülmüş ve standartlaştırılmış biçimi (`realpath`); göreli, NUL içeren, aşırı uzun
    /// ya da var olmayan yol için nil.
    public static func resolvedPath(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.utf8.contains(0), path.utf8.count < Int(PATH_MAX),
              let resolved = realpath(path, nil)
        else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func isSystemPath(_ path: String) -> Bool {
        systemPrefixes.contains { path.hasPrefix($0) }
    }

    /// Görünen ad: `Label` metni, kullanılamıyorsa plist'in uzantısız dosya adı; ikisi de denetim karakterlerinden ve satır
    /// sonlarından arındırılır, tek satıra indirilir ve `maxLabelLength` karakterde kesilir. İkisi de boş kalırsa "".
    static func displayLabel(_ label: String?, fileName: String) -> String {
        for candidate in [label, fileName] {
            guard let candidate else { continue }
            let cleaned = CodeSignature.sanitizedText(candidate, limit: maxLabelLength)
            if !cleaned.isEmpty { return cleaned }
        }
        return ""
    }

    /// Dosyanın içeriği, en çok `limit` bayt. Sembolik bağ izlenir ama hedef düzenli bir dosya olmalıdır; dizin, FIFO
    /// ya da aygıt okunmaz. Dosya engellemesiz açılır ve tür ile boyut açık tanımlayıcı üzerinde yeniden denetlenir
    /// (denetimle açma arasında dosya değiştirilse bile okuma takılmaz ve sınırı aşmaz).
    static func boundedContents(of path: String, limit: Int) -> Data? {
        var info = stat()
        guard stat(path, &info) == 0, isRegular(info), info.st_size <= off_t(limit) else { return nil }
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        guard fstat(descriptor, &info) == 0, isRegular(info), info.st_size <= off_t(limit) else { return nil }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count <= limit {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { break }
            data.append(contentsOf: buffer[0..<count])
        }
        return data.count <= limit ? data : nil
    }

    private static func isRegular(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG
    }

    /// Klasörlerin değişiklik zamanları (nanosaniye; klasör yoksa nil). İçlerine dosya eklenince, silinince ya da adı
    /// değişince değişir; yeniden taramanın gerekip gerekmediğine bununla bakılır.
    public static func folderStamps(_ folders: [Folder]) -> [Int64?] {
        folders.map { modificationStamp($0.url.path) }
    }

    /// Klasörlerin ve (verildiyse) iki devre dışı bırakma kayıt dosyasının değişiklik zamanları; kayıt dosyası
    /// değişince de yeniden taranır.
    public static func stamps(_ folders: [Folder], overrideFiles: OverrideFiles?) -> [Int64?] {
        folderStamps(folders) + [overrideFiles?.system, overrideFiles?.user].compactMap { $0 }.map { modificationStamp($0.path) }
    }

    private static func modificationStamp(_ path: String) -> Int64? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
    }
}

/// Programın gerçek yolundan onu başlatmak üzere kurulmuş işlere sözlük; görünümler yalnızca burada arar.
public struct LaunchJobIndex: Sendable {
    private let byProgram: [String: [LaunchJob]]

    /// `jobs` sırası korunur (tarayıcının kararlı sırası).
    public init(_ jobs: [LaunchJob] = []) {
        byProgram = Dictionary(grouping: jobs, by: \.programPath)
    }

    public var isEmpty: Bool { byProgram.isEmpty }

    /// Yürütülebilir dosya yolu tam olarak eşleşen işler (önek ya da paket eşleşmesi yok).
    public func jobs(forExecutable path: String) -> [LaunchJob] {
        byProgram[path] ?? []
    }
}
