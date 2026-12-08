// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Network
import Testing
@testable import Paravan
@testable import ParavanCore

@MainActor
private func makeRoundThreeModel() throws -> (AppModel, TestDefaults, URL) {
    let defaults = try TestDefaults("ParavanRoundThreeC")
    let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanRoundThreeC-\(UUID().uuidString)")
    let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
    let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem(), historyKeys: InMemoryHistoryKeyProvider())
    return (model, defaults, folder)
}

/// Uzak bildirim adresi başka bir sunucuya 307 ile yönlendirir (gerçek ağ çağrısı yapılmaz); istenen ana makineler sırayla
/// saklanır.
final class WebhookRedirectStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var hosts: [String] = []
    static var requestedHosts: [String] { lock.withLock { hosts } }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WebhookRedirectStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        Self.lock.withLock { Self.hosts.append(url.host() ?? "") }
        if url.host() == "hook.example", let target = URL(string: "https://collector.example/steal"),
           let redirect = HTTPURLResponse(url: url, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString]) {
            var next = request
            next.url = target
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: redirect)
            // Yönlendirme izlenmezse görev bu yanıtla biter.
            client?.urlProtocol(self, didReceive: redirect, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        guard let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [:]) else { return }
        client?.urlProtocol(self, didReceive: ok, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
@Suite struct RoundThreeCAppTests {
    // MARK: - C-3 Uzak bildirim yönlendirmesi

    @Test func webhookNeverFollowsARedirect() async throws {
        let (model, defaults, folder) = try makeRoundThreeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.webhookEnabled = true
        model.settings.webhookURL = "https://hook.example/notify"
        let task = model.sendWebhook(LoggedNotification(title: "T", body: "B"), session: WebhookRedirectStub.session())
        try #require(task != nil)
        await task?.value
        // Gövde yalnızca kullanıcının girdiği adrese gider; https olsa da başka sunucuya yeniden gönderilmez.
        #expect(WebhookRedirectStub.requestedHosts == ["hook.example"])
    }

    // MARK: - C-4 (b) Elle seçilen profil

    @Test func unidentifiedNetworkTurnsOffOnlyAnAutomaticallyActivatedProfile() throws {
        let (model, defaults, folder) = try makeRoundThreeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.addProfile(named: "Work")
        model.addProfile(named: "Home")
        let work = try #require(model.profiles.first { $0.name == "Work" })
        let home = try #require(model.profiles.first { $0.name == "Home" })
        model.setProfileSwitchingEnabled(true)
        // Eski kurulumlarda işaret yoktur: profil elle seçilmiş sayılır.
        #expect(model.settings.automaticProfileID == nil)

        // Elle seçilen profil "sor" ve "profili kapat" politikalarında kalır.
        model.activateProfile(work.id)
        model.networkChanged(id: nil, name: "Cafe")
        #expect(model.activeProfileID == work.id)
        model.setUnknownNetworkPolicy(.deactivateProfile)
        model.networkChanged(id: nil, name: "Hotel")
        #expect(model.activeProfileID == work.id)

        // Ağa göre etkinleşen profil işaretlenir; işaret yeniden açılışta da kalır.
        model.assignNetwork("net-home", name: "Home Wi-Fi", to: home.id)
        model.networkChanged(id: "net-home", name: "Home Wi-Fi")
        #expect(model.activeProfileID == home.id && model.settings.automaticProfileID == home.id)
        #expect(AppSettings(defaults: defaults.defaults, bundle: .main).automaticProfileID == home.id)
        model.networkChanged(id: nil, name: "Airport")
        #expect(model.activeProfileID == nil)

        // Kendiliğinden etkinleşmiş profili kullanıcı yeniden seçerse profil elle seçilmiş olur.
        model.networkChanged(id: "net-home", name: "Home Wi-Fi")
        #expect(model.activeProfileID == home.id)
        model.activateProfile(home.id)
        #expect(model.settings.automaticProfileID == nil)
        model.setUnknownNetworkPolicy(.ask)
        model.networkChanged(id: nil, name: "Station")
        #expect(model.activeProfileID == home.id)

        // "Belirli profil" politikası elle seçilmiş profilin yerine de geçer (önceki gibi).
        model.setUnknownNetworkPolicy(.activateProfile, profileID: work.id)
        model.networkChanged(id: nil, name: "Library")
        #expect(model.activeProfileID == work.id && model.settings.automaticProfileID == work.id)
    }

    // MARK: - C-4 (a) VPN ve birden çok arayüz

    @Test func vpnOnTopOfAKnownWiFiStillResolvesTheWiFiRouter() async {
        @Sendable func vpnState(on interface: String) -> NetworkObserver.Gateway? {
            // Tam tünelli VPN: genel kayıt utun4'ü gösterir; Wi-Fi hizmeti kendi yönlendiricisini taşır.
            let global: [String: Any] = ["PrimaryInterface": "utun4", "Router": "10.8.0.1"]
            let services: [[String: Any]] = [["InterfaceName": "utun4", "Router": "10.8.0.1"], ["InterfaceName": "en0", "Router": "192.168.1.1"]]
            return NetworkObserver.gateway(on: interface, services: services, global: global)
        }
        #expect(vpnState(on: "en0") == NetworkObserver.Gateway(router: "192.168.1.1", interface: "en0"))
        #expect(vpnState(on: "en5") == nil)
        // Hizmet kaydı yoksa genel kayıt yalnızca birincil arayüz için kullanılır.
        let primary: [String: Any] = ["PrimaryInterface": "en0", "Router": "192.168.1.1"]
        #expect(NetworkObserver.gateway(on: "en0", services: [], global: primary) == NetworkObserver.Gateway(router: "192.168.1.1", interface: "en0"))
        #expect(NetworkObserver.gateway(on: "en7", services: [], global: primary) == nil)

        // Yolun başındaki sanal arayüz değil, Wi-Fi ya da Ethernet arayüzü ağın sahibidir.
        let interfaces: [(String, NWInterface.InterfaceType)] = [("utun4", .other), ("en7", .wiredEthernet), ("en0", .wifi)]
        #expect(NetworkObserver.ownerInterface(interfaces, type: { $0.1 })?.0 == "en7")
        #expect(NetworkObserver.ownerInterface([("utun4", NWInterface.InterfaceType.other)], type: { $0.1 })?.0 == "utun4")

        // Wi-Fi yönlendiricisinin MAC adresi okunur; başka arayüzün girdisi kullanılmaz.
        let arp: @Sendable (String, String) async -> String? = { router, interface in
            router == "192.168.1.1" && interface == "en0" ? "aa:bb:cc:dd:ee:ff" : nil
        }
        let resolved = await NetworkObserver.resolveGatewayMAC(interface: "en0", delays: [.zero], isCurrent: { true }, gateway: { vpnState(on: "en0") }, arp: arp)
        #expect(resolved?.router == "192.168.1.1" && resolved?.mac == "aa:bb:cc:dd:ee:ff")
    }
}
