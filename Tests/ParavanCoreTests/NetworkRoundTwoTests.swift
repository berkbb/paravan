// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import Testing
@testable import ParavanCore

/// Yalnızca 127.0.0.1'i dinleyen, en basit HTTP/1.1 sunucusu (gerçek ağ kullanılmaz). Her bağlantıya, istenen yola göre
/// `respond` yanıtını yazar ve kapatır; istenen yollar sırayla saklanır.
final class LoopbackHTTPServer: @unchecked Sendable {
    let port: UInt16
    private let descriptor: Int32
    private let lock = NSLock()
    private var requested: [String] = []

    var paths: [String] { lock.withLock { requested } }

    init(respond: @escaping @Sendable (_ path: String, _ port: UInt16) -> String) throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            throw POSIXError(.EADDRINUSE)
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
        descriptor = fd
        port = UInt16(bigEndian: address.sin_port)
        let port = self.port
        Thread.detachNewThread { [self] in
            while true {
                let client = accept(fd, nil, nil)
                guard client >= 0 else { return }
                var request = Data()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while !request.contains(Data("\r\n\r\n".utf8)) {
                    let count = read(client, &buffer, buffer.count)
                    guard count > 0 else { break }
                    request.append(contentsOf: buffer[0..<count])
                }
                let line = String(decoding: request, as: UTF8.self).split(separator: "\r\n").first ?? ""
                let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                lock.withLock { requested.append(path) }
                let reply = Array(respond(path, port).utf8)
                _ = reply.withUnsafeBytes { write(client, $0.baseAddress, reply.count) }
                close(client)
            }
        }
    }

    func stop() {
        shutdown(descriptor, SHUT_RDWR)
        close(descriptor)
    }
}

@Suite struct NetworkRoundTwoTests {
    // MARK: - L-17 ARP

    @Test func arpEntryWithoutTheRequestedInterfaceIsNotUsed() {
        // Arayüzü yazılmamış girdi başka bir ağa ait olabilir: arayüz istenmişse kabul edilmez.
        #expect(NetworkIdentity.gatewayMAC(arpOutput: "? (192.168.1.1) at 3c:22:fb:1:2:3", router: "192.168.1.1", interface: "en0") == nil)
        #expect(NetworkIdentity.gatewayMAC(arpOutput: "? (192.168.1.1) at 3c:22:fb:1:2:3 on", router: "192.168.1.1", interface: "en0") == nil)
        #expect(NetworkIdentity.gatewayMAC(arpOutput: "? (192.168.1.1) at 3c:22:fb:1:2:3", router: "192.168.1.1", interface: nil) == "3c:22:fb:01:02:03")
    }

    // MARK: - L-19 İndirmeler

    @Test func subscriptionSourcesMustBePublicHTTPS() {
        let refused = [
            "http://lists.example/hosts", "file:///tmp/hosts.txt", "ftp://lists.example/hosts",
            "https://user:secret@lists.example/hosts", "https://user@lists.example/hosts",
            "https://localhost/hosts", "https://LOCALHOST./hosts", "https://api.localhost/hosts", "https://nas.local/hosts",
            "https://127.0.0.1/hosts", "https://127.1/hosts", "https://2130706433/hosts", "https://0x7f000001/hosts",
            "https://10.0.0.5/hosts", "https://192.168.1.10:8443/hosts", "https://172.16.0.1/hosts", "https://169.254.1.1/hosts",
            "https://100.64.0.1/hosts", "https://0.0.0.0/hosts", "https://[::1]/hosts", "https://[fe80::1]/hosts",
            "https://[fd00::1]/hosts", "https://[::ffff:127.0.0.1]/hosts", "https://[64:ff9b::a00:1]/hosts",
        ]
        for text in refused {
            #expect(!Blocklist.isAcceptableSource(URL(string: text)!), "\(text)")
            #expect(!BlocklistUpdate.isFetchable(URL(string: text)!), "\(text)")
        }
        for text in ["https://lists.example/hosts", "HTTPS://Lists.Example/hosts", "https://93.184.216.34/hosts", "https://[2001:4860::8888]/l"] {
            #expect(Blocklist.isAcceptableSource(URL(string: text)!), "\(text)")
        }
    }

    @Test func redirectsAreCheckedLikeTheFirstAddress() async throws {
        let server = try LoopbackHTTPServer { path, port in
            path == "/start"
                ? "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:\(port)/target\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                : "HTTP/1.1 200 OK\r\nContent-Length: 6\r\nConnection: close\r\n\r\nsecret"
        }
        defer { server.stop() }
        let session = URLSession(configuration: .ephemeral)
        let start = URLRequest(url: URL(string: "http://127.0.0.1:\(server.port)/start")!, timeoutInterval: 10)

        // Denetimden geçen yönlendirme izlenir (düzeneğin kendisi çalışıyor).
        let followed = try await CappedDownload.data(for: start, session: session, limit: 1024, deadline: 20, redirects: { _ in true })
        #expect(String(decoding: followed, as: UTF8.self) == "secret")
        #expect(server.paths == ["/start", "/target"])

        // Reddedilen yönlendirme izlenmez: hedef hiç istenmez, indirme başarısız olur.
        func refusal(_ check: @escaping CappedDownload.RedirectCheck) async -> URLError.Code? {
            do {
                _ = try await CappedDownload.data(for: start, session: session, limit: 1024, deadline: 20, redirects: check)
                return nil
            } catch {
                return (error as? URLError)?.code
            }
        }
        #expect(await refusal { $0.path != "/target" } == .badServerResponse)
        // Varsayılan kural: yalnızca https ve yerel olmayan adres (düz http ile bu Mac'e yönlendirme reddedilir).
        #expect(await refusal(Blocklist.isAcceptableSource) == .badServerResponse)
        #expect(server.paths == ["/start", "/target", "/start", "/start"])

        // Durum kodu çağırana kalan biçim: 3xx yanıt, gövde okunmadan döner.
        let (body, response) = try await CappedDownload.dataResponse(for: start, session: session, limit: 1024, deadline: 20)
        #expect(body.isEmpty && (response as? HTTPURLResponse)?.statusCode == 302)
    }

    @Test func updateMetadataIsCapped() async throws {
        // Sürüm listesi sınırsız okunmaz: bildirilen boyut sınırı aşarsa gövde okunmadan reddedilir.
        let repository = "capped-\(UUID().uuidString.prefix(8))/paravan"
        let latest = try #require(AppUpdateChecker.latestReleaseURL(repository: repository))
        CappedDownloadStub.set(.init(body: Data("{}".utf8), declaredLength: CappedDownload.updateMetadataLimit + 1), for: latest)
        do {
            _ = try await AppUpdateChecker.latest(repository: repository, session: CappedDownloadStub.session())
            Issue.record("an oversized release list was read")
        } catch {
            #expect((error as? URLError)?.code == .dataLengthExceedsMaximum)
        }
        // 404 hâlâ "sürüm yok" anlamına gelir.
        let missing = "missing-\(UUID().uuidString.prefix(8))/paravan"
        CappedDownloadStub.set(.init(status: 404), for: try #require(AppUpdateChecker.latestReleaseURL(repository: missing)))
        await #expect(throws: AppUpdateChecker.CheckError.noReleases) {
            _ = try await AppUpdateChecker.latest(repository: missing, session: CappedDownloadStub.session())
        }
    }

    // MARK: - L-20 Liste ayrıştırıcı

    @Test func nat64AddressesOfLocalTargetsAreNotBlockable() {
        let text = "64:ff9b::7f00:1\n64:ff9b::a00:1\n64:ff9b::c0a8:101\n64:ff9b::/96\n64:ff9b::7f00:0/120\n64:ff9b:1::5\n64:ff9b::808:808\n64:ff9b::5db8:d822/127\n"
        let result = BlocklistParser.parse(text, format: .domains)
        #expect(result.addresses == ["64:ff9b::808:808", "64:ff9b::5db8:d822/127"])
        #expect(ReservedAddresses.contains(IPAddress.parse("64:ff9b::7f00:1")!))
        #expect(!ReservedAddresses.contains(IPAddress.parse("64:ff9b::808:808")!))
    }

    @Test func exceptionsAfterTheTruncationCutAreStillApplied() {
        let text = "||a.example^\n||b.example^\n||c.example^\n||d.example^\n@@||a.example^\n"
        let result = BlocklistParser.parse(text, format: .adblock, maxEntries: 2)
        #expect(result.isTruncated)
        #expect(result.domains == ["b.example"])
        // Kesilmeyen listede davranış aynı kalır.
        #expect(BlocklistParser.parse(text, format: .adblock).domains == ["b.example", "c.example", "d.example"])
    }

    // MARK: - L-21 Ayrıştırıcılar

    @Test func nettopRowsWithAQuoteInTheNameAreKept() {
        let header = "time,,interface,state,bytes_in,bytes_out,"
        let rows = SamplingParsers.parseNettop([
            header, "12:00:00.000,it\"s.42,,,5,6,", "12:00:00.000,\"lead.43,,,7,8,", "12:00:00.000,\"Quoted Helper.44\",,,9,10,",
        ].joined(separator: "\n"))
        #expect(rows.map(\.pid) == [42, 43, 44])
        #expect(rows.map(\.name) == ["it\"s", "\"lead", "Quoted Helper"])
        #expect(rows.map(\.bytesIn) == [5, 7, 9] && rows.map(\.bytesOut) == [6, 8, 10])
    }

    @Test func remainingMinutesOfAnInvalidDateDoNotTrap() {
        #expect(RuleEditorInput.remainingMinutesText(until: Date(timeIntervalSinceReferenceDate: .nan)) == "1")
        #expect(RuleEditorInput.remainingMinutesText(until: Date(timeIntervalSinceReferenceDate: .infinity)) == String(RuleLifetime.maxCustomMinutes))
        #expect(RuleEditorInput.remainingMinutesText(until: Date(timeIntervalSinceReferenceDate: 600), now: Date(timeIntervalSinceReferenceDate: 0)) == "10")
    }

    // MARK: - L-22 Trafik yakalama (root olmadan, sahte tcpdump ile)

    private func runCapture(tcpdump script: String, seconds: Int) throws -> (status: Int32, output: String, elapsed: Duration, folder: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-capture-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fake = folder.appendingPathComponent("tcpdump")
        try Data(script.utf8).write(to: fake)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        let command = try #require(PacketCapture.command(
            filter: "host 192.0.2.1", seconds: seconds, owner: getuid(), tcpdumpPath: fake.path, prefix: folder.path + "/capture."
        ))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        let pipe = Pipe()
        process.standardOutput = pipe
        let started = ContinuousClock.now
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self), ContinuousClock.now - started, folder)
    }

    @Test func captureFailsAtOnceWhenTcpdumpFails() throws {
        // Eski komut süre dolana dek (30 sn) beklerdi.
        let run = try runCapture(tcpdump: "#!/bin/sh\nexit 1\n", seconds: 30)
        defer { try? FileManager.default.removeItem(at: run.folder) }
        #expect(run.status != 0 && run.output.isEmpty)
        #expect(run.elapsed < .seconds(15))
        // Root'un oluşturduğu klasör bırakılmaz (yalnızca sahte program kalır).
        #expect((try? FileManager.default.contentsOfDirectory(atPath: run.folder.path)) == ["tcpdump"])
    }

    @Test func captureIsStoppedWithASignalThatIsNotIgnored() throws {
        // Arka plan işinde SIGINT yok sayılabilir; sahte program da yok sayar ve yalnızca SIGTERM'de dosyayı kapatır.
        let script = """
        #!/bin/sh
        out=""
        while [ $# -gt 0 ]; do if [ "$1" = "-w" ]; then out="$2"; fi; shift; done
        trap '' INT
        trap 'printf flushed > "$out"; exit 0' TERM
        printf started > "$out"
        while :; do /bin/sleep 0.1; done
        """
        let run = try runCapture(tcpdump: script, seconds: 1)
        defer { try? FileManager.default.removeItem(at: run.folder) }
        #expect(run.status == 0)
        #expect(run.elapsed < .seconds(15))
        let captured = URL(fileURLWithPath: run.output.trimmingCharacters(in: .whitespacesAndNewlines)).appendingPathComponent(PacketCapture.fileName)
        #expect(captured.path.hasPrefix(run.folder.path + "/capture."))
        #expect((try? String(contentsOf: captured, encoding: .utf8)) == "flushed")
    }

    // MARK: - L-24 IPFIX toplayıcı

    private func flow(_ destination: String, bytes: Int64 = 10) -> ExportedFlow {
        ExportedFlow(source: "192.168.1.5", destination: destination, sourcePort: 50_000, destinationPort: 443, ipProtocol: .tcp,
                     bytes: bytes, packets: 1, start: nil, end: nil, exporter: "192.168.1.1")
    }

    @Test func pendingFlowsAreBoundedAndCountDrops() {
        var pending: [String: FlowAggregate] = [:]
        let dropped = FlowAggregate.accumulate([flow("a"), flow("b"), flow("c"), flow("a")], into: &pending, capacity: 2)
        #expect(dropped == 1 && pending.count == 2)
        #expect(pending[FlowAggregate.key(of: flow("a"))]?.records == 2 && pending[FlowAggregate.key(of: flow("a"))]?.flow.bytes == 20)

        // Önceden toplanmış parti, satırları ve sayaçları korunarak eklenir.
        var table: [String: FlowAggregate] = [:]
        FlowAggregate.merge([flow("a")], into: &table)
        FlowAggregate.merge(pending, into: &table)
        #expect(table.count == 2 && table[FlowAggregate.key(of: flow("a"))]?.records == 3 && table[FlowAggregate.key(of: flow("a"))]?.flow.bytes == 30)
    }

    @Test func fullTableIsNotSortedOnEveryNewRow() {
        // Sınır aşılınca tablo sınırın onda biri kadar daha boşaltılır; sonraki dokuz satır sıralama gerektirmez.
        var table: [String: FlowAggregate] = [:]
        let start = Date(timeIntervalSinceReferenceDate: 0)
        for index in 0..<101 { FlowAggregate.merge([flow("10.0.0.\(index)")], into: &table, now: start.addingTimeInterval(Double(index)), limit: 100) }
        #expect(table.count == 90)
        // En eskiler düşmüştür.
        #expect(table[FlowAggregate.key(of: flow("10.0.0.0"))] == nil && table[FlowAggregate.key(of: flow("10.0.0.100"))] != nil)
        #expect(table.values.map(\.lastSeen).min() == start.addingTimeInterval(11))
    }

    // MARK: - L-30 Güncelleme

    @Test func prereleasesAreOlderThanTheRelease() {
        #expect(AppUpdateChecker.isNewer("2.0.0", than: "2.0.0-rc1"))
        #expect(!AppUpdateChecker.isNewer("2.0.0-rc1", than: "2.0.0"))
        #expect(AppUpdateChecker.isNewer("v2.0.0-rc10", than: "2.0.0-rc2"))
        #expect(!AppUpdateChecker.isNewer("2.0.0-rc1", than: "2.0.0-rc1"))
        #expect(AppUpdateChecker.isNewer("2.0.0-rc1.1", than: "2.0.0-rc1"))
        #expect(AppUpdateChecker.isNewer("2.0.1-beta1", than: "2.0.0"))
        #expect(!AppUpdateChecker.isNewer("2.0.0+build7", than: "2.0.0"))
        #expect(AppUpdateChecker.isNewer("1.0.10", than: "1.0.9") && !AppUpdateChecker.isNewer("1.1", than: "1.1.0"))
    }

    @Test func verifiedDownloadDoesNotReplaceAFileOfTheSameName() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let payload = Data("paravan-round-two-payload".utf8)
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let signature = Data(try key.signature(for: UpdateSignature.message(version: "9.9.1", sha256: digest)).base64EncodedString().utf8)
        let base = "https://github.com/round-two-\(UUID().uuidString.prefix(8))/paravan/releases/download/v9.9.1/"
        let dmg = URL(string: base + "Paravan-9.9.1.dmg")!
        let sig = URL(string: base + "Paravan-9.9.1.dmg.relsig")!
        CappedDownloadStub.set(.init(body: payload), for: dmg)
        CappedDownloadStub.set(.init(body: signature), for: sig)

        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("paravan-update-round-two-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: destination) }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let mine = destination.appendingPathComponent("Paravan-9.9.1.dmg")
        try Data("the user's own file".utf8).write(to: mine)
        try Data("second".utf8).write(to: destination.appendingPathComponent("Paravan-9.9.1 2.dmg"))

        let result = try await AppUpdateChecker.downloadAndVerify(
            release: AppRelease(version: "9.9.1", pageURL: dmg, downloadURL: dmg, signatureURL: sig), destinationDirectory: destination,
            publicKeyOverride: key.publicKey.rawRepresentation.base64EncodedString(), session: CappedDownloadStub.session()
        )
        #expect(result.fileURL.lastPathComponent == "Paravan-9.9.1 3.dmg")
        #expect(try Data(contentsOf: result.fileURL) == payload)
        #expect(try Data(contentsOf: mine) == Data("the user's own file".utf8))
    }
}
