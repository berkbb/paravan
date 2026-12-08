// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Üçüncü inceleme turu: sunucu adı doğrulaması (D-2), genel amaçlı ağ araçları (D-7), pf dışa aktarımı (D-8) ve
/// gecikme ölçümünün son anı (D-10).
@Suite struct RoundThreeNetworkCoreTests {
    // MARK: - D-2 Sunucu adı yalnızca kararı gevşetiyorsa doğrulanır

    @Test func nameLoosensOnlyWhenTheNamedVerdictIsMorePermissive() {
        let a = UUID(), b = UUID()
        let verdicts: [Verdict] = [.allow(ruleID: a), .ask, .deny(ruleID: b)]
        // Sıkılık: izin < sor < reddet; kural kimliği önemsizdir.
        let expected: [[Bool]] = [
            // anonymous: allow, ask,  deny
            [false, true, true],   // named allow
            [false, false, true],  // named ask
            [false, false, false], // named deny
        ]
        for (i, named) in verdicts.enumerated() {
            for (j, anonymous) in verdicts.enumerated() {
                #expect(ServerNameVerifier.nameLoosens(named: named, anonymous: anonymous) == expected[i][j], "named \(named) anonymous \(anonymous)")
            }
        }
        #expect(!ServerNameVerifier.nameLoosens(named: .allow(ruleID: a), anonymous: .allow(ruleID: b)))
        #expect(!ServerNameVerifier.nameLoosens(named: .deny(ruleID: a), anonymous: .deny(ruleID: nil)))
        #expect(!ServerNameVerifier.nameLoosens(named: .allow(ruleID: nil), anonymous: .allow(ruleID: a)))
    }

    /// İnceleyicinin örneği: ada yazılmış reddetme kuralı. Çözücünün yanıtı farklı olsa da (CDN, tarayıcı içi DoH,
    /// VPN) ad doğrulanmaz ve adla verilen RET kararı geçerli kalır.
    @Test func aDenyByNameNeedsNoVerificationAndStands() {
        let engine = RuleEngine()
        let deny = Rule(process: .anyProcess, action: .deny, remote: .domain("doubleclick.net"))
        let rules = [deny]
        let browser = identity("Browser", signing: "com.example.browser", team: "TEAM123456")
        let named = flow(browser, host: "ads.doubleclick.net", address: "203.0.113.10")
        #expect(engine.evaluate(named, rules: rules, activeProfile: nil) == .deny(ruleID: deny.id))
        #expect(!ServerNameVerifier.decisionDependsOnName(named, rules: rules, engine: engine, activeProfile: nil))
        #expect(!ServerNameVerifier.decisionDependsOnName(named, index: RuleIndex(rules), engine: engine, activeProfile: nil))

        // "Her şeye izin" ile birlikte de: adla ret, adsız izinden sıkıdır.
        let allowAll = Rule(process: .anyProcess, action: .allow)
        #expect(!ServerNameVerifier.decisionDependsOnName(named, rules: [allowAll, deny], engine: engine, activeProfile: nil))
        #expect(!ServerNameVerifier.decisionDependsOnName(named, index: RuleIndex([allowAll, deny]), engine: engine, activeProfile: nil))
    }

    @Test func anAllowByNameStillNeedsVerification() {
        let engine = RuleEngine()
        let browser = identity("Browser", signing: "com.example.browser", team: "TEAM123456")
        let named = flow(browser, host: "www.apple.com", address: "203.0.113.66")
        // Adla izin, adsız sor.
        let allowDomain = Rule(process: .anyProcess, action: .allow, remote: .domain("apple.com"))
        #expect(ServerNameVerifier.decisionDependsOnName(named, rules: [allowDomain], engine: engine, activeProfile: nil))
        // Adla izin, adsız ret ("her yere" yazılmış ret kuralı).
        let denyAll = Rule(process: .anyProcess, action: .deny)
        #expect(engine.evaluate(named, rules: [allowDomain, denyAll], activeProfile: nil) == .allow(ruleID: allowDomain.id))
        #expect(ServerNameVerifier.decisionDependsOnName(named, rules: [allowDomain, denyAll], engine: engine, activeProfile: nil))
        #expect(ServerNameVerifier.decisionDependsOnName(named, index: RuleIndex([allowDomain, denyAll]), engine: engine, activeProfile: nil))
        // Adla sor, adsız ret: "sor" sessiz izin kipinde izne döner, bu yüzden ad doğrulanmalıdır.
        let askDomain = Rule(process: .anyProcess, action: .ask, remote: .domain("apple.com"), isPriority: true)
        #expect(engine.evaluate(named, rules: [askDomain, denyAll], activeProfile: nil) == .ask)
        #expect(ServerNameVerifier.decisionDependsOnName(named, rules: [askDomain, denyAll], engine: engine, activeProfile: nil))
    }

    // MARK: - D-7 Genel amaçlı ağ araçları

    /// Tanımlayıcılar bu Mac'teki ikili dosyalardan `codesign -dv` ile okundu (macOS 26, Xcode ve geliştirici araçları).
    @Test func networkToolListIsPinned() {
        #expect(NetworkTools.identifiers == [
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
        ])
        #expect(NetworkTools.names == [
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
        ])
        // Tablodaki her araç adı dosya adıyla da tanınır.
        #expect(Set(NetworkTools.identifiers.values).isSubset(of: NetworkTools.names))
    }

    @Test func reviewedToolsAndWhatTheShimsStartAreNetworkTools() {
        for (name, identifier) in [
            ("xmllint", "com.apple.xmllint"), ("xsltproc", "com.apple.xsltproc"), ("ldapsearch", "com.apple.ldapsearch"), ("dig", "com.apple.dig"),
            ("host", "com.apple.host"), ("nslookup", "com.apple.nslookup"), ("tftp", "com.apple.tftp"), ("ssh-keyscan", "com.apple.ssh-keyscan"),
            ("expect", "com.apple.expect"), ("snmpget", "com.apple.snmpget"), ("snmpwalk", "com.apple.snmpwalk"),
            ("snmpbulkwalk", "com.apple.snmpbulkwalk"), ("snmpusm", "com.apple.snmpusm"),
        ] {
            #expect(NetworkTools.contains(identity(name, path: "/usr/bin/" + name, signing: identifier, apple: true)), "\(name)")
            // Başka klasöre kopyalanıp adı değiştirilse de imzasından tanınır.
            #expect(NetworkTools.contains(identity("x", path: "/private/tmp/x", signing: identifier, apple: true)), "\(name) copy")
        }
        // /usr/bin/git ve /usr/bin/swift: ortak aracı tanımlayıcısı, dosya adıyla tanınır; aynı aracıyı kullanan derleyici değil.
        let shim = "com.apple.dt.xcode_select.tool-shim-public"
        #expect(NetworkTools.name(of: identity("git", path: "/usr/bin/git", signing: shim, apple: true)) == "git")
        #expect(NetworkTools.name(of: identity("swift", path: "/usr/bin/swift", signing: shim, apple: true)) == "swift")
        #expect(NetworkTools.name(of: identity("lldb", path: "/usr/bin/lldb", signing: shim, apple: true)) == "lldb")
        #expect(!NetworkTools.contains(identity("clang", path: "/usr/bin/clang", signing: shim, apple: true)))
        // Başlattıkları gerçek araçlar geliştirici araçlarında ve Xcode'da (Apple'ın takım kimliğiyle imzalı).
        let tools = "/Library/Developer/CommandLineTools/usr"
        let xcode = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr"
        for (path, identifier, expected) in [
            (tools + "/bin/git", "com.apple.git", "git"),
            (tools + "/libexec/git-core/git-remote-http", "com.apple.git-remote-http", "git"),
            (tools + "/libexec/git-core/git-http-fetch", "com.apple.git-http-fetch", "git"),
            (tools + "/bin/swift-frontend", "com.apple.swift-frontend", "swift"),
            (xcode + "/bin/swift-package", "com.apple.swift-package", "swift"),
            (tools + "/bin/lldb", "com.apple.lldb", "lldb"),
            ("/Applications/Xcode.app/Contents/Developer/usr/bin/lldb-dap", "com.apple.lldb-dap", "lldb"),
            ("/Applications/Xcode.app/Contents/Developer/usr/bin/lldb-mcp", "com.apple.lldb-mcp", "lldb"),
            ("/System/Library/Frameworks/Tk.framework/Versions/8.5/Resources/Wish.app/Contents/MacOS/Wish", "com.tcltk.wish", "wish"),
        ] {
            let process = identity(URL(fileURLWithPath: path).lastPathComponent, path: path, signing: identifier, team: "59GAB85EFG", apple: true)
            #expect(NetworkTools.name(of: process) == expected, "\(path)")
        }
        // Derleyici sürücüsü ve dil sunucusu bağlanmaz: araç değildir.
        #expect(!NetworkTools.contains(identity("swift-driver", path: tools + "/bin/swift-driver", signing: "com.apple.swift-driver", apple: true)))
        // Apple imzası olmayan aynı tanımlayıcı araç sayılmaz.
        #expect(!NetworkTools.contains(identity("git", path: "/opt/homebrew/bin/git", signing: "com.apple.git", apple: false)))
    }

    // MARK: - D-8 pf dışa aktarımı kuralın kendi adreslerinde de ağı kesmez

    @Test func reservedOrTooWideAddressRulesAreLeftOutAndCounted() {
        let cutting: [RemoteSpec] = [
            .addressRange("0.0.0.0/0"), .addressRange("::/0"), .addressRange("127.0.0.0/8"), .address("127.0.0.1"), .address("::1"),
            .addressRange("10.0.0.0/8"), .addressRange("192.168.1.0/24"), .addressRange("172.16.0.0/12"), .address("192.168.1.1"),
            .address("fe80::1%en0"), .addressRange("fd00::/8"), .address("224.0.0.251"), .address("255.255.255.255"),
            .address("0.0.0.0"), .addressRange("100.64.0.0/10"), .address("64:ff9b::7f00:1"),
            // Ayrılmış değil ama çok geniş (IPv4'te /8'den, IPv6'da /16'dan kısa).
            .addressRange("8.0.0.0/7"), .addressRange("2000::/3"),
            // Ayrılmış bir aralığı kapsayan geniş aralık.
            .addressRange("96.0.0.0/3"),
        ]
        let reserved = cutting.map { Rule(process: .anyProcess, action: .deny, remote: $0) }
        let kept = [
            Rule(process: .anyProcess, action: .deny, remote: .address("198.51.100.7")),
            Rule(process: .anyProcess, action: .deny, remote: .addressRange("203.0.113.0/24")),
            Rule(process: .anyProcess, action: .deny, remote: .addressRange("8.0.0.0/8")),
            Rule(process: .anyProcess, action: .deny, remote: .addressRange("2001:db8::/32")),
        ]
        // Ayrılmış adresle birlikte alan adı da taşıyan kural bütünüyle dışarıda kalır.
        var mixed = Rule(process: .anyProcess, action: .deny)
        mixed.setRemotes([.domain("ads.example"), .address("127.0.0.1")])
        let plan = PacketFilter.plan(for: reserved + kept + [mixed], activeProfile: nil) { _ in ["198.51.100.20"] }
        #expect(plan.appliedRuleIDs == kept.map(\.id))
        #expect(plan.skippedReservedRules == reserved.count + 1)
        #expect(plan.skippedProcessRules == 0)
        for line in plan.ruleText.split(separator: "\n") where !line.hasPrefix("#") {
            for fragment in ["/0", "127.", "::1", "10.0.0.0", "192.168", "172.16", "fe80", "fd00", "224.", "255.255", "0.0.0.0", "100.64", "64:ff9b", "198.51.100.20"] {
                #expect(!line.contains(fragment), "\(line) contains \(fragment)")
            }
            for suffix in ["/7", "/3"] {
                #expect(!line.hasSuffix(suffix), "\(line) ends with \(suffix)")
            }
        }
        // Adresler yine ayrıştırılan değerden yeniden yazılır.
        #expect(plan.ruleText.contains("block drop out quick from any to 198.51.100.7\n"))
        #expect(plan.ruleText.contains("block drop out quick from any to 8.0.0.0/8\n"))
        #expect(plan.ruleText.contains("block drop out quick from any to 2001:db8::/32\n"))
        // Ayrıştırılamayan metin ayrılmış sayılmaz; o kural zaten pf'ye yazılmaz.
        #expect(!PacketFilter.isReservedAddress(.address("127.0.0.1\npass out quick all")))
        #expect(!PacketFilter.isReservedAddress(.domain("localhost")))
        #expect(PacketFilter.plan(for: [], activeProfile: nil) { _ in [] }.skippedReservedRules == 0)
    }

    // MARK: - D-10 Gecikme ölçümünün tek son anı

    /// Durmadan eşleşmeyen paket gönderen bir ana makine ölçümü uzatamaz: bekleme son anda biter.
    @Test func nonMatchingPacketsDoNotExtendTheWait() {
        let deadline = DispatchTime.now() + 0.2
        let started = Date()
        var calls = 0
        var lastRemaining = TimeInterval.infinity
        let replied = Pinger.awaitReply(until: deadline, receive: { remaining in
            calls += 1
            #expect(remaining <= 0.2 && remaining <= lastRemaining + 0.001)
            lastRemaining = remaining
            Thread.sleep(forTimeInterval: 0.01)
            return [0, 0, 0, 0, 0, 0, 0, 99] // başka sıra numarasının yanıtı
        }, isReply: { Pinger.isEchoReply($0, sequence: 1, ipv6: false) })
        #expect(!replied)
        #expect(calls > 1)
        #expect(Date().timeIntervalSince(started) < 2)
    }

    @Test func aMatchingReplyEndsTheWaitAndATimeoutReturnsFalse() {
        var calls = 0
        let replied = Pinger.awaitReply(until: DispatchTime.now() + 5, receive: { _ in
            calls += 1
            return calls < 3 ? [0, 0, 0, 0, 0, 0, 0, 99] : [0, 0, 0, 0, 0, 0, 0, 1]
        }, isReply: { Pinger.isEchoReply($0, sequence: 1, ipv6: false) })
        #expect(replied && calls == 3)
        #expect(!Pinger.awaitReply(until: DispatchTime.now() + 5, receive: { _ in nil }, isReply: { _ in true }))
        // Son an geçmişse hiç beklenmez.
        var asked = false
        #expect(!Pinger.awaitReply(until: DispatchTime.now(), receive: { _ in asked = true; return [] }, isReply: { _ in true }))
        #expect(!asked)
    }
}
