// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import Network
import Observation
import ParavanCore

/// Uygulamanın durumu: kurallar, profiller, engel listeleri, bağlantı kayıtları, uzantı ve uyarı kuyruğu.
/// Özellik yöntemleri `AppModel+<Özellik>.swift` dosyalarındadır.
@Observable
final class AppModel {
    static let shared = AppModel(settings: .shared)

    let settings: AppSettings
    @ObservationIgnored let store: RuleStore
    /// Kural dosyası ana iş parçacığının dışında, tek sırada yazılır (büyük engel listelerinde yazma saniyeler sürer).
    @ObservationIgnored let saveQueue: RuleSaveQueue
    @ObservationIgnored let log = AppLog.shared
    @ObservationIgnored let extensionManager: ExtensionManager
    @ObservationIgnored var xpc: XPCClient?
    @ObservationIgnored let loginItem: any LoginItemService
    @ObservationIgnored var didLaunch = false
    @ObservationIgnored var saveTask: Task<Void, Never>?
    /// Bekleyen kaydın yazılacağı an: sonraki istekler bu anı ileri atamaz (yoğun trafikte sayaç kayıtları kullanıcının
    /// değişikliğini erteleyemez).
    @ObservationIgnored var saveDueAt: ContinuousClock.Instant?
    /// Açılışta kural dosyasında görülen sorun (kullanıcıya bildirilir).
    @ObservationIgnored var documentLoadProblem: DocumentLoadProblem?
    /// Kural dosyası okunamadığı için fabrika kurallarıyla açıldı: kullanıcı karar verene dek bu küme uzantıya
    /// gönderilmez, diske ve günlük yedeğe yazılmaz (uzantı son iyi yapılandırmasıyla sürer, dosya ve yedekler olduğu
    /// gibi kalır).
    @ObservationIgnored var holdsUnreadableDocument = false
    /// Okunamayan kural dosyasının (ve önceki kopyasının) saklanan kopyaları.
    @ObservationIgnored var unreadableCopies: [URL] = []
    /// Okunamayan dosya için karar beklerken uyarıyı yeniden gösteren görev.
    @ObservationIgnored var unreadableDecisionTask: Task<Void, Never>?
    /// "Herkesi etkileyen kurallar için yönetici iste" kapısı: son belge değişikliğinde bilinen (engel listesi dışı)
    /// kurallar. Bunların dışında kalan yeni "herkes" kuralları yetkisiz oluşturulduysa kullanıcıya daraltılır.
    @ObservationIgnored var knownRuleIDs: Set<UUID> = []
    /// Sıradaki belge değişikliği yönetici kimliğiyle (ya da korunan kopyadan) yapıldı: kapı daraltma yapmaz.
    @ObservationIgnored var globalChangeAuthorized = false
    /// Oturumdaki kullanıcı ve yönetici olup olmadığı; yönetici kimliği isteme (testlerde değiştirilir).
    @ObservationIgnored var currentUserName = NSUserName()
    @ObservationIgnored var currentUserIsAdministrator: () -> Bool = { LocalAuthenticator.isCurrentUserAdmin() }
    @ObservationIgnored var authenticateAdministrator: (String) async -> Bool = { await LocalAuthenticator.authenticate(reason: $0) }
    @ObservationIgnored var samplingTask: Task<Void, Never>?
    @ObservationIgnored var clockTask: Task<Void, Never>?
    /// Son okunan arayüz sayaçları (gözlem kipinde canlı toplam trafik).
    @ObservationIgnored var interfaceCounters: InterfaceCounters?
    @ObservationIgnored var blocklistTask: Task<Void, Never>?
    @ObservationIgnored var pruneTask: Task<Void, Never>?
    @ObservationIgnored var networkObserver: NetworkObserver?
    @ObservationIgnored var windowOpener: ((String) -> Void)?
    @ObservationIgnored var samplingState = SamplingState()
    /// Süreç başına baytlar için arka arkaya tek seferlik `nettop` çağrıları (akış kipi işlemciyi yoruyor).
    @ObservationIgnored var nettopTask: Task<Void, Never>?
    /// Pid'e göre süreç kimlikleri ve adları; pid başka bir sürece verildiğinde yeniden okunur.
    @ObservationIgnored var identityCache = ProcessKeyedCache<ProcessIdentity>()
    /// Gözlem kipinde yuva listesinin kaynağı: çekirdek sysctl'i (alt süreçsiz) ya da `lsof` + `nettop`.
    enum SocketSource { case undecided, kernel, lsof }
    @ObservationIgnored var socketSource: SocketSource = .undecided
    @ObservationIgnored var processNameCache = ProcessKeyedCache<String>()
    @ObservationIgnored var userNameCache: [UInt32: String] = [:]
    @ObservationIgnored let alertWindows = AlertWindowController()
    @ObservationIgnored var geoCountryCache: [String: String] = [:]
    @ObservationIgnored var geoPlaceCache: [String: CityDatabase.Place] = [:]
    @ObservationIgnored var geoPlaceMisses: Set<String> = []
    @ObservationIgnored var locationProvider: LocationProvider?
    @ObservationIgnored var toastTask: Task<Void, Never>?
    @ObservationIgnored let signatureStore: SignatureStore
    @ObservationIgnored var signatureTracker = SignatureTracker()
    @ObservationIgnored var signatureSaveTask: Task<Void, Never>?
    /// Sorulmayı bekleyen imza değişiklikleri (yüzen panelde sırayla).
    @ObservationIgnored var signatureQueue: [SignatureTracker.Change] = []
    /// İptal denetimi yapılmış yollar (yol + takım) ve iptal edildiği görülen yürütülebilir dosyalar.
    @ObservationIgnored var revocationChecked: Set<String> = []
    /// Sistem uzantıları kayıt dosyasındaki kayıtlar (uzantı → onu kuran uygulama) ve yenileme durumu.
    var systemExtensionEntries: [SystemExtensions.Entry] = []
    @ObservationIgnored var systemExtensionWatch = SystemExtensionWatch()
    var revokedPaths: Set<String> = []
    @ObservationIgnored var lockMarker = EditingLockMarker()
    /// Açılışta dışarıdan yapılan değişiklikler geri alındı (kullanıcıya bildirilir).
    @ObservationIgnored var lockRestoreNotice = false
    /// Açılışta bu hesabın korunan kopyası okunamadı: hiçbir şey geri yüklenmedi, kilit kaldı (kullanıcıya bildirilir).
    @ObservationIgnored var lockSnapshotUnreadableNotice = false
    /// Yapılandırma profiliyle zorunlu kılınan ayarlar (MDM).
    var managed = ManagedConfiguration(forcedKeys: [], ruleGroupURLs: [])
    /// Düzenleme kilidinin yönetici korumalı işareti var mı?
    var lockMarkerPresent = false
    @ObservationIgnored let historyStore: HistoryStore
    @ObservationIgnored var historyTask: Task<Void, Never>?
    /// Kayıtlı geçmişin okunma durumu: okunurken yazılmaz, okunamadıysa eski dosya yazmadan önce yana alınır.
    @ObservationIgnored var historyLoad: HistoryLoadState = .ready
    @ObservationIgnored var listeningTask: Task<Void, Never>?
    @ObservationIgnored var sessionEndObserver: NSObjectProtocol?
    /// Kural bildirimi hız sınırı: "kural|alan" → son bildirim anı.
    @ObservationIgnored var ruleNotifiedAt: [String: Date] = [:]
    /// Gereksiz kural çözümlemesinin önbelleği; kurallar değişince (`rulesRevision`) yeniden hesaplanır.
    @ObservationIgnored var redundancyCache: (revision: Int, findings: [UUID: [RuleAnalysis.Finding]])?

    // MARK: Kural belgesi
    var rules: [Rule] = [] {
        didSet { rulesRevision &+= 1 }
    }
    @ObservationIgnored var rulesRevision = 0
    @ObservationIgnored var watchlistCache: (key: Int, list: Watchlist)?
    @ObservationIgnored var ruleIndexCache: (revision: Int, index: RuleIndex)?
    @ObservationIgnored var identityMismatchCache: (revision: Int, ids: Set<UUID>)?
    /// Önerilerin önbelleği: kayıt sayısı, kural sürümü ve 10 saniyelik zaman dilimi değişmedikçe yeniden hesaplanmaz
    /// (kenar çubuğu rozeti her örnekte okur; hesap bütün kayıtları kurallarla eşleştirir).
    @ObservationIgnored var suggestionsCache: (records: Int, revision: Int, bucket: Int, value: [Insights.Suggestion])?
    /// Gereksiz kurallar bölümünde kapsayan kurallar da gösterilsin mi?
    var redundancyIncludesCovering = false
    /// Yedek seçme penceresi açık mı?
    var presentRestoreChooser = false
    /// Bu oturumda uyarılar küçük açılsın mı (uyarının menüsünden)?
    var alertsMinimizedForSession = false
    /// Açık profil düzenleyicisi (Dosya › Yeni Profil…).
    var profileEditor: ProfileEditorRequest?
    /// İzleyici özetinin süresi (nil: zaman aralığının tamamı).
    var monitorSummaryWindow: TimeInterval?
    /// Haritada ⌘ ile seçilen yerler: liste, günlük ve grafik bu yerlere süzülür (boşsa süzgeç yok).
    var mapFilterKeys: Set<String> = []
    @ObservationIgnored var watchNotifiedAt: [String: Date] = [:]
    @ObservationIgnored var rateOverCount = 0
    @ObservationIgnored var trafficSnapshots: [(date: Date, totals: [String: Int64])] = []
    /// İzleyicide yalnızca sık kullanılanlar / yalnızca işaretliler.
    var monitorFavoritesOnly = false
    var monitorFlaggedOnly = false
    var profiles: [Profile] = []
    var blocklists: [Blocklist] = []
    /// Yerel kural grupları.
    var folders: [RuleFolder] = []
    /// Seçili kurallarla yeni grup adı sorulurken taşınacak kurallar.
    var newFolderRuleIDs: Set<UUID>?
    var activeProfileID: UUID?
    /// Süresi dolan geçici kurallar (Öneriler'de kalıcı yapılabilir).
    var expiredRules: [Rule] = []
    /// Kullanılmayan kurallar bölümünün süresi (ay).
    var unusedPeriodMonths = 3
    var profileSwitching = ProfileSwitching()

    // MARK: İzleyici
    /// Bağlantı günlüğü; her değişiklik `connectionsRevision`i artırır (görünüm önbellekleri buna bakar).
    var connections = ConnectionLog() {
        didSet { connectionsRevision &+= 1 }
    }
    @ObservationIgnored var connectionsRevision = 0
    /// Bir çizim geçişinde `visibleConnections` dört beş kez okunur; aynı sürüm ve süzgeçlerle yeniden süzülmez.
    @ObservationIgnored var visibleConnectionsCache: (key: String, value: [ConnectionRecord])?
    @ObservationIgnored var summaryCache: (key: String, value: TrafficSummary)?
    @ObservationIgnored var geoSummaryCache: (key: String, value: TrafficSummary)?
    @ObservationIgnored var monitorGroupsCache: (key: String, value: [MonitorGroup])?
    var traffic = TrafficHistory()
    /// Dakikalık trafik geçmişi (30 gün): uzun aralıklı grafik bunu kullanır.
    var trafficMinutes = TrafficHistory(capacity: 30 * 24 * 60)
    /// Saatlik trafik (bir yıl): grafiğin uzun sayfaları için.
    var trafficHours = TrafficHistory(capacity: HistorySnapshot.hourHistoryDays * 24)
    /// Grafikte sürükleyerek seçilen zaman dilimi; liste, harita ve günlük buna göre süzülür.
    var monitorChartRange: ClosedRange<Date>?
    var processBytes: [String: (bytesIn: Int64, bytesOut: Int64)] = [:]
    var monitorMode: MonitorMode = .off
    var lastSampleDate: Date?
    /// Saniyede bir ilerleyen saat: grafikler ve menü çubuğu simgesi bununla yeniden çizilir, örnek gelmese de kayar.
    var clock = Date()
    var recentlyBlockedAt: Date?
    /// Dinleyen yuvalar (izleyicinin "Dinleyenler" görünümü; `lsof` ile istenince okunur).
    var listeningSockets: [ListeningSocket] = []
    var listeningUpdatedAt: Date?
    /// Görülen kod imzası değişiklikleri (Ayarlar › Güvenlik ve genel bakış).
    var signatureChanges: [SignatureTracker.Change] = []

    // MARK: Uzantı ve uyarılar
    var extensionStatus: ExtensionStatus = .notInstalled
    var pendingFlows: [FlowDescriptor] = []
    var filterStatus: FilterStatus?
    /// Son pf uygulamasının planı (çözülemeyen adlar ve oluşturulan pf metni için).
    var lastPacketFilterPlan: PacketFilter.Plan?
    /// Bekleyen uyarıların listesi ("Diğerlerini İncele") açık mı?
    var showAlertQueue = false
    /// Karşılama sihirbazı gösteriliyor mu?
    var showSetupWizard = false

    // MARK: Arayüz
    var selectedSection: SidebarSection = .overview {
        didSet { settings.lastSelectedSection = selectedSection.id }
    }
    var selectedRuleIDs: Set<UUID> = []
    /// Kurallar öncelik sırasıyla (değerlendirme sırası) düz listelenir.
    var rulesSortByPrecedence = false
    /// Odak kipi: yalnızca bu sürece uygulanabilecek kurallar, öncelik sırasıyla.
    var focusProcess: ProcessIdentity?
    var focusIncludesAnyProcess = true
    /// Kurallar penceresinin birleştirilebilir süzgeçleri (hepsi birden uygulanır).
    var ruleFilters: Set<RuleFilter> = []
    var searchText = ""
    var monitorSearchText = ""
    var monitorFilters: Set<ConnectionFilter> = []
    /// "Şimdiden itibaren": bu andan önce başlayan bağlantılar gizlenir.
    var monitorSince: Date?
    /// Sol sütunda seçili grubun anahtarı (gruplamaya göre süreç, sunucu ya da ülke).
    var monitorSelectedGroupKey: String?
    /// İzleyicinin ağaç görünümünde kapatılmış alan adı başlıkları.
    var collapsedBranches: Set<String> = []
    var showInspector = true
    var editingRule: Rule?
    var presentBlocklistSheet = false
    var isNewRule = false
    var alert: AlertItem?
    var toast: Toast?
    var appUpdateState: AppUpdateState = .idle
    var updateDownloadState: UpdateDownloadState = .idle
    var loginItemState: LoginItemState = .off
    var editingLock: EditingLock = .unlocked
    var currentNetworkID: String?
    var currentNetworkName: String?
    var pendingNetworkDecision: (id: String, name: String)?
    var blocklistUpdating: Set<UUID> = []
    var dnsTestResult: String?
    var dnsApplying = false
    var geoDatabase: GeoIPDatabase?
    var geoLoading = false
    var geoUpdating = false
    var geoUpdateError: String?
    var locatedCoordinate: Countries.Coordinate?
    var cityDatabase: CityDatabase?
    var cityLoading = false
    var asnDatabase: ASNDatabase?
    /// Kullanıcının eklediği .mmdb veritabanları (öncelikli) ve arama önbelleği.
    var customGeoDatabases: [CustomGeoDatabase] = []
    @ObservationIgnored var customGeoCache: [String: CustomGeoDatabase.Result?] = [:]
    var routeTable = RouteTable()
    var arpTable: [String: String] = [:]
    @ObservationIgnored var interfaceNames: [String: String] = [:]
    @ObservationIgnored var networkTableTask: Task<Void, Never>?
    var asnUpdating = false
    var asnUpdateError: String?
    @ObservationIgnored var asnCache: [String: ASNDatabase.Organization?] = [:]
    /// Ters DNS sonuçları (adres → ad ya da yok) ve süren sorgular.
    var reverseNames: [String: String?] = [:]
    /// Kullanıcının istediği gecikme ölçümleri (adres → durum).
    var latencies: [String: LatencyState] = [:]
    /// launchd işleri (programın gerçek yolu → onu başlatmak üzere kurulmuş işler) ve yenileme durumu.
    var launchJobIndex = LaunchJobIndex()
    @ObservationIgnored var launchJobWatch = LaunchJobWatch()
    /// Gönderilen bildirimlerin geçmişi (en yeni sonda).
    var notificationLog: [LoggedNotification] = []
    @ObservationIgnored var notificationSaveTask: Task<Void, Never>?
    @ObservationIgnored var webhookSentAt: [Date] = []
    @ObservationIgnored var lastSimulatedInputNotice: Date?
    /// Kaldırmada veriler silindi: kapanışta hiçbir şey yeniden yazılmaz. Dakikalık budama (saatlik günlük yedek de
    /// onunla yazılır) durdurulur.
    @ObservationIgnored var uninstallDeletedData = false {
        didSet {
            guard uninstallDeletedData else { return }
            pruneTask?.cancel()
            pruneTask = nil
        }
    }
    @ObservationIgnored var updateTask: Task<Void, Never>?
    var captureRunning = false
    var presentUninstall = false
    var pendingImport: PendingImport?
    /// Çoklu düzenleme sayfasında düzenlenecek kurallar.
    var bulkEditIDs: Set<UUID>?
    @ObservationIgnored var flowCollector: FlowCollector?
    /// Yönlendiricilerden gelen akışlar (toplanmış) ve göndericilerin son görülme anı.
    var flowAggregates: [String: FlowAggregate] = [:]
    var flowExporters: [String: Date] = [:]
    var flowCollectorError: String?
    @ObservationIgnored var ipfixConnection: NWConnection?
    @ObservationIgnored var ipfixTask: Task<Void, Never>?
    @ObservationIgnored var ipfixSequence: UInt32 = 0
    @ObservationIgnored var ipfixExportCount = 0
    @ObservationIgnored var ipfixExported: [UUID: (sent: Int64, received: Int64, closed: Bool)] = [:]
    var ipfixExportError: String?
    var ipfixLastExport: Date?
    @ObservationIgnored var reverseLookupsInFlight: Set<String> = []
    var cityUpdating = false
    /// İndirme sırasında nil (belirsiz), dönüştürme sırasında 0…1.
    var cityProgress: Double?
    var cityUpdateError: String?

    init(
        settings: AppSettings, store: RuleStore = RuleStore(fileURL: RuleStore.defaultURL),
        extensionManager: ExtensionManager? = nil, loginItem: (any LoginItemService)? = nil, historyKeys: (any HistoryKeyProvider)? = nil
    ) {
        self.settings = settings
        self.store = store
        saveQueue = RuleSaveQueue(store: store)
        // İmza kayıtları ve geçmiş kural belgesinin yanında durur; testlerde geçici klasörde. Anahtar Zinciri yalnızca
        // gerçek belge konumunda kullanılır (testler kullanıcının Anahtar Zinciri'ne dokunmaz).
        let folder = store.fileURL.deletingLastPathComponent()
        signatureStore = SignatureStore(fileURL: folder.appendingPathComponent("signatures.json"))
        let keys = historyKeys ?? (store.fileURL == RuleStore.defaultURL ? KeychainHistoryKeyProvider() : InMemoryHistoryKeyProvider())
        historyStore = HistoryStore(fileURL: folder.appendingPathComponent("history.paravanhistory"), keyProvider: keys)
        self.extensionManager = extensionManager ?? ExtensionManager()
        self.loginItem = loginItem ?? SMAppServiceLoginItem()
        if let section = SidebarSection(id: settings.lastSelectedSection) { selectedSection = section }
        // Yönetici korumalı işaret varsa tercihteki bayrak ne derse desin kilitlidir (yalnızca gerçek pakette).
        lockMarkerPresent = store.fileURL == RuleStore.defaultURL && lockMarker.isPresent
        editingLock = settings.securityLockEditing || lockMarkerPresent ? .locked : .unlocked
        loadDocument()
        enforceLockSnapshot()
        applyManagedConfiguration(ManagedConfiguration(defaults: settings.defaults))
        signatureTracker = signatureStore.load()
        loadNotificationLog()
        signatureChanges = signatureTracker.changes
    }

    func t(_ key: LKey) -> String { settings.t(key) }
    func t(_ key: LKey, _ arguments: any CVarArg...) -> String { String(format: settings.t(key), locale: settings.locale, arguments: arguments) }

    /// Açılış: günlük, görünüm, uzantı durumu, izleyici ve güncelleme izni.
    func launch() async {
        guard !didLaunch else { return }
        didLaunch = true
        if lockRestoreNotice {
            showToast(t(.lockRestoredToast), systemImage: "lock.shield")
            notify(title: t(.securityLockedTitle), body: t(.lockRestoredToast))
        }
        if lockSnapshotUnreadableNotice {
            showToast(t(.lockSnapshotUnreadableToast), systemImage: "lock.trianglebadge.exclamationmark")
            notify(title: t(.securityLockedTitle), body: t(.lockSnapshotUnreadableToast))
        }
        presentDocumentLoadProblemIfNeeded()
        let system = ProcessInfo.processInfo
        let os = system.operatingSystemVersion
        log.info(.app, "Paravan \(AppInfo.version) (\(AppInfo.build)) started on macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), "
            + "\(AppInfo.architecture), \(system.activeProcessorCount) processors, filter \(settings.filterEnabled ? "on" : "off"), mode \(settings.operationMode.rawValue)")
        settings.applyAppearance()
        refreshLoginItem()
        loadHistory()
        await refreshExtensionStatus()
        startMonitoring()
        scheduleHistorySaving()
        startNetworkObserver()
        loadGeoDatabase()
        updateGeoDatabaseIfDue()
        loadCityDatabase()
        updateCityDatabaseIfDue()
        updateASNDatabaseIfDue()
        loadCustomGeoDatabases()
        scheduleNetworkTableRefresh()
        applyFlowCollectorSetting()
        applyIPFIXExportSetting()
        refreshLocationIfNeeded()
        schedulePruning()
        scheduleBlocklistUpdates()
        backupIfDue()
        if !settings.setupCompleted, managed.skipsSetup {
            // Kuruluş sihirbazı atlattı: ayarlar profilden gelir.
            settings.setupCompleted = true
            log.info(.app, "Setup wizard skipped by the configuration profile")
            if !settings.updateConsentAsked { presentUpdateConsent() }
        } else if !settings.setupCompleted {
            // İlk açılış: önce sihirbaz; güncelleme izni sihirbaz bitince sorulur.
            showSetupWizard = true
        } else if !settings.updateConsentAsked {
            presentUpdateConsent()
        } else if settings.checkUpdatesAtLaunch {
            await checkForAppUpdate(interactive: false)
        }
        scheduleDailyUpdateCheck()
    }

    // MARK: - Belge

    func loadDocument() {
        switch store.loadResult() {
        case .loaded(let document, let fromPreviousCopy):
            rules = document.rules
            profiles = document.profiles
            blocklists = document.blocklists
            folders = document.folders
            activeProfileID = document.activeProfileID
            profileSwitching = document.profileSwitching
            expiredRules = document.expiredRules
            log.info(.rules, "Loaded \(rules.count) rules, \(profiles.count) profiles, \(blocklists.count) blocklists")
            var copyFailed = false
            if document.skippedRules > 0 {
                // Atlanan kurallar ilk kayıtta dosyadan silinir: özgün dosyanın kopyası saklanır.
                let copy = store.keepCopyOfPartlyReadFile(fromPreviousCopy: fromPreviousCopy)
                copyFailed = copy == nil
                documentLoadProblem = .skippedRules(document.skippedRules, keptAs: copy?.lastPathComponent)
                log.error(.rules, "\(document.skippedRules) rule(s) in the rule file could not be read and were left out", detail: copy?.lastPathComponent)
            }
            if fromPreviousCopy {
                // Asıl dosya okunamadı: ilk kayıt onu önceki kopyanın yerine koyar, yazmadan önce bir kopyası saklanır.
                let kept = store.keepCopiesOfUnreadable(includingPreviousCopy: false)
                copyFailed = copyFailed || kept.isEmpty
                if documentLoadProblem == nil { documentLoadProblem = .usedPreviousCopy(keptAs: kept.first?.lastPathComponent) }
                log.error(.rules, "The rule file could not be read; its previous copy was loaded", detail: kept.first?.lastPathComponent)
            }
            if copyFailed {
                // Kopya saklanamadı: ilk kayıt okunamayan kuralları (ya da okunamayan dosyayı) geri dönüşsüz silerdi.
                // Okunamayan dosyadaki gibi beklenir; bırakılması kopyanın saklanabilmesine bağlıdır.
                holdsUnreadableDocument = true
                log.error(.rules, "No copy of the rule file could be kept; the file is not overwritten until a copy can be kept")
            }
        case .unreadable:
            // Dosya var ama okunamıyor: kullanıcının kuralları içindedir. Dosyanın ve önceki kopyasının birer kopyası
            // saklanır, özgünler yerinde kalır. Fabrika kurallarıyla açılır ama kullanıcı karar verene dek bu küme ne
            // uzantıya gönderilir ne de diske yazılır (karar verilmeden kapanırsa sonraki açılışta yine sorulur).
            unreadableCopies = store.keepCopiesOfUnreadable(includingPreviousCopy: true)
            documentLoadProblem = .unreadable(keptAs: unreadableCopies.first?.lastPathComponent)
            holdsUnreadableDocument = true
            log.error(.rules, "The rule file could not be read; starting with factory rules until the user decides", detail: unreadableCopies.map(\.lastPathComponent).joined(separator: ", "))
        case .missing:
            log.info(.rules, "No rule file yet; starting with factory rules")
        }
        // Uzantı yeniden başlamış olabilir: oturum kuralları baştan.
        let before = rules
        rules = RuleOperations.pruneSessionRules(RuleOperations.pruneExpired(rules))
        // Eski sürümlerin Paravan'ın kendisi için ürettiği kimlik denetimi ret kuralları kaldırılır.
        let selfDenials = rules.filter { $0.origin == .identityCheck && Self.isOwnProcess($0.process) }
        if !selfDenials.isEmpty {
            rules.removeAll { rule in selfDenials.contains { $0.id == rule.id } }
            log.info(.rules, "Removed \(selfDenials.count) identity-check rule(s) that targeted Paravan itself")
        }
        retireTemporaryRules(before)
        // Klasör kuralı yolları çekirdeğin bildirdiği biçime getirilir. Yönetici korumalı kilit varken dokunulmaz:
        // korunan kopyayla uyuşmayan belge "dışarıdan değiştirildi" sayılırdı.
        if !lockMarkerPresent {
            let fixed = canonicaliseFolderRulePaths()
            if fixed > 0 { log.info(.rules, "Rewrote \(fixed) folder rule path(s) in the form the system reports for processes") }
        }
        FactoryRules.ensure(in: &rules)
        if let active = activeProfileID, !profiles.contains(where: { $0.id == active }) { activeProfileID = nil }
        rememberKnownRules()
    }

    /// Açılışta görülen kural dosyası sorununu kullanıcıya bildirir (pencere ve bildirim).
    func presentDocumentLoadProblemIfNeeded() {
        guard let problem = documentLoadProblem else { return }
        documentLoadProblem = nil
        switch problem {
        case .unreadable(let keptAs):
            presentUnreadableDocumentAlert(keptAs: keptAs)
            notify(title: t(.rulesUnreadableTitle), body: t(.rulesUnreadableMessage, keptAs ?? "–"))
        case .usedPreviousCopy(let keptAs):
            let message = withCopyHoldNotice(t(.rulesPreviousCopyMessage, keptAs ?? "–"))
            alert = AlertItem(title: t(.rulesUnreadableTitle), message: message)
            notify(title: t(.rulesUnreadableTitle), body: message)
        case .skippedRules(let count, let keptAs):
            let message = withCopyHoldNotice(t(.rulesSkippedMessage, count, keptAs ?? "–"))
            alert = AlertItem(title: t(.rulesSkippedTitle), message: message)
            notify(title: t(.rulesSkippedTitle), body: message)
        }
    }

    /// Kural dosyasının kopyası saklanamadığı için bekleniyorsa kopya bir kez daha denenir; yine olmazsa kullanıcıya bu
    /// oturumda değişikliklerin kaydedilmeyeceği söylenir.
    private func withCopyHoldNotice(_ message: String) -> String {
        guard holdsUnreadableDocument else { return message }
        continueWithoutUnreadableDocument()
        return holdsUnreadableDocument ? message + "\n\n" + t(.rulesCopyFailedHold) : message
    }

    /// Okunamayan kural dosyası uyarısı: yedek varsa en yenisinin tarihi söylenir ve var olan "Yedekten Geri Yükle…"
    /// seçicisi önerilir; yoksa fabrika kurallarıyla sürülür.
    func presentUnreadableDocumentAlert(keptAs: String?) {
        // Uyarı ana pencerede gösterilir: karar bekleyen durum pencere kapalıyken sürmesin.
        presentMainWindow()
        let backups = backupStore.backups()
        var message = t(.rulesUnreadableMessage, keptAs ?? "–") + "\n\n"
        if let newest = backups.first {
            message += t(.rulesUnreadableBackups, backups.count, settings.date(backupStore.modifiedDate(newest)))
            alert = AlertItem(
                title: t(.rulesUnreadableTitle), message: message, actionTitle: t(.menuRestoreBackup),
                action: { [weak self] in
                    guard let self else { return }
                    presentMainWindow()
                    presentRestoreChooser = true
                }, cancelTitle: t(.rulesUnreadableContinue), cancelAction: { [weak self] in self?.continueWithoutUnreadableDocument() }
            )
            remindUnreadableDocumentDecision()
        } else {
            alert = AlertItem(title: t(.rulesUnreadableTitle), message: message + t(.rulesUnreadableNoBackups))
            continueWithoutUnreadableDocument()
        }
    }

    /// Karar beklerken uyarı kaybolursa (açılışta başka bir uyarı onun yerini aldı; kullanıcı yedek seçmeye gitti ama
    /// seçici, dosya paneli ya da onay iptal edildi ya da kilit engelledi) ekran boşalınca uyarı yeniden gösterilir.
    /// Karar verilmeden kurallar ne uzantıya gönderilir ne de diske yazılır, bu yüzden durum açık bırakılmaz.
    func remindUnreadableDocumentDecision() {
        unreadableDecisionTask?.cancel()
        unreadableDecisionTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, holdsUnreadableDocument else { return }
                if alert == nil, !presentRestoreChooser, pendingImport == nil {
                    presentUnreadableDocumentAlert(keptAs: unreadableCopies.first?.lastPathComponent)
                    return
                }
            }
        }
    }

    /// Kullanıcı okunamayan dosya yerine şimdiki kurallarla sürmeyi seçti (ya da yedekten geri yükledi, fabrika
    /// ayarlarına döndü): yapılandırma uzantıya gönderilir, kayıt ve günlük yedekler sürer. Okunamayan dosyanın kopyası
    /// saklanamadıysa ilk kayıt onun üzerine yazacağı için beklemeye devam edilir.
    func continueWithoutUnreadableDocument() {
        guard holdsUnreadableDocument, releaseUnreadableDocumentHold() else { return }
        pushConfiguration()
        scheduleSave(after: Self.editSaveDelay)
    }

    /// Bekleme kalkar (yedekten geri yükleme ve fabrika ayarları da bunu çağırır, ardından belgeyi kendileri yazar).
    /// Okunamayan dosyanın kopyası saklanamadıysa kalkmaz: ilk kayıt özgün dosyanın üzerine yazardı.
    @discardableResult
    func releaseUnreadableDocumentHold() -> Bool {
        guard holdsUnreadableDocument else { return true }
        if !unreadableCopies.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            unreadableCopies = store.keepCopiesOfUnreadable(includingPreviousCopy: true)
            guard !unreadableCopies.isEmpty else {
                log.error(.rules, "The unreadable rule file could not be copied; it is not overwritten in this session")
                return false
            }
        }
        holdsUnreadableDocument = false
        unreadableDecisionTask?.cancel()
        unreadableDecisionTask = nil
        log.warning(.rules, "Continuing without the unreadable rule file", detail: unreadableCopies.map(\.lastPathComponent).joined(separator: ", "))
        return true
    }

    var document: RuleDocument {
        RuleDocument(rules: rules, profiles: profiles, blocklists: blocklists, activeProfileID: activeProfileID, profileSwitching: profileSwitching, expiredRules: expiredRules, folders: folders)
    }

    /// Değişiklikler kısa bir gecikmeyle tek seferde yazılır; uzantıya da yeni yapılandırma gönderilir.
    func documentChanged() {
        enforceGlobalRuleGate()
        pushConfiguration()
        refreshShadowOutcomes()
        scheduleSave(after: Self.editSaveDelay)
    }

    /// Kullanıcı değişikliği en geç bu kadar sonra, yalnızca sayaç değişikliği en geç `counterSaveDelay` sonra yazılır.
    static let editSaveDelay: Duration = .milliseconds(400)
    static let counterSaveDelay: Duration = .seconds(5)

    /// Belgeyi `delay` sonra yazar. Daha erken yazılacak bir kayıt bekliyorsa ona dokunulmaz (o, yazarken belgenin en
    /// son hâlini alır): böylece her kayıt ilk isteğinden en çok kendi gecikmesi kadar sonra diske ulaşır; art arda
    /// gelen istekler (uzantının kural kullanım sayaçları dahil) kaydı süresiz erteleyemez.
    func scheduleSave(after delay: Duration) {
        // Okunamayan kural dosyası yerine fabrika kümesiyle açıldıysa kullanıcı karar verene dek hiçbir şey yazılmaz.
        // Kaldırma sırasında veriler silindiyse de yazılmaz (silinen dosya geri gelmesin).
        guard !holdsUnreadableDocument, !uninstallDeletedData else { return }
        let due = ContinuousClock.now + delay
        if saveTask != nil, let pending = saveDueAt, pending <= due { return }
        saveTask?.cancel()
        saveDueAt = due
        saveTask = Task { [weak self] in
            try? await Task.sleep(until: due, clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            saveTask = nil
            saveDueAt = nil
            let document = document
            do {
                try await saveQueue.save(document)
            } catch {
                log.error(.rules, "Rule file could not be saved", detail: error.localizedDescription)
            }
        }
    }

    /// Hemen yazar (uygulama kapanırken).
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        saveDueAt = nil
        // Kaldırmada veriler silindiyse (ör. oturum kapanırken) silinen dosya yeniden yazılmaz.
        guard !uninstallDeletedData else { return }
        guard !holdsUnreadableDocument else {
            log.warning(.rules, "The rule file was left as it was: the user has not decided about the unreadable file yet")
            return
        }
        do {
            try saveQueue.saveNow(document)
        } catch {
            log.error(.rules, "Rule file could not be saved", detail: error.localizedDescription)
        }
    }

    // MARK: - Pencereler ve bildirimler

    func registerWindowOpener(_ opener: @escaping (String) -> Void) {
        if windowOpener == nil { windowOpener = opener }
    }

    func openWindow(_ id: String) {
        // Testlerde (paketlenmemiş çalıştırma) uygulama nesnesi olmayabilir.
        if let app = NSApp { app.activate(ignoringOtherApps: true) }
        windowOpener?(id)
    }

    func presentMainWindow(section: SidebarSection? = nil) {
        if let section { selectedSection = section }
        openWindow(WindowID.main)
    }

    func showToast(_ message: String, systemImage: String = "checkmark.circle.fill") {
        toast = Toast(message: message, systemImage: systemImage)
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    func showError(_ message: String, detail: String? = nil) {
        alert = AlertItem(title: t(.errorTitle), message: detail.map { message + "\n\n" + $0 } ?? message)
    }

    // MARK: - Düzenleme kilidi

    var canEdit: Bool { editingLock != .locked }

    /// Kilidi açmak için yönetici kimlik doğrulaması (Touch ID ya da parola).
    func unlockEditing(untilQuit: Bool) async {
        guard editingLock == .locked else { return }
        // Kuruluş kilidi zorunlu kıldıysa yalnızca bu oturum için açılabilir.
        if !untilQuit, managed.isManaged(ManagedConfiguration.lockEditing), settings.securityLockEditing {
            showToast(t(.managedSettingToast), systemImage: "building.2")
            return
        }
        // Kalıcı açma, korumalı işareti siler: yönetici parolası penceresinin kendisi kimlik doğrulamasıdır.
        if !untilQuit, lockMarkerPresent {
            guard await runAsAdministrator(lockMarker.removeCommand, failure: .securityLockFailed) != nil else { return }
            lockMarkerPresent = lockMarker.isPresent
            guard !lockMarkerPresent else { return }
            editingLock = .unlocked
            settings.securityLockEditing = false
            log.info(.app, "Editing unlocked; the protected lock marker was removed")
            return
        }
        let ok = await LocalAuthenticator.authenticate(reason: t(.securityUnlockReason))
        if ok {
            editingLock = untilQuit ? .unlockedUntilQuit : .unlocked
            if !untilQuit { settings.securityLockEditing = false }
            log.info(.app, "Editing unlocked\(untilQuit ? " until quit" : "")")
        }
    }

    func lockEditing() {
        settings.securityLockEditing = true
        editingLock = .locked
        Task { await protectLock() }
    }

    /// Kilidi yönetici korumalı işaretle sağlamlaştırır ve korunan kuralların root'a ait kopyasını alır (yönetici parolası
    /// sorulur; vazgeçilirse kilit tercihte kalır). İşaret zaten varsa yalnızca kopya yenilenir.
    @discardableResult
    func protectLock() async -> Bool {
        // Okunamayan kural dosyası için karar beklenirken bellekte fabrika kümesi var: kopyası alınsaydı sonraki açılışta
        // kullanıcının kuralları "dışarıdan değiştirildi" sayılıp fabrika kümesine döndürülürdü. Karar verilince yeniden denenir.
        guard !holdsUnreadableDocument else {
            log.warning(.app, "The lock was not protected: the decision about the unreadable rule file is still pending")
            alert = AlertItem(title: t(.securityLockFailed), message: t(.securityLockWaitsForRuleFile))
            return false
        }
        guard Bundle.main.bundleIdentifier == ParavanIPC.appBundleIdentifier else { return false }
        // Kopya geçici dosyaya yazılmaz: parola penceresi açıkken kullanıcının süreçleri dosyayı değiştirebilirdi.
        let snapshot: Data
        do {
            // Kopya bu hesabındır: açılışta kimliği karşılaştırılır.
            var copy = LockSnapshot(document: document)
            copy.uid = lockMarker.uid
            snapshot = try EditingLockMarker.encodeSnapshot(copy)
        } catch {
            log.error(.app, "Lock snapshot could not be prepared", detail: error.localizedDescription)
            return false
        }
        guard await runAsAdministrator(lockMarker.createCommand(snapshot: snapshot), failure: .securityLockFailed) != nil else { return false }
        lockMarkerPresent = lockMarker.isPresent
        if lockMarkerPresent { log.info(.app, "Editing lock protected by an administrator marker and rule snapshot") }
        return lockMarkerPresent
    }

    /// Kilit korumalıyken kural dosyası dışarıdan değiştirildiyse korunan kısım kopyadan geri yüklenir (açılışta).
    func enforceLockSnapshot() {
        guard lockMarkerPresent else { return }
        // Kopya oturum kurallarını izlemez: dosyada bulunan oturum izin ve sor kuralları bu süreçte oluşturulmadı
        // (dosya yalnızca açılışta okunur); elle eklenmiş olabilirler ve atılır. Kilitliyken uyarıların oluşturduğu
        // oturum kuralları bu süreç boyunca kalır, uygulama yeniden açılınca o programlar yeniden sorulur.
        let untrusted = rules.filter(LockSnapshot.isUntrustedAtLaunch)
        if !untrusted.isEmpty {
            rules.removeAll(where: LockSnapshot.isUntrustedAtLaunch)
            log.warning(.rules, "Removed \(untrusted.count) session allow or ask rule(s) found in the rule file while the protected lock is on")
        }
        let allowsSwitching = settings.lockAllowsProfileSwitching
        let read = lockMarker.readSnapshot()
        if read == .unreadable {
            // Bu hesabın işareti var ama kopyası okunamıyor (ya da başka bir hesabın): kilit kalır, hiçbir şey geri
            // yüklenmez; kullanıcıya söylenir. Kopya, kilit bu oturum için açılıp uygulamadan çıkılınca yenilenir.
            lockSnapshotUnreadableNotice = true
            log.error(.app, "The protected rule snapshot of this account could not be read; nothing was restored and editing stays locked")
        }
        guard case .loaded(let snapshot) = read, !snapshot.matches(document, allowsProfileSwitching: allowsSwitching) else {
            if !untrusted.isEmpty { documentChanged() }
            return
        }
        // Girdileri açıklanmadan değişen listeler yeniden indirilir ("güncelleme yok" seçili olanlar da).
        let stale = snapshot.listsNeedingUpdate(document)
        let restored = snapshot.restore(into: document, allowsProfileSwitching: allowsSwitching)
        rules = restored.rules
        profiles = restored.profiles
        blocklists = restored.blocklists
        folders = restored.folders
        activeProfileID = restored.activeProfileID
        profileSwitching = restored.profileSwitching
        lockRestoreNotice = true
        log.warning(.rules, "The rule file was changed outside Paravan while editing was locked; the protected rules were restored")
        // Kural dosyası okunamadıysa korunan kurallar kopyadan geldi: kullanıcıya fabrika kümesi değil, önceki bir kopya
        // yüklendiği söylenir ve beklemeye gerek kalmaz (okunamayan dosyanın kopyası saklanabildiyse).
        if holdsUnreadableDocument, releaseUnreadableDocumentHold() {
            documentLoadProblem = .usedPreviousCopy(keptAs: unreadableCopies.first?.lastPathComponent)
        }
        // Korunan kopyadan gelen kurallar yönetici onaylıdır: "herkes" kuralları daraltılmaz.
        performAuthorizedGlobalChange { documentChanged() }
        if !stale.isEmpty {
            log.warning(.rules, "\(stale.count) blocklist(s) lost entries outside Paravan while editing was locked; they are downloaded again")
            Task { [weak self] in for id in stale { await self?.updateBlocklist(id) } }
        }
    }

    /// "Bu oturum için" açılmış korumalı kilit: korunan kurallar değiştiyse (ya da bu hesabın kopyası okunamıyorsa) kopya,
    /// kapanışta yönetici izniyle yenilenir.
    var lockSnapshotIsStale: Bool {
        guard lockMarkerPresent else { return false }
        switch lockMarker.readSnapshot() {
        case .loaded(let snapshot): return !snapshot.matches(document, allowsProfileSwitching: settings.lockAllowsProfileSwitching)
        case .unreadable: return true
        case .missing: return false
        }
    }

    /// Kilitliyse uyarı gösterip false döndürür.
    func requireEditing() -> Bool {
        guard canEdit else {
            alert = AlertItem(
                title: t(.securityLockedTitle), message: t(.securityLockedMessage), actionTitle: t(.securityUnlock),
                action: { [weak self] in Task { await self?.unlockEditing(untilQuit: true) } }
            )
            return false
        }
        return true
    }

    // MARK: - Güncelleme izni

    func presentUpdateConsent() {
        alert = AlertItem(
            title: t(.consentTitle), message: t(.consentMessage), actionTitle: t(.consentAllow),
            action: { [weak self] in self?.respondToUpdateConsent(true) }, cancelTitle: t(.consentDeny),
            cancelAction: { [weak self] in self?.respondToUpdateConsent(false) }
        )
    }

    func respondToUpdateConsent(_ allow: Bool) {
        settings.updateConsentAsked = true
        settings.checkUpdatesAtLaunch = allow
        guard allow else { return }
        Task { await checkForAppUpdate(interactive: false) }
    }

    /// Uygulama kapanıyor: belge yazılır, örnekleme durur.
    func terminate() {
        if !uninstallDeletedData {
            saveNow()
            saveHistoryNow()
            saveSignaturesNow()
        }
        samplingTask?.cancel()
        clockTask?.cancel()
        nettopTask?.cancel()
        blocklistTask?.cancel()
        pruneTask?.cancel()
    }
}
