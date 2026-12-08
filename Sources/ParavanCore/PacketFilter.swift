// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// macOS'un paket süzgeci (pf) ile hedef bazında engelleme. Ağ uzantısı olmadan da gerçekten engeller, ama süreç ayırt
/// etmez: yalnızca "Herhangi bir süreç" için yazılmış reddetme kurallarının adres, bağlantı noktası ve protokolü pf'ye
/// aktarılır. Alan adları uygulama anında IP adreslerine çözülür (adresler değişirse yeniden uygulanmalıdır).
///
/// Kurallar `/etc/pf.conf`taki `anchor "com.apple/*"` noktasının altına yüklenir; sistem dosyası değişmez. pf durumu Mac
/// yeniden başlayınca silinir.
public enum PacketFilter {
    public static let anchor = "com.apple/250.Paravan"
    public static let pfctl = "/sbin/pfctl"
    /// Tek ad için en çok bu kadar adres alınır (CDN'ler yüzlerce adres döndürebilir).
    public static let addressesPerName = 64

    /// Uygulanacak pf kuralları ve neyin neden dışarıda kaldığı.
    public struct Plan: Equatable, Sendable {
        public var ruleText: String
        public var appliedRuleIDs: [UUID]
        /// Belirli bir sürece yazılmış reddetme kuralları (pf süreç ayırt edemez).
        public var skippedProcessRules: Int
        /// Çözülemeyen alan adları.
        public var unresolvedNames: [String]
        public var addressCount: Int
        /// Adresi geri döngü, yerel ağ ya da ayrılmış bir aralık olan, ya da aralığı çok geniş olan (IPv4'te /8'den,
        /// IPv6'da /16'dan kısa ön ek) reddetme kuralları: pf'ye aktarılmaz (arayüzsüz satır Mac'in kendisini ve yerel
        /// ağı da keserdi).
        public var skippedReservedRules: Int = 0

        public var isEmpty: Bool { appliedRuleIDs.isEmpty }
        /// Uygulanmış kurallarla karşılaştırmak için kararlı özet.
        public var fingerprint: String { String(stableHash(ruleText), radix: 16) }
    }

    /// pf'ye aktarılabilecek kural mı: açık, etkin profilde, reddet, her sürece, kullanıcının (fabrika ya da engel listesi
    /// değil) ve karşı ucu adres, aralık, alan adı ya da ana makine. "Her adres" ve yerel ağ hiçbir zaman aktarılmaz
    /// (tüm ağı kesmesin).
    public static func isEligible(_ rule: Rule, activeProfile: UUID?, now: Date = Date()) -> Bool {
        guard rule.action == .deny, rule.isActive(at: now, profileID: activeProfile), rule.process.isAnyProcess,
              rule.origin != .factory, rule.origin != .blocklist else { return false }
        return rule.remotes.allSatisfy { remote in
            switch remote {
            case .address, .addressRange, .domain, .host: true
            // Başlangıç–bitiş aralıkları ve desenler pf'ye aktarılmaz (pf satırına yalnızca tek adres ve CIDR yazılır).
            case .any, .localNetwork, .broadcastMulticast, .broadcast, .multicast, .bonjour, .addressSpan, .pattern: false
            }
        }
    }

    /// Kurallardan pf metni. `resolve` bir adın adreslerini döndürür (testlerde sahte).
    public static func plan(for rules: [Rule], activeProfile: UUID?, now: Date = Date(), resolve: (String) -> [String]) -> Plan {
        var lines = ["# Paravan — destination blocking (generated; do not edit)"]
        var applied: [UUID] = []
        var unresolved: [String] = []
        var addressTotal = 0
        var skippedProcess = 0
        var skippedReserved = 0
        for rule in rules {
            if rule.action == .deny, rule.isActive(at: now, profileID: activeProfile), !rule.process.isAnyProcess,
               rule.origin != .factory, rule.origin != .blocklist {
                skippedProcess += 1
                continue
            }
            guard isEligible(rule, activeProfile: activeProfile, now: now) else { continue }
            // DNS yanıtlarındaki gibi kuralın kendi adresleri için de: Mac'in kendisini, yerel ağı ya da bütün ağı kesecek
            // kural aktarılmaz, sayılır.
            if rule.remotes.contains(where: isReservedAddress) {
                skippedReserved += 1
                continue
            }
            var addresses: [String] = []
            for remote in rule.remotes {
                let found = self.addresses(for: remote, resolve: resolve)
                if found.isEmpty, let name = remote.valueText { unresolved.append(name) }
                addresses += found.filter { !addresses.contains($0) }
            }
            if addresses.isEmpty { continue }
            let ruleLines = self.lines(for: rule, addresses: addresses)
            guard !ruleLines.isEmpty else { continue }
            lines.append("# rule " + rule.id.uuidString)
            lines.append(contentsOf: ruleLines)
            applied.append(rule.id)
            addressTotal += addresses.count
        }
        return Plan(
            ruleText: lines.joined(separator: "\n") + "\n", appliedRuleIDs: applied, skippedProcessRules: skippedProcess,
            unresolvedNames: unresolved, addressCount: addressTotal, skippedReservedRules: skippedReserved
        )
    }

    /// Adres ya da aralık ayrılmış bir adres (geri döngü, yerel ağ, bağlantı-yerel, çoğa gönderim …) mı, onunla kesişiyor
    /// mu, ya da aralık engel listeleriyle aynı en kısa ön ekten (IPv4'te /8, IPv6'da /16) geniş mi? Ayrıştırılamayan
    /// metin burada sayılmaz (`addresses` onu zaten pf'ye yazmaz).
    static func isReservedAddress(_ remote: RemoteSpec) -> Bool {
        let range: IPAddress.Range
        switch remote {
        case .address(let text):
            guard let value = IPAddress.parse(text) else { return false }
            range = IPAddress.Range(network: value, prefix: value.bytes.count * 8)
        case .addressRange(let text):
            guard let parsed = IPAddress.parseCIDR(text) else { return false }
            range = parsed
        default:
            return false
        }
        return range.prefix < (range.network.isIPv4 ? 8 : 16) || ReservedAddresses.overlaps(range)
    }

    /// Karşı ucun pf'ye yazılacak adresleri; yalnızca ayrıştırılabilen IP ve CIDR metinleri. Metin kuraldan kopyalanmaz,
    /// ayrıştırılan değerden yeniden yazılır (pf metnine başka hiçbir şey girmez).
    static func addresses(for remote: RemoteSpec, resolve: (String) -> [String]) -> [String] {
        switch remote {
        case .address(let text):
            return IPAddress.parse(text).map { [IPAddress.canonicalText($0)] } ?? []
        case .addressRange(let text):
            return IPAddress.parseCIDR(text).map { [IPAddress.canonicalText($0.network) + "/" + String($0.prefix)] } ?? []
        case .domain(let name), .host(let name):
            guard DomainName.isValid(name) else { return [] }
            var seen: Set<String> = []
            var result: [String] = []
            for raw in resolve(name) {
                guard let value = IPAddress.parse(raw.split(separator: "%").first.map(String.init) ?? raw) else { continue }
                // DNS yanıtına güvenilmez: ad geri döngüye, yerel ağa, yayın ya da çoğa gönderim adresine çözülüyorsa
                // (reklam engelleyen çözücüler 127.0.0.1 ya da 0.0.0.0 döndürür) o adres pf'ye yazılmaz; yoksa adı
                // yöneten kişi bu Mac'in geri döngüsünü ya da yerel ağını kesebilirdi. Hepsi böyleyse ad çözülememiş sayılır.
                guard !ReservedAddresses.contains(value) else { continue }
                let text = IPAddress.canonicalText(value)
                guard seen.insert(text).inserted else { continue }
                result.append(text)
                if result.count == addressesPerName { break }
            }
            return result.sorted()
        case .any, .localNetwork, .broadcastMulticast, .broadcast, .multicast, .bonjour, .addressSpan, .pattern:
            return []
        }
    }

    /// Tek kuralın pf satırları ("her yön" için giden ve gelen ayrı satır).
    static func lines(for rule: Rule, addresses: [String]) -> [String] {
        let list = addresses.count == 1 ? addresses[0] : "{ " + addresses.joined(separator: ", ") + " }"
        let protocolPart: String?
        let usesPorts: Bool
        switch rule.ipProtocol {
        case .tcp: protocolPart = "proto tcp"; usesPorts = true
        case .udp: protocolPart = "proto udp"; usesPorts = true
        case .icmp: protocolPart = "proto icmp"; usesPorts = false
        case .icmpv6: protocolPart = "proto icmp6"; usesPorts = false
        case .any:
            usesPorts = rule.ports != .any || rule.localPorts != .any
            protocolPart = usesPorts ? "proto { tcp udp }" : nil
        }
        let remotePort = usesPorts ? portText(rule.ports) : nil
        let localPort = usesPorts ? portText(rule.localPorts) : nil
        func join(_ parts: [String?]) -> String { parts.compactMap { $0 }.joined(separator: " ") }
        let outgoing = join(["block drop out quick", protocolPart, "from any", localPort, "to", list, remotePort])
        let incoming = join(["block drop in quick", protocolPart, "from", list, remotePort, "to any", localPort])
        switch rule.direction {
        case .outgoing: return [outgoing]
        case .incoming: return [incoming]
        case .any: return [outgoing, incoming]
        }
    }

    static func portText(_ spec: PortSpec) -> String? {
        switch spec {
        case .any: nil
        case .single(let port): "port " + String(port)
        case .range(let range): "port " + String(range.lowerBound) + ":" + String(range.upperBound)
        case .list(let ranges):
            "port { " + ranges.map { $0.lowerBound == $0.upperBound ? String($0.lowerBound) : String($0.lowerBound) + ":" + String($0.upperBound) }.joined(separator: " ") + " }"
        }
    }

    /// pf'ye aktarılacak kuralların kararlı anahtarı: uygulanmış durumla karşılaştırıp "kurallar değişti" demek için
    /// (alan adı çözümlemesi gerektirmez).
    public static func rulesKey(for rules: [Rule], activeProfile: UUID?, now: Date = Date()) -> String {
        let parts = rules.filter { isEligible($0, activeProfile: activeProfile, now: now) }
            .map { $0.id.uuidString + "|" + String(describing: $0.signature) }
            .sorted()
        return String(stableHash(parts.joined(separator: "\n")), radix: 16)
    }

    // MARK: - Yönetici komutları

    /// Kuralları yükleyen kabuk komutu. Metin base64 ile taşınır (tırnak ve kabuk karakteri içermez); pf yalnızca
    /// `enable` true ise açılır ve dönen başvuru belirteci (token) yazdırılır.
    public static func applyCommand(ruleText: String, enable: Bool) -> String {
        let encoded = Data(ruleText.utf8).base64EncodedString()
        var command = "/bin/echo " + encoded + " | /usr/bin/base64 -D | " + pfctl + " -a '" + anchor + "' -f - 2>&1"
        if enable { command += " && " + pfctl + " -E 2>&1" }
        return command
    }

    /// Paravan bağlantı noktasını boşaltır ve (varsa) pf başvurusunu bırakır.
    public static func removeCommand(token: Int?) -> String {
        var command = pfctl + " -a '" + anchor + "' -F all 2>&1"
        if let token, token > 0 { command += "; " + pfctl + " -X " + String(token) + " 2>&1" }
        return command
    }

    /// Komutu yönetici parolasıyla çalıştıran AppleScript (`osascript -e`). Komut çift tırnak ve ters bölü içermez.
    public static func administratorScript(_ command: String) -> String {
        precondition(!command.contains("\"") && !command.contains("\\"))
        return "do shell script \"" + command + "\" with administrator privileges"
    }

    /// `pfctl -E` çıktısındaki "Token : 1234".
    public static func parseToken(_ output: String) -> Int? {
        for line in output.split(whereSeparator: \.isNewline) where line.lowercased().contains("token") {
            if let value = line.split(separator: ":").last.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) { return value }
        }
        return nil
    }

    /// Mac'in son açılış anı (pf durumu bu andan önce uygulandıysa artık yoktur).
    public static func bootTime() -> Date? { SystemClock.bootTime() }

    /// Adın IPv4 ve IPv6 adresleri (`getaddrinfo`; ağ yoksa boş).
    public static func systemResolve(_ name: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &result) == 0, let first = result else { return [] }
        defer { freeaddrinfo(first) }
        var addresses: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                addresses.append(String(cString: buffer))
            }
            cursor = entry.pointee.ai_next
        }
        return addresses
    }
}

/// Süreçten bağımsız, kararlı FNV-1a özeti (Swift'in `hashValue`ı her açılışta değişir).
func stableHash(_ text: String) -> UInt64 {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x0000_0100_0000_01b3
    }
    return hash
}
