// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

/// Uzantıya XPC bağlantısı: yapılandırma gönderir, akış kararlarını iletir, olayları alır.
final class XPCClient: NSObject, AppXPC, @unchecked Sendable {
    let machServiceName: String
    private var connection: NSXPCConnection?
    var onFlowNeedsDecision: ((FlowDescriptor) -> Void)?
    var onEvents: (([FilterEvent]) -> Void)?
    var onInvalidated: (() -> Void)?

    init(machServiceName: String) {
        self.machServiceName = machServiceName
    }

    func connect() {
        let connection = NSXPCConnection(machServiceName: machServiceName, options: [])
        connection.remoteObjectInterface = NSXPCInterface(with: ProviderXPC.self)
        connection.exportedInterface = NSXPCInterface(with: AppXPC.self)
        connection.exportedObject = self
        connection.invalidationHandler = { [weak self] in self?.onInvalidated?() }
        connection.interruptionHandler = { [weak self] in self?.onInvalidated?() }
        connection.resume()
        self.connection = connection
        AppLog.shared.info(.filter, "Connected to the network extension")
    }

    func invalidate() {
        connection?.invalidationHandler = nil
        connection?.invalidate()
        connection = nil
    }

    private var provider: ProviderXPC? {
        connection?.remoteObjectProxyWithErrorHandler { error in
            AppLog.shared.warning(.filter, "XPC call failed", detail: error.localizedDescription)
        } as? ProviderXPC
    }

    func apply(_ configuration: FilterConfiguration) {
        provider?.applyConfiguration(ParavanIPC.encode(configuration))
    }

    func resolve(_ decision: FlowDecision) {
        provider?.resolveFlow(ParavanIPC.encode(decision))
    }

    /// Uyarının zaman aşımını durdurur (kullanıcı sayacı kapattı).
    func hold(flowID: UUID) {
        provider?.holdFlow(ParavanIPC.encode(flowID))
    }

    func requestStatus(_ handler: @escaping @Sendable (FilterStatus) -> Void) {
        provider?.requestStatus { data in
            if let status = ParavanIPC.decode(FilterStatus.self, from: data) { handler(status) }
        }
    }

    func requestPendingFlows(_ handler: @escaping @Sendable ([FlowDescriptor]) -> Void) {
        provider?.requestPendingFlows { data in
            handler(ParavanIPC.decode([FlowDescriptor].self, from: data) ?? [])
        }
    }

    // MARK: AppXPC (uzantının çağırdıkları)

    func flowNeedsDecision(_ data: Data) {
        guard let flow = ParavanIPC.decode(FlowDescriptor.self, from: data) else { return }
        onFlowNeedsDecision?(flow)
    }

    func filterEvents(_ data: Data) {
        guard let events = ParavanIPC.decode([FilterEvent].self, from: data) else { return }
        onEvents?(events)
    }
}
