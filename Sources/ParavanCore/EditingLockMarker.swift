// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Düzenleme kilidinin yönetici korumalı işareti: root sahipli, yalnızca yöneticinin silebileceği bir dosya. Kullanıcı
/// tercihlerindeki bayrak (`defaults write` ile değiştirilebilir) tek başına yetmez; işaret varsa kilit açık sayılmaz.
public struct EditingLockMarker: Sendable {
    public static let defaultURL = URL(fileURLWithPath: "/Library/Application Support/Paravan/editing-lock")

    public let fileURL: URL
    /// Kilitlenirken alınan korunan kısmın root'a ait kopyası (`LockSnapshot`).
    public var snapshotURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent("locked-rules.json") }

    public init(fileURL: URL = Self.defaultURL) {
        self.fileURL = fileURL
    }

    /// Kopya; yalnızca root'a aitse (kullanıcının koyduğu dosya sayılmaz).
    public func loadSnapshot() -> LockSnapshot? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: snapshotURL.path),
              (attributes[.ownerAccountID] as? NSNumber)?.intValue == 0,
              let data = try? Data(contentsOf: snapshotURL) else { return nil }
        return try? RuleDocument.decoder().decode(LockSnapshot.self, from: data)
    }

    public static func encodeSnapshot(_ snapshot: LockSnapshot) throws -> Data {
        try RuleDocument.encoder().encode(snapshot)
    }

    /// İşaret var ve root'a ait mi (kullanıcının oluşturduğu sahte dosya sayılmaz)?
    public var isPresent: Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path) else { return false }
        return (attributes[.ownerAccountID] as? NSNumber)?.intValue == 0
    }

    /// İşareti oluşturan komut (yönetici yetkisiyle çalışır). Yol tek tırnakla korunur; çift tırnak ve ters bölü içermez.
    /// `snapshot` verilirse korunan kısmın kopyası da root'a ait olarak yerine konur. İçerik komutun içinde taşınır
    /// (pf kuralları gibi): root, kullanıcının değiştirebileceği bir dosyayı açıp kopyalamaz. Kopya önce root'a ait
    /// klasörde `.new` adıyla yazılır; çözme başarısız olursa eski kopya yerinde kalır.
    public func createCommand(snapshot content: Data? = nil) -> String {
        let folder = Self.quoted(fileURL.deletingLastPathComponent().path), file = Self.quoted(fileURL.path)
        var command = "/bin/mkdir -p " + folder + " && /usr/sbin/chown root:wheel " + folder + " && /bin/chmod 755 " + folder
            + " && /usr/bin/touch " + file + " && /usr/sbin/chown root:wheel " + file + " && /bin/chmod 644 " + file
        if let content {
            let snapshot = Self.quoted(snapshotURL.path), staged = Self.quoted(snapshotURL.path + ".new")
            command += " && " + Self.embedded(content) + " > " + staged + " && /bin/mv -f " + staged + " " + snapshot
                + " && /usr/sbin/chown root:wheel " + snapshot + " && /bin/chmod 644 " + snapshot
        }
        return command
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

    public var removeCommand: String { "/bin/rm -f " + Self.quoted(fileURL.path) + " " + Self.quoted(snapshotURL.path) }

    static func quoted(_ path: String) -> String {
        precondition(!path.contains("'") && !path.contains("\"") && !path.contains("\\"))
        return "'" + path + "'"
    }
}
