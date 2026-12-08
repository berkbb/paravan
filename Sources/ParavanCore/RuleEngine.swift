// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Süzgece gelen tek bir bağlantı girişimi; uzantıdan (NEFilterSocketFlow) ya da örnekleyiciden gelir.
public struct FlowDescriptor: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var process: ProcessIdentity
    public var pid: Int32
    public var direction: ConnectionDirection
    public var ipProtocol: IPProtocol
    /// Sürecin bağlanmak istediği ad (TLS SNI / DNS'ten); yoksa yalnızca IP bilinir.
    public var remoteHost: String?
    public var remoteAddress: String
    public var remotePort: UInt16?
    public var localPort: UInt16?
    public var date: Date
    /// Bağlantıyı asıl açan yardımcı süreç, `process`ten farklıysa (ör. Safari için WebKit ağ süreci). Kurallar "via"
    /// koşuluyla buna bağlanabilir.
    public var via: ProcessIdentity?
    /// Süreci çalıştıran kullanıcının kısa adı (bilinmiyorsa nil).
    public var user: String?

    public init(
        id: UUID = UUID(), process: ProcessIdentity, pid: Int32, direction: ConnectionDirection, ipProtocol: IPProtocol,
        remoteHost: String? = nil, remoteAddress: String, remotePort: UInt16? = nil, localPort: UInt16? = nil, date: Date = Date(),
        via: ProcessIdentity? = nil, user: String? = nil
    ) {
        self.via = via
        self.user = user
        self.id = id
        self.process = process
        self.pid = pid
        self.direction = direction
        self.ipProtocol = ipProtocol
        self.remoteHost = remoteHost
        self.remoteAddress = remoteAddress
        self.remotePort = remotePort
        self.localPort = localPort
        self.date = date
    }

    /// Gösterilecek karşı uç: ad varsa ad, yoksa adres.
    public var remoteDisplay: String { remoteHost ?? remoteAddress }
}

/// Kural motorunun kararı.
public enum Verdict: Hashable, Sendable {
    case allow(ruleID: UUID?)
    case deny(ruleID: UUID?)
    /// Hiçbir kural uymadı; çalışma kipine göre sorulur ya da sessizce karar verilir.
    case ask

    public var ruleID: UUID? {
        switch self {
        case .allow(let id), .deny(let id): id
        case .ask: nil
        }
    }

    public var isAllowed: Bool {
        if case .allow = self { return true }
        return false
    }
}

/// Uyarı kipi dışında ne yapılacağı.
public enum OperationMode: String, Codable, CaseIterable, Sendable {
    /// Kural yoksa bağlantı uyarısı göster.
    case alert
    /// Kural yoksa sessizce izin ver.
    case silentAllow
    /// Kural yoksa sessizce reddet.
    case silentDeny
}

/// Kuralın öncelik anahtarı: değerler sırayla karşılaştırılır (büyük olan daha özgül).
public struct Specificity: Comparable, Hashable, Sendable {
    public let values: [Int]

    public init(values: [Int]) {
        self.values = values
    }

    public static func < (lhs: Specificity, rhs: Specificity) -> Bool {
        lhs.values.lexicographicallyPrecedes(rhs.values)
    }

    /// Öncelik katmanı olmadan (gereksiz öncelik çözümlemesi için).
    public var withoutPriority: Specificity {
        var copy = values
        if !copy.isEmpty { copy[0] = 0 }
        return Specificity(values: copy)
    }
}

/// Kuralları bir akışa uygular. Durum tutmaz; her çağrı verilen kural listesiyle çalışır.
public struct RuleEngine: Sendable {
    /// Kullanıcının yerel ağa eklediği aralıklar.
    public var extraLocalRanges: [IPAddress.Range]
    /// Açıkken toplu izin kuralları ("herhangi bir süreç", "herhangi bir macOS süreci") macOS'un genel amaçlı ağ
    /// araçlarına (`NetworkTools`) uygulanmaz: bağlantı kuralsız sayılır. Fabrika kuralları ve ret kuralları etkilenmez.
    public var asksForNetworkTools: Bool
    /// Sürecin atalarını veren çözücü ("program ve alt süreçleri" kuralları için); nil ise bu kurallar yalnızca
    /// programın kendisine uyar. Yalnızca böyle bir kural denenirken çağrılır.
    public var ancestors: (@Sendable (Int32) -> [ProcessIdentity])?

    public init(extraLocalRanges: [IPAddress.Range] = [], asksForNetworkTools: Bool = false, ancestors: (@Sendable (Int32) -> [ProcessIdentity])? = nil) {
        self.extraLocalRanges = extraLocalRanges
        self.asksForNetworkTools = asksForNetworkTools
        self.ancestors = ancestors
    }

    /// Kuralın süreç koşulunun akışa nasıl uyduğu.
    public enum ProcessMatch: Sendable {
        /// Akışın süreci kuralın programıdır.
        case direct
        /// Akışın süreci kuralın programının başlattığı bir süreçtir (`Rule.includesChildren`).
        case inherited
    }

    /// Uyan kurallar içinde en özgül olanı seçer. Özgüllük sırası: öncelikli kurallar; süreci belirli kurallar "herhangi
    /// bir süreç"ten önce; ana makine > alan adı > adres aralığı > yerel ağ > herhangi; bağlantı noktası ve protokol
    /// belirtilmişse daha özgül. Eşitlikte "reddet" kazanır (güvenli taraf).
    public func evaluate(_ flow: FlowDescriptor, rules: [Rule], activeProfile: UUID? = nil, now: Date = Date()) -> Verdict {
        var best: (rule: Rule, score: Specificity)?
        for rule in rules where rule.isActive(at: now, profileID: activeProfile) {
            guard let match = processMatch(rule, flow), matchesConditions(rule, flow) else { continue }
            let score = specificity(of: rule, inherited: match == .inherited)
            if let current = best {
                if score > current.score || (score == current.score && rule.action.tieRank > current.rule.action.tieRank) {
                    best = (rule, score)
                }
            } else {
                best = (rule, score)
            }
        }
        guard let best else { return .ask }
        switch best.rule.action {
        case .allow: return .allow(ruleID: best.rule.id)
        case .deny: return .deny(ruleID: best.rule.id)
        case .ask: return .ask
        }
    }

    /// İmza sorunu yüzünden atlanan ve aksi hâlde kazanacak olan "herhangi bir süreç" kuralı (uyarıda açıklama için).
    public func skippedWildcardRule(for flow: FlowDescriptor, rules: [Rule], activeProfile: UUID? = nil, now: Date = Date()) -> Rule? {
        guard flow.process.hasSignatureIssue == true else { return nil }
        var trusted = flow
        trusted.process.hasSignatureIssue = false
        guard let id = evaluate(trusted, rules: rules, activeProfile: activeProfile, now: now).ruleID,
              let rule = rules.first(where: { $0.id == id }), rule.process.isAnyProcess, rule.origin != .factory else { return nil }
        return rule
    }

    /// Uyan tüm kurallar (denetleyici için: "bu bağlantıya hangi kurallar uyuyor?").
    public func matchingRules(for flow: FlowDescriptor, in rules: [Rule], activeProfile: UUID? = nil, now: Date = Date()) -> [Rule] {
        rules.filter { $0.isActive(at: now, profileID: activeProfile) && matches($0, flow) }
            .sorted { lhs, rhs in
                let (a, b) = (specificity(of: lhs, inherited: processMatch(lhs, flow) == .inherited), specificity(of: rhs, inherited: processMatch(rhs, flow) == .inherited))
                return a != b ? a > b : lhs.action.tieRank > rhs.action.tieRank
            }
    }

    /// Kuralın programı akışın süreci mi (`direct`), yoksa atalarından biri mi (`inherited`); uymuyorsa nil.
    public func processMatch(_ rule: Rule, _ flow: FlowDescriptor) -> ProcessMatch? {
        if rule.process.matches(flow.process, level: rule.identityLevel) { return .direct }
        guard rule.includesChildren, !rule.process.isAnyProcess, !rule.process.isAnyAppleProcess, let ancestors else { return nil }
        return ancestors(flow.pid).contains { rule.process.matches($0, level: rule.identityLevel) } ? .inherited : nil
    }

    public func matches(_ rule: Rule, _ flow: FlowDescriptor) -> Bool {
        processMatch(rule, flow) != nil && matchesConditions(rule, flow)
    }

    /// Süreç dışındaki koşullar (toplu izin istisnaları, yön, protokol, bağlantı noktaları, aracı, kullanıcı, karşı uç).
    func matchesConditions(_ rule: Rule, _ flow: FlowDescriptor) -> Bool {
        // Ayar açıksa toplu izin kuralları genel amaçlı ağ araçlarına (curl, ssh, kabuklar …) uygulanmaz.
        if asksForNetworkTools, rule.action == .allow, rule.origin != .factory, rule.process.isAnyProcess || rule.process.isAnyAppleProcess,
           NetworkTools.contains(flow.process) { return false }
        // "Herhangi bir süreç" İZİN kuralları imzası olmayan ya da geçersiz süreçlere uygulanmaz (bağlantı kuralsız sayılır,
        // uyarı kipinde sorulur). Reddetme kuralları ve engel listeleri herkese uygulanır; fabrika kuralları da öyle.
        if rule.process.isAnyProcess, rule.action == .allow, flow.process.hasSignatureIssue == true, rule.origin != .factory { return false }
        // Kimlik denetimi reddi imzasız (değiştirilmiş) ikili içindir; aynı yere yeniden kurulan imzalı programa uymaz.
        if rule.origin == .identityCheck, (rule.process.signingIdentifier ?? "").isEmpty, !(flow.process.signingIdentifier ?? "").isEmpty { return false }
        guard rule.direction == .any || rule.direction == flow.direction else { return false }
        guard rule.ipProtocol == .any || rule.ipProtocol == flow.ipProtocol else { return false }
        guard rule.ports.matches(flow.remotePort) else { return false }
        guard rule.localPorts.matches(flow.localPort) else { return false }
        if let via = rule.via {
            guard let actual = flow.via, via.matches(actual) else { return false }
        }
        if let user = rule.user, !UserScope.matches(user, flowUser: flow.user) { return false }
        return rule.remotes.contains { matches($0, flow: flow) }
    }

    public func matches(_ remote: RemoteSpec, flow: FlowDescriptor) -> Bool {
        switch remote {
        case .any:
            return true
        case .localNetwork:
            return IPAddress.isLocal(flow.remoteAddress, extra: extraLocalRanges)
        case .broadcastMulticast:
            return IPAddress.isBroadcastOrMulticast(flow.remoteAddress)
        case .broadcast:
            return IPAddress.isBroadcast(flow.remoteAddress)
        case .multicast:
            return IPAddress.isMulticast(flow.remoteAddress)
        case .bonjour:
            return IPAddress.isBonjour(flow.remoteAddress)
        case .domain(let domain):
            guard let host = flow.remoteHost else { return false }
            return DomainName.host(host, isUnder: domain)
        case .host(let name):
            guard let host = flow.remoteHost else { return false }
            return host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == name.lowercased()
        case .address(let address):
            guard let lhs = IPAddress.parse(address), let rhs = IPAddress.parse(flow.remoteAddress) else { return false }
            return lhs == rhs || IPAddress.ipv4(fromMapped: rhs) == lhs
        case .addressRange(let cidr):
            guard let range = IPAddress.parseCIDR(cidr), let value = IPAddress.parse(flow.remoteAddress) else { return false }
            return range.contains(value)
        case .addressSpan(let text):
            guard let span = IPAddress.parseSpan(text), let value = IPAddress.parse(flow.remoteAddress) else { return false }
            return span.contains(value)
        case .pattern(let pattern):
            // Adres biçimli desen yalnızca adrese, ad biçimli desen yalnızca ada uyar (`HostPattern`).
            if HostPattern.isAddressShaped(pattern) {
                guard let value = IPAddress.parse(flow.remoteAddress) else { return false }
                return HostPattern.matchesAddress(pattern, value)
            }
            guard let host = flow.remoteHost else { return false }
            return HostPattern.matchesName(pattern, host)
        }
    }

    /// Bir kuralın önceliği, adım adım karşılaştırılır (sözlük sırası; ilk farklı adım kazananı belirler):
    /// 1. öncelik katmanı (kimlik denetimi reddi > öncelikli > olağan);
    /// 2. hedef türü: IP adresi ya da aralığı > ana makine > alan adı > yayın/çoğa gönderim > yerel ağ > her yer;
    /// 3. aynı türde darlık: daha dar adres aralığı, daha çok etiketli alan adı (engel listesi girdileri iki etiketli
    ///    alan adı sayılır);
    /// 4. daha az bağlantı noktası (önce karşı uç, sonra yerel);
    /// 5. belirli protokol; 6. süreç: belirli program > klasör kuralı ya da ata üzerinden uyan kural (`inherited`) >
    /// herhangi bir macOS süreci > herhangi bir süreç; 7. aracı süreç koşulu; 8. kullanıcı koşulu; 9. belirli yön.
    /// Hepsi eşitse `evaluate` reddi seçer.
    public func specificity(of rule: Rule, inherited: Bool = false) -> Specificity {
        let tier = rule.origin == .identityCheck ? 2 : rule.isPriority ? 1 : 0
        // Hedef türünü ana karşı uç belirler. Ek karşı uçlar aynı türdendir; türü daha geniş bir ek (elle yazılmış ya da
        // içe aktarılmış dosyada "adres, her yer" gibi) varsa kural o geniş türle sıralanır: dar bir ana karşı uç,
        // geniş bir kuralı öne geçiremez.
        var (kind, narrowness) = remoteRank(rule.remote, origin: rule.origin)
        for extra in rule.extraRemotes ?? [] {
            let rank = remoteRank(extra, origin: rule.origin)
            if rank.kind < kind { (kind, narrowness) = rank }
        }
        let process = rule.process.isAnyProcess ? 0 : rule.process.isAnyAppleProcess ? 1 : (inherited || rule.identityLevel == .folder) ? 2 : 3
        return Specificity(values: [
            tier, kind, narrowness, -rule.ports.portCount, -rule.localPorts.portCount, rule.ipProtocol == .any ? 0 : 1, process,
            rule.via == nil ? 0 : 1, rule.user == nil ? 0 : 1, rule.direction == .any ? 0 : 1,
        ])
    }

    /// Bir karşı ucun hedef türü ve aynı türdeki darlığı (`specificity` adım 2 ve 3).
    func remoteRank(_ remote: RemoteSpec, origin: RuleOrigin) -> (kind: Int, narrowness: Int) {
        let kind: Int
        var narrowness = 0
        switch remote {
        case .address(let text):
            kind = 6
            narrowness = IPAddress.parse(text) == nil ? 0 : 128
        case .addressRange(let text):
            kind = 6
            narrowness = IPAddress.parseCIDR(text).map { $0.network.isIPv4 ? $0.prefix + 96 : $0.prefix } ?? 0
        case .addressSpan(let text):
            kind = 6
            narrowness = IPAddress.parseSpan(text).map { $0.low.isIPv4 ? $0.commonPrefix + 96 : $0.commonPrefix } ?? 0
        case .host(let name):
            kind = 5
            narrowness = origin == .blocklist ? 2 : name.split(separator: ".").count
        case .pattern(let pattern) where HostPattern.isAddressShaped(pattern):
            // Adres deseni adres aralığı gibi sıralanır: "85.140.*.*" ≈ 85.140.0.0/16.
            kind = 6
            narrowness = HostPattern.addressPrefixBits(pattern) + (pattern.contains(":") ? 0 : 96)
        case .pattern(let pattern):
            kind = 4
            narrowness = HostPattern.literalLabelCount(pattern)
        case .domain(let name):
            kind = 4
            narrowness = origin == .blocklist ? 2 : name.split(separator: ".").count
        case .broadcastMulticast: kind = 3
        case .broadcast, .multicast:
            kind = 3
            narrowness = 1
        case .bonjour:
            kind = 3
            narrowness = 2
        case .localNetwork: kind = 2
        case .any: kind = 0
        }
        return (kind, narrowness)
    }
}

/// Uyarıdan kural üretirken seçilen ayrıntı düzeyi ("Domain or Host", "Port and Protocol" ön seçimleri).
public struct RuleTemplate: Hashable, Sendable {
    public enum RemoteScope: String, CaseIterable, Sendable { case domain, host, address, any, localNetwork }
    public enum PortScope: String, CaseIterable, Sendable { case any, portOnly, portAndProtocol }

    public var remoteScope: RemoteScope
    public var portScope: PortScope
    public var lifetime: RuleLifetime
    public var profileID: UUID?

    public init(remoteScope: RemoteScope = .domain, portScope: PortScope = .any, lifetime: RuleLifetime = .forever, profileID: UUID? = nil) {
        self.remoteScope = remoteScope
        self.portScope = portScope
        self.lifetime = lifetime
        self.profileID = profileID
    }

    /// Akıştan bir kural türetir. Alan adı istendi ama bilinmiyorsa (ya da "ad" aslında bir IP adresiyse) adres kullanılır:
    /// IP adresinden alan adı kuralı ("1.2.3.4" → "3.4") üretilmez.
    public func rule(for flow: FlowDescriptor, action: RuleAction, origin: RuleOrigin = .alert, approved: Bool, now: Date = Date()) -> Rule {
        let name = flow.remoteHost.flatMap { IPAddress.parse($0) == nil ? $0 : nil }
        let remote: RemoteSpec
        switch remoteScope {
        case .any: remote = .any
        case .localNetwork: remote = .localNetwork
        case .address: remote = .address(flow.remoteAddress)
        case .host: remote = name.map { .host($0) } ?? .address(flow.remoteAddress)
        case .domain: remote = name.map { .domain(DomainName.registrableDomain($0)) } ?? .address(flow.remoteAddress)
        }
        // Gelen bağlantıda karşı ucun bağlantı noktası geçicidir; kural dinlenen yerel bağlantı noktasına yazılır.
        let port = flow.direction == .incoming ? flow.localPort : flow.remotePort
        let spec: PortSpec = portScope == .any ? .any : port.map { .single($0) } ?? .any
        let proto: IPProtocol = portScope == .portAndProtocol ? flow.ipProtocol : .any
        return Rule(
            process: flow.process, action: action, direction: flow.direction, ipProtocol: proto,
            ports: flow.direction == .incoming ? .any : spec, localPorts: flow.direction == .incoming ? spec : .any, remote: remote,
            lifetime: lifetime, isApproved: approved, profileID: profileID, origin: origin, createdAt: now
        )
    }
}

/// Kuralların ada göre dizini: alan adı ve ana makine kuralları karşı uç adına göre gruplanır, ötekiler her akışta
/// denenir. Bir akış için yalnızca adının etiket son eklerine ve tam adına uyan kurallar aday olur; böylece on binlerce
/// girdili engel listeleri her bağlantıda baştan sona taranmaz. Adaylar özgün sırasıyla değerlendirilir: sonuç doğrusal
/// taramayla aynıdır (eşitlikte ilk kural kazanır).
public struct RuleIndex: Sendable {
    let general: [(offset: Int, rule: Rule)]
    let domains: [String: [(offset: Int, rule: Rule)]]
    let hosts: [String: [(offset: Int, rule: Rule)]]
    /// Karşı uçlarından biri ada bağlı olan ve reddetmeyen kurallar: adı henüz bilinmeyen bir akışın reddini yalnızca
    /// bunlar değiştirebilir (engel listeleri reddettiği için burada yer almaz; liste kısa kalır).
    let namedNonDeny: [Rule]
    public let count: Int

    public init(_ rules: [Rule]) {
        var general: [(Int, Rule)] = []
        var domains: [String: [(Int, Rule)]] = [:]
        var hosts: [String: [(Int, Rule)]] = [:]
        var namedNonDeny: [Rule] = []
        for (offset, rule) in rules.enumerated() {
            if rule.action != .deny, rule.remotes.contains(where: { Self.name(of: $0) != nil }) { namedNonDeny.append(rule) }
            // Birden çok karşı uçlu kurallar genel listede kalır (her akışta denenir).
            if rule.extraRemotes?.isEmpty == false {
                general.append((offset, rule))
                continue
            }
            switch rule.remote {
            case .domain(let name): domains[name.lowercased(), default: []].append((offset, rule))
            case .host(let name): hosts[name.lowercased(), default: []].append((offset, rule))
            default: general.append((offset, rule))
            }
        }
        self.general = general
        self.domains = domains
        self.hosts = hosts
        self.namedNonDeny = namedNonDeny
        count = rules.count
    }

    /// Ada bağlı karşı ucun adı (alan adı ya da ana makine; ad deseni için ona uyan örnek bir ad); ötekiler (adres
    /// desenleri dahil) için nil.
    static func name(of remote: RemoteSpec) -> String? {
        switch remote {
        case .domain(let name), .host(let name): name
        case .pattern(let pattern): HostPattern.isAddressShaped(pattern) ? nil : HostPattern.sample(pattern)
        default: nil
        }
    }

    /// Akışa uyabilecek kurallar, özgün sırasıyla.
    func candidates(for flow: FlowDescriptor) -> [Rule] {
        var found = general
        if let host = flow.remoteHost?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")), !host.isEmpty {
            if let exact = hosts[host] { found += exact }
            var labels = host.split(separator: ".")
            while !labels.isEmpty {
                if let matches = domains[labels.joined(separator: ".")] { found += matches }
                labels.removeFirst()
            }
        }
        return found.sorted { $0.offset < $1.offset }.map(\.rule)
    }
}

extension RuleEngine {
    /// Dizinle değerlendirme: `evaluate(_:rules:)` ile aynı sonuç, büyük kural listelerinde çok daha hızlı.
    public func evaluate(_ flow: FlowDescriptor, index: RuleIndex, activeProfile: UUID? = nil, now: Date = Date()) -> Verdict {
        evaluate(flow, rules: index.candidates(for: flow), activeProfile: activeProfile, now: now)
    }

    /// Sunucu adı henüz bilinmeyen akışta (ad ilk giden baytlardaki SNI'den okunacak) adı beklemek kararı değiştirebilir
    /// mi? Adsız değerlendirme reddetmiyorsa evet (ad bir ret kuralına, ör. engel listesine uyabilir). Reddediyorsa — bir
    /// ret kuralı ya da `deniesWithoutRule` (sessiz reddetme kipi, imzasız süreç ayarı) — yalnızca ada bağlı bir izin ya
    /// da sor kuralı bu akışa uyabiliyorsa evet; değilse akış ad beklenmeden, hiç veri geçmeden reddedilir.
    public func shouldAwaitServerName(_ flow: FlowDescriptor, index: RuleIndex, activeProfile: UUID? = nil, deniesWithoutRule: Bool, now: Date = Date()) -> Bool {
        switch evaluate(flow, index: index, activeProfile: activeProfile, now: now) {
        case .allow: return true
        case .ask where !deniesWithoutRule: return true
        case .ask, .deny: break
        }
        return index.namedNonDeny.contains { rule in
            rule.isActive(at: now, profileID: activeProfile) && rule.remotes.contains { remote in
                guard let name = RuleIndex.name(of: remote) else { return false }
                var named = flow
                named.remoteHost = name
                return matches(rule, named)
            }
        }
    }
}
