// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Düzenleme kilidinin yönetici korumalı işareti: root sahipli, yalnızca yöneticinin silebileceği bir dosya. Kullanıcı
/// tercihlerindeki bayrak (`defaults write` ile değiştirilebilir) tek başına yetmez; işaret varsa kilit açık sayılmaz.
/// İşaret ve kopya hesap başınadır (adlarında kullanıcı kimliği): her hesabın kural belgesi ayrıdır, bir hesabın kilidi
/// ötekini kilitlemez, kopyası ötekine geri yüklenmez. Önceki sürümlerin Mac başına tek işareti (`editing-lock`,
/// `locked-rules.json`) yerinde kaldıkça eskisi gibi geçerlidir; kilit bir sonraki korunuşunda hesabın dosyalarına geçer.
public struct EditingLockMarker: Sendable {
    public static let defaultFolder = URL(fileURLWithPath: "/Library/Application Support/Paravan")

    /// Bu hesabın işareti.
    public let fileURL: URL
    /// İşaretin ve kopyanın sahibi olan hesap (sayı olarak).
    public let uid: uid_t
    /// Kopyayı okuma izni verilecek hesap adı (erişim denetimi girdisi sayıyla değil adla yazılır).
    public let userName: String?
    /// İşaretin ve kopyanın sahibi olması gereken hesap: root (testlerde geçici dosyaların sahibi).
    var trustedOwnerID = 0
    var folder: URL { fileURL.deletingLastPathComponent() }
    /// Kilitlenirken alınan korunan kısmın root'a ait kopyası (`LockSnapshot`), bu hesabın.
    public var snapshotURL: URL { folder.appendingPathComponent("locked-rules-\(uid).json") }
    /// Önceki sürümlerin Mac başına tek işareti ve kopyası.
    public var legacyFileURL: URL { folder.appendingPathComponent("editing-lock") }
    public var legacySnapshotURL: URL { folder.appendingPathComponent("locked-rules.json") }

    public init(fileURL: URL? = nil, uid: uid_t = getuid(), userName: String? = nil) {
        self.uid = uid
        self.fileURL = fileURL ?? Self.defaultFolder.appendingPathComponent("editing-lock-\(uid)")
        self.userName = userName ?? getpwuid(uid).flatMap { String(validatingCString: $0.pointee.pw_name) }
    }

    /// Kopyanın okunma sonucu.
    public enum SnapshotRead: Equatable, Sendable {
        /// Kopya yok (yalnızca önceki sürümün işaretinde olağandır: eskisi gibi hiçbir şey geri yüklenmez).
        case missing
        /// Bu hesabın işareti var ama kopyası okunamıyor, root'a ait değil, çözülemiyor ya da başka bir hesabın: kilit
        /// kalır, hiçbir şey geri yüklenmez, kullanıcıya söylenir.
        case unreadable
        case loaded(LockSnapshot)
    }

    /// Bu hesabın kopyası; bu hesabın işareti yoksa önceki sürümün ortak kopyası (eskisi gibi).
    public func readSnapshot() -> SnapshotRead {
        if isRootOwned(fileURL) {
            guard isRootOwned(snapshotURL), let data = try? Data(contentsOf: snapshotURL),
                  let snapshot = try? RuleDocument.decoder().decode(LockSnapshot.self, from: data), snapshot.uid == uid else { return .unreadable }
            return .loaded(snapshot)
        }
        guard isRootOwned(legacyFileURL), isRootOwned(legacySnapshotURL), let data = try? Data(contentsOf: legacySnapshotURL),
              let snapshot = try? RuleDocument.decoder().decode(LockSnapshot.self, from: data) else { return .missing }
        return .loaded(snapshot)
    }

    /// Kopya (okunabiliyorsa).
    public func loadSnapshot() -> LockSnapshot? {
        if case .loaded(let snapshot) = readSnapshot() { return snapshot }
        return nil
    }

    public static func encodeSnapshot(_ snapshot: LockSnapshot) throws -> Data {
        try RuleDocument.encoder().encode(snapshot)
    }

    /// Bu hesabın işareti ya da önceki sürümün ortak işareti var ve root'a ait mi (kullanıcının oluşturduğu sahte dosya
    /// sayılmaz)?
    public var isPresent: Bool { isRootOwned(fileURL) || isRootOwned(legacyFileURL) }

    func isRootOwned(_ url: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        return (attributes[.ownerAccountID] as? NSNumber)?.intValue == trustedOwnerID
    }

    /// İşareti oluşturan komut (yönetici yetkisiyle çalışır). Yol tek tırnakla korunur; çift tırnak ve ters bölü içermez.
    /// `snapshot` verilirse korunan kısmın kopyası da root'a ait olarak yerine konur. İçerik komutun içinde taşınır
    /// (pf kuralları gibi): root, kullanıcının değiştirebileceği bir dosyayı açıp kopyalamaz. Kopya önce root'a ait
    /// klasörde `.new` adıyla yazılır; çözme başarısız olursa eski kopya yerinde kalır. Kopya yalnızca root'un ve bu
    /// hesabın okuyabileceği biçimdedir (600 ve hesaba okuma izni veren erişim denetimi girdisi; macOS'te her hesabın
    /// grubu `staff` olduğundan grup izni yetmez). Girdi eklenemezse (ör. ad çözülemedi) kopya eskisi gibi 644 olur:
    /// uygulama kendi kopyasını okuyamaz hâle gelmez. Kopya yazıldıktan sonra önceki sürümün ortak işareti ve kopyası
    /// kaldırılır.
    public func createCommand(snapshot content: Data? = nil) -> String {
        let directory = Self.quoted(folder.path), file = Self.quoted(fileURL.path)
        var command = "umask 077 && /bin/mkdir -p " + directory + " && /usr/sbin/chown root:wheel " + directory + " && /bin/chmod 755 " + directory
            + " && /usr/bin/touch " + file + " && /usr/sbin/chown root:wheel " + file + " && /bin/chmod 644 " + file
        if let content {
            let snapshot = Self.quoted(snapshotURL.path), staged = Self.quoted(snapshotURL.path + ".new")
            command += " && " + Self.embedded(content) + " > " + staged + " && /bin/mv -f " + staged + " " + snapshot
                + " && /usr/sbin/chown root:wheel " + snapshot + " && /bin/chmod 600 " + snapshot
            if let entry = Self.readEntry(for: userName) {
                command += " && { /bin/chmod +a " + entry + " " + snapshot + " || /bin/chmod 644 " + snapshot + " ; }"
            } else {
                command += " && /bin/chmod 644 " + snapshot
            }
            command += " && /bin/rm -f " + Self.quoted(legacyFileURL.path) + " " + Self.quoted(legacySnapshotURL.path)
        }
        return command
    }

    /// Hesaba okuma izni veren erişim denetimi girdisi (`'user:ad allow read'`). `chmod +a` sayısal kimliği ve UUID'yi
    /// kabul etmez, yalnızca adı: ad yalnızca harf, rakam, nokta, alt çizgi ve tireden oluşmuyorsa girdi yazılmaz.
    static func readEntry(for name: String?) -> String? {
        guard let name, !name.isEmpty, !name.hasPrefix("-"),
              name.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) })
        else { return nil }
        return "'user:" + name + " allow read'"
    }

    /// İçeriği standart çıktıya yeniden üreten boru hattı: base64 (tırnak ve kabuk karakteri içermez). Komut satırının
    /// uzunluğu sınırlı olduğundan (yaklaşık 1 MB) içerik önce zlib ile küçültülür; küçültülemezse olduğu gibi taşınır.
    static func embedded(_ content: Data) -> String {
        if let packed = try? (content as NSData).compressed(using: .zlib) as Data {
            return "/bin/echo " + packed.base64EncodedString() + " | /usr/bin/base64 -D | /usr/bin/compression_tool -decode -a zlib"
        }
        return "/bin/echo " + content.base64EncodedString() + " | /usr/bin/base64 -D"
    }

    public var createCommand: String { createCommand() }

    /// Bu hesabın işaretini ve kopyasını, önceki sürümün ortak işaretini ve kopyasını siler (ortak işaret bu hesabı da
    /// kilitliyordu; kilidi kalıcı açmak onu da kaldırır). Başka bir hesabın dosyalarına dokunmaz.
    public var removeCommand: String {
        "/bin/rm -f " + [fileURL, snapshotURL, legacyFileURL, legacySnapshotURL].map { Self.quoted($0.path) }.joined(separator: " ")
    }

    static func quoted(_ path: String) -> String {
        precondition(!path.contains("'") && !path.contains("\"") && !path.contains("\\"))
        return "'" + path + "'"
    }
}
