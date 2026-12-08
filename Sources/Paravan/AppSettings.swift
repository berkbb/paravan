// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import Observation
import ParavanCore
import SwiftUI

/// Açık, koyu veya sistemi izleyen (otomatik) görünüm.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .system: .appearanceSystem
        case .light: .appearanceLight
        case .dark: .appearanceDark
        }
    }

    var systemImage: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Menü çubuğu simgesinin biçimi.
enum StatusIconStyle: String, CaseIterable, Identifiable {
    /// Yalnızca kalkan simgesi.
    case plain
    /// Tek renkli trafik çubukları.
    case monochromeBars
    /// Renkli (gönderilen mor, alınan mavi) trafik çubukları.
    case coloredBars

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .plain: .statusIconPlain
        case .monochromeBars: .statusIconMonochrome
        case .coloredBars: .statusIconColored
        }
    }
}

/// Menü çubuğunda sayısal hız gösterimi.
enum StatusRateStyle: String, CaseIterable, Identifiable {
    case off, monochrome, colored

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .off: .optionOff
        case .monochrome: .statusRatesMonochrome
        case .colored: .statusRatesColored
        }
    }
}

/// Hız birimi.
enum TrafficUnit: String, CaseIterable, Identifiable {
    case bytes, bits

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .bytes: .unitBytesPerSecond
        case .bits: .unitBitsPerSecond
        }
    }
}

/// Ağ izleyicinin ana görünümü.
/// İzleyicinin sol sütunundaki gruplama: süreç, sunucu (alan adı) ya da ülke.
enum MonitorGrouping: String, CaseIterable, Identifiable {
    case process, server, country, category

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .process: .groupByProcess
        case .server: .groupByServer
        case .country: .groupByCountry
        case .category: .groupByCategory
        }
    }

    var systemImage: String {
        switch self {
        case .process: "app.badge"
        case .server: "server.rack"
        case .country: "flag"
        case .category: "square.grid.3x3"
        }
    }
}

/// Sol sütunun sıralaması.
enum MonitorSorting: String, CaseIterable, Identifiable {
    case activity, name, traffic, sent, received, denied

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .denied: .sortByDenied
        case .activity: .sortByActivity
        case .name: .sortByName
        case .traffic: .sortByTraffic
        case .sent: .sortBySent
        case .received: .sortByReceived
        }
    }

    var systemImage: String {
        switch self {
        case .activity: "dot.radiowaves.left.and.right"
        case .name: "textformat.abc"
        case .traffic: "arrow.up.arrow.down"
        case .sent: "arrow.up.right"
        case .received: "arrow.down.left"
        case .denied: "xmark.octagon"
        }
    }
}

/// Trafik grafiğinin biçimi: yumuşak alan eğrisi ya da aynalı dikey çubuklar.
enum TrafficGraphShape: String, CaseIterable, Identifiable {
    case area, bars

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .area: .graphShapeArea
        case .bars: .graphShapeBars
        }
    }
}

/// İzleyici satırlarında trafiğin gösterimi.
enum RowMeterStyle: String, CaseIterable, Identifiable {
    /// Gönderilen ve alınan ayrı.
    case sentReceived
    /// Toplam.
    case total
    /// Gönderilen/alınan çubuğu (logaritmik ölçek) ve toplam.
    case bar

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .sentReceived: .rowMeterSentReceived
        case .total: .rowMeterTotal
        case .bar: .rowMeterBar
        }
    }
}

enum MonitorViewMode: String, CaseIterable, Identifiable {
    case list, chart, map, listening, devices, flows, log

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .list: .monitorViewList
        case .chart: .monitorViewChart
        case .map: .monitorViewMap
        case .listening: .monitorViewListening
        case .devices: .monitorViewDevices
        case .flows: .monitorViewFlows
        case .log: .monitorViewLog
        }
    }

    var systemImage: String {
        switch self {
        case .list: "list.bullet"
        case .chart: "chart.bar.xaxis"
        case .map: "map"
        case .listening: "ear"
        case .devices: "laptopcomputer.and.iphone"
        case .flows: "arrow.triangle.branch"
        case .log: "list.bullet.rectangle"
        }
    }
}

/// Uyarıdaki ayrıntı düzeyi.
enum AlertDetailLevel: String, CaseIterable, Identifiable {
    case standard, ports, portsAndProtocol

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .standard: .alertDetailDefault
        case .ports: .alertDetailPorts
        case .portsAndProtocol: .alertDetailPortsProtocol
        }
    }
}

/// Uygulama girişinde uygulamanın kendisi mi, yalnızca durum menüsü mü açılsın?
enum LaunchBehavior: String, CaseIterable, Identifiable {
    case window, statusMenuOnly

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .window: .launchShowWindow
        case .statusMenuOnly: .launchStatusMenuOnly
        }
    }
}

/// Klavye kısayolu verisi (UserDefaults için Codable ve Sendable).
struct KeyboardShortcutData: Codable, Equatable, Sendable {
    var key: String
    var command: Bool
    var shift: Bool
    var option: Bool
    var control: Bool

    init(key: String, command: Bool = true, shift: Bool = false, option: Bool = false, control: Bool = false) {
        self.key = key
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    var keyEquivalent: KeyEquivalent {
        guard let char = key.lowercased().first else { return KeyEquivalent("?") }
        return KeyEquivalent(char)
    }

    var eventModifiers: EventModifiers {
        var mods: EventModifiers = []
        if command { mods.insert(.command) }
        if shift { mods.insert(.shift) }
        if option { mods.insert(.option) }
        if control { mods.insert(.control) }
        return mods
    }

    var displayString: String {
        var str = ""
        if control { str += "⌃" }
        if option { str += "⌥" }
        if shift { str += "⇧" }
        if command { str += "⌘" }
        return str + key.uppercased()
    }
}

/// Kullanıcı tarafından özelleştirilebilen eylemler.
enum ShortcutAction: String, CaseIterable, Identifiable, Sendable {
    case showRules, showMonitor, newRule, showLog, toggleFilter

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .showRules: .shortcutShowRules
        case .showMonitor: .shortcutShowMonitor
        case .newRule: .shortcutNewRule
        case .showLog: .menuShowLog
        case .toggleFilter: .shortcutToggleFilter
        }
    }

    var defaultShortcut: KeyboardShortcutData {
        switch self {
        case .showRules: KeyboardShortcutData(key: "R", command: true, shift: true)
        case .showMonitor: KeyboardShortcutData(key: "M", command: true, option: true, control: true)
        case .newRule: KeyboardShortcutData(key: "N", command: true)
        case .showLog: KeyboardShortcutData(key: "L", command: true, option: true)
        case .toggleFilter: KeyboardShortcutData(key: "F", command: true, shift: true, option: true)
        }
    }
}

/// Bir programın kod imzası değişince ne yapılacağı.
enum SignatureChangeResponse: String, CaseIterable, Identifiable {
    /// Yüzen panelde sor: yeni imzaya güven (kurallar taşınır) ya da reddet.
    case ask
    /// Onaylanmamış, öncelikli reddetme kuralı oluştur.
    case deny
    /// Yalnızca günlük, liste ve bildirim.
    case report

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .ask: .signatureResponseAsk
        case .deny: .signatureResponseDeny
        case .report: .signatureResponseReport
        }
    }
}

/// İzleyicide gizlenen süreç: eşleme anahtarı ve ayarlarda gösterilen ad.
struct HiddenProcess: Codable, Hashable, Identifiable, Sendable {
    var id: String { key }
    var key: String
    var name: String
}

/// Kullanıcı tercihleri (UserDefaults) ve yerelleştirilmiş metinler için tek kaynak.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private enum Key {
        static let language = "language"
        static let appearance = "appearance"
        static let checkUpdatesAtLaunch = "checkUpdatesAtLaunch"
        static let updateConsentAsked = "updateConsentAsked"
        static let launchAtLogin = "launchAtLogin"
        static let launchBehavior = "launchBehavior"
        static let customShortcuts = "customShortcuts"
        // Genel
        static let filterEnabled = "filterEnabled"
        static let operationMode = "operationMode"
        // Durum menüsü
        static let showMenuBarIcon = "showMenuBarIcon"
        static let statusIconStyle = "statusIconStyle"
        static let statusRateStyle = "statusRateStyle"
        static let statusFlashBlocked = "statusFlashBlocked"
        static let statusShowSilentMode = "statusShowSilentMode"
        static let statusInactivityWarning = "statusInactivityWarning"
        // Uyarı
        static let alertDetailLevel = "alertDetailLevel"
        static let alertLifetime = "alertLifetime"
        static let alertRemoteScope = "alertRemoteScope"
        static let alertPortScope = "alertPortScope"
        static let alertAutoConfirm = "alertAutoConfirm"
        static let alertAutoConfirmAction = "alertAutoConfirmAction"
        static let alertAutoConfirmSeconds = "alertAutoConfirmSeconds"
        static let alertConfirmWithReturn = "alertConfirmWithReturn"
        static let alertDenyWarningsDismissed = "alertDenyWarningsDismissed"
        static let alertMinimized = "alertMinimized"
        // İzleyici
        static let monitorIncludeLocal = "monitorIncludeLocal"
        static let monitorCapacity = "monitorCapacity"
        static let monitorColoredGraph = "monitorColoredGraph"
        static let controlCenterWidgets = "controlCenterWidgets"
        static let controlCenterWideWidgets = "controlCenterWideWidgets"
        static let monitorSamplingInterval = "monitorSamplingInterval"
        static let monitorTimeRange = "monitorTimeRange"
        static let monitorViewMode = "monitorViewMode"
        static let monitorGrouping = "monitorGrouping"
        static let monitorSorting = "monitorSorting"
        static let monitorFloatOnTop = "monitorFloatOnTop"
        static let monitorAutoLocation = "monitorAutoLocation"
        static let geoAutoUpdate = "geoAutoUpdate"
        static let geoLastChecked = "geoLastChecked"
        static let geoCityEnabled = "geoCityEnabled"
        static let geoASNEnabled = "geoASNEnabled"
        static let geoASNLastChecked = "geoASNLastChecked"
        static let monitorReverseDNS = "monitorReverseDNS"
        static let monitorFavorites = "monitorFavorites"
        static let notifyFlagged = "notifyFlagged"
        static let notifyFavorites = "notifyFavorites"
        static let notifyProcessTrafficMB = "notifyProcessTrafficMB"
        static let notifyRateMBps = "notifyRateMBps"
        static let webhookEnabled = "webhookEnabled"
        static let webhookURL = "webhookURL"
        static let flowCollectorEnabled = "flowCollectorEnabled"
        static let flowCollectorPort = "flowCollectorPort"
        static let ipfixExportEnabled = "ipfixExportEnabled"
        static let ipfixExportHost = "ipfixExportHost"
        static let ipfixExportPort = "ipfixExportPort"
        static let securityAdminForGlobalRules = "securityAdminForGlobalRules"
        static let monitorShowOtherUsers = "monitorShowOtherUsers"
        static let monitorShowNetworkExtensions = "monitorShowNetworkExtensions"
        static let securityBlockSimulatedInput = "securityBlockSimulatedInput"
        static let appUpdateLastChecked = "appUpdateLastChecked"
        static let updateIncludePrereleases = "updateIncludePrereleases"
        static let rulesShowDisabled = "rulesShowDisabled"
        static let soundRulesEnabled = "soundRulesEnabled"
        static let monitorTreeView = "monitorTreeView"
        static let ccDeniedCollapsed = "ccDeniedCollapsed"
        static let alertCorner = "alertCorner"
        static let lockAllowsProfileSwitching = "lockAllowsProfileSwitching"
        static let lockCoversSettings = "lockCoversSettings"
        static let lockCoversCommandLine = "lockCoversCommandLine"
        static let monitorTreeShape = "monitorTreeShape"
        static let monitorAutoSort = "monitorAutoSort"
        static let monitorRowMeter = "monitorRowMeter"
        static let logNewestAtBottom = "logNewestAtBottom"
        static let mapManualLocation = "mapManualLocation"
        static let mapManualLocationName = "mapManualLocationName"
        static let trafficGraphShape = "trafficGraphShape"
        static let notificationsMuted = "notificationsMuted"
        static let privacyHideFromOtherUsers = "privacyHideFromOtherUsers"
        static let geoCityLastChecked = "geoCityLastChecked"
        static let monitorHiddenProcesses = "monitorHiddenProcesses"
        static let monitorShowHidden = "monitorShowHidden"
        static let monitorPersistHistory = "monitorPersistHistory"
        static let monitorHistoryDays = "monitorHistoryDays"
        // Güvenlik
        static let securityLockEditing = "securityLockEditing"
        static let securityDenyUnsigned = "securityDenyUnsigned"
        static let securityVerifyServerNames = "securityVerifyServerNames"
        static let securityAskNetworkTools = "securityAskNetworkTools"
        static let signatureChangeResponse = "signatureChangeResponse"
        static let setupCompleted = "setupCompleted"
        static let pfEnabled = "pfEnabled"
        static let pfToken = "pfToken"
        static let pfAppliedAt = "pfAppliedAt"
        static let pfAppliedKey = "pfAppliedKey"
        // DNS
        static let dnsEncryption = "dnsEncryption"
        // Bildirimler
        static let notifySilentModeConnections = "notifySilentModeConnections"
        static let notifyAlertTimeout = "notifyAlertTimeout"
        static let notifyBlocklistUpdates = "notifyBlocklistUpdates"
        static let notifyBlocklistFailures = "notifyBlocklistFailures"
        static let notifyProfileSwitch = "notifyProfileSwitch"
        static let notifySignatureChanges = "notifySignatureChanges"
        static let notifyRuleMatches = "notifyRuleMatches"
        // Gelişmiş
        static let markNewRulesUnapproved = "markNewRulesUnapproved"
        static let markBlocklistEntriesUnapproved = "markBlocklistEntriesUnapproved"
        static let approveOnSelection = "approveOnSelection"
        static let trafficUnit = "trafficUnit"
        static let extraLocalRanges = "extraLocalRanges"
        static let lastSelectedSection = "lastSelectedSection"
        static let operationModeBeforeProfile = "operationModeBeforeProfile"
        static let automaticProfileID = ProfileSwitching.automaticProfileKey
        static let all = [
            operationModeBeforeProfile, automaticProfileID,
            language, appearance, checkUpdatesAtLaunch, updateConsentAsked, launchAtLogin, launchBehavior, customShortcuts,
            filterEnabled, operationMode, showMenuBarIcon, statusIconStyle, statusRateStyle, statusFlashBlocked,
            statusShowSilentMode, statusInactivityWarning, alertDetailLevel, alertLifetime, alertRemoteScope, alertPortScope,
            alertAutoConfirm, alertAutoConfirmAction, alertAutoConfirmSeconds, alertConfirmWithReturn, alertDenyWarningsDismissed,
            monitorIncludeLocal, monitorCapacity, monitorColoredGraph, monitorSamplingInterval, monitorTimeRange, monitorViewMode, monitorGrouping, monitorSorting, monitorFloatOnTop,
            monitorAutoLocation, geoAutoUpdate, geoLastChecked, geoCityEnabled, geoCityLastChecked, geoASNEnabled, geoASNLastChecked, monitorReverseDNS, monitorFavorites, notifyFlagged, notifyFavorites,
            notifyProcessTrafficMB, notifyRateMBps, webhookEnabled, webhookURL, flowCollectorEnabled, flowCollectorPort, ipfixExportEnabled, ipfixExportHost, ipfixExportPort, securityAdminForGlobalRules, monitorShowOtherUsers, monitorShowNetworkExtensions, securityBlockSimulatedInput, appUpdateLastChecked, updateIncludePrereleases, rulesShowDisabled, soundRulesEnabled, monitorTreeView, ccDeniedCollapsed, alertCorner, lockAllowsProfileSwitching, lockCoversSettings, lockCoversCommandLine, monitorTreeShape, monitorAutoSort, monitorRowMeter, logNewestAtBottom, mapManualLocation, mapManualLocationName, trafficGraphShape, notificationsMuted,
            privacyHideFromOtherUsers,
            securityLockEditing, securityDenyUnsigned, securityVerifyServerNames, securityAskNetworkTools, dnsEncryption, notifySilentModeConnections,
            notifyAlertTimeout, notifyBlocklistUpdates, notifyBlocklistFailures, notifyProfileSwitch, markNewRulesUnapproved,
            markBlocklistEntriesUnapproved, approveOnSelection, trafficUnit, extraLocalRanges, lastSelectedSection,
            alertMinimized, monitorHiddenProcesses, monitorShowHidden, monitorPersistHistory, monitorHistoryDays,
            signatureChangeResponse, setupCompleted, notifySignatureChanges, notifyRuleMatches, controlCenterWidgets, controlCenterWideWidgets,
        ]
    }

    @ObservationIgnored private(set) var defaults: UserDefaults
    @ObservationIgnored let strings: StringTable

    var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Key.language)
            applySystemLanguage()
        }
    }
    var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Key.appearance)
            applyAppearance()
        }
    }
    /// Açılışta GitHub'a bağlanmak kullanıcının iznine bağlıdır; varsayılan kapalıdır.
    var checkUpdatesAtLaunch: Bool { didSet { defaults.set(checkUpdatesAtLaunch, forKey: Key.checkUpdatesAtLaunch) } }
    var updateConsentAsked: Bool { didSet { defaults.set(updateConsentAsked, forKey: Key.updateConsentAsked) } }
    var launchAtLogin: Bool { didSet { defaults.set(launchAtLogin, forKey: Key.launchAtLogin) } }
    var launchBehavior: LaunchBehavior { didSet { defaults.set(launchBehavior.rawValue, forKey: Key.launchBehavior) } }
    var customShortcuts: [String: KeyboardShortcutData] {
        didSet { if let data = try? JSONEncoder().encode(customShortcuts) { defaults.set(data, forKey: Key.customShortcuts) } }
    }

    // MARK: Genel
    var filterEnabled: Bool { didSet { defaults.set(filterEnabled, forKey: Key.filterEnabled) } }
    var operationMode: OperationMode { didSet { defaults.set(operationMode.rawValue, forKey: Key.operationMode) } }
    /// Kendi çalışma kipi olan bir profil etkinleşmeden önceki kip; profil bırakılınca geri dönülür (nil: saklanan yok).
    var operationModeBeforeProfile: OperationMode? {
        didSet { defaults.set(operationModeBeforeProfile?.rawValue, forKey: Key.operationModeBeforeProfile) }
    }
    /// Ağa göre değişimin kendiliğinden etkinleştirdiği profil (nil: etkin profil elle seçildi ya da profil yok). Etkin
    /// profil bu kimlikte değilse elle seçilmiştir; eski kurulumlarda anahtar yoktur, profil elle seçilmiş sayılır.
    var automaticProfileID: UUID? {
        didSet { defaults.set(automaticProfileID?.uuidString, forKey: Key.automaticProfileID) }
    }
    /// Testler için: zorunlu tutulan anahtarları taklit eder (nil: `UserDefaults.objectIsForced`).
    @ObservationIgnored var forcedOverride: ((String) -> Bool)?

    /// Anahtar bir yapılandırma profiliyle (yönetilen tercihler) zorunlu tutuluyor mu?
    func isForced(_ key: String) -> Bool { forcedOverride?(key) ?? defaults.objectIsForced(forKey: key) }

    // MARK: Durum menüsü
    var showMenuBarIcon: Bool { didSet { defaults.set(showMenuBarIcon, forKey: Key.showMenuBarIcon) } }
    var statusIconStyle: StatusIconStyle { didSet { defaults.set(statusIconStyle.rawValue, forKey: Key.statusIconStyle) } }
    var statusRateStyle: StatusRateStyle { didSet { defaults.set(statusRateStyle.rawValue, forKey: Key.statusRateStyle) } }
    var statusFlashBlocked: Bool { didSet { defaults.set(statusFlashBlocked, forKey: Key.statusFlashBlocked) } }
    var statusShowSilentMode: Bool { didSet { defaults.set(statusShowSilentMode, forKey: Key.statusShowSilentMode) } }
    var statusInactivityWarning: Bool { didSet { defaults.set(statusInactivityWarning, forKey: Key.statusInactivityWarning) } }

    // MARK: Uyarı
    var alertDetailLevel: AlertDetailLevel { didSet { defaults.set(alertDetailLevel.rawValue, forKey: Key.alertDetailLevel) } }
    var alertLifetime: RuleLifetime { didSet { defaults.set(alertLifetime.rawValue, forKey: Key.alertLifetime) } }
    var alertRemoteScope: RuleTemplate.RemoteScope { didSet { defaults.set(alertRemoteScope.rawValue, forKey: Key.alertRemoteScope) } }
    var alertPortScope: RuleTemplate.PortScope { didSet { defaults.set(alertPortScope.rawValue, forKey: Key.alertPortScope) } }
    var alertAutoConfirm: Bool { didSet { defaults.set(alertAutoConfirm, forKey: Key.alertAutoConfirm) } }
    var alertAutoConfirmAction: RuleAction { didSet { defaults.set(alertAutoConfirmAction.rawValue, forKey: Key.alertAutoConfirmAction) } }
    var alertAutoConfirmSeconds: Int { didSet { defaults.set(alertAutoConfirmSeconds, forKey: Key.alertAutoConfirmSeconds) } }
    var alertConfirmWithReturn: Bool { didSet { defaults.set(alertConfirmWithReturn, forKey: Key.alertConfirmWithReturn) } }
    /// "Reddetmenin sonuçları" uyarısını bir daha gösterme denilen süreç anahtarları.
    var alertDenyWarningsDismissed: [String] { didSet { defaults.set(alertDenyWarningsDismissed, forKey: Key.alertDenyWarningsDismissed) } }
    /// Uyarı yalnızca İzin Ver / Reddet ile küçük açılır; seçenekler için genişletilir.
    var alertMinimized: Bool { didSet { defaults.set(alertMinimized, forKey: Key.alertMinimized) } }

    // MARK: İzleyici
    var monitorIncludeLocal: Bool { didSet { defaults.set(monitorIncludeLocal, forKey: Key.monitorIncludeLocal) } }
    var monitorCapacity: Int { didSet { defaults.set(monitorCapacity, forKey: Key.monitorCapacity) } }
    var monitorColoredGraph: Bool { didSet { defaults.set(monitorColoredGraph, forKey: Key.monitorColoredGraph) } }
    /// Control Center sayaç kutuları (sırayla, `ControlCenterWidget` ham değerleri).
    var controlCenterWidgets: [String] { didSet { defaults.set(controlCenterWidgets, forKey: Key.controlCenterWidgets) } }
    /// İki sütun kaplayan kutular.
    var controlCenterWideWidgets: [String] { didSet { defaults.set(controlCenterWideWidgets, forKey: Key.controlCenterWideWidgets) } }
    /// Örnekleme kipinde `lsof`/`nettop` aralığı (saniye).
    var monitorSamplingInterval: Int { didSet { defaults.set(monitorSamplingInterval, forKey: Key.monitorSamplingInterval) } }
    var monitorTimeRange: TimeRange { didSet { defaults.set(monitorTimeRange.rawValue, forKey: Key.monitorTimeRange) } }
    var monitorViewMode: MonitorViewMode { didSet { defaults.set(monitorViewMode.rawValue, forKey: Key.monitorViewMode) } }
    var monitorGrouping: MonitorGrouping { didSet { defaults.set(monitorGrouping.rawValue, forKey: Key.monitorGrouping) } }
    var monitorSorting: MonitorSorting { didSet { defaults.set(monitorSorting.rawValue, forKey: Key.monitorSorting) } }
    /// İzleyici penceresi öteki pencerelerin üstünde kalsın.
    var monitorFloatOnTop: Bool { didSet { defaults.set(monitorFloatOnTop, forKey: Key.monitorFloatOnTop) } }
    /// Haritadaki konumum Konum Servisleri'nden alınsın (izin ister); kapalıysa bölge ayarının ülkesi kullanılır.
    var monitorAutoLocation: Bool { didSet { defaults.set(monitorAutoLocation, forKey: Key.monitorAutoLocation) } }
    /// Coğrafi konum verisi (RIR istatistikleri) ayda bir kendiliğinden yenilensin.
    var geoAutoUpdate: Bool { didSet { defaults.set(geoAutoUpdate, forKey: Key.geoAutoUpdate) } }
    var geoLastChecked: Date? { didSet { defaults.set(geoLastChecked, forKey: Key.geoLastChecked) } }
    /// Şehir düzeyinde konum (isteğe bağlı, ~85 MB indirme); varsayılan kapalıdır.
    var geoCityEnabled: Bool { didSet { defaults.set(geoCityEnabled, forKey: Key.geoCityEnabled) } }
    /// Kurum (ASN) verisi: DB-IP ASN Lite indirilip bu Mac'te çevrilir.
    var geoASNEnabled: Bool { didSet { defaults.set(geoASNEnabled, forKey: Key.geoASNEnabled) } }
    var geoASNLastChecked: Date? { didSet { defaults.set(geoASNLastChecked, forKey: Key.geoASNLastChecked) } }
    /// Ters DNS adları (PTR sorgusu sistemin DNS sunucusuna gider).
    var monitorReverseDNS: Bool { didSet { defaults.set(monitorReverseDNS, forKey: Key.monitorReverseDNS) } }
    /// Sık kullanılanlar: "p:<süreç anahtarı>" ve "d:<alan adı>".
    var monitorFavorites: [String] { didSet { defaults.set(monitorFavorites, forKey: Key.monitorFavorites) } }
    var notifyFlagged: Bool { didSet { defaults.set(notifyFlagged, forKey: Key.notifyFlagged) } }
    var notifyFavorites: Bool { didSet { defaults.set(notifyFavorites, forKey: Key.notifyFavorites) } }
    /// Bir sürecin 10 dakikadaki trafiği bu kadar MB'ı aşınca bildirim (0: kapalı).
    var notifyProcessTrafficMB: Int { didSet { defaults.set(notifyProcessTrafficMB, forKey: Key.notifyProcessTrafficMB) } }
    /// Toplam hız bu kadar MB/s'yi aşınca bildirim (0: kapalı).
    var notifyRateMBps: Int { didSet { defaults.set(notifyRateMBps, forKey: Key.notifyRateMBps) } }
    /// Bildirimler ayrıca bu https adresine JSON olarak gönderilir (varsayılan kapalı).
    var webhookEnabled: Bool { didSet { defaults.set(webhookEnabled, forKey: Key.webhookEnabled) } }
    var webhookURL: String { didSet { defaults.set(webhookURL, forKey: Key.webhookURL) } }
    /// IPFIX / NetFlow toplayıcı (yönlendiricinin dışa aktardığı akışlar); varsayılan kapalı.
    var flowCollectorEnabled: Bool { didSet { defaults.set(flowCollectorEnabled, forKey: Key.flowCollectorEnabled) } }
    var flowCollectorPort: Int { didSet { defaults.set(flowCollectorPort, forKey: Key.flowCollectorPort) } }
    /// Bağlantılar (süreç bilgisiyle) bu toplayıcıya IPFIX olarak gönderilir; varsayılan kapalı.
    var ipfixExportEnabled: Bool { didSet { defaults.set(ipfixExportEnabled, forKey: Key.ipfixExportEnabled) } }
    var ipfixExportHost: String { didSet { defaults.set(ipfixExportHost, forKey: Key.ipfixExportHost) } }
    var ipfixExportPort: Int { didSet { defaults.set(ipfixExportPort, forKey: Key.ipfixExportPort) } }
    /// Herkesi ya da sistemi etkileyen kurallar için yönetici kimliği istenir (çok kullanıcılı Mac).
    var securityAdminForGlobalRules: Bool { didSet { defaults.set(securityAdminForGlobalRules, forKey: Key.securityAdminForGlobalRules) } }
    /// İzleyicide başka kullanıcıların süreçlerinin bağlantıları da gösterilir.
    var monitorShowOtherUsers: Bool { didSet { defaults.set(monitorShowOtherUsers, forKey: Key.monitorShowOtherUsers) } }
    /// Ağ sistem uzantılarının (VPN …) bağlantıları gösterilir; kapalıyken aynı trafik iki kez görünmez.
    var monitorShowNetworkExtensions: Bool { didSet { defaults.set(monitorShowNetworkExtensions, forKey: Key.monitorShowNetworkExtensions) } }
    /// Uyarıdaki düğmelere başka bir programın ürettiği tıklama ve tuşlar yok sayılır.
    var securityBlockSimulatedInput: Bool { didSet { defaults.set(securityBlockSimulatedInput, forKey: Key.securityBlockSimulatedInput) } }
    var appUpdateLastChecked: Date? { didSet { defaults.set(appUpdateLastChecked, forKey: Key.appUpdateLastChecked) } }
    /// Ön sürümler (beta) de önerilir.
    var updateIncludePrereleases: Bool { didSet { defaults.set(updateIncludePrereleases, forKey: Key.updateIncludePrereleases) } }
    /// Kural listelerinde kapalı kurallar da gösterilir.
    var rulesShowDisabled: Bool { didSet { defaults.set(rulesShowDisabled, forKey: Key.rulesShowDisabled) } }
    /// Ses çalan kurallar için genel anahtar.
    var soundRulesEnabled: Bool { didSet { defaults.set(soundRulesEnabled, forKey: Key.soundRulesEnabled) } }
    /// İzleyicide bağlantılar alan adına göre ağaç olarak gösterilir.
    var monitorTreeView: Bool { didSet { defaults.set(monitorTreeView, forKey: Key.monitorTreeView) } }
    /// Control Center'da son reddedilenler listesi katlı mı?
    var ccDeniedCollapsed: Bool { didSet { defaults.set(ccDeniedCollapsed, forKey: Key.ccDeniedCollapsed) } }
    /// Küçültülmüş uyarının ekran köşesi.
    var alertCorner: ScreenCorner { didSet { defaults.set(alertCorner.rawValue, forKey: Key.alertCorner) } }
    /// Kilitliyken profil elle değiştirilebilir mi?
    var lockAllowsProfileSwitching: Bool { didSet { defaults.set(lockAllowsProfileSwitching, forKey: Key.lockAllowsProfileSwitching) } }
    /// Kilit ayarları da kapsar mı (kapalıysa ayarlar kilitliyken de değişir; Güvenlik bölmesi her zaman korunur)?
    var lockCoversSettings: Bool { didSet { defaults.set(lockCoversSettings, forKey: Key.lockCoversSettings) } }
    /// Kilitliyken `paravan-cli` yazamasın mı?
    var lockCoversCommandLine: Bool { didSet { defaults.set(lockCoversCommandLine, forKey: Key.lockCoversCommandLine) } }
    /// İzleyici ağacının biçimi.
    var monitorTreeShape: MonitorTreeShape { didSet { defaults.set(monitorTreeShape.rawValue, forKey: Key.monitorTreeShape) } }
    /// Ret süzgecinde ret sayısına, grafik seçiminde trafiğe göre geçici sıralama (süzgeç kalkınca eski sıralama döner).
    var monitorAutoSort: Bool { didSet { defaults.set(monitorAutoSort, forKey: Key.monitorAutoSort) } }
    var monitorRowMeter: RowMeterStyle { didSet { defaults.set(monitorRowMeter.rawValue, forKey: Key.monitorRowMeter) } }
    /// Bağlantı günlüğünde en yeni satır altta mı (terminal gibi)?
    var logNewestAtBottom: Bool { didSet { defaults.set(logNewestAtBottom, forKey: Key.logNewestAtBottom) } }
    /// Haritada elle seçilen konum [enlem, boylam]; boşsa Konum Servisleri ya da bölge.
    var mapManualLocation: [Double] { didSet { defaults.set(mapManualLocation, forKey: Key.mapManualLocation) } }
    /// Elle seçilen konumun adı (ayarlarda gösterilir); şehir aramasıyla seçilince dolar.
    var mapManualLocationName: String { didSet { defaults.set(mapManualLocationName, forKey: Key.mapManualLocationName) } }
    var trafficGraphShape: TrafficGraphShape { didSet { defaults.set(trafficGraphShape.rawValue, forKey: Key.trafficGraphShape) } }
    /// Bildirimler susturulmuş mu (geçmişe yine yazılır, sistem bildirimi gösterilmez)?
    var notificationsMuted: Bool { didSet { defaults.set(notificationsMuted, forKey: Key.notificationsMuted) } }
    /// Bu kullanıcının bağlantıları başka kullanıcıların Paravan'ına gönderilmez (uzantı süzer).
    var privacyHideFromOtherUsers: Bool { didSet { defaults.set(privacyHideFromOtherUsers, forKey: Key.privacyHideFromOtherUsers) } }
    var geoCityLastChecked: Date? { didSet { defaults.set(geoCityLastChecked, forKey: Key.geoCityLastChecked) } }
    /// İzleyicide gizlenen süreçler (süzmeyi etkilemez).
    var monitorHiddenProcesses: [HiddenProcess] {
        didSet { if let data = try? JSONEncoder().encode(monitorHiddenProcesses) { defaults.set(data, forKey: Key.monitorHiddenProcesses) } }
    }
    var monitorShowHidden: Bool { didSet { defaults.set(monitorShowHidden, forKey: Key.monitorShowHidden) } }
    /// Trafik geçmişi açılışlar arasında şifreli dosyada saklanır.
    var monitorPersistHistory: Bool { didSet { defaults.set(monitorPersistHistory, forKey: Key.monitorPersistHistory) } }
    var monitorHistoryDays: Int { didSet { defaults.set(monitorHistoryDays, forKey: Key.monitorHistoryDays) } }

    // MARK: Güvenlik
    /// Kural ve ayar düzenlemesi kilitli; açmak için yönetici doğrulaması (Touch ID / parola) gerekir.
    var securityLockEditing: Bool { didSet { defaults.set(securityLockEditing, forKey: Key.securityLockEditing) } }
    var securityDenyUnsigned: Bool { didSet { defaults.set(securityDenyUnsigned, forKey: Key.securityDenyUnsigned) } }
    var securityVerifyServerNames: Bool { didSet { defaults.set(securityVerifyServerNames, forKey: Key.securityVerifyServerNames) } }
    /// Toplu izin kuralları macOS'un genel amaçlı ağ araçlarına (curl, ssh, kabuklar …) uygulanmasın.
    var securityAskNetworkTools: Bool { didSet { defaults.set(securityAskNetworkTools, forKey: Key.securityAskNetworkTools) } }
    /// Kod imzası değişen programlar için davranış (varsayılan: sor).
    /// Karşılama sihirbazı tamamlandı mı?
    var setupCompleted: Bool { didSet { defaults.set(setupCompleted, forKey: Key.setupCompleted) } }
    var signatureChangeResponse: SignatureChangeResponse { didSet { defaults.set(signatureChangeResponse.rawValue, forKey: Key.signatureChangeResponse) } }
    /// pf ile hedef bazında engelleme kullanıcı tarafından uygulandı mı?
    var pfEnabled: Bool { didSet { defaults.set(pfEnabled, forKey: Key.pfEnabled) } }
    /// `pfctl -E` başvuru belirteci (0: yok); kaldırırken `pfctl -X` ile bırakılır.
    var pfToken: Int { didSet { defaults.set(pfToken, forKey: Key.pfToken) } }
    var pfAppliedAt: Date? { didSet { defaults.set(pfAppliedAt, forKey: Key.pfAppliedAt) } }
    /// Uygulanan kuralların anahtarı (`PacketFilter.rulesKey`).
    var pfAppliedKey: String { didSet { defaults.set(pfAppliedKey, forKey: Key.pfAppliedKey) } }

    // MARK: DNS
    var dnsEncryption: DNSEncryption {
        didSet { if let data = try? JSONEncoder().encode(dnsEncryption) { defaults.set(data, forKey: Key.dnsEncryption) } }
    }

    // MARK: Bildirimler
    var notifySilentModeConnections: Bool { didSet { defaults.set(notifySilentModeConnections, forKey: Key.notifySilentModeConnections) } }
    var notifyAlertTimeout: Bool { didSet { defaults.set(notifyAlertTimeout, forKey: Key.notifyAlertTimeout) } }
    var notifyBlocklistUpdates: Bool { didSet { defaults.set(notifyBlocklistUpdates, forKey: Key.notifyBlocklistUpdates) } }
    var notifyBlocklistFailures: Bool { didSet { defaults.set(notifyBlocklistFailures, forKey: Key.notifyBlocklistFailures) } }
    var notifyProfileSwitch: Bool { didSet { defaults.set(notifyProfileSwitch, forKey: Key.notifyProfileSwitch) } }
    var notifySignatureChanges: Bool { didSet { defaults.set(notifySignatureChanges, forKey: Key.notifySignatureChanges) } }
    /// "Bildirim göster" açık kuralların bildirimleri (kural başına ayrıca seçilir).
    var notifyRuleMatches: Bool { didSet { defaults.set(notifyRuleMatches, forKey: Key.notifyRuleMatches) } }

    // MARK: Gelişmiş
    var markNewRulesUnapproved: Bool { didSet { defaults.set(markNewRulesUnapproved, forKey: Key.markNewRulesUnapproved) } }
    var markBlocklistEntriesUnapproved: Bool { didSet { defaults.set(markBlocklistEntriesUnapproved, forKey: Key.markBlocklistEntriesUnapproved) } }
    var approveOnSelection: Bool { didSet { defaults.set(approveOnSelection, forKey: Key.approveOnSelection) } }
    var trafficUnit: TrafficUnit { didSet { defaults.set(trafficUnit.rawValue, forKey: Key.trafficUnit) } }
    /// Yerel ağ sayılacak ek aralıklar (satır ya da virgülle ayrılmış CIDR metni).
    var extraLocalRanges: String { didSet { defaults.set(extraLocalRanges, forKey: Key.extraLocalRanges) } }
    var lastSelectedSection: String { didSet { defaults.set(lastSelectedSection, forKey: Key.lastSelectedSection) } }

    init(defaults: UserDefaults = .standard, bundle: Bundle = .main) {
        self.defaults = defaults
        strings = StringTable(bundle: bundle)
        language = AppLanguage(rawValue: defaults.string(forKey: Key.language) ?? "") ?? .tr
        appearance = AppAppearance(rawValue: defaults.string(forKey: Key.appearance) ?? "") ?? .system
        checkUpdatesAtLaunch = defaults.object(forKey: Key.checkUpdatesAtLaunch) as? Bool ?? false
        updateConsentAsked = defaults.object(forKey: Key.updateConsentAsked) as? Bool ?? false
        launchAtLogin = defaults.object(forKey: Key.launchAtLogin) as? Bool ?? false
        launchBehavior = LaunchBehavior(rawValue: defaults.string(forKey: Key.launchBehavior) ?? "") ?? .window
        if let data = defaults.data(forKey: Key.customShortcuts), let decoded = try? JSONDecoder().decode([String: KeyboardShortcutData].self, from: data) {
            customShortcuts = decoded
        } else {
            customShortcuts = [:]
        }
        filterEnabled = defaults.object(forKey: Key.filterEnabled) as? Bool ?? true
        operationMode = OperationMode(rawValue: defaults.string(forKey: Key.operationMode) ?? "") ?? .alert
        operationModeBeforeProfile = defaults.string(forKey: Key.operationModeBeforeProfile).flatMap(OperationMode.init(rawValue:))
        automaticProfileID = defaults.string(forKey: Key.automaticProfileID).flatMap(UUID.init(uuidString:))
        showMenuBarIcon = defaults.object(forKey: Key.showMenuBarIcon) as? Bool ?? true
        statusIconStyle = StatusIconStyle(rawValue: defaults.string(forKey: Key.statusIconStyle) ?? "") ?? .coloredBars
        statusRateStyle = StatusRateStyle(rawValue: defaults.string(forKey: Key.statusRateStyle) ?? "") ?? .off
        statusFlashBlocked = defaults.object(forKey: Key.statusFlashBlocked) as? Bool ?? true
        statusShowSilentMode = defaults.object(forKey: Key.statusShowSilentMode) as? Bool ?? true
        statusInactivityWarning = defaults.object(forKey: Key.statusInactivityWarning) as? Bool ?? true
        alertDetailLevel = AlertDetailLevel(rawValue: defaults.string(forKey: Key.alertDetailLevel) ?? "") ?? .standard
        alertLifetime = RuleLifetime(rawValue: defaults.string(forKey: Key.alertLifetime) ?? "") ?? .forever
        alertRemoteScope = RuleTemplate.RemoteScope(rawValue: defaults.string(forKey: Key.alertRemoteScope) ?? "") ?? .domain
        alertPortScope = RuleTemplate.PortScope(rawValue: defaults.string(forKey: Key.alertPortScope) ?? "") ?? .any
        alertAutoConfirm = defaults.object(forKey: Key.alertAutoConfirm) as? Bool ?? false
        alertAutoConfirmAction = RuleAction(rawValue: defaults.string(forKey: Key.alertAutoConfirmAction) ?? "") ?? .allow
        alertAutoConfirmSeconds = defaults.object(forKey: Key.alertAutoConfirmSeconds) as? Int ?? 45
        alertConfirmWithReturn = defaults.object(forKey: Key.alertConfirmWithReturn) as? Bool ?? true
        alertDenyWarningsDismissed = defaults.stringArray(forKey: Key.alertDenyWarningsDismissed) ?? []
        alertMinimized = defaults.object(forKey: Key.alertMinimized) as? Bool ?? false
        monitorIncludeLocal = defaults.object(forKey: Key.monitorIncludeLocal) as? Bool ?? false
        monitorCapacity = defaults.object(forKey: Key.monitorCapacity) as? Int ?? 50_000
        monitorColoredGraph = defaults.object(forKey: Key.monitorColoredGraph) as? Bool ?? true
        controlCenterWidgets = defaults.stringArray(forKey: Key.controlCenterWidgets) ?? ControlCenterWidget.defaults.map(\.rawValue)
        controlCenterWideWidgets = defaults.stringArray(forKey: Key.controlCenterWideWidgets) ?? []
        monitorSamplingInterval = defaults.object(forKey: Key.monitorSamplingInterval) as? Int ?? 2
        monitorTimeRange = TimeRange(rawValue: defaults.string(forKey: Key.monitorTimeRange) ?? "") ?? .lastTenMinutes
        monitorViewMode = MonitorViewMode(rawValue: defaults.string(forKey: Key.monitorViewMode) ?? "") ?? .list
        monitorGrouping = MonitorGrouping(rawValue: defaults.string(forKey: Key.monitorGrouping) ?? "") ?? .process
        monitorSorting = MonitorSorting(rawValue: defaults.string(forKey: Key.monitorSorting) ?? "") ?? .activity
        monitorFloatOnTop = defaults.object(forKey: Key.monitorFloatOnTop) as? Bool ?? false
        monitorAutoLocation = defaults.object(forKey: Key.monitorAutoLocation) as? Bool ?? false
        geoAutoUpdate = defaults.object(forKey: Key.geoAutoUpdate) as? Bool ?? false
        geoLastChecked = defaults.object(forKey: Key.geoLastChecked) as? Date
        geoCityEnabled = defaults.object(forKey: Key.geoCityEnabled) as? Bool ?? false
        geoASNEnabled = defaults.object(forKey: Key.geoASNEnabled) as? Bool ?? false
        geoASNLastChecked = defaults.object(forKey: Key.geoASNLastChecked) as? Date
        monitorReverseDNS = defaults.object(forKey: Key.monitorReverseDNS) as? Bool ?? false
        monitorFavorites = defaults.stringArray(forKey: Key.monitorFavorites) ?? []
        notifyFlagged = defaults.object(forKey: Key.notifyFlagged) as? Bool ?? true
        notifyFavorites = defaults.object(forKey: Key.notifyFavorites) as? Bool ?? false
        notifyProcessTrafficMB = defaults.object(forKey: Key.notifyProcessTrafficMB) as? Int ?? 0
        notifyRateMBps = defaults.object(forKey: Key.notifyRateMBps) as? Int ?? 0
        webhookEnabled = defaults.object(forKey: Key.webhookEnabled) as? Bool ?? false
        webhookURL = defaults.string(forKey: Key.webhookURL) ?? ""
        flowCollectorEnabled = defaults.object(forKey: Key.flowCollectorEnabled) as? Bool ?? false
        flowCollectorPort = defaults.object(forKey: Key.flowCollectorPort) as? Int ?? 4739
        ipfixExportEnabled = defaults.object(forKey: Key.ipfixExportEnabled) as? Bool ?? false
        ipfixExportHost = defaults.string(forKey: Key.ipfixExportHost) ?? ""
        ipfixExportPort = defaults.object(forKey: Key.ipfixExportPort) as? Int ?? 4739
        securityAdminForGlobalRules = defaults.object(forKey: Key.securityAdminForGlobalRules) as? Bool ?? false
        monitorShowOtherUsers = defaults.object(forKey: Key.monitorShowOtherUsers) as? Bool ?? true
        monitorShowNetworkExtensions = defaults.object(forKey: Key.monitorShowNetworkExtensions) as? Bool ?? true
        securityBlockSimulatedInput = defaults.object(forKey: Key.securityBlockSimulatedInput) as? Bool ?? true
        appUpdateLastChecked = defaults.object(forKey: Key.appUpdateLastChecked) as? Date
        updateIncludePrereleases = defaults.object(forKey: Key.updateIncludePrereleases) as? Bool ?? false
        rulesShowDisabled = defaults.object(forKey: Key.rulesShowDisabled) as? Bool ?? true
        soundRulesEnabled = defaults.object(forKey: Key.soundRulesEnabled) as? Bool ?? true
        monitorTreeView = defaults.object(forKey: Key.monitorTreeView) as? Bool ?? false
        ccDeniedCollapsed = defaults.object(forKey: Key.ccDeniedCollapsed) as? Bool ?? false
        alertCorner = ScreenCorner(rawValue: defaults.string(forKey: Key.alertCorner) ?? "") ?? .topRight
        lockAllowsProfileSwitching = defaults.object(forKey: Key.lockAllowsProfileSwitching) as? Bool ?? false
        lockCoversSettings = defaults.object(forKey: Key.lockCoversSettings) as? Bool ?? true
        lockCoversCommandLine = defaults.object(forKey: Key.lockCoversCommandLine) as? Bool ?? true
        monitorTreeShape = MonitorTreeShape(rawValue: defaults.string(forKey: Key.monitorTreeShape) ?? "") ?? .domain
        monitorAutoSort = defaults.object(forKey: Key.monitorAutoSort) as? Bool ?? true
        monitorRowMeter = RowMeterStyle(rawValue: defaults.string(forKey: Key.monitorRowMeter) ?? "") ?? .sentReceived
        logNewestAtBottom = defaults.object(forKey: Key.logNewestAtBottom) as? Bool ?? false
        mapManualLocation = (defaults.array(forKey: Key.mapManualLocation) as? [Double]).flatMap { $0.count == 2 ? $0 : nil } ?? []
        mapManualLocationName = defaults.string(forKey: Key.mapManualLocationName) ?? ""
        trafficGraphShape = TrafficGraphShape(rawValue: defaults.string(forKey: Key.trafficGraphShape) ?? "") ?? .bars
        notificationsMuted = defaults.object(forKey: Key.notificationsMuted) as? Bool ?? false
        privacyHideFromOtherUsers = defaults.object(forKey: Key.privacyHideFromOtherUsers) as? Bool ?? false
        geoCityLastChecked = defaults.object(forKey: Key.geoCityLastChecked) as? Date
        if let data = defaults.data(forKey: Key.monitorHiddenProcesses), let decoded = try? JSONDecoder().decode([HiddenProcess].self, from: data) {
            monitorHiddenProcesses = decoded
        } else {
            monitorHiddenProcesses = []
        }
        monitorShowHidden = defaults.object(forKey: Key.monitorShowHidden) as? Bool ?? false
        monitorPersistHistory = defaults.object(forKey: Key.monitorPersistHistory) as? Bool ?? true
        monitorHistoryDays = defaults.object(forKey: Key.monitorHistoryDays) as? Int ?? 7
        securityLockEditing = defaults.object(forKey: Key.securityLockEditing) as? Bool ?? false
        securityDenyUnsigned = defaults.object(forKey: Key.securityDenyUnsigned) as? Bool ?? true
        securityVerifyServerNames = defaults.object(forKey: Key.securityVerifyServerNames) as? Bool ?? true
        securityAskNetworkTools = defaults.bool(forKey: Key.securityAskNetworkTools)
        setupCompleted = defaults.object(forKey: Key.setupCompleted) as? Bool ?? false
        signatureChangeResponse = SignatureChangeResponse(rawValue: defaults.string(forKey: Key.signatureChangeResponse) ?? "") ?? .ask
        pfEnabled = defaults.object(forKey: Key.pfEnabled) as? Bool ?? false
        pfToken = defaults.object(forKey: Key.pfToken) as? Int ?? 0
        pfAppliedAt = defaults.object(forKey: Key.pfAppliedAt) as? Date
        pfAppliedKey = defaults.string(forKey: Key.pfAppliedKey) ?? ""
        if let data = defaults.data(forKey: Key.dnsEncryption), let decoded = try? JSONDecoder().decode(DNSEncryption.self, from: data) {
            dnsEncryption = decoded
        } else {
            dnsEncryption = DNSEncryption()
        }
        notifySilentModeConnections = defaults.object(forKey: Key.notifySilentModeConnections) as? Bool ?? true
        notifyAlertTimeout = defaults.object(forKey: Key.notifyAlertTimeout) as? Bool ?? true
        notifyBlocklistUpdates = defaults.object(forKey: Key.notifyBlocklistUpdates) as? Bool ?? true
        notifyBlocklistFailures = defaults.object(forKey: Key.notifyBlocklistFailures) as? Bool ?? true
        notifyProfileSwitch = defaults.object(forKey: Key.notifyProfileSwitch) as? Bool ?? true
        notifySignatureChanges = defaults.object(forKey: Key.notifySignatureChanges) as? Bool ?? true
        notifyRuleMatches = defaults.object(forKey: Key.notifyRuleMatches) as? Bool ?? true
        markNewRulesUnapproved = defaults.object(forKey: Key.markNewRulesUnapproved) as? Bool ?? true
        markBlocklistEntriesUnapproved = defaults.object(forKey: Key.markBlocklistEntriesUnapproved) as? Bool ?? true
        approveOnSelection = defaults.object(forKey: Key.approveOnSelection) as? Bool ?? true
        trafficUnit = TrafficUnit(rawValue: defaults.string(forKey: Key.trafficUnit) ?? "") ?? .bytes
        extraLocalRanges = defaults.string(forKey: Key.extraLocalRanges) ?? ""
        lastSelectedSection = defaults.string(forKey: Key.lastSelectedSection) ?? ""
    }

    /// Ayarları ilk kurulumdaki değerlerine döndürür. Yapılandırma profiliyle zorunlu tutulan ayarlara ve düzenleme
    /// kilidine dokunulmaz: sıfırlama, kuruluşun dayattığı kipi bellekte gevşetip süzgece göndermemeli ve kilidi
    /// açmamalıdır.
    func resetAll() {
        language = .tr
        appearance = .system
        checkUpdatesAtLaunch = false
        updateConsentAsked = false
        launchAtLogin = false
        launchBehavior = .window
        customShortcuts = [:]
        if !isForced(Key.filterEnabled) { filterEnabled = true }
        if !isForced(Key.operationMode) { operationMode = .alert }
        operationModeBeforeProfile = nil
        automaticProfileID = nil
        showMenuBarIcon = true
        statusIconStyle = .coloredBars
        statusRateStyle = .off
        statusFlashBlocked = true
        statusShowSilentMode = true
        statusInactivityWarning = true
        alertDetailLevel = .standard
        alertLifetime = .forever
        alertRemoteScope = .domain
        alertPortScope = .any
        alertAutoConfirm = false
        alertAutoConfirmAction = .allow
        alertAutoConfirmSeconds = 45
        alertConfirmWithReturn = true
        alertDenyWarningsDismissed = []
        alertMinimized = false
        monitorIncludeLocal = false
        monitorCapacity = 50_000
        monitorColoredGraph = true
        controlCenterWidgets = ControlCenterWidget.defaults.map(\.rawValue)
        controlCenterWideWidgets = []
        monitorSamplingInterval = 2
        monitorTimeRange = .lastTenMinutes
        monitorViewMode = .list
        monitorGrouping = .process
        monitorSorting = .activity
        monitorFloatOnTop = false
        monitorAutoLocation = false
        geoAutoUpdate = false
        geoLastChecked = nil
        geoCityEnabled = false
        geoASNEnabled = false
        geoASNLastChecked = nil
        monitorReverseDNS = false
        monitorFavorites = []
        notifyFlagged = true
        notifyFavorites = false
        notifyProcessTrafficMB = 0
        notifyRateMBps = 0
        webhookEnabled = false
        webhookURL = ""
        flowCollectorEnabled = false
        flowCollectorPort = 4739
        ipfixExportEnabled = false
        ipfixExportHost = ""
        ipfixExportPort = 4739
        // Yönetici olmayan kullanıcının sıfırlamasında açık kalması modelin işidir (`AppModel.resetSettings`).
        if !isForced(Key.securityAdminForGlobalRules) { securityAdminForGlobalRules = false }
        monitorShowOtherUsers = true
        monitorShowNetworkExtensions = true
        securityBlockSimulatedInput = true
        appUpdateLastChecked = nil
        updateIncludePrereleases = false
        rulesShowDisabled = true
        soundRulesEnabled = true
        monitorTreeView = false
        ccDeniedCollapsed = false
        alertCorner = .topRight
        if !isForced(Key.lockAllowsProfileSwitching) { lockAllowsProfileSwitching = false }
        if !isForced(Key.lockCoversSettings) { lockCoversSettings = true }
        if !isForced(Key.lockCoversCommandLine) { lockCoversCommandLine = true }
        monitorTreeShape = .domain
        monitorAutoSort = true
        monitorRowMeter = .sentReceived
        logNewestAtBottom = false
        mapManualLocation = []
        mapManualLocationName = ""
        trafficGraphShape = .bars
        notificationsMuted = false
        privacyHideFromOtherUsers = false
        geoCityLastChecked = nil
        monitorHiddenProcesses = []
        monitorShowHidden = false
        monitorPersistHistory = true
        monitorHistoryDays = 7
        // Düzenleme kilidi sıfırlamayla açılmaz: `securityLockEditing` olduğu gibi kalır.
        if !isForced(Key.securityDenyUnsigned) { securityDenyUnsigned = true }
        if !isForced(Key.securityVerifyServerNames) { securityVerifyServerNames = true }
        securityAskNetworkTools = false
        signatureChangeResponse = .ask
        setupCompleted = false
        // pf durumu (belirteç, uygulama anı) sıfırlanmaz: kurallar sistemde yüklü kalır ve kaldırılabilmeleri gerekir.
        dnsEncryption = DNSEncryption()
        notifySilentModeConnections = true
        notifyAlertTimeout = true
        notifyBlocklistUpdates = true
        notifyBlocklistFailures = true
        notifyProfileSwitch = true
        notifySignatureChanges = true
        notifyRuleMatches = true
        markNewRulesUnapproved = true
        markBlocklistEntriesUnapproved = true
        approveOnSelection = true
        trafficUnit = .bytes
        extraLocalRanges = ""
        lastSelectedSection = ""
        // Zorunlu değerler yeniden okunur: bellekteki durum ve süzgece gönderilen yapılandırma dayatılanla aynı kalır.
        reloadForcedValues()
        // Özellik gözlemcileri değerleri yeniden yazdı; ilk kurulumdaki gibi hiçbir tercih kalmasın.
        // "AppleLanguages" en sonda silinir: dil atanırken yeniden yazılıyordu.
        Key.all.filter { $0 != Key.securityLockEditing }.forEach(defaults.removeObject(forKey:))
        defaults.removeObject(forKey: "AppleLanguages")
    }

    /// Zorunlu tutulan ayarların değerlerini tercihlerden yeniden okur (zorunlu değer kullanıcı değerinin önündedir).
    /// Sıfırlamada, tercihler silinmeden önce çağrılır; gözlemcilerin yazdığı kullanıcı düzeyi kopya ardından silinir.
    func reloadForcedValues() {
        if isForced(Key.filterEnabled), let value = defaults.object(forKey: Key.filterEnabled) as? Bool { filterEnabled = value }
        if isForced(Key.operationMode), let value = defaults.string(forKey: Key.operationMode).flatMap(OperationMode.init(rawValue:)) { operationMode = value }
        if isForced(Key.securityLockEditing), let value = defaults.object(forKey: Key.securityLockEditing) as? Bool { securityLockEditing = value }
        if isForced(Key.securityDenyUnsigned), let value = defaults.object(forKey: Key.securityDenyUnsigned) as? Bool { securityDenyUnsigned = value }
        if isForced(Key.securityVerifyServerNames), let value = defaults.object(forKey: Key.securityVerifyServerNames) as? Bool { securityVerifyServerNames = value }
        if isForced(Key.lockCoversSettings), let value = defaults.object(forKey: Key.lockCoversSettings) as? Bool { lockCoversSettings = value }
        if isForced(Key.lockCoversCommandLine), let value = defaults.object(forKey: Key.lockCoversCommandLine) as? Bool { lockCoversCommandLine = value }
        if isForced(Key.lockAllowsProfileSwitching), let value = defaults.object(forKey: Key.lockAllowsProfileSwitching) as? Bool { lockAllowsProfileSwitching = value }
        if isForced(Key.securityAdminForGlobalRules), let value = defaults.object(forKey: Key.securityAdminForGlobalRules) as? Bool { securityAdminForGlobalRules = value }
    }

    // MARK: - Kısayollar

    func shortcut(for action: ShortcutAction) -> KeyboardShortcutData {
        customShortcuts[action.rawValue] ?? action.defaultShortcut
    }

    func setShortcut(_ shortcut: KeyboardShortcutData, for action: ShortcutAction) {
        if shortcut == action.defaultShortcut {
            customShortcuts.removeValue(forKey: action.rawValue)
        } else {
            customShortcuts[action.rawValue] = shortcut
        }
    }

    func resetShortcut(for action: ShortcutAction) {
        customShortcuts.removeValue(forKey: action.rawValue)
    }

    var isAllShortcutsDefault: Bool { customShortcuts.isEmpty }

    /// Uyarıdan kural üretirken kullanılan ön seçimler.
    var alertTemplate: RuleTemplate {
        RuleTemplate(remoteScope: alertRemoteScope, portScope: alertPortScope, lifetime: alertLifetime)
    }

    /// Ayarlardaki ek yerel aralıklar, ayrıştırılmış. Yerel adres alanının dışına taşan aralıklar (ör. 0.0.0.0/0; elle
    /// ya da önceki bir sürümle yazılmış) atılır: süzgece giden yapılandırma ve kural motoru yalnızca bunları görür.
    var parsedExtraLocalRanges: [IPAddress.Range] { ExtraLocalRanges.sanitized(IPAddress.parseRangeList(extraLocalRanges)) }

    /// Ayarlara göre kurulmuş kural motoru (gölge süzme, çözümleme ve kural listeleri için). Yalnızca gösterim içindir:
    /// bitmiş sürecin son bilinen ataları korunur ki gözlemlenmiş eski bağlantıların satır durumu değişmesin.
    var ruleEngine: RuleEngine {
        RuleEngine(extraLocalRanges: parsedExtraLocalRanges, asksForNetworkTools: securityAskNetworkTools, ancestors: ProcessAncestry.observation.resolver)
    }

    /// Bekleyen bir akışa gerçekten karar verilecekse (ör. imza değişikliği kabul edilince uyarının kararı) kullanılan
    /// motor: uzantı gibi katı ata zinciri (bitmiş sürecin ataları kanıtlanamaz, boştur).
    var decisionEngine: RuleEngine {
        RuleEngine(extraLocalRanges: parsedExtraLocalRanges, asksForNetworkTools: securityAskNetworkTools, ancestors: ProcessAncestry.shared.resolver)
    }

    /// Tüm pencerelere (Ayarlar ve Hakkında dahil) seçilen görünümü uygular.
    func applyAppearance() {
        NSApp?.appearance = appearance.nsAppearance
    }

    /// AppKit'in sistem menüleri bir sonraki açılışta seçilen dili kullansın.
    private func applySystemLanguage() {
        if language == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([language.rawValue], forKey: "AppleLanguages")
        }
    }

    // MARK: - Yerelleştirme ve biçimlendirme

    var languageCode: String { language.resolvedCode() }
    var locale: Locale { Locale(identifier: languageCode) }

    func t(_ key: LKey) -> String {
        strings.string(key, language: languageCode)
    }

    func t(_ key: LKey, _ arguments: any CVarArg...) -> String {
        String(format: t(key), locale: locale, arguments: arguments)
    }

    func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file).locale(locale))
    }

    /// Hız: bayt/sn ya da bit/sn (ayara göre).
    func rate(_ bytesPerSecond: Double) -> String {
        switch trafficUnit {
        case .bytes:
            return t(.rateFormat, Int64(bytesPerSecond).formatted(.byteCount(style: .file).locale(locale)))
        case .bits:
            let bits = bytesPerSecond * 8
            let units = ["bit", "kbit", "Mbit", "Gbit"]
            var value = bits
            var index = 0
            while value >= 1000, index < units.count - 1 {
                value /= 1000
                index += 1
            }
            let number = value.formatted(.number.precision(.fractionLength(index == 0 ? 0 : 1)).locale(locale))
            return t(.rateFormat, "\(number) \(units[index])")
        }
    }

    func date(_ value: Date?) -> String {
        guard let value else { return "" }
        return value.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
    }

    /// Yalnızca saat (süzgeç çubuğundaki "14:32 sonrası").
    /// Gün başlığı ("Salı, 10 Kasım 2026").
    func day(_ value: Date) -> String {
        value.formatted(Date.FormatStyle(date: .complete, time: .omitted).locale(locale))
    }

    func time(_ value: Date) -> String {
        value.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }

    /// ⌥ basılıyken göreli tarihler ("3 dakika önce") tam tarih olarak gösterilir (kalıcı değil).
    var absoluteDatesHeld = false

    func relative(_ value: Date?, now: Date = Date()) -> String {
        guard let value else { return "" }
        if absoluteDatesHeld { return date(value) }
        return value.formatted(.relative(presentation: .named).locale(locale))
    }

    func percent(_ value: Double, fractionDigits: ClosedRange<Int> = 0...1) -> String {
        value.formatted(.percent.precision(.fractionLength(fractionDigits)).locale(locale))
    }

    func integer(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }
}
