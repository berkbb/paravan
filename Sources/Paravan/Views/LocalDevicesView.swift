// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Yerel ağda görülen aygıtlar: bağlantılardan ve ARP tablosundan; adlar ters DNS/mDNS ile (ayar açıksa).
struct LocalDevicesView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let devices = model.localDevices
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(settings.t(.devicesHeader, devices.count)).font(.headline)
                Spacer()
                Button(settings.t(.devicesRefresh), systemImage: "arrow.clockwise") { Task { await model.refreshNetworkTables() } }
                    .controlSize(.small)
            }
            .padding(10)
            if !settings.monitorIncludeLocal {
                Label(settings.t(.devicesLocalHint), systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 6)
            }
            Divider()
            List(devices) { device in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: device.connections > 0 ? "desktopcomputer" : "questionmark.circle")
                        .foregroundStyle(device.connections > 0 ? Theme.inbound : .secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.reverseName(for: device.address) ?? device.address).font(.callout.weight(.medium))
                        HStack(spacing: 6) {
                            Text(device.address)
                            if let mac = device.mac { Text(mac).monospaced() }
                            if let interface = model.interfaceTitle(for: device.address) { Text(interface) }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        if !device.processes.isEmpty {
                            Text(device.processes.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(settings.t(.devicesConnections, device.connections)).font(.caption)
                        Text(settings.bytes(device.bytes)).font(.caption).foregroundStyle(.secondary)
                        if let seen = device.lastSeen { Text(settings.date(seen)).font(.caption2).foregroundStyle(.tertiary) }
                    }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.plain)
            .overlay {
                if devices.isEmpty {
                    ContentUnavailableView(settings.t(.devicesEmpty), systemImage: "laptopcomputer.and.iphone")
                }
            }
        }
        .task { await model.refreshNetworkTables() }
    }
}
