// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore
import SystemConfiguration

extension AppModel {
    // MARK: - Ağ arayüzleri ve yerel aygıtlar

    /// Yönlendirme ve ARP tablolarını okur (dakikada bir ve "Aygıtlar" görünümü açılınca).
    func refreshNetworkTables() async {
        let netstat = CommandRunner(path: "/usr/sbin/netstat")
        let v4 = try? await netstat.run(["-rn", "-f", "inet"], timeout: 10)
        let v6 = try? await netstat.run(["-rn", "-f", "inet6"], timeout: 10)
        routeTable = RouteTable(parsing: (v4?.stdout ?? "") + "\n" + (v6?.stdout ?? ""))
        if let arp = try? await CommandRunner(path: "/usr/sbin/arp").run(["-an"], timeout: 10) {
            arpTable = ArpTable.parse(arp.stdout)
        }
        if interfaceNames.isEmpty { interfaceNames = Self.systemInterfaceNames() }
    }

    func scheduleNetworkTableRefresh() {
        networkTableTask?.cancel()
        networkTableTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshNetworkTables()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// BSD adı → sistemdeki görünen ad ("en1" → "Wi-Fi").
    nonisolated static func systemInterfaceNames() -> [String: String] {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var names: [String: String] = [:]
        for interface in all {
            guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String?, let display = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? else { continue }
            names[bsd] = display
        }
        return names
    }

    /// Adrese giden trafiğin arayüzü ("Wi-Fi (en1)", "VPN (utun0)").
    func interfaceTitle(for address: String) -> String? {
        guard let name = routeTable.interface(for: address) else { return nil }
        return interfaceTitle(name)
    }

    func interfaceTitle(_ name: String) -> String {
        if let display = interfaceNames[name] { return display + " (" + name + ")" }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") { return t(.interfaceVPN) + " (" + name + ")" }
        if name.hasPrefix("lo") { return t(.interfaceLoopback) + " (" + name + ")" }
        return name
    }

    var localDevices: [LocalDevice] {
        LocalDevice.collect(records: connections.records, arp: arpTable, extraLocal: settings.parsedExtraLocalRanges) { processName($0) }
    }
}
