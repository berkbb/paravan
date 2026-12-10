// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Bir programı kendiliğinden başlatmak üzere kurulmuş launchd işi (bir başlatma aracısı ya da hizmet plist'i).
/// Yalnızca bilgi içindir: işin launchd'de yüklü ya da etkin olup olmadığı bilinmez (bunun için `launchctl` gerekir).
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

    /// İşin adı (`Label`, yoksa dosya adı); temizlenmiş, tek satır ve sınırlı uzunlukta görünen metin.
    public let label: String
    /// plist dosyasının yolu (klasördeki adıyla; dosya sembolik bağ olsa da çözülmeden).
    public let plistPath: String
    /// Programın sembolik bağları çözülmüş gerçek yolu; süreçle yalnızca bu yolun tam eşitliğiyle eşleşir.
    public let programPath: String
    public let kind: Kind

    public init(label: String, plistPath: String, programPath: String, kind: Kind) {
        self.label = label
        self.plistPath = plistPath
        self.programPath = programPath
        self.kind = kind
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

    /// Okunacak en büyük plist (bayt); daha büyükleri atlanır.
    public static let maxFileSize = 1 << 20
    /// Bir klasörde bakılacak en çok girdi.
    public static let maxFilesPerFolder = 2_000
    /// Görünen iş adının en çok uzunluğu (karakter).
    public static let maxLabelLength = 128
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

    /// Klasörlerdeki işler; tür, ad ve plist yoluna göre kararlı sırada.
    public static func scan(_ folders: [Folder], fileLimit: Int = maxFilesPerFolder) -> [LaunchJob] {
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
                guard url.pathExtension == "plist", let job = job(at: url, kind: folder.kind) else { continue }
                jobs.append(job)
            }
        }
        return jobs.sorted { ($0.kind.rawValue, $0.label, $0.plistPath) < ($1.kind.rawValue, $1.label, $1.plistPath) }
    }

    /// Tek bir plist dosyasındaki iş; dosya düzenli değilse, çok büyükse, çözümlenemiyorsa ya da kullanılabilir bir
    /// program yolu yoksa nil.
    public static func job(at url: URL, kind: LaunchJob.Kind) -> LaunchJob? {
        guard let data = boundedContents(of: url.path, limit: maxFileSize) else { return nil }
        let fileName = url.deletingPathExtension().lastPathComponent
        return job(from: data, fileName: fileName, plistPath: url.path, kind: kind)
    }

    /// plist verisindeki iş. Kök sözlük olmalıdır; program `Program`, yoksa `ProgramArguments`ın ilk öğesidir ve
    /// mutlak bir yol olmalıdır. `Disabled`, `RunAtLoad`, `KeepAlive` değerlendirilmez.
    public static func job(from data: Data, fileName: String, plistPath: String, kind: LaunchJob.Kind) -> LaunchJob? {
        guard !data.isEmpty, data.count <= maxFileSize,
              let root = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              let program = programPath(in: root),
              let resolved = resolvedPath(program), !isSystemPath(resolved)
        else { return nil }
        let label = displayLabel(root["Label"] as? String, fileName: fileName)
        guard !label.isEmpty else { return nil }
        return LaunchJob(label: label, plistPath: plistPath, programPath: resolved, kind: kind)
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
        folders.map { folder in
            var info = stat()
            guard stat(folder.url.path, &info) == 0 else { return nil }
            return Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        }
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
