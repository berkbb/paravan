// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Uygulama ile ağ uzantısı arasındaki XPC sözleşmesi. Yükler `Codable` → JSON `Data` olarak taşınır; `@objc`
/// protokoller yalnızca `Data` ve basit türler geçirir (NSSecureCoding sınıfları gerekmez).
public enum ParavanIPC {
    /// Uygulama kimliği; Info.plist, yetkiler ve mach hizmeti bu kökten türer.
    public static let appBundleIdentifier = "com.babadogantech.paravan"
    public static let extensionBundleIdentifier = "com.babadogantech.paravan.extension"
    /// `NEMachServiceName`: takım kimliği öneki uygulama grubunu paylaşan süreçlerin bağlanabilmesi için gerekir.
    public static func machServiceName(teamIdentifier: String) -> String {
        teamIdentifier + "." + extensionBundleIdentifier
    }

    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = PreciseDate.encoding
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = PreciseDate.decoding
        return decoder
    }()

    public static func encode<T: Encodable>(_ value: T) -> Data {
        (try? encoder.encode(value)) ?? Data()
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? decoder.decode(type, from: data)
    }
}

/// Uzantının süzme yapılandırması: kurallar ve kip tek pakette gönderilir ki ara durum oluşmasın.
public struct FilterConfiguration: Codable, Equatable, Sendable {
    public var rules: [Rule]
    public var operationMode: OperationMode
    public var activeProfileID: UUID?
    public var extraLocalRanges: [String]
    /// Uyarı yanıtlanmazsa (saniye) ve yanıt yoksa uygulanacak karar.
    public var alertTimeout: TimeInterval
    public var alertTimeoutAction: RuleAction
    /// Geçersiz ya da eksik kod imzalı süreçler uyarı sorulmadan reddedilir.
    public var denyUnsignedProcesses: Bool
    /// İzleyici için bayt istatistikleri istensin mi?
    public var reportsTraffic: Bool
    public var includesLocalTraffic: Bool
    /// Karar sunucu adına bağlıysa ad, bağlanılan adrese çözülüyor mu diye denetlenir (`ServerNameVerifier`).
    public var verifyServerNames: Bool
    /// Bu yapılandırmayı gönderen kullanıcının bağlantıları başka kullanıcıların Paravan'ına iletilmez.
    public var hidesFromOtherUsers: Bool = false
    /// Toplu izin kuralları macOS'un genel amaçlı ağ araçlarına uygulanmaz (`RuleEngine.asksForNetworkTools`).
    public var asksForNetworkTools: Bool = false

    public init(
        rules: [Rule] = [], operationMode: OperationMode = .alert, activeProfileID: UUID? = nil, extraLocalRanges: [String] = [],
        alertTimeout: TimeInterval = 45, alertTimeoutAction: RuleAction = .allow, denyUnsignedProcesses: Bool = true,
        reportsTraffic: Bool = true, includesLocalTraffic: Bool = false, verifyServerNames: Bool = true
    ) {
        self.rules = rules
        self.operationMode = operationMode
        self.activeProfileID = activeProfileID
        self.extraLocalRanges = extraLocalRanges
        self.alertTimeout = alertTimeout
        self.alertTimeoutAction = alertTimeoutAction
        self.denyUnsignedProcesses = denyUnsignedProcesses
        self.reportsTraffic = reportsTraffic
        self.includesLocalTraffic = includesLocalTraffic
        self.verifyServerNames = verifyServerNames
    }

    private enum CodingKeys: String, CodingKey {
        case rules, operationMode, activeProfileID, extraLocalRanges, alertTimeout, alertTimeoutAction, denyUnsignedProcesses
        case reportsTraffic, includesLocalTraffic, verifyServerNames, hidesFromOtherUsers, asksForNetworkTools
    }

    /// Eski sürümlerin kaydettiği yapılandırmada bulunmayan alanlar varsayılanlarını alır.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rules = try container.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        operationMode = try container.decodeIfPresent(OperationMode.self, forKey: .operationMode) ?? .alert
        activeProfileID = try container.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        extraLocalRanges = try container.decodeIfPresent([String].self, forKey: .extraLocalRanges) ?? []
        alertTimeout = try container.decodeIfPresent(TimeInterval.self, forKey: .alertTimeout) ?? 45
        alertTimeoutAction = try container.decodeIfPresent(RuleAction.self, forKey: .alertTimeoutAction) ?? .allow
        denyUnsignedProcesses = try container.decodeIfPresent(Bool.self, forKey: .denyUnsignedProcesses) ?? true
        reportsTraffic = try container.decodeIfPresent(Bool.self, forKey: .reportsTraffic) ?? true
        includesLocalTraffic = try container.decodeIfPresent(Bool.self, forKey: .includesLocalTraffic) ?? false
        verifyServerNames = try container.decodeIfPresent(Bool.self, forKey: .verifyServerNames) ?? true
        hidesFromOtherUsers = try container.decodeIfPresent(Bool.self, forKey: .hidesFromOtherUsers) ?? false
        asksForNetworkTools = try container.decodeIfPresent(Bool.self, forKey: .asksForNetworkTools) ?? false
    }
}

/// Uzantının bir akış için uygulamadan beklediği karar.
public struct FlowDecision: Codable, Equatable, Sendable {
    public var flowID: UUID
    public var action: RuleAction
    /// Kullanıcı kalıcı bir kural oluşturduysa; uzantı kuralı anında listesine ekler (uygulama da belgeye yazar).
    public var rule: Rule?

    public init(flowID: UUID, action: RuleAction, rule: Rule? = nil) {
        self.flowID = flowID
        self.action = action
        self.rule = rule
    }
}

/// Uzantıdan uygulamaya giden olaylar.
public enum FilterEvent: Codable, Equatable, Sendable {
    /// Yeni akış ve verilen karar (ya da `pending`: uyarı bekliyor).
    case connection(ConnectionRecord)
    /// Akışın bayt sayıları güncellendi / kapandı.
    case traffic(flowID: UUID, bytesIn: Int64, bytesOut: Int64, closed: Bool)
    /// Saniyelik toplam.
    case sample(TrafficSample)
    /// Uzantı bir kuralı kullandı (lastUsed/useCount için).
    case ruleUsed(UUID, Date)
    /// Süresi dolan kurallar temizlendi.
    case rulesPruned([UUID])
}

/// Uzantının anlık durumu (uygulama bağlanınca ister).
public struct FilterStatus: Codable, Equatable, Sendable {
    public var isFiltering: Bool
    public var ruleCount: Int
    public var pendingFlowCount: Int
    public var startedAt: Date?
    public var version: String

    public init(isFiltering: Bool, ruleCount: Int, pendingFlowCount: Int, startedAt: Date?, version: String) {
        self.isFiltering = isFiltering
        self.ruleCount = ruleCount
        self.pendingFlowCount = pendingFlowCount
        self.startedAt = startedAt
        self.version = version
    }
}

/// Uygulamanın uzantıda çağırdığı yöntemler.
@objc public protocol ProviderXPC {
    func applyConfiguration(_ data: Data)
    func resolveFlow(_ data: Data)
    /// Kullanıcı uyarının sayacını durdurdu: akışın zaman aşımı iptal edilir (yanıtlanana dek bekler). Yük: akış kimliği (UUID JSON).
    func holdFlow(_ data: Data)
    func requestStatus(reply: @escaping (Data) -> Void)
    /// Uyarı kipinde bekleyen akışlar (uygulama yeniden bağlanınca yeniden gösterilir).
    func requestPendingFlows(reply: @escaping (Data) -> Void)
}

/// Uzantının uygulamada çağırdığı yöntemler.
@objc public protocol AppXPC {
    func flowNeedsDecision(_ data: Data)
    func filterEvents(_ data: Data)
}

/// Çok kullanıcılı Mac'te uzantının olay süzgeci: bağlantılarını gizleyen kullanıcıların kayıtları yalnızca kendi
/// Paravan'larına gider.
public enum UserPrivacy {
    public static func visible(_ event: FilterEvent, to appUser: String?, privateUsers: Set<String>) -> Bool {
        guard case .connection(let record) = event, let owner = record.user, privateUsers.contains(owner) else { return true }
        return owner == appUser
    }
}

extension FilterConfiguration {
    /// Kopya üzerinde değişiklik (yapıcıda olmayan alanlar için).
    public func with(_ change: (inout FilterConfiguration) -> Void) -> FilterConfiguration {
        var copy = self
        change(&copy)
        return copy
    }
}
