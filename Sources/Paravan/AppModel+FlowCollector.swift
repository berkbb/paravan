// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - IPFIX / NetFlow toplayıcı

    /// Ayara göre toplayıcıyı başlatır ya da durdurur.
    func applyFlowCollectorSetting() {
        flowCollector?.stop()
        flowCollector = nil
        flowCollectorError = nil
        guard settings.flowCollectorEnabled else { return }
        let collector = FlowCollector(extraLocal: settings.parsedExtraLocalRanges, handler: { [weak self] flows, sender in
            Task { @MainActor in self?.receiveExportedFlows(flows, from: sender) }
        }, state: { [weak self] error in
            Task { @MainActor in
                self?.flowCollectorError = error
                if let error { self?.log.warning(.monitor, "Flow collector could not listen", detail: error) }
            }
        })
        collector.start(port: UInt16(clamping: settings.flowCollectorPort))
        flowCollector = collector
        log.info(.monitor, "Flow collector listening on UDP \(settings.flowCollectorPort)")
    }

    func receiveExportedFlows(_ flows: [ExportedFlow], from sender: String, now: Date = Date()) {
        FlowAggregate.merge(flows, into: &flowAggregates, now: now)
        flowExporters[sender] = now
        // Gönderici tablosu sınırlıdır: en uzun süredir görülmeyenler düşer.
        if flowExporters.count > Self.flowExporterLimit {
            for (key, _) in flowExporters.sorted(by: { $0.value < $1.value }).prefix(flowExporters.count - Self.flowExporterLimit) {
                flowExporters.removeValue(forKey: key)
            }
        }
    }

    static let flowExporterLimit = 256

    func clearExportedFlows() {
        flowAggregates.removeAll()
        flowExporters.removeAll()
    }

    /// Bayta göre sıralı akışlar; izleyicinin aramasıyla süzülür.
    var visibleFlowAggregates: [FlowAggregate] {
        let query = SearchQuery(monitorSearchText)
        let all = flowAggregates.values.sorted { $0.flow.bytes > $1.flow.bytes }
        guard !query.isEmpty else { return all }
        return all.filter { aggregate in
            let flow = aggregate.flow
            return query.matches([
                "ip": [flow.source, flow.destination],
                "port": [flow.sourcePort.map(String.init) ?? "", flow.destinationPort.map(String.init) ?? ""],
                "service": [serviceName(port: flow.destinationPort, ipProtocol: flow.ipProtocol) ?? ""],
                "org": [organization(for: flow.destination).map { $0.label } ?? ""],
                "country": [countryCode(for: flow.destination) ?? ""],
            ])
        }
    }
}
