// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import ParavanCore

/// Ağ yerine sabit yanıtlar döndürür (gerçek ağ çağrısı yapılmaz). Yanıt, isteğin adresine göre seçilir.
final class CappedDownloadStub: URLProtocol, @unchecked Sendable {
    struct Reply {
        var status = 200
        var body = Data()
        /// Bildirilen `Content-Length` (nil: başlık yok).
        var declaredLength: Int?
        /// true: yanıt hiç gelmez (toplam süre sınırı için).
        var stalls = false
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies: [URL: Reply] = [:]

    static func set(_ reply: Reply, for url: URL) { lock.withLock { replies[url] = reply } }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CappedDownloadStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let reply = Self.lock.withLock({ Self.replies[url] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
            return
        }
        guard !reply.stalls else { return }
        var headers: [String: String] = [:]
        if let length = reply.declaredLength { headers["Content-Length"] = String(length) }
        guard let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite struct CappedDownloadTests {
    private func url(_ name: String) -> URL { URL(string: "https://lists.invalid/\(name)-\(UUID().uuidString)")! }

    private func failure(_ work: () async throws -> Void) async -> URLError.Code? {
        do {
            try await work()
            return nil
        } catch {
            return (error as? URLError)?.code
        }
    }

    @Test func bodyIsCutOffAtTheLimitWhileDownloading() async throws {
        let session = CappedDownloadStub.session()
        // Sınırın altındaki gövde olduğu gibi gelir.
        let small = url("small")
        CappedDownloadStub.set(.init(body: Data("ads.example\n".utf8)), for: small)
        let data = try await CappedDownload.data(for: URLRequest(url: small), session: session, limit: 1024, deadline: 10)
        #expect(String(decoding: data, as: UTF8.self) == "ads.example\n")

        // Boyut bildirmeyen ve sınırı aşan gövde yarıda kesilir.
        let large = url("large")
        CappedDownloadStub.set(.init(body: Data(repeating: 0x61, count: 10_000)), for: large)
        let cut = await failure { _ = try await CappedDownload.data(for: URLRequest(url: large), session: session, limit: 1024, deadline: 10) }
        #expect(cut == .dataLengthExceedsMaximum)

        // Tam sınır kadar gövde de reddedilir (eski denetim "sınırdan küçük" idi).
        let exact = url("exact")
        CappedDownloadStub.set(.init(body: Data(repeating: 0x61, count: 1024)), for: exact)
        let edge = await failure { _ = try await CappedDownload.data(for: URLRequest(url: exact), session: session, limit: 1024, deadline: 10) }
        #expect(edge == .dataLengthExceedsMaximum)

        // Bildirilen boyut sınırı aşıyorsa gövde hiç okunmaz.
        let declared = url("declared")
        CappedDownloadStub.set(.init(body: Data("x".utf8), declaredLength: 5_000_000), for: declared)
        let early = await failure { _ = try await CappedDownload.data(for: URLRequest(url: declared), session: session, limit: 1024, deadline: 10) }
        #expect(early == .dataLengthExceedsMaximum)

        // Başarısız durum kodu.
        let missing = url("missing")
        CappedDownloadStub.set(.init(status: 404, body: Data("no".utf8)), for: missing)
        let status = await failure { _ = try await CappedDownload.data(for: URLRequest(url: missing), session: session, limit: 1024, deadline: 10) }
        #expect(status == .badServerResponse)
    }

    @Test func totalTimeIsLimitedNotOnlyIdleTime() async throws {
        let stalled = url("stalled")
        CappedDownloadStub.set(.init(stalls: true), for: stalled)
        let started = ContinuousClock.now
        let code = await failure {
            _ = try await CappedDownload.data(for: URLRequest(url: stalled, timeoutInterval: 60), session: CappedDownloadStub.session(), limit: 1024, deadline: 0.3)
        }
        #expect(code == .timedOut)
        #expect(ContinuousClock.now - started < .seconds(20))
    }

    @Test func fileDownloadIsCappedAndCleansUp() async throws {
        let session = CappedDownloadStub.session()
        let payload = Data((0..<200_000).map { UInt8($0 % 251) })
        let good = url("file")
        CappedDownloadStub.set(.init(body: payload), for: good)
        let file = try await CappedDownload.file(for: URLRequest(url: good), session: session, limit: 1 << 20, deadline: 20)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try Data(contentsOf: file) == payload)

        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("paravan-download-") }
        let big = url("big-file")
        CappedDownloadStub.set(.init(body: payload), for: big)
        let code = await failure { _ = try await CappedDownload.file(for: URLRequest(url: big), session: session, limit: 100_000, deadline: 20) }
        #expect(code == .dataLengthExceedsMaximum)
        // Yarım dosya bırakılmaz.
        let after = Set((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("paravan-download-") }
        #expect(after.subtracting(before).subtracting([file.lastPathComponent]).isEmpty)
    }

    @Test func limitsFollowThePublishedSizes() {
        #expect(CappedDownload.limit(forApproximateMegabytes: 7) == 64 << 20)
        #expect(CappedDownload.limit(forApproximateMegabytes: 85) == 340 << 20)
        #expect(CappedDownload.blocklistLimit == 64 << 20)
    }
}

@Suite struct BlocklistUpdateTests {
    @Test func onlyHTTPSSourcesAreFetched() {
        #expect(BlocklistUpdate.isFetchable(URL(string: "https://lists.invalid/hosts")!))
        #expect(BlocklistUpdate.isFetchable(URL(string: "HTTPS://lists.invalid/hosts")!))
        #expect(!BlocklistUpdate.isFetchable(URL(string: "http://lists.invalid/hosts")!))
        #expect(!BlocklistUpdate.isFetchable(URL(fileURLWithPath: "/tmp/hosts.txt")))
        #expect(!BlocklistUpdate.isFetchable(URL(string: "ftp://lists.invalid/hosts")!))
    }

    @Test func downloadedGroupCannotApproveOrRehomeItsRules() throws {
        var list = Blocklist(name: "Group", url: URL(string: "https://lists.invalid/group")!, format: .automatic)
        let foreign = UUID()
        var allow = Rule(process: .anyProcess, action: .allow, remote: .domain("ok.example"), isApproved: true, groupID: foreign, origin: .user)
        allow.isEnabled = true
        let deny = Rule(process: .anyProcess, action: .deny, remote: .domain("ads.example"), isApproved: true, groupID: foreign, origin: .user)
        let data = try RuleDocument(rules: [allow, deny]).encoded()

        let parsed = try BlocklistUpdate.parse(data, blocklist: list, approved: false)
        #expect(parsed.format == .paravanRules && parsed.rules.count == 2)
        // Dosyadaki onay, köken ve grup yok sayılır.
        #expect(parsed.rules.allSatisfy { !$0.isApproved && $0.origin == .blocklist && $0.groupID == list.id })
        #expect(Set(parsed.rules.map(\.id)).isDisjoint(with: [allow.id, deny.id]))

        // Grup politikası: izin kuralları reddedilir; biçim ve grup türü sabitlenir.
        list.rejectsAllowRules = true
        let applied = BlocklistUpdate.applied(parsed, blocklist: list, previous: [])
        #expect(applied.count == 1 && applied.first?.action == .deny)
        BlocklistUpdate.record(parsed, on: &list, now: Date(timeIntervalSince1970: 1_000))
        #expect(list.format == .paravanRules && list.isRuleGroup && list.entryCount == 2 && list.lastError == nil)
        #expect(list.lastUpdated == Date(timeIntervalSince1970: 1_000))
    }

    @Test func disabledEntriesAndListStateSurviveAnUpdate() throws {
        var list = Blocklist(name: "Ads", url: URL(string: "https://lists.invalid/ads")!, format: .domains)
        list.disabledEntries = ["track.example"]
        var parsed = try BlocklistUpdate.parse(Data("ads.example\nTrack.example\n".utf8), blocklist: list, approved: true)
        #expect(parsed.rules.count == 2 && parsed.rules.allSatisfy(\.isApproved))
        #expect(parsed.rules.first { $0.remote == .domain("ads.example") }?.isEnabled == true)
        #expect(parsed.rules.first { $0.remote == .domain("track.example") }?.isEnabled == false)
        // Düz liste: grup politikası uygulanmaz.
        #expect(BlocklistUpdate.applied(parsed, blocklist: list, previous: []) == parsed.rules)
        // Liste bu arada kapatıldıysa kurallar güncel duruma göre kapalı gelir.
        list.isEnabled = false
        BlocklistUpdate.refreshEnabled(&parsed.rules, blocklist: list)
        #expect(parsed.rules.allSatisfy { !$0.isEnabled })
    }

    @Test func commandLineUpdateFollowsTheSameRules() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-cli-update-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        var cli = CommandLineTool(
            store: store, backups: BackupStore(directory: folder.appendingPathComponent("Backups")),
            strings: StringTable(bundle: .main), language: "en",
            identify: { path in ProcessIdentity(path: path, displayName: "tool") },
            output: { _ in }
        )
        let secure = Blocklist(name: "Ads", url: URL(string: "https://lists.invalid/ads")!, format: .automatic)
        let plain = Blocklist(name: "Plain", url: URL(string: "http://lists.invalid/plain")!, format: .domains)
        try store.save(RuleDocument(blocklists: [secure, plain]))
        nonisolated(unsafe) var requested: [URL] = []
        cli.fetch = { url in
            requested.append(url)
            return Data("ads.example\ntrack.example\n".utf8)
        }

        // Tercih okunamıyorsa girdiler onaysız gelir; http kaynağı hiç indirilmez.
        #expect(cli.run(["update-rule-groups"]) == CommandLineTool.ExitCode.failure)  // http kaynağı indirilemedi: kısmi başarısızlık
        var saved = try #require(store.load())
        #expect(requested == [secure.url])
        #expect(saved.rules.filter { $0.groupID == secure.id }.count == 2 && saved.rules.allSatisfy { !$0.isApproved })
        #expect(!saved.rules.contains { $0.groupID == plain.id })
        #expect(saved.blocklists.first { $0.id == plain.id }?.lastError != nil)
        // Kendiliğinden algılanan biçim sabitlenir.
        #expect(saved.blocklists.first { $0.id == secure.id }?.format == .domains)

        // "Engel listesi girdilerini onaysız işaretle" kapalıysa onaylı gelir.
        nonisolated(unsafe) let prefs: [String: Any] = ["markBlocklistEntriesUnapproved": false]
        cli.preferences = CommandLineTool.Preferences(all: { prefs }, write: { _, _ in false })
        #expect(cli.run(["update-rule-groups"]) == CommandLineTool.ExitCode.failure)  // http kaynağı indirilemedi: kısmi başarısızlık
        saved = try #require(store.load())
        #expect(saved.rules.filter { $0.groupID == secure.id }.allSatisfy { $0.isApproved })
    }
}

@Suite struct NetworkIdentityTests {
    let arp = """
    ? (192.168.1.1) at 3c:22:fb:1:2:3 on en0 ifscope [ethernet]
    ? (192.168.1.1) at a0:b1:c2:d3:e4:f5 on en5 ifscope [ethernet]
    ? (192.168.1.20) at (incomplete) on en0 ifscope [ethernet]
    ? (10.0.0.1) at 0:0:0:0:0:0 on en0 ifscope [ethernet]
    """

    @Test func gatewayMACIsReadForTheRightInterface() {
        #expect(NetworkIdentity.gatewayMAC(arpOutput: arp, router: "192.168.1.1", interface: "en0") == "3c:22:fb:01:02:03")
        #expect(NetworkIdentity.gatewayMAC(arpOutput: arp, router: "192.168.1.1", interface: "en5") == "a0:b1:c2:d3:e4:f5")
        #expect(NetworkIdentity.gatewayMAC(arpOutput: arp, router: "192.168.1.1", interface: "en9") == nil)
        // Tamamlanmamış ve gizlenmiş (sıfırlanmış) adresler kimlik sayılmaz.
        #expect(NetworkIdentity.gatewayMAC(arpOutput: arp, router: "192.168.1.20", interface: "en0") == nil)
        #expect(NetworkIdentity.gatewayMAC(arpOutput: arp, router: "10.0.0.1", interface: "en0") == nil)
        // Adres tam eşleşmelidir ("192.168.1.1", "192.168.1.10" satırına uymaz).
        #expect(NetworkIdentity.gatewayMAC(arpOutput: "? (192.168.1.10) at 3c:22:fb:1:2:3 on en0", router: "192.168.1.1", interface: nil) == nil)
    }

    @Test func sameNameOrSameGatewayAddressIsNotTheSameNetwork() {
        func wifi(_ ssid: String?, mac: String?, bssid: String? = nil, router: String? = "192.168.1.1") -> NetworkIdentity.Result {
            NetworkIdentity.identify(isWiFi: true, typeName: "Wi-Fi", ssid: ssid, bssid: bssid, router: router, routerMAC: mac)
        }
        let home = wifi("Home", mac: "3c:22:fb:1:2:3")
        #expect(home.id == "wifi@3c:22:fb:01:02:03:Home" && home.name == "Home")
        // Aynı adlı başka bir ağ (sahte erişim noktası) başka bir kimliktir.
        let twin = wifi("Home", mac: "de:ad:be:ef:00:01")
        #expect(twin.id != nil && twin.id != home.id)
        // Yönlendiricinin MAC adresi okunamıyorsa erişim noktasının BSSID'si çapa olur.
        let station = wifi("Home", mac: nil, bssid: "aa:bb:cc:dd:ee:ff")
        #expect(station.id == "wifi@bssid=aa:bb:cc:dd:ee:ff:Home")
        // Hiçbiri bilinmiyorsa ağ kimliksizdir; ad yine gösterilir.
        let unknown = wifi("Home", mac: nil)
        #expect(unknown.id == nil && unknown.name == "Home")
        // Yönlendiricisi olmayan iki ağ aynı kimliğe düşmez (ikisi de kimliksizdir).
        let wired = NetworkIdentity.identify(isWiFi: false, typeName: "Ethernet", ssid: nil, bssid: nil, router: nil, routerMAC: nil)
        #expect(wired.id == nil && wired.name == "Ethernet (-)")
        // Kablolu ağ: aynı yönlendirici adresi, farklı yönlendirici.
        let office = NetworkIdentity.identify(isWiFi: false, typeName: "Ethernet", ssid: nil, bssid: nil, router: "192.168.1.1", routerMAC: "3c:22:fb:1:2:3")
        let cafe = NetworkIdentity.identify(isWiFi: false, typeName: "Ethernet", ssid: nil, bssid: nil, router: "192.168.1.1", routerMAC: "a0:b1:c2:d3:e4:f5")
        #expect(office.id == "iface@3c:22:fb:01:02:03" && cafe.id == "iface@a0:b1:c2:d3:e4:f5")
        #expect(office.name == "Ethernet (192.168.1.1)")
    }

    @Test func networkNameCannotForgeAnotherNetworksIdentity() {
        // SSID, başka bir ağın kimliğini taklit edecek biçimde seçilse de çapa önde olduğundan çakışmaz.
        let target = NetworkIdentity.identify(isWiFi: true, typeName: "Wi-Fi", ssid: "Home", bssid: nil, router: "192.168.1.1", routerMAC: "3c:22:fb:1:2:3")
        let forged = NetworkIdentity.identify(isWiFi: true, typeName: "Wi-Fi", ssid: "3c:22:fb:01:02:03:Home", bssid: nil, router: "192.168.1.1", routerMAC: "de:ad:be:ef:00:01")
        #expect(forged.id != target.id)
        let unanchored = NetworkIdentity.identify(isWiFi: true, typeName: "Wi-Fi", ssid: "@3c:22:fb:01:02:03:Home", bssid: nil, router: nil, routerMAC: nil)
        #expect(unanchored.id == nil)
    }

    @Test func legacyIdentitiesAreRecognisedAndNeverMatchNewOnes() throws {
        #expect(NetworkIdentity.isLegacy("wifi:Home") && NetworkIdentity.isLegacy("iface:en0:192.168.1.1"))
        #expect(!NetworkIdentity.isLegacy("wifi@3c:22:fb:01:02:03:Home") && !NetworkIdentity.isLegacy("iface@3c:22:fb:01:02:03"))
        #expect(NetworkIdentity.legacyID(replacedBy: "wifi@3c:22:fb:01:02:03:Home") == "wifi:Home")
        #expect(NetworkIdentity.legacyID(replacedBy: "wifi@bssid=aa:bb:cc:dd:ee:ff:Cafe:5G") == "wifi:Cafe:5G")
        #expect(NetworkIdentity.legacyID(replacedBy: "wifi@3c:22:fb:01:02:03:") == nil)
        #expect(NetworkIdentity.legacyID(replacedBy: "iface@3c:22:fb:01:02:03") == nil)
        #expect(NetworkIdentity.legacyID(replacedBy: "wifi:Home") == nil)

        // Eski atama yeni kimlikle eşleşmez: ağ bilinmeyen ağ sayılır (profil kendiliğinden etkinleşmez).
        let profile = UUID()
        let switching = ProfileSwitching(isEnabled: true, unknownNetworkPolicy: .ask, assignments: [NetworkAssignment(id: "wifi:Home", displayName: "Home", profileID: profile)])
        #expect(switching.profile(forNetwork: "wifi@de:ad:be:ef:00:01:Home", current: nil) == nil)
        #expect(switching.profile(forNetwork: "wifi:Home", current: nil) == .some(profile))
    }
}
