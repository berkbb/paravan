// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Bir uygulamanın geliştiricisinin yazdığı bağlantı açıklamaları (Internet Access Policy): uygulama ne yapar, her
/// bağlantı ne içindir, reddedilirse ne olur. Paket içindeki `Contents/Resources/InternetAccessPolicy.plist` (ve
/// `<dil>.lproj/InternetAccessPolicy.strings`), gömülü XPC hizmetleri, çerçeveler ve eklentilerdeki iç içe dosyalar ya
/// da tek dosyalı programlarda gömülü `Info.plist` içindeki `InternetAccessPolicy` anahtarı okunur. Yalnızca okunur;
/// hiçbir şey ağdan alınmaz.
public struct InternetAccessPolicy: Equatable, Sendable {
    public struct Connection: Equatable, Sendable {
        public var hosts: [String]
        public var isIncoming: Bool
        public var ipProtocol: IPProtocol
        public var ports: PortSpec
        public var isEssential: Bool
        public var purpose: String
        public var denyConsequences: String?
    }

    public struct Service: Equatable, Sendable {
        public var identifier: String?
        public var name: String
        public var purpose: String
    }

    public var developerName: String?
    public var applicationDescription: String
    public var website: URL?
    public var connections: [Connection]
    public var services: [Service]

    public init(developerName: String?, applicationDescription: String, website: URL?, connections: [Connection], services: [Service]) {
        self.developerName = developerName
        self.applicationDescription = applicationDescription
        self.website = website
        self.connections = connections
        self.services = services
    }

    public static let fileName = "InternetAccessPolicy"
    /// Açıklama metinlerinin (uygulama açıklaması, amaç, reddedilirse ne olur) en çok uzunluğu (karakter). Adlar
    /// (geliştirici, hizmet) görünen ad sınırındadır (`CodeSignature.maxNameLength`).
    public static let textLimit = 600

    // MARK: - Gösterim

    /// Geliştirici metni gösterim için: satır içi biçim (kalın, eğik, kod) korunur, bağlantılar tıklanamaz düz metne iner.
    /// Metin, imzası geçerli herhangi bir paketten (ad-hoc dahil) gelir; güvenlik uyarısının içinde tıklanabilir bağlantı
    /// (ör. `smb://` ya da başka bir şema) olmamalıdır.
    public static func displayText(_ text: String) -> AttributedString {
        guard var attributed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return AttributedString(text)
        }
        let linked = attributed.runs.filter { $0.link != nil || $0.imageURL != nil }.map(\.range)
        for range in linked {
            attributed[range].link = nil
            attributed[range].imageURL = nil
        }
        return attributed
    }

    // MARK: - Okuma

    /// Sözlükten politika; metin değerleri `strings` tablosunda anahtar olarak aranır (yoksa metnin kendisi).
    /// `ApplicationDescription` yoksa nil. Metinler programın kendi beyanıdır ve güvenlik uyarısının içinde gösterilir:
    /// adlar gibi tek satıra indirilir (denetim, satır sonu, yazı yönü ve görünmez biçim karakterleri atılır) ve kesilir.
    public static func parse(_ dictionary: [String: Any], strings: [String: String] = [:], appName: String = "") -> InternetAccessPolicy? {
        func text(_ value: Any?, limit: Int = textLimit) -> String? {
            guard let raw = value as? String, !raw.isEmpty else { return nil }
            let resolved = strings[raw] ?? raw
            let cleaned = CodeSignature.sanitizedText(resolved.replacingOccurrences(of: "%APPNAME%", with: appName), limit: limit)
            return cleaned.isEmpty ? nil : cleaned
        }
        guard let description = text(dictionary["ApplicationDescription"]) else { return nil }
        let connections = (dictionary["Connections"] as? [[String: Any]] ?? []).compactMap { entry -> Connection? in
            guard let host = entry["Host"] as? String, let purpose = text(entry["Purpose"]) else { return nil }
            let hosts = host.split(separator: ",").map { CodeSignature.sanitizedText(String($0), limit: 253) }.filter { !$0.isEmpty }
            guard !hosts.isEmpty else { return nil }
            let proto: IPProtocol = switch (entry["NetworkProtocol"] as? String)?.uppercased() {
            case "TCP": .tcp
            case "UDP": .udp
            case "ICMP": .icmp
            default: .any
            }
            let portText = (entry["Port"] as? String) ?? (entry["Port"] as? NSNumber)?.stringValue
            return Connection(
                hosts: hosts, isIncoming: (entry["IsIncoming"] as? Bool) ?? false, ipProtocol: proto,
                ports: portText.flatMap { PortSpec.parse($0) } ?? .any,
                isEssential: (entry["Relevance"] as? String)?.lowercased() == "essential",
                purpose: purpose, denyConsequences: text(entry["DenyConsequences"])
            )
        }
        let services = (dictionary["Services"] as? [[String: Any]] ?? []).compactMap { entry -> Service? in
            guard let name = text(entry["Name"], limit: CodeSignature.maxNameLength), let purpose = text(entry["Purpose"]) else { return nil }
            return Service(identifier: entry["Identifier"] as? String, name: name, purpose: purpose)
        }
        return InternetAccessPolicy(
            developerName: text(dictionary["DeveloperName"], limit: CodeSignature.maxNameLength), applicationDescription: description,
            website: (dictionary["Website"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme?.lowercased() == "https" && $0.host != nil ? $0 : nil },
            connections: connections, services: services
        )
    }

    /// Paketteki politika (iç içe paketlerle birleştirilmiş). `languages` tercih sırasıyla dil kodları.
    public static func load(bundle url: URL, languages: [String], appName: String? = nil) -> InternetAccessPolicy? {
        let name = appName ?? url.deletingPathExtension().lastPathComponent
        let resources = url.appendingPathComponent("Contents/Resources", isDirectory: true)
        let plist = resources.appendingPathComponent(fileName + ".plist")
        guard let data = try? Data(contentsOf: plist),
              let dictionary = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              var policy = parse(dictionary, strings: strings(in: resources, languages: languages), appName: name) else { return nil }
        // İç içe politikalar: yalnızca uygulamanın kendisinde politika varsa aranır.
        for nestedResources in nestedResourceFolders(in: url) {
            guard let data = try? Data(contentsOf: nestedResources.appendingPathComponent(fileName + ".plist")),
                  let dictionary = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  let inner = parse(dictionary, strings: strings(in: nestedResources, languages: languages), appName: name) else { continue }
            policy.connections += inner.connections
            policy.services += inner.services
        }
        return policy
    }

    /// Tek dosyalı program: gömülü `Info.plist` içindeki `InternetAccessPolicy` (yerelleştirme `Localizations.<dil>`).
    public static func load(executable url: URL, languages: [String]) -> InternetAccessPolicy? {
        guard let info = CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any],
              let dictionary = info[fileName] as? [String: Any] else { return nil }
        let localizations = dictionary["Localizations"] as? [String: [String: String]] ?? [:]
        let strings = languages.compactMap { localizations[$0] }.first ?? localizations["en"] ?? [:]
        return parse(dictionary, strings: strings, appName: url.lastPathComponent)
    }

    static func strings(in resources: URL, languages: [String]) -> [String: String] {
        for language in languages + ["en", "Base"] {
            let url = resources.appendingPathComponent(language + ".lproj/" + fileName + ".strings")
            if let table = StringTable.load(contentsOf: url) { return table }
        }
        return [:]
    }

    /// Frameworks, SharedFrameworks, PlugIns ve XPCServices altındaki paketlerin politika içeren `Resources`
    /// klasörleri (iç içe, sınırlı derinlik). Çerçevelerde `Resources` paketin kökündedir.
    static func nestedResourceFolders(in bundle: URL, depth: Int = 0) -> [URL] {
        guard depth < 4 else { return [] }
        var found: [URL] = []
        let contents = FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Contents").path) ? bundle.appendingPathComponent("Contents") : bundle
        for folder in ["Frameworks", "SharedFrameworks", "PlugIns", "XPCServices"] {
            let directory = contents.appendingPathComponent(folder, isDirectory: true)
            let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for item in items where ["xpc", "framework", "appex", "bundle", "plugin", "app"].contains(item.pathExtension) {
                for resources in [item.appendingPathComponent("Contents/Resources"), item.appendingPathComponent("Resources")]
                where FileManager.default.fileExists(atPath: resources.appendingPathComponent(fileName + ".plist").path) {
                    found.append(resources)
                    break
                }
                found += nestedResourceFolders(in: item, depth: depth + 1)
            }
        }
        return found
    }

    // MARK: - Eşleşen açıklamalar

    /// Bir bağlantıya uyan açıklamalar: tam ana makine eşleşmesi tek başına kazanır; yoksa uyanların hepsi (önce
    /// "Essential"); o da yoksa yedek (`*`).
    public func descriptions(host: String?, address: String, port: UInt16?, ipProtocol: IPProtocol, incoming: Bool, extraLocal: [IPAddress.Range] = []) -> [Connection] {
        let candidates = connections.filter { connection in
            connection.isIncoming == incoming
                && (connection.ipProtocol == .any || ipProtocol == .any || connection.ipProtocol == ipProtocol)
                && connection.ports.matches(port)
        }
        let name = host?.lowercased()
        if let name, let exact = candidates.first(where: { $0.hosts.contains(name) }) { return [exact] }
        let matching = candidates.filter { connection in
            connection.hosts.contains { Self.matches(pattern: $0, host: name, address: address, extraLocal: extraLocal) }
        }
        if !matching.isEmpty { return matching.sorted { $0.isEssential && !$1.isEssential } }
        return candidates.filter { $0.hosts.contains("*") }
    }

    /// Tek bir `Host` girdisi (bkz. biçim): ana makine, `*.alan` / `=*.alan`, joker desen, adres, aralık, CIDR, `local-net`.
    static func matches(pattern: String, host: String?, address: String, extraLocal: [IPAddress.Range]) -> Bool {
        switch pattern {
        case "*", "=*", "bpf": return false
        case "local-net": return IPAddress.isLocal(address, extra: extraLocal)
        default: break
        }
        if let range = IPAddress.parseCIDR(pattern) {
            return IPAddress.parse(address).map(range.contains) ?? false
        }
        if let single = IPAddress.parse(pattern) { return IPAddress.parse(address) == single }
        let bounds = pattern.split(separator: "-", maxSplits: 1).map(String.init)
        if bounds.count == 2, let low = IPAddress.parse(bounds[0]), let high = IPAddress.parse(bounds[1]), let value = IPAddress.parse(address) {
            return low.bytes.count == value.bytes.count && high.bytes.count == value.bytes.count
                && !value.bytes.lexicographicallyPrecedes(low.bytes) && !high.bytes.lexicographicallyPrecedes(value.bytes)
        }
        guard let host else { return false }
        if pattern.hasPrefix("=*.") { return host == String(pattern.dropFirst(3)) }
        if pattern.hasPrefix("*.") { return DomainName.host(host, isUnder: String(pattern.dropFirst(2))) }
        return wildcard(pattern, matches: host)
    }

    /// `*` sıfır ya da daha çok, `?` tek karakter; büyük/küçük harf duyarlı (bağlantı tarafı küçük harflidir).
    static func wildcard(_ pattern: String, matches text: String) -> Bool {
        let p = Array(pattern), t = Array(text)
        var (pi, ti, star, mark) = (0, 0, -1, 0)
        while ti < t.count {
            if pi < p.count, p[pi] == "?" || p[pi] == t[ti] {
                pi += 1
                ti += 1
            } else if pi < p.count, p[pi] == "*" {
                star = pi
                mark = ti
                pi += 1
            } else if star >= 0 {
                pi = star + 1
                mark += 1
                ti = mark
            } else {
                return false
            }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}
