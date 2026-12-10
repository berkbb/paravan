// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Bağlantı bilgileri: hizmet adı, kurum (ASN), ters DNS

    /// Bağlantının hizmeti ("https", "ssh"); gelen bağlantıda dinlenen yerel bağlantı noktasına bakılır.
    func serviceName(port: UInt16?, ipProtocol: IPProtocol) -> String? {
        ServiceNames.system.name(port: port, ipProtocol: ipProtocol)
    }

    func serviceName(for record: ConnectionRecord) -> String? {
        serviceName(port: record.direction == .incoming ? record.localPort : record.remotePort, ipProtocol: record.ipProtocol)
    }

    static var asnFileURL: URL { RuleStore.defaultDirectory.appendingPathComponent("GeoASN/asn.bin") }

    func loadASNDatabase() {
        let url = Self.asnFileURL
        guard settings.geoASNEnabled, FileManager.default.fileExists(atPath: url.path) else {
            asnDatabase = nil
            return
        }
        Task.detached(priority: .utility) {
            let loaded = try? ASNDatabase(contentsOf: url)
            await MainActor.run {
                self.asnDatabase = loaded
                self.asnCache.removeAll()
                if let loaded { self.log.info(.monitor, "Organization database loaded: \(loaded.organizations.count) organizations") }
            }
        }
    }

    /// Adresin kurumu (önbellekli); veri kapalıysa nil.
    func organization(for address: String) -> ASNDatabase.Organization? {
        if let custom = customGeo(for: address)?.organization { return custom }
        guard settings.geoASNEnabled, let database = asnDatabase else { return nil }
        if let cached = asnCache[address] { return cached }
        if asnCache.count > 20_000 { asnCache.removeAll() }
        let found = database.organization(for: address)
        asnCache[address] = .some(found)
        return found
    }

    /// Aylık DB-IP ASN Lite dosyasını indirir, ikili veritabanına çevirir ve yükler.
    func downloadASNDatabase(session: URLSession = .shared) async {
        guard !asnUpdating, !uninstallDeletedData else { return }
        asnUpdating = true
        asnUpdateError = nil
        defer { asnUpdating = false }
        do {
            var downloaded: URL?
            var lastError: any Error = URLError(.fileDoesNotExist)
            for monthsBack in 0..<3 {
                do {
                    // Sınır, yayımcının bildirdiği yaklaşık boyutun birkaç katıdır; aşan indirme yarıda kesilir.
                    downloaded = try await CappedDownload.file(
                        for: URLRequest(url: ASNDatabase.sourceURL(for: Date(), monthsBack: monthsBack), timeoutInterval: 600), session: session,
                        limit: CappedDownload.limit(forApproximateMegabytes: ASNDatabase.approximateDownloadMegabytes), deadline: 1800
                    )
                    break
                } catch {
                    lastError = error
                }
            }
            guard let temp = downloaded else { throw lastError }
            defer { try? FileManager.default.removeItem(at: temp) }
            let destination = Self.asnFileURL
            let builder = try await Task.detached(priority: .userInitiated) { try ASNDatabaseBuilder.build(fromGzipCSV: temp, to: destination) }.value
            settings.geoASNLastChecked = Date()
            log.info(.monitor, "Organization database built: \(builder.ipv4Count) IPv4 and \(builder.ipv6Count) IPv6 ranges, \(builder.organizationCount) organizations")
            loadASNDatabase()
        } catch {
            asnUpdateError = error.localizedDescription
            log.warning(.monitor, "Organization database download failed", detail: error.localizedDescription)
        }
    }

    func removeASNDatabase() {
        asnDatabase = nil
        asnCache.removeAll()
        settings.geoASNEnabled = false
        settings.geoASNLastChecked = nil
        try? FileManager.default.removeItem(at: Self.asnFileURL.deletingLastPathComponent())
        log.info(.monitor, "Organization database removed")
    }

    func updateASNDatabaseIfDue() {
        guard settings.geoASNEnabled else { return }
        let missing = !FileManager.default.fileExists(atPath: Self.asnFileURL.path)
        let stale = settings.geoAutoUpdate && (settings.geoASNLastChecked.map { Date().timeIntervalSince($0) > 30 * 24 * 3600 } ?? true)
        if missing || stale { Task { await downloadASNDatabase() } } else if asnDatabase == nil { loadASNDatabase() }
    }

    /// Ters DNS adı (ayar açıksa). Önbellekte yoksa arka planda sorulur; sonuç gelince görünüm yenilenir.
    func reverseName(for address: String) -> String? {
        guard settings.monitorReverseDNS, !address.isEmpty else { return nil }
        if let cached = reverseNames[address] { return cached }
        guard reverseLookupsInFlight.count < 16, reverseLookupsInFlight.insert(address).inserted else { return nil }
        Task.detached(priority: .utility) {
            let name = ReverseDNS.name(for: address)
            await MainActor.run {
                self.reverseLookupsInFlight.remove(address)
                if self.reverseNames.count > 5_000 { self.reverseNames.removeAll() }
                self.reverseNames[address] = .some(name)
            }
        }
        return nil
    }

    // MARK: - Gecikme

    /// Karşı uca üç ICMP yankısı gönderir (yalnızca kullanıcı isteyince); sonuç `latencies` içinde.
    func measureLatency(_ address: String) {
        guard latencies[address] != .measuring else { return }
        latencies[address] = .measuring
        Task.detached(priority: .userInitiated) {
            let result = Pinger.measure(address)
            await MainActor.run {
                switch result {
                case .success(let milliseconds): self.latencies[address] = .measured(milliseconds)
                case .failure: self.latencies[address] = .failed
                }
            }
        }
    }
}

enum LatencyState: Equatable {
    case measuring
    case measured(Double)
    case failed
}

/// Başlangıç öğesi satırı: metin iş adını, türünü, (biliniyorsa) ne zaman başladığını ve devre dışı bırakılmışsa bunu
/// söyler; ipucu plist'in yoludur.
struct LaunchJobRow: Identifiable {
    let id: String
    let text: String
    let help: String
}

/// launchd işleri dizininin yenileme durumu. `folders` ve `overrideFiles` nil ise gerçek uygulamada standart klasörler
/// ve launchd'nin kayıt dosyaları, testlerde (geçici kural belgesi) hiçbiri okunmaz; testler klasörleri, kayıt
/// dosyalarını, saati ve aralığı burada verir.
struct LaunchJobWatch {
    var folders: [LaunchJobs.Folder]?
    var overrideFiles: LaunchJobs.OverrideFiles?
    var interval: TimeInterval = 5
    var now: () -> Date = { Date() }
    var checkedAt: Date?
    /// Son taramadaki klasörlerin ve kayıt dosyalarının değişiklik zamanları.
    var stamps: [Int64?]?
    var task: Task<Void, Never>?
}

extension LaunchJob.Kind {
    var textKey: LKey {
        switch self {
        case .userAgent: .launchJobUserAgent
        case .globalAgent: .launchJobGlobalAgent
        case .daemon: .launchJobDaemon
        }
    }
}

extension LaunchJob.Trigger {
    /// Açılışta başlama aracıda oturum açılışı, hizmette sistem açılışıdır.
    func textKey(for kind: LaunchJob.Kind) -> LKey {
        switch self {
        case .keepAlive: .launchTriggerKeepAlive
        case .atStart: kind == .daemon ? .launchTriggerAtBoot : .launchTriggerAtLogin
        case .scheduled: .launchTriggerScheduled
        case .onDemand: .launchTriggerOnDemand
        }
    }
}

extension AppModel {
    // MARK: - Üst süreç ve trafik yakalama

    /// Bağlantıyı açan sürecin üst süreci ("Terminal (pid 123)"); süreç bittiyse nil.
    func parentProcessText(pid: Int32) -> String? {
        guard let parent = ProcessTree.parent(of: pid) else { return nil }
        return t(.parentProcessFormat, parent.name, Int(parent.pid))
    }

    /// Sürecin komut satırı argümanları (programın kendisi hariç); süreç bittiyse, argümanı yoksa ya da okunamıyorsa nil.
    /// Yalnızca ekranda gösterilir; günlüğe ya da geçmişe yazılmaz.
    func processArgumentsText(pid: Int32) -> String? {
        ProcessArguments.read(pid: pid).flatMap(ProcessArguments.displayText)
    }

    // MARK: - Başlangıç öğeleri (launchd işleri)

    /// Programı kendiliğinden başlatmak üzere kurulmuş launchd işleri, en çok üç satır. Yalnızca yola bakar (süreç bitmiş
    /// olabilir). Görünüm yalnızca sözlükte arar; dizin gerekirse arka planda yenilenir, sonuç gelince görünüm yenilenir.
    /// Eşleşme yoksa boş: bu, programın kendiliğinden başlamadığını kanıtlamaz. "Devre dışı" yalnızca launchd'nin kaydı
    /// ya da plist'in `Disabled` anahtarı öyle diyorsa yazılır; işin yüklü ya da çalışıyor olduğu hiç söylenmez.
    func launchJobRows(for executablePath: String) -> [LaunchJobRow] {
        refreshLaunchJobsIfDue()
        return launchJobIndex.jobs(forExecutable: executablePath).prefix(3).map { job in
            var text = t(job.kind.textKey, job.label)
            if let trigger = job.trigger { text = t(.launchJobDetailFormat, text, t(trigger.textKey(for: job.kind))) }
            if job.isDisabled { text = t(.launchJobDetailFormat, text, t(.launchJobDisabled)) }
            return LaunchJobRow(id: job.plistPath, text: text, help: job.plistDisplayPath)
        }
    }

    /// En çok `interval` saniyede bir klasörlerin ve kayıt dosyalarının değişiklik zamanlarına bakar; değiştiyse
    /// klasörleri yeniden tarar. Tarama ana aktörün dışında yapılır. Başlatılan görevi döndürür (testler bekler).
    @discardableResult
    func refreshLaunchJobsIfDue() -> Task<Void, Never>? {
        guard launchJobWatch.task == nil else { return nil }
        let now = launchJobWatch.now()
        if let checked = launchJobWatch.checkedAt, abs(now.timeIntervalSince(checked)) < launchJobWatch.interval { return nil }
        launchJobWatch.checkedAt = now
        // Testlerde (geçici kural belgesi) klasör ya da kayıt dosyası verilmemişse hiçbiri okunmaz.
        let isRealStore = store.fileURL == RuleStore.defaultURL
        let folders = launchJobWatch.folders ?? (isRealStore ? LaunchJobs.standardFolders() : [])
        let overrideFiles = launchJobWatch.overrideFiles ?? (isRealStore ? LaunchJobs.OverrideFiles.standard() : nil)
        let previous = launchJobWatch.stamps
        let task = Task.detached(priority: .utility) {
            let stamps = LaunchJobs.stamps(folders, overrideFiles: overrideFiles)
            let jobs = stamps == previous ? nil : LaunchJobs.scan(folders, overrideFiles: overrideFiles)
            await MainActor.run {
                if let jobs {
                    self.launchJobIndex = LaunchJobIndex(jobs)
                    self.launchJobWatch.stamps = stamps
                }
                self.launchJobWatch.task = nil
            }
        }
        launchJobWatch.task = task
        return task
    }

    /// Seçili bağlantının trafiğini 30 saniye yakalar (yönetici parolası sorulur) ve İndirilenler'de gösterir.
    func captureTraffic(for record: ConnectionRecord, seconds: Int = 30) {
        guard !captureRunning, let filter = PacketCapture.filter(address: record.remoteAddress, port: record.remotePort) else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
        let file = downloads.appendingPathComponent("Paravan-" + formatter.string(from: Date()) + ".pcap")
        guard let command = PacketCapture.command(filter: filter, seconds: seconds, owner: getuid()) else { return }
        // Yarıda kalmış önceki yakalamaların klasörleri (kullanıcıya devredilmiş olanlar) temizlenir.
        for folder in PacketCapture.leftoverFolders() { try? FileManager.default.removeItem(at: folder) }
        captureRunning = true
        showToast(t(.captureStarted, seconds), systemImage: "record.circle")
        Task {
            defer { captureRunning = false }
            guard let output = await runAsAdministrator(command, failure: .captureFailed) else { return }
            // Dosyayı İndirilenler'e uygulama (kullanıcı yetkisiyle) taşır; hedefte aynı adda bir şey varsa taşıma olmaz.
            var moved = false
            if let folder = PacketCapture.capturedFolder(output: output) {
                moved = (try? FileManager.default.moveItem(at: folder.appendingPathComponent(PacketCapture.fileName), to: file)) != nil
                try? FileManager.default.removeItem(at: folder)
            }
            if moved {
                log.info(.monitor, "Traffic captured", detail: file.lastPathComponent)
                NSWorkspace.shared.activateFileViewerSelecting([file])
            } else {
                showError(t(.captureFailed))
            }
        }
    }
}
