// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Yönlendiricilerin IPFIX / NetFlow ile gönderdiği akışlar: ağdaki bütün aygıtların trafiği (süreç bilgisi yok).
struct ExportedFlowsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let flows = model.visibleFlowAggregates
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: settings.flowCollectorEnabled ? (model.flowCollectorError == nil ? "dot.radiowaves.up.forward" : "exclamationmark.triangle") : "pause.circle")
                    .foregroundStyle(settings.flowCollectorEnabled && model.flowCollectorError == nil ? Theme.allow : Theme.caution)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(status).font(.headline)
                    Text(settings.t(.flowsExporters, model.flowExporters.count, flows.count)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(settings.t(.flowsEnable), isOn: Binding(get: { settings.flowCollectorEnabled }, set: {
                    settings.flowCollectorEnabled = $0
                    model.applyFlowCollectorSetting()
                }))
                .toggleStyle(.switch)
                .controlSize(.small)
                Button(settings.t(.flowsClear)) { model.clearExportedFlows() }
                    .controlSize(.small)
                    .disabled(model.flowAggregates.isEmpty)
            }
            .padding(10)
            // Dikey `fixedSize` yok (bkz. `ListeningSocketsView`): sıfır genişlikte ölçülen metin pencereyi taşırıyordu.
            Text(settings.t(.flowsHint, settings.flowCollectorPort)).font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.bottom, 6)
            Divider()
            List(flows) { aggregate in
                let flow = aggregate.flow
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: ServiceCategory.category(of: model.serviceName(port: flow.destinationPort, ipProtocol: flow.ipProtocol))?.systemImage ?? "arrow.left.arrow.right")
                        .foregroundStyle(Theme.outbound)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(endpoint(flow.source, flow.sourcePort) + "  →  " + endpoint(flow.destination, flow.destinationPort))
                            .font(.callout.monospacedDigit()).lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 6) {
                            Text(flow.ipProtocol.shortName)
                            if let service = model.serviceName(port: flow.destinationPort, ipProtocol: flow.ipProtocol) { Text(service) }
                            if let code = model.countryCode(for: flow.destination) { Text(Countries.flag(code) + " " + model.countryName(code)) }
                            if let organization = model.organization(for: flow.destination) { Text(organization.name) }
                        }
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(settings.bytes(flow.bytes)).font(.caption.monospacedDigit())
                        Text(settings.t(.flowsPackets, Int(clamping: flow.packets))).font(.caption2).foregroundStyle(.secondary)
                        Text(settings.date(aggregate.lastSeen)).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.plain)
            .overlay {
                if flows.isEmpty {
                    ContentUnavailableView(settings.t(.flowsEmpty), systemImage: "arrow.triangle.branch")
                }
            }
        }
    }

    private var status: String {
        guard settings.flowCollectorEnabled else { return settings.t(.flowsOff) }
        if let error = model.flowCollectorError { return settings.t(.flowsFailed, error) }
        return settings.t(.flowsListening, settings.flowCollectorPort)
    }

    private func endpoint(_ address: String, _ port: UInt16?) -> String {
        guard let port else { return address }
        return address.contains(":") ? "[" + address + "]:" + String(port) : address + ":" + String(port)
    }
}
