// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore
import UniformTypeIdentifiers

extension AppModel {
    /// Uzantı çalışmıyorsa `lsof`/`nettop` örneklemesi başlar (gözlem kipi).
    func startMonitoring() {
        startClock()
        if extensionStatus == .running {
            monitorMode = .filter
            return
        }
        guard samplingTask == nil else { return }
        monitorMode = .sampling
        log.info(.monitor, "Observation mode: interface counters every second; socket source decided at the first sample")
        samplingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sampleOnce()
                // Okuma ucuz olsa da her örnek bağlantı listesini değiştirir ve açık pencereleri yeniden çizdirir;
                // aralık ayardan gelir (varsayılan 2 s). Canlı grafik ve hızlar zaten arayüz sayaçlarından saniyeliktir.
                let interval = self?.settings.monitorSamplingInterval ?? 2
                try? await Task.sleep(for: .seconds(max(1, interval)), tolerance: .milliseconds(250))
            }
        }
    }

    func stopSampling() {
        samplingTask?.cancel()
        samplingTask = nil
        nettopTask?.cancel()
        nettopTask = nil
        if monitorMode == .sampling { monitorMode = .off }
    }

    func sampleOnce() async {
        var sockets: [SamplingParsers.OpenSocket] = []
        var socketCounters: [SamplingParsers.OpenSocket: KernelSocketList.Counters] = [:]
        // Çekirdek yuva listesi (alt süreçsiz). İlk örnekte `lsof` ile karşılaştırılır: bağlı yuvaların en az %80'i
        // uyuşuyorsa bundan sonra yalnızca çekirdek okunur ve `nettop` hiç başlatılmaz.
        let kernel = socketSource == .lsof ? nil : KernelSocketList.read()
        if let kernel {
            sockets = KernelSocketList.openSockets(kernel, names: &processNameCache, users: &userNameCache)
            socketCounters = KernelSocketList.counters(kernel, names: processNameCache)
        }
        if socketSource == .undecided {
            let lsof = CommandRunner(path: "/usr/sbin/lsof")
            let listed = (try? await lsof.run(["-i", "-n", "-P", "-F", "pcPnTL"], timeout: 15, quiet: true)).map { SamplingParsers.parseLsof($0.stdout) } ?? []
            let agreement = kernel.map { _ in KernelSocketList.agreement(kernel: sockets, lsof: listed) } ?? 0
            if let kernel, !kernel.sockets.isEmpty, agreement >= 0.8 {
                socketSource = .kernel
                log.info(.monitor, "Socket source: kernel list (\(kernel.sockets.count) sockets, \(kernel.hasCounters ? "with" : "without") byte counters, \(Int(agreement * 100))% agreement with lsof)")
                if !kernel.hasCounters { startNettopLoop() }
            } else {
                socketSource = .lsof
                sockets = listed
                socketCounters = [:]
                log.info(.monitor, "Socket source: lsof and nettop (kernel list \(kernel == nil ? "unavailable" : "disagreed: \(Int(agreement * 100))%"))")
                if let kernel {
                    // Tanı: iki kaynağın ilk bağlı yuvaları (adres bilgisi yalnızca günlükte, kısaltılmış).
                    func describe(_ socket: SamplingParsers.OpenSocket) -> String {
                        "\(socket.pid)/\(socket.ipProtocol.shortName) \(socket.localAddress):\(socket.localPort ?? 0)->\(socket.remoteAddress ?? "-"):\(socket.remotePort ?? 0) \(socket.state ?? "")"
                    }
                    let kernelConnected = kernel.sockets.filter(\.isConnected), lsofConnected = listed.filter(\.isConnected)
                    let raw = kernelConnected.prefix(4).map { "\($0.pid)/\($0.ipProtocol.shortName) uid \($0.uid) \($0.localAddress):\($0.localPort)->\($0.remoteAddress ?? "-"):\($0.remotePort) \($0.stateName ?? "?") rx \($0.counters?.rxBytes ?? 0)" }
                    let netstat = (try? await CommandRunner(path: "/usr/sbin/netstat").run(["-anv", "-p", "tcp"], timeout: 10, quiet: true))?.stdout ?? ""
                    let established = netstat.split(whereSeparator: \.isNewline).filter { $0.contains("ESTABLISHED") }.count
                    let kernelEstablished = kernel.sockets.filter { $0.stateName == "ESTABLISHED" }.count
                    log.info(.monitor, "Kernel list diagnostics: netstat ESTABLISHED \(established), kernel ESTABLISHED \(kernelEstablished); " + KernelSocketList.recordCounts("net.inet.tcp.pcblist_n") + "; " + KernelSocketList.recordCounts("net.inet.udp.pcblist_n"))
                    log.info(.monitor, "Kernel list raw records", detail: KernelSocketList.debugDump())
                    log.info(.monitor, "Kernel list: \(kernel.sockets.count) sockets, \(kernelConnected.count) connected, \(kernel.sockets.filter { $0.counters != nil }.count) with counters; lsof: \(listed.count) sockets, \(lsofConnected.count) connected", detail: "kernel: " + raw.joined(separator: " | ") + "\nlsof: " + lsofConnected.prefix(4).map(describe).joined(separator: " | "))
                }
                startNettopLoop()
            }
        } else if socketSource == .lsof {
            let lsof = CommandRunner(path: "/usr/sbin/lsof")
            sockets = (try? await lsof.run(["-i", "-n", "-P", "-F", "pcPnTL"], timeout: 15, quiet: true)).map { SamplingParsers.parseLsof($0.stdout) } ?? []
        } else if kernel == nil {
            // Çekirdek listesi sonradan okunamaz oldu: `lsof`a dönülür.
            socketSource = .lsof
            log.warning(.monitor, "Kernel socket list stopped working; falling back to lsof and nettop")
            startNettopLoop()
            return
        }
        // Süreç başına baytlar: çekirdek sayaçlarından (bağlantı başına) ya da nettop döngüsünden.
        let bytes: [SamplingParsers.ProcessBytes] = []
        let includeLocal = settings.monitorIncludeLocal
        var cache = identityCache
        let update = samplingState.apply(sockets: sockets, bytes: bytes, identities: { pid, command in
            cache.value(for: pid) { Self.observedIdentity(pid: pid, command: command) }
        }, includeLocal: includeLocal, extraLocalRanges: settings.parsedExtraLocalRanges, socketCounters: socketCounters)
        identityCache = cache
        // Gölge süzme: gözlemlenen bağlantıya kurallar uygulansaydı ne olurdu?
        let engine = settings.ruleEngine
        for var record in update.records {
            let verdict = Insights.shadowVerdict(for: record, index: ruleIndex, engine: engine, activeProfile: activeProfileID)
            record.shadowOutcome = Insights.outcome(of: verdict, mode: settings.operationMode)
            connections.upsert(record)
            observeSignature(of: record.process, at: record.startedAt, user: record.user)
            connectionObserved(record)
            if let ruleID = verdict.ruleID { ruleMatched(ruleID, record: record, allowed: verdict.isAllowed, observed: true) }
        }
        let now = Date()
        for id in update.closedIDs { connections.update(id: id) { $0.endedAt = now } }
        for (id, state) in update.tcpStates { connections.update(id: id) { $0.tcpState = state } }
        // Çekirdek sayaçları: bağlantı başına doğru farklar.
        for (id, delta) in update.connectionBytes {
            connections.update(id: id) {
                $0.bytesIn += delta.bytesIn
                $0.bytesOut += delta.bytesOut
                $0.packetsIn += delta.packetsIn
                $0.packetsOut += delta.packetsOut
            }
        }
        if !update.connectionBytes.isEmpty {
            for (pid, delta) in update.processBytes {
                if let identity = cache.stored(pid) {
                    let current = processBytes[identity.matchKey] ?? (0, 0)
                    processBytes[identity.matchKey] = (current.bytesIn + delta.bytesIn, current.bytesOut + delta.bytesOut)
                }
            }
        }
        // nettop yolu: süreç başına baytlar o sürecin açık bağlantılarına eşit dağıtılır (akış başına sayı yoktur).
        let openByPID = update.connectionBytes.isEmpty && !update.processBytes.isEmpty ? connections.openIDsByPID() : [:]
        for (pid, delta) in update.processBytes where update.connectionBytes.isEmpty {
            guard let open = openByPID[pid] else { continue }
            let shareIn = delta.bytesIn / Int64(open.count), shareOut = delta.bytesOut / Int64(open.count)
            // Bölmenin kalanı ilk bağlantıya yazılır; toplamlar süreç toplamıyla tutar.
            let restIn = delta.bytesIn - shareIn * Int64(open.count), restOut = delta.bytesOut - shareOut * Int64(open.count)
            connections.update(id: open[0]) { $0.bytesIn += restIn; $0.bytesOut += restOut }
            for id in open { connections.update(id: id) { $0.bytesIn += shareIn; $0.bytesOut += shareOut } }
            if let identity = cache.stored(pid) {
                let current = processBytes[identity.matchKey] ?? (0, 0)
                processBytes[identity.matchKey] = (current.bytesIn + delta.bytesIn, current.bytesOut + delta.bytesOut)
            }
        }
        if update.connectionBytes.isEmpty { distributePackets(update.processPackets) }
        lastSampleDate = now
        if sockets.isEmpty {
            log.warning(.monitor, "Socket sampling returned no sockets")
        }
        trimConnections()
    }

    /// Saniyelik saat: canlı grafikler için. Bir kez başlar, uygulama kapanana dek sürer. Gözlem kipinde her tikte
    /// arayüz sayaçları okunur ve toplam trafik örneği yazılır (alt süreç yok; `nettop` yalnızca süreçlere dağıtır).
    func startClock() {
        guard clockTask == nil else { return }
        interfaceCounters = InterfaceCounters.read()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                // Tolerans: macOS uyandırmaları başka zamanlayıcılarla birleştirebilir (enerji).
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(250))
                guard let self else { return }
                let now = Date()
                self.clock = now
                if self.monitorMode == .sampling, let current = InterfaceCounters.read() {
                    if let previous = self.interfaceCounters {
                        self.recordTraffic(InterfaceCounters.delta(from: previous, to: current).sample(at: now))
                        self.lastSampleDate = now
                    }
                    self.interfaceCounters = current
                }
            }
        }
    }

    /// Süreç başına baytlar: tek seferlik `nettop` arka arkaya çalışır (her çağrı ~5 sn sürer, 0,04 sn işlemci).
    /// Akış kipi (`-L 0`) bayraktan bağımsız olarak işlemciyi %100 kullandığından kullanılmaz. Sayaçlar kümülatiftir;
    /// farklar `SamplingState` ile alınır. Toplam trafik buradan değil, arayüz sayaçlarından gelir.
    func startNettopLoop() {
        guard nettopTask == nil else { return }
        nettopTask = Task { [weak self] in
            let nettop = CommandRunner(path: "/usr/bin/nettop")
            while !Task.isCancelled {
                let rows = (try? await nettop.run(["-P", "-L", "1", "-s", "1", "-x", "-J", "bytes_in,bytes_out,packets_in,packets_out"], timeout: 20, quiet: true))
                    .map { SamplingParsers.parseNettop($0.stdout) } ?? []
                guard !Task.isCancelled else { return }
                if rows.isEmpty {
                    try? await Task.sleep(for: .seconds(5))
                } else {
                    self?.applyProcessDeltas(rows, deltas: false)
                }
            }
        }
    }

    /// Gözlemlenen sürecin kimliği (pid'den). İmzası okunamayan süreç, incelenemeden bitmiştir: öyle işaretlenir ki
    /// "imzasız" diye gösterilmesin ve imza kayıtlarına girmesin. Gözlem kipinde bu, örneklemenin geç kalmasıdır (süreç
    /// bağlandığında yaşıyordu; süzgeç onu bağlantı anında okurdu): imza sorunu sayılmaz ki gölge kararı ve satırın
    /// kural durumu "kimlik sorunu" göstermesin. Bu kipte hiçbir karar uygulanmaz.
    nonisolated static func observedIdentity(pid: Int32, command: String) -> ProcessIdentity {
        let executable = CodeSignature.executablePath(pid: pid)
        let info = CodeSignature.info(pid: pid)
        var identity = CodeSignature.identity(from: info, fallbackPath: executable ?? command, fallbackName: command)
        if info == nil {
            // Yolu da okunamıyorsa süreç bitmiştir (yol yerine yalnızca komut adı vardır, dosyası aranamaz).
            if executable == nil || identity.signatureProblem == nil { identity.signatureProblem = .processEnded }
            identity.hasSignatureIssue = nil
        }
        return identity
    }

    func applyProcessDeltas(_ rows: [SamplingParsers.ProcessBytes], deltas: Bool = true) {
        let update = samplingState.applyBytes(rows, deltas: deltas)
        let openByPID = update.processBytes.isEmpty ? [:] : connections.openIDsByPID()
        for (pid, delta) in update.processBytes {
            if let open = openByPID[pid] {
                let shareIn = delta.bytesIn / Int64(open.count), shareOut = delta.bytesOut / Int64(open.count)
                let restIn = delta.bytesIn - shareIn * Int64(open.count), restOut = delta.bytesOut - shareOut * Int64(open.count)
                connections.update(id: open[0]) { $0.bytesIn += restIn; $0.bytesOut += restOut }
                for id in open { connections.update(id: id) { $0.bytesIn += shareIn; $0.bytesOut += shareOut } }
            }
            if let identity = identityCache.current(pid) {
                let current = processBytes[identity.matchKey] ?? (0, 0)
                processBytes[identity.matchKey] = (current.bytesIn + delta.bytesIn, current.bytesOut + delta.bytesOut)
            }
        }
        distributePackets(update.processPackets)
    }

    private func trimConnections() {
        // Kapasite: kayıtlar sınırı aşarsa en eskiler düşer.
        if connections.records.count > settings.monitorCapacity {
            var trimmed = ConnectionLog(capacity: settings.monitorCapacity)
            for record in connections.records.suffix(settings.monitorCapacity) { trimmed.upsert(record) }
            connections = trimmed
        }
    }

    // MARK: - İzleyici görünümü

    /// Zaman aralığı ve aramaya uyan kayıtlar (en yeni önce).
    var visibleConnections: [ConnectionRecord] { visibleConnections(applyingMapFilter: true) }

    /// Harita kendi yerlerini çizerken harita süzgecini uygulamaz (öteki yerler de seçilebilsin). Sonuç, bağlantılar ve
    /// süzgeçler değişmedikçe önbellekten döner.
    func visibleConnections(applyingMapFilter: Bool) -> [ConnectionRecord] {
        let key = visibleConnectionsKey(applyingMapFilter: applyingMapFilter)
        if let cache = visibleConnectionsCache, cache.key == key { return cache.value }
        let value = filteredConnections(applyingMapFilter: applyingMapFilter)
        visibleConnectionsCache = (key, value)
        return value
    }

    /// Görünen bağlantıları belirleyen her girdinin özeti (önbellek anahtarı).
    private func visibleConnectionsKey(applyingMapFilter: Bool) -> String {
        _ = connections.records.count // gözlem: bağlantılar değişince görünümler yeniden çizilir
        return [
            String(connectionsRevision), monitorSearchText, monitorFilters.map(\.rawValue).sorted().joined(separator: ","),
            monitorSince.map { String($0.timeIntervalSinceReferenceDate) } ?? "", settings.monitorTimeRange.rawValue,
            monitorChartRange.map { "\($0.lowerBound.timeIntervalSinceReferenceDate)-\($0.upperBound.timeIntervalSinceReferenceDate)" } ?? "",
            String(monitorFavoritesOnly), String(monitorFlaggedOnly), String(settings.monitorShowNetworkExtensions), String(settings.monitorShowOtherUsers),
            String(settings.monitorShowHidden), String(settings.monitorHiddenProcesses.count), applyingMapFilter ? mapFilterKeys.sorted().joined(separator: ",") : "-",
        ].joined(separator: "|")
    }

    private func filteredConnections(applyingMapFilter: Bool) -> [ConnectionRecord] {
        let query = SearchQuery(monitorSearchText)
        var filtered = ConnectionFilter.apply(monitorFilters, since: monitorSince, range: settings.monitorTimeRange, to: monitoredRecords.reversed())
        // Grafikte seçilen dilim: o dilimde etkin olan bağlantılar.
        if let range = monitorChartRange {
            filtered = filtered.filter { $0.startedAt <= range.upperBound && ($0.endedAt ?? Date()) >= range.lowerBound }
        }
        if monitorFavoritesOnly { filtered = filtered.filter(isFavorite) }
        if !settings.monitorShowNetworkExtensions { filtered = filtered.filter { !$0.process.isNetworkExtension } }
        // Başka kullanıcıların süreçleri (kullanıcısı bilinen ve bu kullanıcı olmayan kayıtlar) istenirse gizlenir.
        if !settings.monitorShowOtherUsers {
            let me = NSUserName()
            filtered = filtered.filter { $0.user == nil || $0.user == me || UserScope.isSystemAccount($0.user ?? "") }
        }
        if monitorFlaggedOnly { filtered = filtered.filter { flaggingList(for: $0) != nil } }
        if applyingMapFilter, !mapFilterKeys.isEmpty { filtered = filtered.filter { mapLocation(for: $0.remoteAddress).map { mapFilterKeys.contains($0.key) } ?? false } }
        guard !query.isEmpty else { return filtered }
        return filtered.filter { record in
            query.matches([
                "app": [processName(record.process), record.process.path],
                "host": [record.remoteHost ?? "", record.domain, reverseNames[record.remoteAddress].flatMap { $0 } ?? ""],
                "ip": [record.remoteAddress],
                "port": [record.remotePort.map(String.init) ?? "", record.localPort.map(String.init) ?? ""],
                "country": [countryCode(for: record.remoteAddress) ?? ""],
                "path": [record.process.path],
                "bundle": [record.process.bundleIdentifier ?? ""],
                "via": [record.via.map(processName) ?? "", record.via?.path ?? ""],
                "user": [record.user ?? ""],
                "service": [serviceName(for: record) ?? ""],
                "category": [serviceCategory(for: record).map { $0.rawValue + " " + categoryTitle($0) } ?? ""],
                "proto": [record.ipProtocol.shortName],
                "org": [organization(for: record.remoteAddress).map { $0.label } ?? ""],
                "iface": [routeTable.interface(for: record.remoteAddress) ?? "", interfaceTitle(for: record.remoteAddress) ?? ""],
                "state": [record.tcpState ?? ""],
                "pid": [String(record.pid)],
                "local": [record.localAddress ?? "", record.localPort.map(String.init) ?? ""],
            ])
        }
    }

    /// Zaman aralığındaki tüm kayıtların sayısı (süzgeç çubuğundaki "x / y").
    var rangeConnectionCount: Int {
        let now = Date()
        return monitoredRecords.reduce(0) { $0 + (settings.monitorTimeRange.overlaps($1, now: now) ? 1 : 0) }
    }

    var hasMonitorFilters: Bool {
        !monitorFilters.isEmpty || monitorSince != nil || monitorChartRange != nil || monitorFavoritesOnly || monitorFlaggedOnly || !mapFilterKeys.isEmpty
    }

    /// Saniyelik ve dakikalık geçmişe birlikte yazar.
    func recordTraffic(_ sample: TrafficSample) {
        traffic.append(sample)
        trafficMinutes.accumulate(sample, bucket: 60)
        trafficHours.accumulate(sample, bucket: 3600)
        checkTrafficThresholds()
    }

    /// Süzgeci aç/kapat; yön süzgeçleri birbirini dışlar.
    func toggleMonitorFilter(_ filter: ConnectionFilter) {
        if monitorFilters.contains(filter) {
            monitorFilters.remove(filter)
        } else {
            monitorFilters.insert(filter)
            if let other = filter.exclusiveWith { monitorFilters.remove(other) }
        }
    }

    /// "Şimdiden itibaren": açıkken kesim anı şimdi olur, kapatınca kalkar.
    func toggleMonitorSinceNow() {
        monitorSince = monitorSince == nil ? Date() : nil
    }

    func resetMonitorFilters() {
        monitorFilters = []
        monitorFavoritesOnly = false
        monitorFlaggedOnly = false
        monitorSince = nil
        monitorChartRange = nil
        mapFilterKeys = []
    }

    /// Sol sütunun bir satırı: sürece, sunucuya ya da ülkeye göre toplanmış bağlantılar.
    struct MonitorGroup: Identifiable {
        let id: String
        var title: String
        /// Süreç gruplamasında süreç (simge ve kurallar için); öteki gruplamalarda nil.
        var process: ProcessIdentity?
        /// Ülke gruplamasında ülke kodu (bayrak için).
        var country: String?
        /// Kategori gruplamasında kategori (simge için).
        var category: ServiceCategory?
        var records: [ConnectionRecord] {
            didSet { summarize() }
        }
        // Özetler kayıtlar her değiştiğinde bir kez hesaplanır: sıralama karşılaştırmaları ve satırlar kayıtları yeniden
        // taramaz.
        private(set) var bytesIn: Int64 = 0
        private(set) var bytesOut: Int64 = 0
        private(set) var deniedCount = 0
        private(set) var shadowDeniedCount = 0
        private(set) var isActive = false
        private(set) var lastActivity = Date.distantPast

        init(id: String, title: String, process: ProcessIdentity? = nil, country: String? = nil, category: ServiceCategory? = nil, records: [ConnectionRecord]) {
            self.id = id
            self.title = title
            self.process = process
            self.country = country
            self.category = category
            self.records = records
            summarize()
        }

        private mutating func summarize() {
            var bytesIn: Int64 = 0, bytesOut: Int64 = 0, denied = 0, shadow = 0, active = false, last = Date.distantPast
            for record in records {
                bytesIn += record.bytesIn
                bytesOut += record.bytesOut
                if record.outcome == .denied { denied += 1 } else if record.shadowOutcome == .denied { shadow += 1 }
                if record.isOpen { active = true }
                last = max(last, record.endedAt ?? record.startedAt)
            }
            self.bytesIn = bytesIn
            self.bytesOut = bytesOut
            deniedCount = denied
            shadowDeniedCount = shadow
            isActive = active
            lastActivity = last
        }
    }

    /// Kaydın, seçili gruplamaya göre anahtarı.
    func groupKey(for record: ConnectionRecord) -> String {
        switch settings.monitorGrouping {
        case .process: record.process.matchKey
        case .server: record.domain.isEmpty ? record.remoteAddress : record.domain
        case .country: countryCode(for: record.remoteAddress) ?? "??"
        case .category: serviceCategory(for: record)?.rawValue ?? "??"
        }
    }

    /// Gruplar, görünen bağlantılar ve gruplama/sıralama değişmedikçe önbellekten döner (liste her çizimde yeniden
    /// gruplanıp sıralanmaz).
    var monitorGroups: [MonitorGroup] {
        let key = [visibleConnectionsKey(applyingMapFilter: true), settings.monitorGrouping.rawValue, effectiveMonitorSorting.rawValue, settings.languageCode].joined(separator: "|")
        if let cache = monitorGroupsCache, cache.key == key { return cache.value }
        let value = buildMonitorGroups()
        monitorGroupsCache = (key, value)
        return value
    }

    private func buildMonitorGroups() -> [MonitorGroup] {
        var members: [String: [ConnectionRecord]] = [:]
        var order: [String] = []
        for record in visibleConnections {
            let key = groupKey(for: record)
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(record)
        }
        let list: [MonitorGroup] = order.map { key in
            let records = members[key] ?? []
            switch settings.monitorGrouping {
            case .process: return MonitorGroup(id: key, title: processName(records[0].process), process: records[0].process, records: records)
            case .server: return MonitorGroup(id: key, title: key, records: records)
            case .country: return MonitorGroup(id: key, title: key == "??" ? t(.unknown) : countryName(key), country: key == "??" ? nil : key, records: records)
            case .category: return MonitorGroup(id: key, title: categoryTitle(ServiceCategory(rawValue: key)), category: ServiceCategory(rawValue: key), records: records)
            }
        }
        switch effectiveMonitorSorting {
        case .denied:
            return list.sorted { lhs, rhs in
                let (a, b) = (lhs.records.filter { $0.outcome == .denied || $0.shadowOutcome == .denied }.count, rhs.records.filter { $0.outcome == .denied || $0.shadowOutcome == .denied }.count)
                return a != b ? a > b : lhs.lastActivity > rhs.lastActivity
            }
        case .activity:
            return list.sorted { lhs, rhs in
                if lhs.isActive != rhs.isActive { return lhs.isActive }
                return lhs.lastActivity > rhs.lastActivity
            }
        case .name:
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .traffic:
            return list.sorted { ($0.bytesIn + $0.bytesOut, $0.records.count) > ($1.bytesIn + $1.bytesOut, $1.records.count) }
        case .sent:
            return list.sorted { ($0.bytesOut, $0.bytesIn) > ($1.bytesOut, $1.bytesIn) }
        case .received:
            return list.sorted { ($0.bytesIn, $0.bytesOut) > ($1.bytesIn, $1.bytesOut) }
        }
    }

    /// Geçerli sıralama: otomatik sıralama açıksa ret süzgecinde ret sayısı, grafik seçiminde trafik; yoksa seçilen.
    var effectiveMonitorSorting: MonitorSorting {
        guard settings.monitorAutoSort else { return settings.monitorSorting }
        if monitorFilters.contains(.denied) || monitorFilters.contains(.shadowDenied) { return .denied }
        if monitorChartRange != nil { return .traffic }
        return settings.monitorSorting
    }

    var selectedGroup: MonitorGroup? {
        monitorGroups.first { $0.id == monitorSelectedGroupKey }
    }

    /// Seçili gruba düşen görünen bağlantılar (grup yoksa tümü).
    var groupedConnections: [ConnectionRecord] {
        guard let key = monitorSelectedGroupKey else { return visibleConnections }
        return visibleConnections.filter { groupKey(for: $0) == key }
    }

    /// Durum menüsünden ya da Finder servisinden gelen süreç seçimi: gruplama sürece döner.
    func selectProcess(_ identity: ProcessIdentity) {
        settings.monitorGrouping = .process
        monitorSelectedGroupKey = identity.matchKey
    }

    var summary: TrafficSummary {
        _ = connections.records.count
        let key = "\(connectionsRevision)|\(settings.monitorTimeRange.rawValue)|\(settings.monitorShowHidden)|\(settings.monitorHiddenProcesses.count)"
        if let cache = summaryCache, cache.key == key { return cache.value }
        let value = TrafficSummary(records: monitoredRecords, range: settings.monitorTimeRange)
        summaryCache = (key, value)
        return value
    }

    var currentRates: (inbound: Double, outbound: Double) { traffic.rate() }
    /// Paket hızı (yalnızca gözlem kipinde bilinir; süzgeç raporları paket saymaz).
    var currentPacketRates: (inbound: Double, outbound: Double) { traffic.packetRate() }

    /// Süreç başına paket farkları o sürecin açık bağlantılarına eşit bölünür (kalan ilk bağlantıya).
    func distributePackets(_ packets: [Int32: (packetsIn: Int64, packetsOut: Int64)]) {
        let openByPID = packets.isEmpty ? [:] : connections.openIDsByPID()
        for (pid, delta) in packets {
            guard let open = openByPID[pid] else { continue }
            let count = Int64(open.count)
            let shareIn = delta.packetsIn / count, shareOut = delta.packetsOut / count
            connections.update(id: open[0]) { $0.packetsIn += delta.packetsIn - shareIn * count; $0.packetsOut += delta.packetsOut - shareOut * count }
            for id in open { connections.update(id: id) { $0.packetsIn += shareIn; $0.packetsOut += shareOut } }
        }
    }

    func clearConnections() {
        connections.removeAll()
        processBytes.removeAll()
        traffic = TrafficHistory()
        trafficMinutes = TrafficHistory(capacity: trafficMinutes.capacity)
        trafficHours = TrafficHistory(capacity: trafficHours.capacity)
        monitorChartRange = nil
        log.info(.monitor, "Connection list cleared")
    }

    func revealProcess(_ identity: ProcessIdentity) {
        guard !identity.path.isEmpty else { return }
        let url = CodeSignature.enclosingBundle(ofExecutable: identity.path)?.url ?? URL(fileURLWithPath: identity.path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// İzleyiciden kural: seçilen kaydın sürecine/alanına izin ya da ret.
    func createRule(from record: ConnectionRecord, action: RuleAction, scope: RuleTemplate.RemoteScope, lifetime: RuleLifetime = .forever) {
        guard requireEditing() else { return }
        let flow = Insights.flow(for: record)
        let template = RuleTemplate(remoteScope: scope, portScope: .any, lifetime: lifetime, profileID: nil)
        var rule = template.rule(for: flow, action: action, origin: .monitor, approved: !settings.markNewRulesUnapproved)
        // Yönetici kimliği gerekiyorsa ve süreç başka bir hesabınsa (ya da sahibi bilinmiyorsa): kullanıcının kendi
        // hesabına daraltılmış kural o sürece hiç uymazdı. Yönetici kimliği istenir; verilirse kural o hesap için
        // oluşur, verilmezse hiç oluşmaz.
        // Kimlik verildikten sonra kilit yeniden denetlenir; yetki yalnızca bu kuralın eklenmesi süresince geçerlidir
        // (kural zaten varsa da sonraki ilgisiz bir değişikliğe taşınmaz).
        if requiresAdministratorForGlobalRules, record.user != currentUserName {
            rule.user = record.user
            withAdministratorAuthorization(if: true) { [self] in
                addMonitorRule(rule, action: action, name: record.process.displayName)
            }
            return
        }
        addMonitorRule(rule, action: action, name: record.process.displayName)
    }

    private func addMonitorRule(_ rule: Rule, action: RuleAction, name: String) {
        guard !rules.contains(where: { $0.signature == rule.signature }) else {
            showToast(t(.toastRuleExists), systemImage: "info.circle")
            return
        }
        rules.append(rule)
        documentChanged()
        showToast(t(.toastRuleCreated, name))
        log.info(.rules, "Rule created from the monitor (\(action.rawValue))")
    }

    /// Bu bağlantıya uyan kurallar.
    func matchingRules(for record: ConnectionRecord) -> [Rule] {
        let flow = Insights.flow(for: record)
        return settings.ruleEngine.matchingRules(for: flow, in: rules, activeProfile: activeProfileID)
    }

    /// Menü çubuğu simgesinin durumu.
    var statusIconState: StatusIconState {
        StatusIconState(
            filterEnabled: settings.filterEnabled && extensionStatus == .running, operationMode: settings.operationMode,
            recentlyBlocked: settings.statusFlashBlocked && (recentlyBlockedAt.map { Date().timeIntervalSince($0) < 5 } ?? false),
            // Süzgeç kapatıldıysa (uzantı çalışsa da) ya da izleme durduysa uyarı üçgeni.
            inactive: settings.statusInactivityWarning && (monitorMode == .off || (!settings.filterEnabled && extensionStatus != .notInstalled && !extensionStatus.isUnavailable))
        )
    }
}

extension AppModel {
    /// Kurallar değişince gözlem kipindeki kayıtların gölge kararları yeniden hesaplanır.
    /// Kurallar değişince: gözlem kipinde gölge kararlar yeniden hesaplanır; süzgeç kipinde "onaylanmamış" (kuralsız
    /// izin verilmiş) kayıtlar artık bir kurala uyuyorsa onaylı sayılır.
    func refreshShadowOutcomes() {
        let engine = settings.ruleEngine
        let lookup = ruleIndex
        var records = connections.records
        var changed = false
        for index in records.indices {
            if monitorMode == .sampling {
                records[index].shadowOutcome = Insights.shadowOutcome(for: records[index], index: lookup, engine: engine, mode: settings.operationMode, activeProfile: activeProfileID)
                changed = true
            } else if records[index].outcome == .allowed, !records[index].decidedByRule,
                      let ruleID = Insights.shadowVerdict(for: records[index], index: lookup, engine: engine, activeProfile: activeProfileID).ruleID {
                records[index].decidedByRule = true
                records[index].ruleID = ruleID
                changed = true
            }
        }
        if changed { connections = ConnectionLog(records: records, capacity: connections.capacity) }
    }

    /// Gözlemde görülen ama kuralı olmayan süreçler (son 24 saat).
    var suggestions: [Insights.Suggestion] {
        let now = Date()
        let bucket = Int(now.timeIntervalSinceReferenceDate / 10)
        let count = connections.records.count
        _ = rules.count
        if let cache = suggestionsCache, cache.records == count, cache.revision == rulesRevision, cache.bucket == bucket { return cache.value }
        let cutoff = now.addingTimeInterval(-24 * 3600)
        let value = Insights.suggestions(records: connections.records.filter { $0.startedAt > cutoff }, rules: rules, extraLocalRanges: settings.parsedExtraLocalRanges)
        suggestionsCache = (count, rulesRevision, bucket, value)
        return value
    }

    /// Öneri kartından kural: sürecin tümü ya da yalnızca görülen alan adları.
    /// Alan adına göre öneri: o alan adı için her sürece bir kural.
    func applyDomainSuggestion(_ domain: String, suggestions: [Insights.Suggestion], action: RuleAction) {
        guard requireEditing() else { return }
        var created = 0
        for suggestion in suggestions {
            let rule = Rule(process: suggestion.process, action: action, direction: .outgoing, remote: .domain(domain), isApproved: !settings.markNewRulesUnapproved, origin: .monitor)
            if !rules.contains(where: { $0.signature == rule.signature }) {
                rules.append(rule)
                created += 1
            }
        }
        if created > 0 {
            documentChanged()
            refreshShadowOutcomes()
        }
        showToast(created > 0 ? t(.toastSuggestionApplied, created) : t(.toastRuleExists), systemImage: created > 0 ? "checkmark.circle.fill" : "info.circle")
    }

    func applySuggestion(_ suggestion: Insights.Suggestion, action: RuleAction, domainsOnly: Bool) {
        guard requireEditing() else { return }
        var created = 0
        if domainsOnly {
            for domain in suggestion.domains where DomainName.isValid(domain) && IPAddress.parse(domain) == nil {
                let rule = Rule(process: suggestion.process, action: action, direction: .outgoing, remote: .domain(domain), isApproved: !settings.markNewRulesUnapproved, origin: .monitor)
                if !rules.contains(where: { $0.signature == rule.signature }) {
                    rules.append(rule)
                    created += 1
                }
            }
        } else {
            let rule = Rule(process: suggestion.process, action: action, direction: .outgoing, remote: .any, isApproved: !settings.markNewRulesUnapproved, origin: .monitor)
            if !rules.contains(where: { $0.signature == rule.signature }) {
                rules.append(rule)
                created += 1
            }
        }
        if created > 0 {
            documentChanged()
            refreshShadowOutcomes()
        }
        showToast(created > 0 ? t(.toastSuggestionApplied, created) : t(.toastRuleExists), systemImage: created > 0 ? "checkmark.circle.fill" : "info.circle")
        log.info(.rules, "Suggestion applied: \(created) rule(s), \(action.rawValue)")
    }

    /// Görünen bağlantıları CSV ya da JSON olarak kaydeder (biçim kaydetme panelinden seçilir; varsayılan CSV).
    func exportConnections() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText, .json]
        panel.showsContentTypes = true
        panel.currentContentType = .commaSeparatedText
        panel.nameFieldStringValue = t(.exportConnectionsDefaultName) + ".csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let format = ConnectionExportFormat.resolve(contentType: panel.currentContentType, url: url)
        let countryOf: (ConnectionRecord) -> String? = { [weak self] in self?.countryCode(for: $0.remoteAddress) }
        do {
            switch format {
            case .json:
                try Insights.json(visibleConnections, countryOf: countryOf).write(to: url, options: .atomic)
            case .csv:
                try Insights.csv(visibleConnections, countryOf: countryOf).write(to: url, atomically: true, encoding: .utf8)
            }
            showToast(t(.toastConnectionsExported, visibleConnections.count))
            log.info(.monitor, "Exported \(visibleConnections.count) connections as \(format == .json ? "JSON" : "CSV")")
        } catch {
            showError(t(.errorExportFailed), detail: error.localizedDescription)
        }
    }
}

/// Satırın kural düğmesinin durumu: bu bağlantıya hangi kural uyuyor ve nasıl.
enum RowRuleState: Equatable {
    case allowed(UUID)
    case denied(UUID)
    /// Kural yok: kip karar veriyor (onaylanmamış).
    case noRule
    /// Uyarı yanıt bekliyor.
    case pending
    /// Kimlik sorunu yüzünden "herhangi bir süreç" kuralı uygulanmadı.
    case identityProblem
    /// Kurallar şimdi bağlantının aldığı kararın tersini söylüyor (kural sonradan değişti).
    case conflict(UUID)
}

extension AppModel {
    /// Satırın kural durumu (dizinle; her satır için hızlı).
    func rowRuleState(_ record: ConnectionRecord) -> RowRuleState {
        if record.outcome == .pending { return .pending }
        let flow = Insights.flow(for: record)
        let engine = settings.ruleEngine
        let verdict = engine.evaluate(flow, index: ruleIndex, activeProfile: activeProfileID)
        // Süzgeç kipinde kararı verilmiş bağlantı: kural şimdi tersini söylüyorsa çakışma.
        if monitorMode != .sampling, record.isOpen, let id = verdict.ruleID, record.outcome == .allowed || record.outcome == .denied,
           verdict.isAllowed != (record.outcome == .allowed) {
            return .conflict(id)
        }
        switch verdict {
        case .allow(let id?): return .allowed(id)
        case .deny(let id?): return .denied(id)
        default:
            if record.process.hasSignatureIssue == true, engine.skippedWildcardRule(for: flow, rules: rules, activeProfile: activeProfileID) != nil {
                return .identityProblem
            }
            return .noRule
        }
    }
}

/// Ağaç görünümünde bir alan adı düğümü: o alan adına giden bağlantılar.
struct ConnectionBranch: Identifiable, Equatable {
    var id: String { domain }
    let domain: String
    var records: [ConnectionRecord]
    var bytes: Int64 { records.reduce(0) { $0 + $1.bytesIn + $1.bytesOut } }
    var denied: Int { records.filter { $0.outcome == .denied }.count }
}

extension AppModel {
    /// Seçili grubun bağlantıları alan adına göre (en çok trafikli önce); adı olmayanlar adreslerine göre.
    var connectionTree: [ConnectionBranch] {
        var order: [String] = []
        var branches: [String: ConnectionBranch] = [:]
        for record in groupedConnections {
            let key = record.domain.isEmpty ? record.remoteAddress : record.domain
            if branches[key] == nil {
                order.append(key)
                branches[key] = ConnectionBranch(domain: key, records: [])
            }
            branches[key]?.records.append(record)
        }
        return order.compactMap { branches[$0] }.sorted { $0.bytes > $1.bytes }
    }
}

extension RowRuleState {
    /// Satırın kararını veren kural (varsa).
    var ruleID: UUID? {
        switch self {
        case .allowed(let id), .denied(let id), .conflict(let id): id
        default: nil
        }
    }
}

/// Ağaç görünümünün biçimi: hangi düzeyler iç içe.
enum MonitorTreeShape: String, CaseIterable, Identifiable {
    /// Alan adı › bağlantılar.
    case domain
    /// Uygulama › alan adı › ana makine › bağlantılar.
    case appDomainHost
    /// Ülke › uygulama › alan adı › bağlantılar.
    case countryAppDomain

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .domain: .treeShapeDomain
        case .appDomainHost: .treeShapeAppDomainHost
        case .countryAppDomain: .treeShapeCountryAppDomain
        }
    }
}

/// Ağaçta bir düğüm: başlık, altındaki bütün bağlantılar ve (son düzey değilse) alt düğümler.
struct ConnectionNode: Identifiable {
    let id: String
    let title: String
    var symbol: String
    var records: [ConnectionRecord]
    var children: [ConnectionNode]
    var process: ProcessIdentity?
    var bytes: Int64 { records.reduce(0) { $0 + $1.bytesIn + $1.bytesOut } }
    var denied: Int { records.filter { $0.outcome == .denied }.count }
}

/// Bir dalın kural durumu: hepsi izinli / hepsi reddedilmiş, karışık (ikisi de var) ya da kısmi (bazılarının kuralı yok).
enum BranchRuleState: Equatable {
    case allowed, denied, mixed, partial, none

    static func combine(_ states: [RowRuleState]) -> BranchRuleState {
        var allowed = 0, denied = 0, other = 0
        for state in states {
            switch state {
            case .allowed: allowed += 1
            case .denied: denied += 1
            default: other += 1
            }
        }
        if allowed == 0, denied == 0 { return .none }
        if allowed > 0, denied > 0 { return .mixed }
        if other > 0 { return .partial }
        return allowed > 0 ? .allowed : .denied
    }
}

extension AppModel {
    /// Seçili grubun bağlantıları, istenen biçimde iç içe (her düzey trafiği çok olan önde).
    func connectionNodes(_ shape: MonitorTreeShape) -> [ConnectionNode] {
        typealias Level = (key: (ConnectionRecord) -> String, title: (ConnectionRecord) -> String, symbol: String, isProcess: Bool)
        let domain: Level = ({ $0.domain.isEmpty ? $0.remoteAddress : $0.domain }, { $0.domain.isEmpty ? $0.remoteAddress : $0.domain }, "globe", false)
        let host: Level = ({ $0.remoteDisplay }, { $0.remoteDisplay }, "server.rack", false)
        let app: Level = ({ $0.process.matchKey }, { [weak self] in self?.processName($0.process) ?? $0.process.displayName }, "app", true)
        let country: Level = (
            { [weak self] in self?.countryCode(for: $0.remoteAddress) ?? "??" },
            { [weak self] record in
                guard let self, let code = self.countryCode(for: record.remoteAddress) else { return self?.t(.unknown) ?? "?" }
                return Countries.flag(code) + " " + self.countryName(code)
            }, "flag", false
        )
        let levels: [Level]
        switch shape {
        case .domain: levels = [domain]
        case .appDomainHost: levels = [app, domain, host]
        case .countryAppDomain: levels = [country, app, domain]
        }
        func build(_ records: [ConnectionRecord], depth: Int, path: String) -> [ConnectionNode] {
            guard depth < levels.count else { return [] }
            let level = levels[depth]
            var order: [String] = []
            var groups: [String: [ConnectionRecord]] = [:]
            for record in records {
                let key = level.key(record)
                if groups[key] == nil { order.append(key) }
                groups[key, default: []].append(record)
            }
            return order.compactMap { key -> ConnectionNode? in
                guard let members = groups[key], let first = members.first else { return nil }
                let id = path + "/" + key
                return ConnectionNode(
                    id: id, title: level.title(first), symbol: level.symbol, records: members,
                    children: build(members, depth: depth + 1, path: id), process: level.isProcess ? first.process : nil
                )
            }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.title < $1.title }
        }
        return build(groupedConnections, depth: 0, path: shape.rawValue)
    }

    /// Bütün düğümlerin kimlikleri (Tümünü Kapat için).
    func allNodeIDs(_ nodes: [ConnectionNode]) -> [String] {
        nodes.flatMap { [$0.id] + allNodeIDs($0.children) }
    }
}
