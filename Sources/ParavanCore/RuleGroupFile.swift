// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Başka güvenlik duvarlarının yaygın JSON kural grubu biçimi: `name`, `description`, `rules` (süreç yolu ya da
/// `identifier.TAKIM/KİMLİK`, `remote-*` anahtarları, `action`, `ports`, `protocol` …) ve kısa engel listesi anahtarları
/// (`denied-remote-domains`, `-hosts`, `-addresses`, `-notes`). İçe aktarma ve uzak kural grupları için okunur.
/// Paravan'ın kendi belgesi (`RuleDocument`) bu biçimden süreç alanının sözlük olmasıyla ayrılır.
public enum RuleGroupFile {
    public struct Parsed: Equatable, Sendable {
        public var name: String?
        public var description: String?
        public var rules: [Rule]
        /// Çevrilemeyen kurallar ("ask" kararı, BPF, adres aralığı biçimi gibi).
        public var skipped: Int
    }

    /// Veri bu biçimde değilse nil. `identify`, yürütülebilir dosya yolundan kimlik üretir (imza okunabiliyorsa).
    public static func parse(_ data: Data, identify: (String) -> ProcessIdentity = Self.pathIdentity) -> Parsed? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], isRuleGroup(object) else { return nil }
        var rules: [Rule] = []
        var skipped = 0
        for entry in object["rules"] as? [[String: Any]] ?? [] {
            let converted = convert(entry, identify: identify)
            rules += converted
            if converted.isEmpty { skipped += 1 }
        }
        let notes = object["denied-remote-notes"] as? String
        func denied(_ key: String, _ make: (String) -> RemoteSpec?) {
            for value in object[key] as? [String] ?? [] {
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                guard let remote = make(trimmed) else {
                    skipped += 1
                    continue
                }
                rules.append(Rule(process: .anyProcess, action: .deny, remote: remote, notes: notes?.replacingOccurrences(of: "%REMOTE%", with: trimmed) ?? ""))
            }
        }
        denied("denied-remote-domains") { DomainName.isValid($0) ? .domain($0.lowercased()) : nil }
        denied("denied-remote-hosts") { DomainName.isValid($0) ? .host($0.lowercased()) : nil }
        denied("denied-remote-addresses", address)
        return Parsed(name: object["name"] as? String, description: object["description"] as? String, rules: rules, skipped: skipped)
    }

    /// Biçim sezgisi: kısa engel listesi anahtarı ya da süreci sözlük olmayan kurallar.
    static func isRuleGroup(_ object: [String: Any]) -> Bool {
        if object.keys.contains(where: { $0.hasPrefix("denied-remote-") }) { return true }
        guard let rules = object["rules"] as? [[String: Any]], !rules.isEmpty else { return false }
        return rules.allSatisfy { !($0["process"] is [String: Any]) } && object["version"] == nil
    }

    public static func pathIdentity(_ path: String) -> ProcessIdentity {
        ProcessIdentity(path: path, displayName: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
    }

    static func process(_ value: String?, identify: (String) -> ProcessIdentity) -> ProcessIdentity? {
        guard let value, !value.isEmpty else { return nil }
        if value == "any" { return .anyProcess }
        if value.hasPrefix("identifier.") {
            let code = value.dropFirst("identifier.".count)
            let parts = code.split(separator: "/", maxSplits: 1).map(String.init)
            let (team, identifier) = parts.count == 2 ? (parts[0], parts[1]) : (nil, parts.first ?? "")
            guard !identifier.isEmpty else { return nil }
            // Takımsız "com.apple." tanımlayıcısı Apple'ın kendi kodudur: kural yalnızca gerçek Apple koduna uyar, kendine
            // bu tanımlayıcıyı veren ad-hoc imzalı bir ikiliye değil.
            let isApple = team == nil && identifier.lowercased().hasPrefix("com.apple.")
            return ProcessIdentity(path: "", signingIdentifier: identifier, teamIdentifier: team, displayName: identifier, isAppleSystem: isApple)
        }
        guard value.hasPrefix("/") else { return nil }
        return identify(value)
    }

    static func address(_ text: String) -> RemoteSpec? {
        if IPAddress.parseCIDR(text) != nil, text.contains("/") { return .addressRange(text) }
        if IPAddress.parse(text) != nil { return .address(text) }
        if let span = IPAddress.parseSpan(text) { return .addressSpan(span.text) }
        return nil
    }

    static func strings(_ value: Any?) -> [String] {
        if let list = value as? [String] { return list }
        guard let text = value as? String else { return [] }
        return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Tek kural girdisi → bir ya da daha çok kural (her karşı uç için bir kural).
    static func convert(_ entry: [String: Any], identify: (String) -> ProcessIdentity) -> [Rule] {
        guard let process = process(entry["process"] as? String ?? "any", identify: identify) else { return [] }
        let action: RuleAction
        switch (entry["action"] as? String)?.lowercased() {
        case "allow": action = .allow
        case "deny": action = .deny
        default: return [] // "ask" ya da eksik: Paravan'da karşılığı kural yokluğudur.
        }
        var via: ProcessIdentity?
        if let viaPath = entry["via"] as? String {
            guard let helper = self.process(viaPath, identify: identify), !helper.isAnyProcess else { return [] }
            via = helper
        }
        let direction: ConnectionDirection = (entry["direction"] as? String)?.lowercased() == "incoming" ? .incoming : .outgoing
        var ports = PortSpec.any
        if let text = entry["ports"] as? String, text.lowercased() != "any" {
            guard let parsed = PortSpec.parse(text) else { return [] }
            ports = parsed
        }
        var proto = IPProtocol.any
        if let text = (entry["protocol"] as? String)?.lowercased() ?? (entry["protocol"] as? NSNumber)?.stringValue {
            switch text {
            case "tcp", "6": proto = .tcp
            case "udp", "17": proto = .udp
            case "icmp", "1": proto = .icmp
            case "icmpv6", "ipv6-icmp", "58": proto = .icmpv6
            default: return []
            }
        }
        var remotes: [RemoteSpec] = []
        if entry["remote-addresses"] != nil {
            let values = strings(entry["remote-addresses"])
            remotes = values.compactMap(address)
            guard remotes.count == values.count, !remotes.isEmpty else { return [] }
        } else if entry["remote-hosts"] != nil {
            let values = strings(entry["remote-hosts"])
            guard !values.isEmpty, values.allSatisfy(DomainName.isValid) else { return [] }
            remotes = values.map { .host($0.lowercased()) }
        } else if entry["remote-domains"] != nil {
            let values = strings(entry["remote-domains"])
            guard !values.isEmpty, values.allSatisfy(DomainName.isValid) else { return [] }
            remotes = values.map { .domain($0.lowercased()) }
        } else {
            switch (entry["remote"] as? String ?? "any").lowercased() {
            case "any": remotes = [.any]
            case "local-net": remotes = [.localNetwork]
            case "multicast": remotes = [.multicast]
            case "broadcast": remotes = [.broadcast]
            case "bonjour": remotes = [.bonjour]
            default: return [] // bpf ve bilinmeyenler
            }
        }
        // Gelen bağlantılarda bağlantı noktası dinlenen yerel bağlantı noktasıdır.
        return remotes.map { remote in
            Rule(
                process: process, action: action, direction: direction, ipProtocol: proto,
                ports: direction == .incoming ? .any : ports, localPorts: direction == .incoming ? ports : .any, remote: remote,
                isEnabled: !((entry["disabled"] as? Bool) ?? false), isPriority: (entry["priority"] as? String)?.lowercased() == "high",
                notes: entry["notes"] as? String ?? "", via: via
            )
        }
    }
}
