// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import Network
import ParavanCore

extension AppModel {
    // MARK: - Bağlantıları IPFIX ile dışa aktarma (SIEM / toplayıcı)

    /// Ayara göre dışa aktarmayı başlatır ya da durdurur (30 saniyede bir gönderir).
    func applyIPFIXExportSetting() {
        ipfixTask?.cancel()
        ipfixTask = nil
        ipfixConnection?.cancel()
        ipfixConnection = nil
        ipfixExportError = nil
        guard settings.ipfixExportEnabled else { return }
        let host = settings.ipfixExportHost.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, let port = NWEndpoint.Port(rawValue: UInt16(clamping: settings.ipfixExportPort)) else {
            ipfixExportError = t(.ipfixInvalidTarget)
            return
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .udp)
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state { Task { @MainActor in self?.ipfixExportError = error.localizedDescription } }
        }
        connection.start(queue: .global(qos: .utility))
        ipfixConnection = connection
        ipfixSequence = 0
        ipfixExportCount = 0
        ipfixExported.removeAll()
        log.info(.monitor, "IPFIX export started", detail: "\(host):\(settings.ipfixExportPort)")
        ipfixTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.exportIPFIX()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// Yeni, değişen ya da kapanan bağlantıların son gönderimden bu yana farkları gönderilir.
    func exportIPFIX(now: Date = Date()) {
        guard let connection = ipfixConnection else { return }
        let records = pendingIPFIXRecords(now: now)
        let includeTemplates = ipfixExportCount % 10 == 0
        let result = IPFIXEncoder.messages(for: records, exportTime: now, sequence: ipfixSequence, includeTemplates: includeTemplates)
        guard !result.messages.isEmpty else { return }
        ipfixSequence = result.sent
        ipfixExportCount += 1
        for message in result.messages {
            connection.send(content: message, completion: .contentProcessed { [weak self] error in
                if let error { Task { @MainActor in self?.ipfixExportError = error.localizedDescription } }
            })
        }
        ipfixLastExport = now
    }

    /// Gönderilecek kayıtlar; gönderilen toplamlar `ipfixExported` içinde tutulur.
    func pendingIPFIXRecords(now: Date = Date()) -> [IPFIXExportRecord] {
        var records: [IPFIXExportRecord] = []
        var live: Set<UUID> = []
        for record in connections.records where record.outcome != .pending {
            live.insert(record.id)
            let previous = ipfixExported[record.id]
            let closed = record.endedAt != nil || record.outcome == .denied
            let sent = max(0, record.bytesOut - (previous?.sent ?? 0)), received = max(0, record.bytesIn - (previous?.received ?? 0))
            guard previous == nil || sent > 0 || received > 0 || (closed && previous?.closed == false) else { continue }
            ipfixExported[record.id] = (record.bytesOut, record.bytesIn, closed)
            guard let local = localAddress(toward: record.remoteAddress) else { continue }
            records.append(IPFIXExportRecord(
                localAddress: local, remoteAddress: record.remoteAddress, localPort: record.localPort ?? 0, remotePort: record.remotePort ?? 0,
                ipProtocol: record.ipProtocol == .any ? .tcp : record.ipProtocol, outgoing: record.direction != .incoming,
                bytesSent: UInt64(sent), bytesReceived: UInt64(received), start: record.startedAt, end: record.endedAt ?? now,
                denied: record.outcome == .denied, application: processName(record.process), user: record.user ?? "", host: record.remoteHost ?? ""
            ))
        }
        ipfixExported = ipfixExported.filter { live.contains($0.key) }
        return records
    }

    /// Karşı uca giden arayüzün bu Mac'teki adresi (aynı aile); bulunamazsa ailenin belirtilmemiş adresi.
    func localAddress(toward remote: String) -> String? {
        guard let value = IPAddress.parse(remote) else { return nil }
        let ipv6 = !(IPAddress.ipv4(fromMapped: value) ?? value).isIPv4
        let interface = routeTable.interface(for: remote)
        return Self.interfaceAddress(interface, ipv6: ipv6) ?? (ipv6 ? "::" : "0.0.0.0")
    }

    nonisolated static func interfaceAddress(_ name: String?, ipv6: Bool) -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var fallback: String?
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr, Int32(address.pointee.sa_family) == (ipv6 ? AF_INET6 : AF_INET) else { continue }
            let interface = String(cString: entry.pointee.ifa_name)
            guard name == nil || interface == name else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(cString: host).split(separator: "%").first.map(String.init) ?? ""
            if text.hasPrefix("fe80") || text.hasPrefix("127.") || text == "::1" {
                fallback = fallback ?? text
                continue
            }
            return text
        }
        return fallback
    }
}
