// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Sistem uzantıları: bir uygulamanın kurduğu ve sistemin `/Library/SystemExtensions/<UUID>/<ad>.systemextension/`
/// altına kopyaladığı paketler (VPN istemcileri, güvenlik araçları, Paravan'ın kendi süzgeci). Sürecin sistem uzantısı
/// olduğu yalnızca yolundan anlaşılır; onu kuran uygulama sistemin kayıt dosyasından (`db.plist`) okunur. Dosya
/// belgelenmemiştir: savunmacı okunur, okunamazsa uygulama "bilinmiyor" sayılır. Uzantının durumu yorumlanmaz.
public enum SystemExtensions {
    /// Sistemin uzantı klasörü ve kayıt dosyası (gerçek uygulamada; testler geçici dosya verir).
    public static let folderPath = "/Library/SystemExtensions"
    public static let defaultDatabaseURL = URL(fileURLWithPath: "/Library/SystemExtensions/db.plist")

    /// Kayıt dosyasının en çok boyutu (bayt), okunan en çok kayıt ve bir metin alanının en çok uzunluğu.
    static let maxDatabaseSize = 4 * 1024 * 1024
    static let maxEntries = 256
    public static let maxFieldLength = 1024

    static let bundleExtension = ".systemextension"

    /// Kayıttaki bir uzantı: tanımlayıcısı, kopyalandığı paket (varsa) ve onu kuran uygulamanın paketi.
    public struct Entry: Sendable, Equatable {
        public var identifier: String?
        public var stagedBundlePath: String?
        public var appPath: String
        /// Uygulamanın görünen adı (`load` paketten okur; ayrıştırıcı dosya adından türetir).
        public var appName: String

        public init(identifier: String?, stagedBundlePath: String?, appPath: String, appName: String) {
            self.identifier = identifier
            self.stagedBundlePath = stagedBundlePath
            self.appPath = appPath
            self.appName = appName
        }
    }

    /// Yol bir sistem uzantısı paketinin içindeyse (ya da paketin kendisiyse) o paketin yolu, değilse nil. Yalnızca
    /// metne bakılır, dosya okunmaz: paket `/Library/SystemExtensions/` altında, adı UUID olan klasörün hemen içinde
    /// durmalı ve adı `.systemextension` ile bitmeli. `.` ve `..` bileşenli yollar kabul edilmez.
    public static func bundlePath(containing path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard components.count >= 4, components[0] == "Library", components[1] == "SystemExtensions", UUID(uuidString: components[2]) != nil,
              components[3].hasSuffix(bundleExtension), components[3].count > bundleExtension.count,
              !components.contains("."), !components.contains("..") else { return nil }
        return "/" + components[0...3].joined(separator: "/")
    }

    /// Kayıt dosyasını okur: yalnızca düzenli dosya, en çok `maxDatabaseSize` bayt; uygulama adları paketlerden okunur.
    /// Dosya yoksa, okunamıyorsa ya da beklenen biçimde değilse boş liste.
    public static func load(databaseURL: URL) -> [Entry] {
        guard let data = LaunchJobs.boundedContents(of: databaseURL.path, limit: maxDatabaseSize) else { return [] }
        return parse(data).map { entry in
            var entry = entry
            entry.appName = appDisplayName(path: entry.appPath)
            return entry
        }
    }

    /// Kayıt dosyasının içeriği (ikili ya da XML plist). Kök sözlükteki `extensions` dizisinden en çok `maxEntries`
    /// öğe okunur; her alanın türü denetlenir, beklenmeyen öğe atlanır. Uygulama yolu olmayan kayıt işe yaramaz.
    public static func parse(_ data: Data) -> [Entry] {
        guard data.count <= maxDatabaseSize,
              let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let list = root["extensions"] as? [Any] else { return [] }
        return list.prefix(maxEntries).compactMap { element in
            guard let item = element as? [String: Any],
                  let container = item["container"] as? [String: Any],
                  let appPath = appPath(container["bundlePath"]) else { return nil }
            let staged = (item["stagedBundleURL"] as? [String: Any]).flatMap { stagedPath($0["relative"]) }
            return Entry(
                identifier: field(item["identifier"]), stagedBundlePath: staged, appPath: appPath,
                appName: CodeSignature.displayName(nil, fallback: URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent)
            )
        }
    }

    /// Sınırlı uzunlukta, boş olmayan, NUL içermeyen metin.
    private static func field(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text.count <= maxFieldLength, !text.contains("\0") else { return nil }
        return text
    }

    /// Uygulama paketinin yolu: mutlak, `.` ya da `..` bileşeni yok, `.app` ile biter.
    private static func appPath(_ value: Any?) -> String? {
        guard let path = field(value), path.hasPrefix("/") else { return nil }
        let components = path.split(separator: "/")
        guard !components.contains("."), !components.contains(".."), let last = components.last, last.hasSuffix(".app"), last.count > 4 else { return nil }
        return "/" + components.joined(separator: "/")
    }

    /// Kopyalanmış paketin `file://` adresi; yol bir sistem uzantısı paketinin kendisi olmalı.
    private static func stagedPath(_ value: Any?) -> String? {
        guard let text = field(value), let url = URL(string: text), url.isFileURL else { return nil }
        let path = url.path
        guard let bundle = bundlePath(containing: path), bundle == "/" + path.split(separator: "/").joined(separator: "/") else { return nil }
        return bundle
    }

    /// Uygulama paketinin görünen adı (paketin kendi beyanı, yoksa dosya adı); tek satıra indirilmiş ve kısaltılmış.
    public static func appDisplayName(path: String) -> String {
        CodeSignature.ownBundle(of: path)?.name
            ?? CodeSignature.displayName(nil, fallback: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
    }

    /// Süreci kuran uygulamanın kaydı. Önce kopyalanmış paketin yolu karşılaştırılır (süreç o paketin içindedir); bu
    /// alanı olmayan kayıtlar yalnızca tanımlayıcıyla (paket ya da imza tanımlayıcısı) eşleşir. Eşleşen kayıtlar farklı
    /// uygulamaları gösteriyorsa (belirsiz) ya da eşleşme yoksa nil. Süreç sistem uzantısı değilse de nil.
    public static func owner(ofProcessAt path: String, identifiers: [String?], in entries: [Entry]) -> Entry? {
        guard let bundle = bundlePath(containing: path) else { return nil }
        let names = Set(identifiers.compactMap { $0 }.filter { !$0.isEmpty })
        var matches = entries.filter { $0.stagedBundlePath == bundle }
        if matches.isEmpty {
            matches = entries.filter { entry in entry.stagedBundlePath == nil && entry.identifier.map(names.contains) == true }
        }
        guard let first = matches.first, matches.allSatisfy({ $0.appPath == first.appPath }) else { return nil }
        return first
    }
}
