// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore

extension AppModel {
    /// Uzantı çalışmıyorsa `lsof`/`nettop` örneklemesi başlar (gözlem kipi).
    func startMonitoring() {
        if extensionStatus == .running {
            monitorMode = .filter
            return
        }
        guard samplingTask == nil else { return }
        monitorMode = .sampling
        log.info(.monitor, "Observation mode: sampling lsof and nettop every \(settings.monitorSamplingInterval) s")
        samplingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sampleOnce()
                let interval = self?.settings.monitorSamplingInterval ?? 2
                try? await Task.sleep(for: .seconds(max(1, interval)))
            }
        }
    }

    func stopSampling() {
        samplingTask?.cancel()
        samplingTask = nil
        if monitorMode == .sampling { monitorMode = .off }
    }

    func sampleOnce() async {
        let lsof = CommandRunner(path: "/usr/sbin/lsof")
        let nettop = CommandRunner(path: "/usr/bin/nettop")
        async let socketsResult = try? lsof.run(["-i", "-n", "-P", "-F", "pcPn"], timeout: 15)
        async let bytesResult = try? nettop.run(["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out"], timeout: 15)
        let sockets = await socketsResult.map { SamplingParsers.parseLsof($0.stdout) } ?? []
        let bytes = await bytesResult.map { SamplingParsers.parseNettop($0.stdout) } ?? []
        let includeLocal = settings.monitorIncludeLocal
        var cache = identityCache
        let update = samplingState.apply(sockets: sockets, bytes: bytes, identities: { pid, command in
            if let cached = cache[pid] { return cached }
            let path = CodeSignature.executablePath(pid: pid) ?? command
            let identity = CodeSignature.identity(from: CodeSignature.info(pid: pid), fallbackPath: path, fallbackName: command)
            cache[pid] = identity
            return identity
        }, includeLocal: includeLocal)
        identityCache = cache
        for record in update.records { connections.upsert(record) }
        let now = Date()
        for id in update.closedIDs { connections.update(id: id) { $0.endedAt = now } }
        // Süreç başına baytlar o sürecin açık bağlantılarına eşit dağıtılır (örnekleme kipinde akış başına sayı yoktur).
        for (pid, delta) in update.processBytes {
            let open = connections.records.filter { $0.pid == pid && $0.isOpen }
            guard !open.isEmpty else { continue }
            let shareIn = delta.bytesIn / Int64(open.count), shareOut = delta.bytesOut / Int64(open.count)
            for record in open { connections.update(id: record.id) { $0.bytesIn += shareIn; $0.bytesOut += shareOut } }
            if let identity = cache[pid] {
                let current = processBytes[identity.matchKey] ?? (0, 0)
                processBytes[identity.matchKey] = (current.bytesIn + delta.bytesIn, current.bytesOut + delta.bytesOut)
            }
        }
        traffic.append(update.sample)
        lastSampleDate = now
        // Kapasite: kayıtlar sınırı aşarsa en eskiler düşer.
        if connections.records.count > settings.monitorCapacity {
            var trimmed = ConnectionLog(capacity: settings.monitorCapacity)
            for record in connections.records.suffix(settings.monitorCapacity) { trimmed.upsert(record) }
            connections = trimmed
        }
    }

    // MARK: - İzleyici görünümü

    /// Zaman aralığı ve aramaya uyan kayıtlar (en yeni önce).
    var visibleConnections: [ConnectionRecord] {
        let now = Date()
        let query = monitorSearchText.trimmingCharacters(in: .whitespaces)
        return connections.records.reversed().filter { record in
            settings.monitorTimeRange.contains(record.startedAt, now: now)
                && (query.isEmpty || record.process.displayName.localizedCaseInsensitiveContains(query)
                    || record.remoteDisplay.localizedCaseInsensitiveContains(query) || record.domain.localizedCaseInsensitiveContains(query))
        }
    }

    /// Sürece göre gruplanmış bağlantılar (izleyicinin sol listesi).
    struct ProcessGroup: Identifiable {
        var id: String { process.matchKey }
        var process: ProcessIdentity
        var records: [ConnectionRecord]
        var bytesIn: Int64 { records.reduce(0) { $0 + $1.bytesIn } }
        var bytesOut: Int64 { records.reduce(0) { $0 + $1.bytesOut } }
        var deniedCount: Int { records.filter { $0.outcome == .denied }.count }
        var isActive: Bool { records.contains { $0.isOpen } }
        var lastActivity: Date { records.map { $0.endedAt ?? $0.startedAt }.max() ?? .distantPast }
    }

    var processGroups: [ProcessGroup] {
        var groups: [String: ProcessGroup] = [:]
        for record in visibleConnections {
            groups[record.process.matchKey, default: ProcessGroup(process: record.process, records: [])].records.append(record)
        }
        return groups.values.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return lhs.lastActivity > rhs.lastActivity
        }
    }

    var selectedProcessGroup: ProcessGroup? {
        processGroups.first { $0.id == monitorSelectedProcessKey }
    }

    var summary: TrafficSummary {
        TrafficSummary(records: connections.records, range: settings.monitorTimeRange)
    }

    var currentRates: (inbound: Double, outbound: Double) { traffic.rate() }

    func clearConnections() {
        connections.removeAll()
        processBytes.removeAll()
        traffic = TrafficHistory()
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
        let flow = FlowDescriptor(
            process: record.process, pid: record.pid, direction: record.direction, ipProtocol: record.ipProtocol,
            remoteHost: record.remoteHost, remoteAddress: record.remoteAddress, remotePort: record.remotePort, localPort: record.localPort
        )
        let template = RuleTemplate(remoteScope: scope, portScope: .any, lifetime: lifetime, profileID: nil)
        let rule = template.rule(for: flow, action: action, origin: .monitor, approved: !settings.markNewRulesUnapproved)
        guard !rules.contains(where: { $0.signature == rule.signature }) else {
            showToast(t(.toastRuleExists), systemImage: "info.circle")
            return
        }
        rules.append(rule)
        documentChanged()
        showToast(t(.toastRuleCreated, record.process.displayName))
        log.info(.rules, "Rule created from the monitor (\(action.rawValue))")
    }

    /// Bu bağlantıya uyan kurallar.
    func matchingRules(for record: ConnectionRecord) -> [Rule] {
        let flow = FlowDescriptor(
            process: record.process, pid: record.pid, direction: record.direction, ipProtocol: record.ipProtocol,
            remoteHost: record.remoteHost, remoteAddress: record.remoteAddress, remotePort: record.remotePort
        )
        return RuleEngine(extraLocalRanges: settings.parsedExtraLocalRanges).matchingRules(for: flow, in: rules, activeProfile: activeProfileID)
    }

    /// Menü çubuğu simgesinin durumu.
    var statusIconState: StatusIconState {
        StatusIconState(
            filterEnabled: settings.filterEnabled && extensionStatus == .running, operationMode: settings.operationMode,
            recentlyBlocked: settings.statusFlashBlocked && (recentlyBlockedAt.map { Date().timeIntervalSince($0) < 5 } ?? false),
            inactive: settings.statusInactivityWarning && monitorMode == .off
        )
    }
}
