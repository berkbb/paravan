// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// macOS ile gelen genel amaçlı ağ araçları, kabuklar ve betik yorumlayıcıları. Apple imzalıdırlar ama kendi adlarına
/// değil, onları çalıştıran program ya da betik adına bağlanırlar; bu yüzden toplu "her macOS süreci" izni bunlar için
/// tek başına bir şey söylemez. Eşleşme, sistem klasörlerindeki Apple imzalı dosyanın adına göredir.
public enum NetworkTools {
    /// Aktarım araçları, uzak kabuklar, yerel kabuklar ve betik yorumlayıcıları (dosya adı).
    public static let names: Set<String> = [
        "curl", "nc", "ncat", "ftp", "sftp", "scp", "ssh", "telnet", "rsync", "nscurl", "openssl", "whois",
        "sh", "bash", "zsh", "ksh", "csh", "tcsh", "dash",
        "python", "python3", "perl", "ruby", "php", "tclsh", "osascript",
    ]

    static let systemFolders = ["/usr/bin/", "/bin/", "/usr/sbin/", "/sbin/", "/usr/libexec/"]

    /// Süreç, macOS'un kendi genel amaçlı ağ aracı mı?
    public static func contains(_ process: ProcessIdentity) -> Bool {
        guard process.isAppleSystem, systemFolders.contains(where: process.path.hasPrefix) else { return false }
        return names.contains(toolName(ofPath: process.path))
    }

    /// Dosya adı; sürüm eki atılır ("python3.9" → "python3", "perl5.34" → "perl").
    static func toolName(ofPath path: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        if names.contains(name) { return name }
        for base in ["python3", "python", "perl", "ruby", "tclsh"] where name.hasPrefix(base) {
            if name.dropFirst(base.count).allSatisfy({ $0.isNumber || $0 == "." }) { return base }
        }
        return name
    }
}
