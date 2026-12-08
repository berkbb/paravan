// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Gereksiz kuralların çözümlemesi: başka bir kuralın zaten kapsadığı kurallar ve sonucu değiştirmeyen öncelik işaretleri.
/// Çözümleme ihtiyatlıdır: emin olamadığı durumda (ör. alan adı ile IP adresi karşılaştırması) kuralı gereksiz saymaz.
public enum RuleAnalysis {
    public enum Finding: Hashable, Sendable {
        /// Kural silinse de hiçbir bağlantının kararı değişmez; `by` aynı kararı veren daha genel kuraldır.
        case coveredBy(UUID)
        /// Öncelik kaldırılsa da kural aynı bağlantılarda kazanır.
        case unnecessaryPriority
    }

    /// Kural kimliği → bulgular. Kapalı, fabrika ve engel listesi kuralları raporlanmaz (silinemez ya da liste yönetir);
    /// ama başka kuralları kapsayabilirler.
    public static func findings(in rules: [Rule], engine: RuleEngine = RuleEngine()) -> [UUID: [Finding]] {
        let enabled = rules.filter(\.isEnabled)
        var result: [UUID: [Finding]] = [:]
        for rule in enabled where rule.origin != .factory && rule.origin != .blocklist {
            var findings: [Finding] = []
            if let cover = coveringRule(for: rule, among: enabled, engine: engine) { findings.append(.coveredBy(cover.id)) }
            if rule.isPriority, !priorityMatters(for: rule, among: enabled, engine: engine) { findings.append(.unnecessaryPriority) }
            if !findings.isEmpty { result[rule.id] = findings }
        }
        return result
    }

    // MARK: - Kapsama

    /// `rule`u kapsayan ve silinmesini güvenli kılan kural: aynı karar, en az aynı genişlik, en az aynı ömür ve aradaki
    /// özgüllükte karşıt kararlı bir kural yok.
    static func coveringRule(for rule: Rule, among rules: [Rule], engine: RuleEngine) -> Rule? {
        let ruleScore = engine.specificity(of: rule)
        let candidates = rules.filter { other in
            other.id != rule.id && other.action == rule.action && covers(other, rule, engine: engine)
                && (other.profileID == nil || other.profileID == rule.profileID) && outlives(other, rule)
        }
        // Birbirinin aynısı iki kural: yalnızca biri (eski olan kalır) gereksiz sayılsın.
        for candidate in candidates.sorted(by: { engine.specificity(of: $0) > engine.specificity(of: $1) }) {
            let coverScore = engine.specificity(of: candidate)
            if coverScore == ruleScore, covers(rule, candidate, engine: engine), rule.createdAt < candidate.createdAt { continue }
            if coverScore == ruleScore, covers(rule, candidate, engine: engine), rule.createdAt == candidate.createdAt,
               rule.id.uuidString < candidate.id.uuidString { continue }
            if !hasConflict(between: rule, ruleScore: ruleScore, cover: candidate, coverScore: coverScore, among: rules, engine: engine) {
                return candidate
            }
        }
        return nil
    }

    /// `rule` kaldırılınca onun bağlantılarında `cover` yerine karşıt kararlı bir kural kazanabilir mi?
    static func hasConflict(between rule: Rule, ruleScore: Specificity, cover: Rule, coverScore: Specificity, among rules: [Rule], engine: RuleEngine) -> Bool {
        rules.contains { other in
            guard other.id != rule.id, other.id != cover.id, other.action != rule.action, sharesProfile(other, rule),
                  mayOverlap(other, rule, engine: engine) else { return false }
            let score = engine.specificity(of: other)
            // Kural varken: `other` kuraldan güçlüyse zaten o kazanıyordu; sonuç değişmez.
            let beatsRule = score > ruleScore || (score == ruleScore && other.action.tieRank > rule.action.tieRank)
            if beatsRule { return false }
            // Kural yokken: `other` kapsayan kuraldan güçlüyse karar değişir.
            return score > coverScore || (score == coverScore && other.action.tieRank > cover.action.tieRank)
        }
    }

    /// `outer`, `inner`ın uyduğu her bağlantıya da uyar mı?
    public static func covers(_ outer: Rule, _ inner: Rule, engine: RuleEngine) -> Bool {
        outer.identityLevel == inner.identityLevel && outer.includesChildren == inner.includesChildren && covers(outer.process, inner.process)
            && (outer.via == nil || inner.via.map { covers(outer.via!, $0) } == true)
            && (outer.user == nil || outer.user == inner.user)
            && (outer.direction == .any || outer.direction == inner.direction)
            && (outer.ipProtocol == .any || outer.ipProtocol == inner.ipProtocol)
            && covers(outer.ports, inner.ports) && covers(outer.localPorts, inner.localPorts)
            && inner.remotes.allSatisfy { innerRemote in outer.remotes.contains { covers($0, innerRemote, engine: engine) } }
    }

    static func covers(_ outer: ProcessIdentity, _ inner: ProcessIdentity) -> Bool {
        if outer.isAnyProcess { return true }
        if outer.isAnyAppleProcess { return inner.isAnyAppleProcess || (inner.isAppleSystem && !inner.isAnyProcess) }
        if inner.isAnyProcess || inner.isAnyAppleProcess { return false }
        return outer.matchKey == inner.matchKey && (outer.codeHash == nil || outer.codeHash == inner.codeHash)
    }

    /// İçteki her aralık dıştaki bir aralığın içinde mi?
    static func covers(_ outer: PortSpec, _ inner: PortSpec) -> Bool {
        if case .any = outer { return true }
        if case .any = inner { return false }
        return inner.ranges.allSatisfy { part in outer.ranges.contains { $0.lowerBound <= part.lowerBound && part.upperBound <= $0.upperBound } }
    }

    static func covers(_ outer: RemoteSpec, _ inner: RemoteSpec, engine: RuleEngine) -> Bool {
        switch (outer, inner) {
        case (.any, _): return true
        case (_, .any): return false
        case (.domain(let d), .domain(let e)): return DomainName.host(e, isUnder: d)
        case (.domain(let d), .host(let h)): return DomainName.host(h, isUnder: d)
        case (.host(let a), .host(let b)): return a.lowercased() == b.lowercased()
        case (.address(let a), .address(let b)): return IPAddress.parse(a) != nil && IPAddress.parse(a) == IPAddress.parse(b)
        case (.addressRange(let cidr), .address(let address)):
            guard let range = IPAddress.parseCIDR(cidr), let value = IPAddress.parse(address) else { return false }
            return range.contains(value)
        case (.addressRange(let a), .addressRange(let b)):
            guard let outerRange = IPAddress.parseCIDR(a), let innerRange = IPAddress.parseCIDR(b) else { return false }
            return innerRange.prefix >= outerRange.prefix && outerRange.contains(innerRange.network)
        case (.addressSpan(let a), .address(let address)):
            guard let span = IPAddress.parseSpan(a), let value = IPAddress.parse(address) else { return false }
            return span.contains(value)
        case (.addressSpan(let a), .addressSpan(let b)):
            guard let outerSpan = IPAddress.parseSpan(a), let innerSpan = IPAddress.parseSpan(b) else { return false }
            return outerSpan.contains(innerSpan.low) && outerSpan.contains(innerSpan.high)
        case (.addressSpan(let a), .addressRange(let cidr)):
            guard let span = IPAddress.parseSpan(a), let range = IPAddress.parseCIDR(cidr) else { return false }
            return span.contains(range.network) && span.contains(IPAddress.lastAddress(of: range))
        case (.addressRange(let cidr), .addressSpan(let b)):
            guard let range = IPAddress.parseCIDR(cidr), let span = IPAddress.parseSpan(b) else { return false }
            return range.contains(span.low) && range.contains(span.high)
        case (.pattern(let a), .pattern(let b)): return a.lowercased() == b.lowercased()
        case (.pattern(let pattern), .host(let host)): return HostPattern.matches(pattern, host)
        case (.localNetwork, .localNetwork), (.broadcastMulticast, .broadcastMulticast), (.broadcast, .broadcast), (.multicast, .multicast), (.bonjour, .bonjour): return true
        case (.broadcastMulticast, .broadcast), (.broadcastMulticast, .multicast), (.broadcastMulticast, .bonjour), (.multicast, .bonjour): return true
        case (.broadcastMulticast, .address(let address)): return IPAddress.isBroadcastOrMulticast(address)
        case (.broadcast, .address(let address)): return IPAddress.isBroadcast(address)
        case (.multicast, .address(let address)): return IPAddress.isMulticast(address)
        case (.bonjour, .address(let address)): return IPAddress.isBonjour(address)
        case (.localNetwork, .address(let address)): return IPAddress.isLocal(address, extra: engine.extraLocalRanges)
        case (.localNetwork, .addressRange(let cidr)):
            guard let range = IPAddress.parseCIDR(cidr) else { return false }
            return (IPAddress.localRanges + engine.extraLocalRanges).contains { local in
                range.prefix >= local.prefix && local.contains(range.network) && local.network.isIPv4 == range.network.isIPv4
            }
        default: return false
        }
    }

    /// `outer`, `inner`dan erken bitmez: kalıcı kurallar her şeyi kapsar; süreli kurallar yalnızca daha erken biten
    /// süreli kuralları.
    static func outlives(_ outer: Rule, _ inner: Rule) -> Bool {
        if outer.lifetime == .forever { return true }
        if inner.lifetime == .forever { return false }
        if outer.lifetime == inner.lifetime, outer.expiresAt == nil, inner.expiresAt == nil { return true }
        guard let outerEnd = outer.expiresAt, let innerEnd = inner.expiresAt else { return false }
        return outerEnd >= innerEnd
    }

    // MARK: - Örtüşme

    /// İki kural aynı bağlantıya uyabilir mi? Emin olunamazsa true (ihtiyatlı).
    public static func mayOverlap(_ a: Rule, _ b: Rule, engine: RuleEngine) -> Bool {
        let loose = a.identityLevel != .signature || b.identityLevel != .signature
        let sameIdentifier = a.process.signingIdentifier.map { !$0.isEmpty && $0 == b.process.signingIdentifier } ?? false
        guard a.process.matches(b.process) || b.process.matches(a.process) || processesMayCoincide(a.process, b.process) || (loose && sameIdentifier) else { return false }
        if let x = a.via, let y = b.via, !(x.matches(y) || y.matches(x) || processesMayCoincide(x, y)) { return false }
        if let x = a.user, let y = b.user, x != y { return false }
        guard a.direction == .any || b.direction == .any || a.direction == b.direction else { return false }
        guard a.ipProtocol == .any || b.ipProtocol == .any || a.ipProtocol == b.ipProtocol else { return false }
        guard portsMayOverlap(a.ports, b.ports), portsMayOverlap(a.localPorts, b.localPorts) else { return false }
        return a.remotes.contains { x in b.remotes.contains { y in remotesMayOverlap(x, y, engine: engine) } }
    }

    /// Farklı kimlik biçimleri (ör. biri imzalı, öteki yalnızca yol) aynı süreci gösterebilir.
    static func processesMayCoincide(_ a: ProcessIdentity, _ b: ProcessIdentity) -> Bool {
        if a.isAnyAppleProcess { return b.isAppleSystem || b.isAnyProcess }
        if b.isAnyAppleProcess { return a.isAppleSystem || a.isAnyProcess }
        if !a.path.isEmpty, a.path == b.path { return true }
        if let x = a.bundleIdentifier, let y = b.bundleIdentifier, !x.isEmpty, x == y { return true }
        // Biri imzalı, öteki imzasız ve kimlik alanları ortak değilse aynı süreç olamaz.
        return false
    }

    static func portsMayOverlap(_ a: PortSpec, _ b: PortSpec) -> Bool {
        a.ranges.contains { left in b.ranges.contains { left.overlaps($0) } }
    }

    static func remotesMayOverlap(_ a: RemoteSpec, _ b: RemoteSpec, engine: RuleEngine) -> Bool {
        switch (a, b) {
        case (.any, _), (_, .any): return true
        case (.domain(let d), .domain(let e)): return DomainName.host(d, isUnder: e) || DomainName.host(e, isUnder: d)
        case (.domain(let d), .host(let h)), (.host(let h), .domain(let d)): return DomainName.host(h, isUnder: d)
        case (.host(let x), .host(let y)): return x.lowercased() == y.lowercased()
        case (.address(let x), .address(let y)): return IPAddress.parse(x) == IPAddress.parse(y)
        case (.address(let x), .addressRange(let cidr)), (.addressRange(let cidr), .address(let x)):
            guard let range = IPAddress.parseCIDR(cidr), let value = IPAddress.parse(x) else { return true }
            return range.contains(value)
        case (.addressRange(let x), .addressRange(let y)):
            guard let r = IPAddress.parseCIDR(x), let s = IPAddress.parseCIDR(y) else { return true }
            return r.contains(s.network) || s.contains(r.network)
        case (.address(let x), .addressSpan(let text)), (.addressSpan(let text), .address(let x)):
            guard let span = IPAddress.parseSpan(text), let value = IPAddress.parse(x) else { return true }
            return span.contains(value)
        case (.host(let host), .pattern(let pattern)), (.pattern(let pattern), .host(let host)): return HostPattern.matches(pattern, host)
        case (.address(let x), .localNetwork), (.localNetwork, .address(let x)): return IPAddress.isLocal(x, extra: engine.extraLocalRanges)
        case (.broadcastMulticast, .broadcastMulticast), (.localNetwork, .localNetwork): return true
        case (.address(let x), .broadcastMulticast), (.broadcastMulticast, .address(let x)): return IPAddress.isBroadcastOrMulticast(x)
        case (.address(let x), .broadcast), (.broadcast, .address(let x)): return IPAddress.isBroadcast(x)
        case (.address(let x), .multicast), (.multicast, .address(let x)): return IPAddress.isMulticast(x)
        case (.address(let x), .bonjour), (.bonjour, .address(let x)): return IPAddress.isBonjour(x)
        case (.broadcast, .multicast), (.multicast, .broadcast), (.broadcast, .bonjour), (.bonjour, .broadcast): return false
        // Alan adı ↔ adres: hangi adrese çözüleceği bilinmez.
        default: return true
        }
    }

    // MARK: - Öncelik

    /// Öncelik kaldırılınca kuralı yenebilecek, örtüşen ve karşıt kararlı bir kural var mı?
    static func priorityMatters(for rule: Rule, among rules: [Rule], engine: RuleEngine) -> Bool {
        var plain = rule
        plain.isPriority = false
        let plainScore = engine.specificity(of: plain)
        return rules.contains { other in
            guard other.id != rule.id, other.action != rule.action, sharesProfile(other, rule), mayOverlap(other, rule, engine: engine) else {
                return false
            }
            let score = engine.specificity(of: other)
            return score > plainScore || (score == plainScore && other.action.tieRank > rule.action.tieRank)
        }
    }

    /// İki kural aynı anda etkin olabilir mi (profil bakımından)?
    static func sharesProfile(_ a: Rule, _ b: Rule) -> Bool {
        a.profileID == nil || b.profileID == nil || a.profileID == b.profileID
    }
}
