// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// macOS ile gelen genel amaçlı ağ araçları, kabuklar ve betik yorumlayıcıları. Apple imzalıdırlar ama kendi adlarına
/// değil, onları çalıştıran program ya da betik adına bağlanırlar; bu yüzden toplu "her macOS süreci" izni bunlar için
/// tek başına bir şey söylemez. Araç, Apple imzasındaki tanımlayıcıyla tanınır: başka bir klasöre kopyalanan ya da adı
/// değiştirilen araç da (imzası aynı kalır) ve sistem klasörlerinin dışında duran yorumlayıcılar da kapsanır.
public enum NetworkTools {
    /// Aktarım araçları, uzak kabuklar, yerel kabuklar ve betik yorumlayıcıları (dosya adı).
    public static let names: Set<String> = [
        "curl", "nc", "ncat", "ftp", "sftp", "scp", "ssh", "telnet", "rsync", "nscurl", "openssl", "whois",
        "tftp", "ssh-keyscan", "xmllint", "xsltproc", "ab", "ipptool", "git", "swift",
        "dig", "host", "nslookup", "delv", "nsupdate",
        "ldapsearch", "ldapmodify", "ldapadd", "ldapdelete", "ldapcompare", "ldapexop", "ldapmodrdn", "ldappasswd", "ldapwhoami",
        "snmpset", "snmptrap", "snmpinform", "snmpusm", "snmpvacm",
        "snmpget", "snmpgetnext", "snmpwalk", "snmpbulkget", "snmpbulkwalk", "snmptable", "snmpstatus", "snmpdelta", "snmpdf",
        "snmpnetstat", "snmptest",
        "lldb",
        "sh", "bash", "zsh", "ksh", "csh", "tcsh", "dash",
        "python", "python3", "perl", "ruby", "php", "tclsh", "expect", "wish", "osascript",
    ]

    /// Araçların Apple imzasındaki tanımlayıcıları ve araç adı (macOS 26'da `codesign -dv` ile okunan değerler).
    /// `python3` geliştirici araçlarının paketinden çalışır (`/usr/bin/python3` yalnızca onu başlatan bir aracıdır);
    /// `tcsh` ile `csh` aynı tanımlayıcıyı taşır. Bu sürümde bulunmayan araçlar (ftp, telnet …) dosya adıyla tanınır.
    /// `/usr/bin/git` ve `/usr/bin/swift` aracıları ortak bir tanımlayıcı taşır (`com.apple.dt.xcode_select.tool-shim-public`,
    /// bağlanmayan derleyicilerle aynı) ve dosya adıyla tanınır; başlattıkları gerçek araçlar (geliştirici araçlarında
    /// ya da Xcode'da `git`, `git-remote-http`, `swift-frontend`, `swift-package` …) kendi tanımlayıcılarıyla.
    /// `/usr/bin/lldb` de aynı aracıdır; hata ayıklayıcı betik çalıştırır ve uzak hedeflere bağlanır (`lldb`, `lldb-dap`,
    /// `lldb-mcp`). `snmpinform`, `snmptrap` ile aynı tanımlayıcıyı taşır.
    static let identifiers: [String: String] = [
        "com.apple.curl": "curl", "com.apple.nc": "nc", "com.apple.sftp": "sftp", "com.apple.scp": "scp", "com.apple.ssh": "ssh",
        "com.apple.rsync": "rsync", "com.apple.nscurl": "nscurl", "com.apple.openssl": "openssl", "com.apple.whois": "whois",
        "com.apple.tftp": "tftp", "com.apple.ssh-keyscan": "ssh-keyscan", "com.apple.xmllint": "xmllint", "com.apple.xsltproc": "xsltproc",
        "com.apple.ab": "ab", "com.apple.ipptool": "ipptool",
        "com.apple.dig": "dig", "com.apple.host": "host", "com.apple.nslookup": "nslookup", "com.apple.delv": "delv", "com.apple.nsupdate": "nsupdate",
        "com.apple.ldapsearch": "ldapsearch", "com.apple.ldapmodify": "ldapmodify", "com.apple.ldapdelete": "ldapdelete",
        "com.apple.ldapcompare": "ldapcompare", "com.apple.ldapexop": "ldapexop", "com.apple.ldapmodrdn": "ldapmodrdn",
        "com.apple.ldappasswd": "ldappasswd", "com.apple.ldapwhoami": "ldapwhoami",
        "com.apple.snmpset": "snmpset", "com.apple.snmptrap": "snmptrap", "com.apple.snmpusm": "snmpusm", "com.apple.snmpvacm": "snmpvacm",
        "com.apple.snmpget": "snmpget", "com.apple.snmpgetnext": "snmpgetnext", "com.apple.snmpwalk": "snmpwalk",
        "com.apple.snmpbulkget": "snmpbulkget", "com.apple.snmpbulkwalk": "snmpbulkwalk", "com.apple.snmptable": "snmptable",
        "com.apple.snmpstatus": "snmpstatus", "com.apple.snmpdelta": "snmpdelta", "com.apple.snmpdf": "snmpdf",
        "com.apple.snmpnetstat": "snmpnetstat", "com.apple.snmptest": "snmptest",
        "com.apple.lldb": "lldb", "com.apple.lldb-dap": "lldb", "com.apple.lldb-mcp": "lldb",
        "com.apple.git": "git", "com.apple.git-remote-http": "git", "com.apple.git-http-fetch": "git", "com.apple.git-imap-send": "git",
        "com.apple.git-daemon": "git",
        "com.apple.swift-frontend": "swift", "com.apple.swift-package": "swift",
        "com.apple.sh": "sh", "com.apple.bash": "bash", "com.apple.zsh": "zsh", "com.apple.ksh": "ksh", "com.apple.csh": "csh",
        "com.apple.dash": "dash",
        "com.apple.python3": "python3", "com.apple.perl": "perl", "com.apple.perl5": "perl", "com.apple.ruby": "ruby",
        "com.tcltk.tclsh": "tclsh", "com.apple.expect": "expect", "com.tcltk.wish": "wish", "com.apple.osascript": "osascript",
    ]

    static let systemFolders = ["/usr/bin/", "/bin/", "/usr/sbin/", "/sbin/", "/usr/libexec/"]

    /// Süreç, macOS'un kendi genel amaçlı ağ aracı mı?
    public static func contains(_ process: ProcessIdentity) -> Bool { name(of: process) != nil }

    /// Aracın adı ("curl", "python3" …); süreç bir ağ aracı değilse nil. Önce Apple imzasındaki tanımlayıcıya bakılır
    /// (dosyanın nerede durduğu ve adının ne olduğu önemsizdir); tabloda olmayan tanımlayıcılar için sistem
    /// klasörlerindeki Apple imzalı dosyanın adına.
    public static func name(of process: ProcessIdentity) -> String? {
        guard process.isAppleSystem else { return nil }
        if let identifier = process.signingIdentifier, let name = identifiers[identifier] { return name }
        guard systemFolders.contains(where: process.path.hasPrefix) else { return nil }
        let name = toolName(ofPath: process.path)
        return names.contains(name) ? name : nil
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
