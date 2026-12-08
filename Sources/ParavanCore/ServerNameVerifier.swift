// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Sürecin bildirdiği sunucu adının gerçekten bağlanılan adrese çözülüp çözülmediğini denetler. Ad, uygulamanın
/// kendisinden gelir (`NEFilterSocketFlow.remoteHostname`); kötü niyetli bir uygulama başka bir adrese bağlanırken
/// "apple.com" diyebilir ve alan adına yazılmış izin kurallarından geçebilirdi. Sonuçlar kısa süre önbellekte tutulur.
public final class ServerNameVerifier: @unchecked Sendable {
    public static let lifetime: TimeInterval = 300
    public static let capacity = 4_000

    private let resolve: @Sendable (String) -> [String]
    private let lock = NSLock()
    private var cache: [String: (addresses: Set<IPAddress.Value>, date: Date)] = [:]

    public init(resolve: @escaping @Sendable (String) -> [String] = PacketFilter.systemResolve) {
        self.resolve = resolve
    }

    /// Önbellekte geçerli bir çözüm varsa adın adrese uyup uymadığı; yoksa nil (önce `verify` ile çözülmeli).
    public func cachedResult(host: String, address: String, now: Date = Date()) -> Bool? {
        let key = host.lowercased()
        guard let entry = lock.withLock({ cache[key] }), now.timeIntervalSince(entry.date) < Self.lifetime else { return nil }
        return Self.contains(entry.addresses, address)
    }

    /// Adı çözer (engelleyici; ağ uzantısının akış kuyruğunda değil, arka planda çağrılmalı) ve sonucu önbelleğe yazar.
    @discardableResult
    public func verify(host: String, address: String, now: Date = Date()) -> Bool {
        let key = host.lowercased()
        let addresses = Set(resolve(key).compactMap { raw in IPAddress.parse(raw.split(separator: "%").first.map(String.init) ?? raw) })
        lock.withLock {
            cache[key] = (addresses, now)
            if cache.count > Self.capacity {
                let stale = cache.sorted { $0.value.date < $1.value.date }.prefix(cache.count - Self.capacity)
                for (name, _) in stale { cache.removeValue(forKey: name) }
            }
        }
        return Self.contains(addresses, address)
    }

    static func contains(_ addresses: Set<IPAddress.Value>, _ address: String) -> Bool {
        guard let value = IPAddress.parse(address) else { return false }
        if addresses.contains(value) { return true }
        if let mapped = IPAddress.ipv4(fromMapped: value), addresses.contains(mapped) { return true }
        return false
    }

    /// Ad doğrulanmalı mı? Yalnızca adla verilen karar adsız karardan daha gevşekse (`nameLoosens`): uygulamanın
    /// bildirdiği ad ancak bir şeye izin verdirecekse güvenilmez sayılır. Adla karar aynı ya da daha sıkıysa (ada
    /// yazılmış reddetme kuralları, engel listeleri) o karar geçerlidir; ad çözülmez, doğrulanamadığı için düşürülmez.
    public static func decisionDependsOnName(_ flow: FlowDescriptor, rules: [Rule], engine: RuleEngine, activeProfile: UUID?, now: Date = Date()) -> Bool {
        guard let host = flow.remoteHost, !host.isEmpty, IPAddress.parse(host) == nil else { return false }
        var anonymous = flow
        anonymous.remoteHost = nil
        return nameLoosens(named: engine.evaluate(flow, rules: rules, activeProfile: activeProfile, now: now),
                           anonymous: engine.evaluate(anonymous, rules: rules, activeProfile: activeProfile, now: now))
    }

    /// Aynı denetim, dizinle: sonuç aynıdır ama büyük engel listelerinde her akışta bütün kurallar iki kez taranmaz.
    public static func decisionDependsOnName(_ flow: FlowDescriptor, index: RuleIndex, engine: RuleEngine, activeProfile: UUID?, now: Date = Date()) -> Bool {
        guard let host = flow.remoteHost, !host.isEmpty, IPAddress.parse(host) == nil else { return false }
        var anonymous = flow
        anonymous.remoteHost = nil
        return nameLoosens(named: engine.evaluate(flow, index: index, activeProfile: activeProfile, now: now),
                           anonymous: engine.evaluate(anonymous, index: index, activeProfile: activeProfile, now: now))
    }

    /// Adla verilen karar adsız karardan daha mı gevşek? Sıkılık sırası: izin < sor < reddet (kural kimliği önemsizdir).
    public static func nameLoosens(named: Verdict, anonymous: Verdict) -> Bool {
        func strictness(_ verdict: Verdict) -> Int {
            switch verdict {
            case .allow: 0
            case .ask: 1
            case .deny: 2
            }
        }
        return strictness(named) < strictness(anonymous)
    }
}
