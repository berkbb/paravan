// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Düzenleme kilidinin yönetici korumalı işareti: root sahipli, yalnızca yöneticinin silebileceği bir dosya. Kullanıcı
/// tercihlerindeki bayrak (`defaults write` ile değiştirilebilir) tek başına yetmez; işaret varsa kilit açık sayılmaz.
public struct EditingLockMarker: Sendable {
    public static let defaultURL = URL(fileURLWithPath: "/Library/Application Support/Paravan/editing-lock")

    public let fileURL: URL

    public init(fileURL: URL = Self.defaultURL) {
        self.fileURL = fileURL
    }

    /// İşaret var ve root'a ait mi (kullanıcının oluşturduğu sahte dosya sayılmaz)?
    public var isPresent: Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path) else { return false }
        return (attributes[.ownerAccountID] as? NSNumber)?.intValue == 0
    }

    /// İşareti oluşturan komut (yönetici yetkisiyle çalışır). Yol tek tırnakla korunur; çift tırnak ve ters bölü içermez.
    public var createCommand: String {
        let folder = Self.quoted(fileURL.deletingLastPathComponent().path), file = Self.quoted(fileURL.path)
        return "/bin/mkdir -p " + folder + " && /usr/sbin/chown root:wheel " + folder + " && /bin/chmod 755 " + folder
            + " && /usr/bin/touch " + file + " && /usr/sbin/chown root:wheel " + file + " && /bin/chmod 644 " + file
    }

    public var removeCommand: String { "/bin/rm -f " + Self.quoted(fileURL.path) }

    static func quoted(_ path: String) -> String {
        precondition(!path.contains("'") && !path.contains("\"") && !path.contains("\\"))
        return "'" + path + "'"
    }
}
