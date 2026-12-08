// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

/// Kurallar penceresinin kenar çubuğu bölümleri.
enum SidebarSection: Hashable, Identifiable {
    case overview
    case allRules, active, deny, recentChanges, recentlyUsed, temporary, unapproved, redundant, unused, factory
    /// Bakım: kimliği denetlenmeyen (yalnızca yol) kurallar ve diskteki programla kimliği uyuşmayanlar.
    case noIdentityCheck, identityMismatch
    case suggestions
    case networks
    /// Reklam engelleyici: engel listelerinin toplu sayfası.
    case adBlocker
    case monitor
    case profile(UUID)
    case blocklist(UUID)
    /// Yerel kural grubu.
    case folder(UUID)

    var id: String {
        switch self {
        case .overview: "overview"
        case .allRules: "allRules"
        case .active: "active"
        case .deny: "deny"
        case .recentChanges: "recentChanges"
        case .recentlyUsed: "recentlyUsed"
        case .temporary: "temporary"
        case .unapproved: "unapproved"
        case .redundant: "redundant"
        case .unused: "unused"
        case .noIdentityCheck: "noIdentityCheck"
        case .identityMismatch: "identityMismatch"
        case .factory: "factory"
        case .suggestions: "suggestions"
        case .networks: "networks"
        case .adBlocker: "adBlocker"
        case .monitor: "monitor"
        case .profile(let id): "profile:" + id.uuidString
        case .folder(let id): "folder:" + id.uuidString
        case .blocklist(let id): "blocklist:" + id.uuidString
        }
    }

    init?(id: String) {
        switch id {
        case "overview": self = .overview
        case "allRules": self = .allRules
        case "active": self = .active
        case "deny": self = .deny
        case "recentChanges": self = .recentChanges
        case "recentlyUsed": self = .recentlyUsed
        case "temporary": self = .temporary
        case "unapproved": self = .unapproved
        case "redundant": self = .redundant
        case "unused": self = .unused
        case "noIdentityCheck": self = .noIdentityCheck
        case "identityMismatch": self = .identityMismatch
        case "factory": self = .factory
        case "suggestions": self = .suggestions
        case "networks": self = .networks
        case "adBlocker": self = .adBlocker
        case "monitor": self = .monitor
        default:
            if id.hasPrefix("profile:"), let uuid = UUID(uuidString: String(id.dropFirst(8))) { self = .profile(uuid) }
            else if id.hasPrefix("blocklist:"), let uuid = UUID(uuidString: String(id.dropFirst(10))) { self = .blocklist(uuid) }
            else { return nil }
        }
    }

    /// Sabit (kimliksiz) bölümler, kenar çubuğu sırasıyla.
    static let ruleScopes: [SidebarSection] = [.allRules, .active, .deny, .recentChanges, .recentlyUsed, .temporary, .unapproved, .redundant, .unused, .noIdentityCheck, .identityMismatch, .factory]

    var titleKey: LKey {
        switch self {
        case .overview: .navOverview
        case .allRules: .scopeAllRules
        case .active: .scopeActive
        case .deny: .scopeDeny
        case .recentChanges: .scopeRecentChanges
        case .recentlyUsed: .scopeRecentlyUsed
        case .temporary: .scopeTemporary
        case .unapproved: .scopeUnapproved
        case .redundant: .scopeRedundant
        case .unused: .scopeUnused
        case .noIdentityCheck: .scopeNoIdentityCheck
        case .identityMismatch: .scopeIdentityMismatch
        case .factory: .scopeFactory
        case .suggestions: .scopeSuggestions
        case .networks: .navNetworks
        case .adBlocker: .navAdBlocker
        case .monitor: .navMonitor
        case .profile: .sidebarProfiles
        case .blocklist: .sidebarBlocklists
        case .folder: .sidebarFolders
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "square.grid.2x2.fill"
        case .allRules: "list.bullet.rectangle.fill"
        case .active: "checkmark.square.fill"
        case .deny: "xmark.square.fill"
        case .recentChanges: "clock.fill"
        case .recentlyUsed: "clock.badge.checkmark.fill"
        case .temporary: "hourglass"
        case .unapproved: "circle.inset.filled"
        case .redundant: "square.on.square.dashed"
        case .unused: "moon.zzz"
        case .noIdentityCheck: "shield.slash"
        case .identityMismatch: "person.crop.circle.badge.exclamationmark"
        case .factory: "lock.fill"
        case .suggestions: "lightbulb.fill"
        case .networks: "wifi"
        case .adBlocker: "shield.lefthalf.filled"
        case .monitor: "waveform.path.ecg.rectangle.fill"
        case .profile: "person.crop.circle"
        case .blocklist: "shield.lefthalf.filled"
        case .folder: "folder"
        }
    }

    var isRuleScope: Bool {
        switch self {
        case .monitor, .suggestions, .overview, .networks, .adBlocker: false
        default: true
        }
    }
}

/// Kurallar penceresi süzgeçleri; seçilenlerin hepsi uygulanır (yön ve karar çiftleri birbirini dışlar).
enum RuleFilter: String, CaseIterable, Identifiable, Hashable {
    case incoming, outgoing, allow, deny, ask, unapproved, temporary, priority, disabled, protected
    case active, macOSProcess, anyProcess, withOwner, nameDestination, addressDestination, localDestination, used

    var id: String { rawValue }

    func matches(_ rule: Rule) -> Bool {
        switch self {
        case .incoming: rule.direction != .outgoing
        case .outgoing: rule.direction != .incoming
        case .allow: rule.action == .allow
        case .deny: rule.action == .deny
        case .unapproved: !rule.isApproved
        case .temporary: rule.lifetime.isTemporary
        case .priority: rule.isPriority
        case .disabled: !rule.isEnabled
        case .protected: rule.isLocked
        case .ask: rule.action == .ask
        case .active: rule.isEnabled && !rule.isExpired()
        case .used: rule.useCount > 0
        case .macOSProcess: rule.process.isAnyAppleProcess || (rule.process.isAppleSystem && !rule.process.isAnyProcess)
        case .anyProcess: rule.process.isAnyProcess
        case .withOwner: rule.user != nil
        case .nameDestination: rule.remotes.contains { if case .domain = $0 { true } else if case .host = $0 { true } else { false } }
        case .addressDestination: rule.remotes.contains { if case .address = $0 { true } else if case .addressRange = $0 { true } else if case .addressSpan = $0 { true } else { false } }
        case .localDestination: rule.remotes.contains { $0 == .localNetwork || $0 == .broadcastMulticast || $0 == .broadcast || $0 == .multicast || $0 == .bonjour }
        }
    }

    var exclusiveWith: RuleFilter? {
        switch self {
        case .incoming: .outgoing
        case .outgoing: .incoming
        case .allow: .deny
        case .deny: .allow
        case .active: .disabled
        case .disabled: .active
        default: nil
        }
    }

    var titleKey: LKey {
        switch self {
        case .incoming: .filterIncoming
        case .outgoing: .filterOutgoing
        case .allow: .ruleAllow
        case .deny: .ruleDeny
        case .unapproved: .scopeUnapproved
        case .temporary: .scopeTemporary
        case .priority: .ruleMakePriority
        case .disabled: .ruleDisabledFilter
        case .protected: .scopeFactory
        case .ask: .ruleAsk
        case .active: .scopeActive
        case .used: .filterUsed
        case .macOSProcess: .filterMacOSProcess
        case .anyProcess: .filterAnyProcess
        case .withOwner: .filterWithOwner
        case .nameDestination: .filterNameDestination
        case .addressDestination: .filterAddressDestination
        case .localDestination: .filterLocalDestination
        }
    }
}

/// Kullanıcıya gösterilen kipli uyarı.
struct AlertItem: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var cancelTitle: String?
    var cancelAction: (() -> Void)?
    var isDestructive = false

    init(
        title: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil, cancelTitle: String? = nil,
        cancelAction: (() -> Void)? = nil, isDestructive: Bool = false
    ) {
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
        self.cancelTitle = cancelTitle
        self.cancelAction = cancelAction
        self.isDestructive = isDestructive
    }

    static func == (lhs: AlertItem, rhs: AlertItem) -> Bool { lhs.id == rhs.id }
}

/// Pencerenin altında kısa süre görünen bildirim.
struct Toast: Identifiable, Equatable {
    let id = UUID()
    var message: String
    var systemImage: String
}

/// Ağ uzantısının durumu.
enum ExtensionStatus: Equatable {
    /// Paket imzasız (ad-hoc) ya da uzantı paketlenmemiş: süzme bu derlemede yapılamaz, yalnızca gözlem.
    case unavailable(reason: ExtensionUnavailableReason)
    case notInstalled
    case activating
    /// macOS, Sistem Ayarları › Genel › Giriş Öğeleri ve Uzantılar'da onay bekliyor.
    case needsApproval
    /// Uzantı yüklü ama içerik süzgeci yapılandırması kapalı.
    case installedDisabled
    case running
    case failed(String)

    var isRunning: Bool { self == .running }

    /// Bu derlemede süzgeç kurulamıyor (ad-hoc imza, paketsiz çalışma).
    var isUnavailable: Bool {
        if case .unavailable = self { return true }
        return false
    }
}

enum ExtensionUnavailableReason: Equatable {
    case unsignedBuild
    case notBundled
    case notInApplications
}

/// İzleyicinin verisini kim sağlıyor?
enum MonitorMode: String, Equatable {
    /// Ağ uzantısından canlı akışlar (süzme etkin).
    case filter
    /// `lsof` + `nettop` örneklemesi (yalnızca gözlem; kurallar uygulanmaz).
    case sampling
    case off
}

/// Uygulama güncelleme denetiminin durumu.
enum AppUpdateState: Equatable {
    case idle
    case checking
    case available(AppRelease)
    case upToDate
    case failed(String)
}

/// Uygulama içi indirme ve SHA-256 + Ed25519 doğrulamasının durumu.
enum UpdateDownloadState: Equatable {
    case idle
    case downloading
    case verified(VerifiedUpdateResult)
    case failed(String)
}

/// Düzenleme kilidi (Güvenlik ayarı).
enum EditingLock: Equatable {
    case unlocked
    case locked
    /// Bu oturum için açık; uygulama kapanınca yeniden kilitlenir.
    case unlockedUntilQuit
}

/// Durum menüsündeki simgenin durumu (tek gerçek: model).
struct StatusIconState: Equatable {
    var filterEnabled: Bool
    var operationMode: OperationMode
    var recentlyBlocked: Bool
    var inactive: Bool
}

enum WindowID {
    static let main = "main"
    static let monitor = "monitor"
    static let about = "about"
    static let log = "log"
    static let controlCenter = "controlCenter"
}

enum AppLinks {
    static let website = URL(string: "https://babadogan.net")!
    static let appleNetworkExtensionDocs = URL(string: "https://developer.apple.com/documentation/networkextension/content-filter-providers")!
    static var repository: URL { URL(string: "https://github.com/\(AppInfo.repository)")! }
    static var releases: URL { URL(string: "https://github.com/\(AppInfo.repository)/releases")! }
    static var manual: URL { URL(string: "https://github.com/\(AppInfo.repository)#readme")! }
}

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1" }
    /// GitHub deposu ("sahip/ad"); tek kaynağı Info.plist'teki ParavanRepository anahtarıdır.
    static var repository: String {
        Bundle.main.object(forInfoDictionaryKey: "ParavanRepository") as? String ?? "berkbb/paravan"
    }
    static var currentYear: String { String(Calendar.current.component(.year, from: .now)) }
    static var architecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }
    /// Uygulamayı imzalayan takım; ad-hoc imzada nil. Uzantının mach hizmet adı ve XPC bağlantısı buna bağlıdır.
    /// Bir kez okunur: her çağrıda paketin tam doğrulaması yinelenmez.
    static let teamIdentifier: String? = CodeSignature.info(path: Bundle.main.bundlePath)?.teamIdentifier
}

/// Çoklu kural düzenlemede istenen değişiklikler (nil: olduğu gibi kalır).
struct BulkRuleChange: Equatable {
    enum ProfileChoice: Hashable { case all, profile(UUID) }
    var action: RuleAction?
    var direction: ConnectionDirection?
    var lifetime: RuleLifetime?
    var profile: ProfileChoice?
    var identityLevel: IdentityLevel?
    var enabled: Bool?
    var priority: Bool?
    var notifies: Bool?
    var sound: Bool?
    var appendNote = ""

    var isEmpty: Bool { self == BulkRuleChange() }

    /// Değişiklikleri bir kurala uygular (fabrika kuralları değişmez; çağıran süzer).
    func apply(to rule: inout Rule, now: Date = Date()) {
        if let action { rule.action = action }
        if let direction { rule.direction = direction }
        if let lifetime, lifetime != rule.lifetime {
            rule.lifetime = lifetime
            rule.expiresAt = lifetime.expiry(from: now)
            // Oturum süresi bu andan sayılır: Mac açılmadan önce oluşturulmuş kural bir sonraki açılışta hemen silinmesin.
            if lifetime.isSession { rule.createdAt = PreciseDate.rounded(now) }
        }
        switch profile {
        case .all: rule.profileID = nil
        case .profile(let id): rule.profileID = id
        case nil: break
        }
        if let identityLevel, rule.identityLevel != .folder { rule.identityLevel = identityLevel }
        if let enabled { rule.isEnabled = enabled }
        if let priority { rule.isPriority = priority }
        if let notifies { rule.notifiesOnMatch = notifies }
        if let sound { rule.playsSoundOnMatch = sound }
        let note = appendNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { rule.notes = rule.notes.isEmpty ? note : rule.notes + "\n" + note }
        rule.modifiedAt = PreciseDate.rounded(now)
    }
}

/// Açılışta kural dosyasında görülen sorun; `keptAs`: okunamayan (ya da kısmen okunan) dosyanın saklanan kopyasının adı.
enum DocumentLoadProblem: Equatable {
    /// Dosya da önceki kopyası da okunamadı: fabrika kurallarıyla açıldı.
    case unreadable(keptAs: String?)
    /// Dosya okunamadı, önceki kopya yüklendi.
    case usedPreviousCopy(keptAs: String?)
    /// Belge okundu ama bazı kuralları çözülemedi ve atlandı.
    case skippedRules(Int, keptAs: String?)
}

/// İçe aktarılmayı bekleyen kurallar (birleştirme yolu sorulurken).
struct PendingImport: Equatable {
    var rules: [Rule]
    var profiles: [Profile]
    var folders: [RuleFolder] = []
    var skipped: Int
    /// İçe aktarma sırasında seçili olan yerel grup: içe aktarılan kurallar oraya konur.
    var targetFolderID: UUID?
}

/// Control Center'daki sayaç kutuları; kullanıcı seçer ve sıralar.
enum ControlCenterWidget: String, CaseIterable, Identifiable {
    case openConnections, denied24h, blocked24h, traffic24h, sent24h, received24h, trafficRate, suggestions, unapprovedRules, trafficRatio, rateMeters

    var id: String { rawValue }

    static let defaults: [ControlCenterWidget] = [.openConnections, .denied24h, .suggestions]
}
