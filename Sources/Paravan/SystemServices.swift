// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreWLAN
import Foundation
import LocalAuthentication
import Network
import ParavanCore
import ServiceManagement
import SystemConfiguration
import UserNotifications

// MARK: - Giriş öğesi

/// Girişte açılma kaydı (`SMAppService.mainApp`); testler sahte bir kayıt verir.
protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

struct SMAppServiceLoginItem: LoginItemService {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// "Girişte aç" ayarının durumu. Kaynağı sistemdir: kullanıcı Sistem Ayarları'ndan da kapatabilir.
enum LoginItemState: Equatable {
    case off, on, needsApproval

    init(_ status: SMAppService.Status) {
        switch status {
        case .enabled: self = .on
        case .requiresApproval: self = .needsApproval
        case .notRegistered, .notFound: self = .off
        @unknown default: self = .off
        }
    }

    var isRequested: Bool { self == .on || self == .needsApproval }
}

extension AppModel {
    func refreshLoginItem() {
        let state = LoginItemState(loginItem.status)
        if state != loginItemState { loginItemState = state }
    }

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try loginItem.register() } else { try loginItem.unregister() }
            settings.launchAtLogin = on
        } catch {
            alert = AlertItem(title: t(.errorTitle), message: t(.loginItemFailed, error.localizedDescription))
        }
        refreshLoginItem()
    }

    func openLoginItemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

// MARK: - Yerel kimlik doğrulama

/// Düzenleme kilidini açmak için yönetici doğrulaması. Oturumdaki kullanıcı yöneticiyse Touch ID ya da kendi parolası
/// yeter; standart kullanıcıda macOS bir yöneticinin adını ve parolasını sorar (`system.privilege.admin`).
enum LocalAuthenticator {
    static func authenticate(reason: String) async -> Bool {
        guard isCurrentUserAdmin() else { return await authenticateAdministrator(reason: reason) }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            AppLog.shared.warning(.app, "Local authentication unavailable", detail: error?.localizedDescription)
            return false
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            AppLog.shared.info(.app, "Local authentication cancelled or failed", detail: error.localizedDescription)
            return false
        }
    }

    /// Oturumdaki kullanıcı "admin" grubunda mı?
    static func isCurrentUserAdmin() -> Bool {
        guard let admin = getgrnam("admin")?.pointee.gr_gid else { return false }
        var count: Int32 = 64
        var groups = [Int32](repeating: 0, count: Int(count))
        guard getgrouplist(NSUserName(), Int32(getgid()), &groups, &count) != -1 else { return false }
        return groups.prefix(Int(count)).contains(Int32(bitPattern: admin))
    }

    /// Standart kullanıcı: yönetici adı ve parolası (Yetkilendirme Hizmetleri).
    private static func authenticateAdministrator(reason: String) async -> Bool {
        await Task.detached {
            var authorization: AuthorizationRef?
            guard AuthorizationCreate(nil, nil, [], &authorization) == errAuthorizationSuccess, let authorization else { return false }
            defer { AuthorizationFree(authorization, []) }
            let status = "system.privilege.admin".withCString { name -> OSStatus in
                var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
                return withUnsafeMutablePointer(to: &item) { pointer in
                    var rights = AuthorizationRights(count: 1, items: pointer)
                    return AuthorizationCopyRights(authorization, &rights, nil, [.interactionAllowed, .extendRights, .destroyRights], nil)
                }
            }
            if status != errAuthorizationSuccess { AppLog.shared.info(.app, "Administrator authentication cancelled or failed (\(status))") }
            return status == errAuthorizationSuccess
        }.value
    }
}

// MARK: - Bildirimler

enum Notifications {
    nonisolated(unsafe) private static var requested = false

    static func requestAuthorizationIfNeeded() {
        guard !requested, Bundle.main.bundleIdentifier == ParavanIPC.appBundleIdentifier else { return }
        requested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error { AppLog.shared.warning(.app, "Notification permission failed", detail: error.localizedDescription) }
            AppLog.shared.info(.app, "Notification permission \(granted ? "granted" : "denied")")
        }
    }

    /// Yalnızca gerçek uygulama paketi bildirim gönderir (testlerde `UNUserNotificationCenter` çöker).
    static func post(title: String, body: String) {
        guard Bundle.main.bundleIdentifier == ParavanIPC.appBundleIdentifier else { return }
        requestAuthorizationIfNeeded()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Kural eşleşme sesi (sistem sesleri); testlerde çalınmaz.
    static func playSound(named name: String) {
        guard Bundle.main.bundleIdentifier == ParavanIPC.appBundleIdentifier else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }
}

// MARK: - Ağ gözlemcisi

/// Bağlı ağın kimliği (`NetworkIdentity`): yönlendiricinin MAC adresine, o okunamıyorsa Wi-Fi erişim noktasının
/// BSSID'sine bağlıdır; SSID (konum izni varsa) görünen addır. İkisi de bilinmiyorsa ağ kimliksiz bildirilir.
/// Yol güncellemeleri arka plan kuyruğunda gelir; bildirim ana iş parçacığına aktarılır.
nonisolated final class NetworkObserver: @unchecked Sendable {
    /// Yol güncellemesinden okunan, kimliğin girdileri.
    struct Facts: Sendable {
        var interfaceName: String
        var isWiFi: Bool
        var typeName: String
        var ssid: String?
        var bssid: String?
        var router: String?
    }

    /// Ağ geçidinin MAC adresi ağa katıldıktan hemen sonra ARP tablosunda olmayabilir: bu aralıklarla yeniden bakılır.
    static let retryDelays: [Duration] = [.zero, .milliseconds(500), .seconds(1), .seconds(2), .seconds(4)]

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.babadogantech.paravan.network")
    private let lock = NSLock()
    private var lastKey: String?
    private var generation = 0
    private var handler: (@Sendable (String?, String?) -> Void)?

    /// Ana iş parçacığında çağrılır.
    var onChange: (@MainActor (String?, String?) -> Void)? {
        didSet {
            let onChange = self.onChange
            lock.withLock {
                handler = { id, name in Task { @MainActor in onChange?(id, name) } }
            }
        }
    }

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let facts = Self.facts(path)
            let generation = lock.withLock { () -> Int in
                self.generation += 1
                return self.generation
            }
            Task { await self.resolve(facts, generation: generation) }
        }
        monitor.start(queue: queue)
    }

    func stop() { monitor.cancel() }

    /// Kimliği çözer ve bildirir. Bu sırada yol yeniden değiştiyse (daha yeni bir kuşak) sonuç atılır.
    private func resolve(_ facts: Facts?, generation: Int) async {
        guard let facts else {
            report(id: nil, name: nil, generation: generation)
            return
        }
        var router = facts.router
        var routerMAC: String?
        if facts.router != nil {
            guard let resolved = await Self.resolveGatewayMAC(
                interface: facts.interfaceName, delays: Self.retryDelays,
                isCurrent: { [self] in lock.withLock { self.generation == generation } },
                gateway: { Self.gateway(on: facts.interfaceName) }, arp: Self.gatewayMAC
            ) else { return }
            router = resolved.router ?? router
            routerMAC = resolved.mac
        }
        let result = NetworkIdentity.identify(isWiFi: facts.isWiFi, typeName: facts.typeName, ssid: facts.ssid, bssid: facts.bssid, router: router, routerMAC: routerMAC)
        report(id: result.id, name: result.name, generation: generation)
    }

    /// Varsayılan ağ geçidi: adresi ve hangi arayüzden gidildiği.
    nonisolated struct Gateway: Equatable, Sendable {
        var router: String
        var interface: String?
    }

    /// Ağ geçidinin MAC adresi. Ağ değişirken yol güncellemesindeki geçit adresi ve ARP tablosu bir an önceki ağı
    /// gösterebilir (aynı arayüzde eski geçidin girdisi): bu yüzden her denemede güncel geçit yeniden okunur; ARP
    /// girdisi yalnızca geçit, yol güncellemesinin arayüzünden gidiyorsa ve okumanın öncesinde ve sonrasında aynı
    /// kaldıysa kabul edilir. Doğrulanamayan okuma yeniden denenir; hiçbiri doğrulanamazsa MAC nil döner (eski değer
    /// değil). `isCurrent` false olursa (daha yeni bir yol güncellemesi) nil döner: sonuç atılmalıdır.
    nonisolated static func resolveGatewayMAC(
        interface: String, delays: [Duration], isCurrent: @Sendable () -> Bool,
        gateway: @Sendable () -> Gateway?, arp: @Sendable (String, String) async -> String?
    ) async -> (router: String?, mac: String?)? {
        var router: String?
        for delay in delays {
            if delay != .zero { try? await Task.sleep(for: delay) }
            guard isCurrent() else { return nil }
            guard let before = gateway(), before.interface == interface else { continue }
            router = before.router
            let mac = await arp(before.router, interface)
            guard isCurrent() else { return nil }
            guard gateway() == before else { continue }
            if let mac { return (before.router, mac) }
        }
        return (router, nil)
    }

    private func report(id: String?, name: String?, generation: Int) {
        let handler: (@Sendable (String?, String?) -> Void)? = lock.withLock {
            guard self.generation == generation else { return nil }
            let key: String? = id == nil && name == nil ? nil : (id ?? "") + "\u{0}" + (name ?? "")
            guard key != lastKey else { return nil }
            lastKey = key
            return self.handler
        }
        handler?(id, name)
    }

    static func facts(_ path: NWPath) -> Facts? {
        guard path.status == .satisfied, let interface = ownerInterface(path.availableInterfaces, type: \.type) else { return nil }
        let typeName: String
        switch interface.type {
        case .wifi: typeName = "Wi-Fi"
        case .wiredEthernet: typeName = "Ethernet"
        case .cellular: typeName = "Cellular"
        case .loopback: typeName = "Loopback"
        case .other: typeName = interface.name
        @unknown default: typeName = interface.name
        }
        var facts = Facts(interfaceName: interface.name, isWiFi: interface.type == .wifi, typeName: typeName, router: gateway(on: interface.name)?.router)
        if facts.isWiFi, let wifi = CWWiFiClient.shared().interface(withName: interface.name) {
            facts.ssid = wifi.ssid()
            facts.bssid = wifi.bssid()
        }
        return facts
    }

    /// Ağın sahibi olan arayüz: yolun ilk Wi-Fi ya da Ethernet arayüzü. Tam tünelli bir VPN ya da başka bir sanal arayüz
    /// yolun başında olsa da ağ, yönlendiricisine ulaşılan fiziksel arayüzle tanınır; böyle bir arayüz yoksa ilk arayüz.
    nonisolated static func ownerInterface<T>(_ interfaces: [T], type: (T) -> NWInterface.InterfaceType) -> T? {
        interfaces.first { [.wifi, .wiredEthernet].contains(type($0)) } ?? interfaces.first
    }

    /// Arayüzün IPv4 ağ geçidi: o arayüzdeki ağ hizmetinin yönlendiricisi (`State:/Network/Service/<kimlik>/IPv4` →
    /// Router, InterfaceName; hizmetler `Setup:/Network/Global/IPv4` sırasıyla). VPN birincil arayüz olsa da Wi-Fi ya da
    /// Ethernet hizmetinin yönlendiricisi bulunur. Hizmet bulunamazsa genel kayıt yalnızca birincil arayüz bu arayüzse
    /// kullanılır.
    nonisolated static func gateway(on interface: String) -> Gateway? {
        guard let store = SCDynamicStoreCreate(nil, "Paravan" as CFString, nil, nil) else { return nil }
        let order = (SCDynamicStoreCopyValue(store, "Setup:/Network/Global/IPv4" as CFString) as? [String: Any])?["ServiceOrder"] as? [String] ?? []
        let services = order.compactMap { SCDynamicStoreCopyValue(store, "State:/Network/Service/\($0)/IPv4" as CFString) as? [String: Any] }
        let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        return gateway(on: interface, services: services, global: global)
    }

    /// `gateway(on:)` hesabı (testler için sistemden bağımsız).
    nonisolated static func gateway(on interface: String, services: [[String: Any]], global: [String: Any]?) -> Gateway? {
        if let router = services.first(where: { $0["InterfaceName"] as? String == interface && $0["Router"] is String })?["Router"] as? String {
            return Gateway(router: router, interface: interface)
        }
        guard let global, global["PrimaryInterface"] as? String == interface, let router = global["Router"] as? String else { return nil }
        return Gateway(router: router, interface: interface)
    }

    /// Ağ geçidinin MAC adresi: ARP tablosu sabit argümanlı `arp -an` ile okunur (adres komuta verilmez).
    nonisolated static func gatewayMAC(router: String, interface: String) async -> String? {
        guard let result = try? await CommandRunner(path: "/usr/sbin/arp").run(["-an"], timeout: 10, quiet: true) else { return nil }
        return NetworkIdentity.gatewayMAC(arpOutput: result.stdout, router: router, interface: interface)
    }
}

// MARK: - Launch Services

/// Yeni derlemenin ilk açılışında paket Launch Services'a yeniden kaydedilir; Finder servisi ve belge türleri güncel kalır.
enum LaunchServicesRegistration {
    static let key = "lastRegisteredBuild"

    static func registerIfBuildChanged(defaults: UserDefaults = .standard) {
        let build = AppInfo.version + "-" + AppInfo.build
        guard Bundle.main.bundleIdentifier == ParavanIPC.appBundleIdentifier, defaults.string(forKey: key) != build else { return }
        let status = LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
        if status == noErr {
            defaults.set(build, forKey: key)
            AppLog.shared.info(.app, "Registered the bundle with Launch Services for build \(build)")
        } else {
            AppLog.shared.warning(.app, "Launch Services registration failed (\(status))")
        }
    }
}

// MARK: - Finder servisleri

/// Finder sağ tık menüsü: bir uygulama için "İnternet erişimini engelle" ya da "bağlantılarını göster".
final class FinderServices: NSObject {
    @objc func blockWithParavan(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        for url in urls(from: pasteboard) { AppModel.shared.createRule(forApplicationAt: url, action: .deny) }
        requestActivationFromBackground()
        AppModel.shared.presentMainWindow(section: .allRules)
        bringWindowToFront(WindowID.main)
    }

    @objc func showConnectionsWithParavan(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        if let url = urls(from: pasteboard).first {
            let executable = Bundle(url: url)?.executableURL?.path ?? url.path
            // Yalnızca süreç seçilir: temel doğrulama yeter (tam doğrulama büyük paketlerde ana iş parçacığını dondurur).
            let identity = CodeSignature.identity(from: CodeSignature.info(path: executable, validation: .basic), fallbackPath: executable)
            AppModel.shared.selectProcess(identity)
            AppModel.shared.monitorSearchText = identity.displayName
        }
        requestActivationFromBackground()
        AppModel.shared.openWindow(WindowID.monitor)
        bringWindowToFront(WindowID.monitor)
    }

    /// Servisler sağlayıcıyı Finder öndeyken arka planda başlatır ve macOS 14+ `activate(ignoringOtherApps:)` isteğini
    /// reddedebilir. Kendi paketimizi LaunchServices ile yeniden açmak uygulamayı etkinleştirir; `openWindow` içindeki
    /// `activate` çağrısı yedek olarak kalır.
    private func requestActivationFromBackground() {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration)
    }

    /// Etkinleştirme reddedilse bile pencere öne gelsin. SwiftUI penceresi soğuk açılışta henüz oluşmamış olabilir;
    /// yaklaşık 2 sn boyunca yeniden denenir.
    private func bringWindowToFront(_ id: String, attempt: Int = 0) {
        let windows = (NSApp?.windows ?? []).filter { $0.identifier?.rawValue.hasPrefix(id) == true }
        guard windows.isEmpty else {
            windows.forEach { $0.orderFrontRegardless() }
            return
        }
        guard attempt < 16 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            self.bringWindowToFront(id, attempt: attempt + 1)
        }
    }

    private func urls(from pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}
