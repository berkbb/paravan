// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Dinleyen yuvalar

    /// `lsof` ile dinleyen yuvaları okur (uzantı çalışırken de; süzgeç bu bilgiyi vermez).
    func refreshListeningSockets() async {
        let lsof = CommandRunner(path: "/usr/sbin/lsof")
        guard let output = try? await lsof.run(["-i", "-n", "-P", "-F", "pcPnTL"], timeout: 15) else {
            log.warning(.monitor, "lsof could not list listening sockets")
            return
        }
        let sockets = SamplingParsers.parseLsof(output.stdout)
        var cache = identityCache
        listeningSockets = ListeningSocket.collect(sockets) { pid, command in
            if let cached = cache[pid] { return cached }
            let path = CodeSignature.executablePath(pid: pid) ?? command
            let identity = CodeSignature.identity(from: CodeSignature.info(pid: pid), fallbackPath: path, fallbackName: command)
            cache[pid] = identity
            return identity
        }
        identityCache = cache
        listeningUpdatedAt = Date()
    }

    /// "Dinleyenler" görünümü açıkken beş saniyede bir yenilenir.
    func startListeningRefresh() {
        listeningTask?.cancel()
        listeningTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshListeningSockets()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func stopListeningRefresh() {
        listeningTask?.cancel()
        listeningTask = nil
    }

    /// Dinleyen yuvadan gelen bağlantı kuralı: bu süreç, bu protokol ve bu yerel bağlantı noktası.
    func createIncomingRule(for socket: ListeningSocket, action: RuleAction) {
        guard requireEditing() else { return }
        let rule = Rule(
            process: socket.process, action: action, direction: .incoming, ipProtocol: socket.ipProtocol, localPorts: .single(socket.port),
            remote: .any, isApproved: !settings.markNewRulesUnapproved, origin: .monitor
        )
        guard !rules.contains(where: { $0.signature == rule.signature }) else {
            showToast(t(.toastRuleExists), systemImage: "info.circle")
            return
        }
        rules.append(rule)
        documentChanged()
        showToast(t(.toastRuleCreated, socket.process.displayName))
        log.info(.rules, "Incoming rule created for port \(socket.port) (\(action.rawValue))")
    }

    /// Dinleyen yuvaya uyan kural (gelen bağlantı, bu bağlantı noktası) varsa kararı.
    func incomingVerdict(for socket: ListeningSocket) -> RuleAction? {
        let probe = FlowDescriptor(
            process: socket.process, pid: socket.pids.first ?? 0, direction: .incoming, ipProtocol: socket.ipProtocol,
            remoteAddress: "0.0.0.0", localPort: socket.port
        )
        let engine = RuleEngine(extraLocalRanges: settings.parsedExtraLocalRanges)
        switch engine.evaluate(probe, rules: rules, activeProfile: activeProfileID) {
        case .allow(let id) where id != nil: return .allow
        case .deny(let id) where id != nil: return .deny
        default: return nil
        }
    }

    // MARK: - Gizli süreçler

    var hiddenProcessKeys: Set<String> { Set(settings.monitorHiddenProcesses.map(\.key)) }

    /// İzleyicinin gösterdiği kayıtlar: gizli süreçler ("gizlileri göster" kapalıyken) çıkarılır.
    var monitoredRecords: [ConnectionRecord] {
        let hidden = hiddenProcessKeys
        guard !hidden.isEmpty, !settings.monitorShowHidden else { return connections.records }
        // Gizleme kuralları: süreç anahtarı ya da "d:" önekli alan adı.
        return connections.records.filter { !hidden.contains($0.process.matchKey) && ($0.domain.isEmpty || !hidden.contains("d:" + $0.domain)) }
    }

    /// Gizleme kurallarına takılan bağlantı sayısı ("Gizlenen Bağlantılar" satırı).
    var hiddenConnectionCount: Int {
        settings.monitorShowHidden ? 0 : connections.records.count - monitoredRecords.count
    }

    func isHidden(domain: String) -> Bool { hiddenProcessKeys.contains("d:" + domain) }

    /// Bir alan adının bağlantılarını izleyicide gizler (Ayarlar › İzleyici'den geri alınır).
    func hideDomainInMonitor(_ domain: String) {
        guard !domain.isEmpty, !isHidden(domain: domain) else { return }
        settings.monitorHiddenProcesses.append(HiddenProcess(key: "d:" + domain, name: domain))
        showToast(t(.toastProcessHidden, domain), systemImage: "eye.slash")
    }

    func isHidden(_ process: ProcessIdentity) -> Bool { hiddenProcessKeys.contains(process.matchKey) }

    func hideInMonitor(_ process: ProcessIdentity) {
        guard !isHidden(process) else { return }
        settings.monitorHiddenProcesses.append(HiddenProcess(key: process.matchKey, name: processName(process)))
        if monitorSelectedGroupKey == process.matchKey { monitorSelectedGroupKey = nil }
        showToast(t(.toastProcessHidden, processName(process)), systemImage: "eye.slash")
        log.info(.monitor, "Process hidden in the monitor")
    }

    func unhideInMonitor(_ key: String) {
        settings.monitorHiddenProcesses.removeAll { $0.key == key }
    }
}
