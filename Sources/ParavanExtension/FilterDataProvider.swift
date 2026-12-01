// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Network
import NetworkExtension
import ParavanCore

/// İçerik süzgeci: her yeni yuva akışı için kural motoruna sorar; uyarı kipinde akışı bekletip uygulamaya iletir.
final class FilterDataProvider: NEFilterDataProvider {
    private var timer: DispatchSourceTimer?
    private let service = ExtensionService.shared
    /// Akış nesnesi → kayıt kimliği (istatistik raporları için).
    private var flowIDs: [ObjectIdentifier: UUID] = [:]
    /// Adı bilinmeyen TLS akışları: karar ilk giden baytlardaki sunucu adı (SNI) okunduktan sonra verilir.
    private var awaitingHello: [ObjectIdentifier: (descriptor: FlowDescriptor, signatureValid: Bool)] = [:]
    private let lock = NSLock()

    override func startFilter(completionHandler: @escaping ((any Error)?) -> Void) {
        // Tüm yuva trafiği (IPv4/IPv6, her yön) süzgeçten geçer; karar akış başına verilir.
        let anyRule = NEFilterRule(networkRule: NENetworkRule(__remoteNetwork: nil, remotePrefix: 0, localNetwork: nil, localPrefix: 0, protocol: .any, direction: .any), action: .filterData)
        let settings = NEFilterSettings(rules: [anyRule], defaultAction: .allow)
        apply(settings) { [weak self] error in
            if let error {
                AppLog.shared.error(.filter, "Filter settings could not be applied", detail: error.localizedDescription)
            } else {
                AppLog.shared.info(.filter, "Filter started")
                self?.service.filterStarted()
                self?.startTimer()
            }
            completionHandler(error)
        }
    }

    override func stopFilter(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        AppLog.shared.info(.filter, "Filter stopped (\(reason.rawValue))")
        timer?.cancel()
        timer = nil
        service.filterStopped()
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        guard let socket = flow as? NEFilterSocketFlow, let remote = Self.hostPort(socket.remoteFlowEndpoint) else { return .allow() }
        let local = Self.hostPort(socket.localFlowEndpoint)
        let info = flow.sourceAppAuditToken.flatMap { CodeSignature.info(auditToken: $0) }
        let path = info?.path ?? ""
        var identity = CodeSignature.identity(from: info, fallbackPath: path)
        // Denetim belirtecinden kod okunamadı: süreç, imzası incelenemeden bitti.
        if info == nil, flow.sourceAppAuditToken != nil { identity.signatureProblem = .processEnded }
        // Bağlantıyı bir sistem yardımcısı açtıysa (ör. WebKit ağ süreci) asıl süreç "via" olarak kaydedilir.
        var via: ProcessIdentity?
        if let processToken = flow.sourceProcessAuditToken, processToken != flow.sourceAppAuditToken,
           AuditToken.pid(processToken) != AuditToken.pid(flow.sourceAppAuditToken) {
            let helper = CodeSignature.info(auditToken: processToken)
            via = CodeSignature.identity(from: helper, fallbackPath: helper?.path ?? "")
        }
        let descriptor = FlowDescriptor(
            process: identity, pid: AuditToken.pid(flow.sourceAppAuditToken), direction: socket.direction == .inbound ? .incoming : .outgoing,
            ipProtocol: IPProtocol.from(number: socket.socketProtocol) ?? .any, remoteHost: socket.remoteHostname,
            remoteAddress: remote.host, remotePort: remote.port, localPort: local?.port, via: via,
            user: AuditToken.userID(flow.sourceAppAuditToken).map(AuditToken.userName)
        )
        lock.withLock { flowIDs[ObjectIdentifier(flow)] = descriptor.id }
        // Sistem ad bildirmediyse ve istemci önce konuşan bir TLS bağlantı noktasıysa, ad ClientHello'dan okunur.
        // Adsız hâliyle reddedilecek ve hiçbir ad kuralının kurtaramayacağı akış beklenmez, aşağıda hemen reddedilir.
        // Beklenen akışta gelen veri de süzülür: karardan önce sürece tek bayt ulaşmaz; sunucu önce konuşursa
        // (dürüst TLS'te olmaz) karar `handleInboundData` içinde adsız verilir.
        if descriptor.remoteHost == nil, descriptor.direction == .outgoing, descriptor.ipProtocol == .tcp,
           let port = descriptor.remotePort, TLSClientHello.ports.contains(port),
           service.awaitsServerName(descriptor, signatureValid: info?.isValid ?? false) {
            lock.withLock { awaitingHello[ObjectIdentifier(flow)] = (descriptor, info?.isValid ?? false) }
            return .filterDataVerdict(withFilterInbound: true, peekInboundBytes: 1, filterOutbound: true, peekOutboundBytes: TLSClientHello.peekBytes)
        }
        return service.newFlowVerdict(service.decide(descriptor, flow: flow, provider: self, signatureValid: info?.isValid ?? false))
    }

    override func handleOutboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int, readBytes: Data) -> NEFilterDataVerdict {
        guard let waiting = lock.withLock({ awaitingHello.removeValue(forKey: ObjectIdentifier(flow)) }) else { return .allow() }
        var descriptor = waiting.descriptor
        if offset == 0, let name = TLSClientHello.serverName(in: readBytes) {
            descriptor.remoteHost = name
        }
        return service.dataVerdict(service.decide(descriptor, flow: flow, provider: self, signatureValid: waiting.signatureValid, dataPhase: true))
    }

    /// Ad beklenirken sunucu önce veri gönderdi: ad beklenmez, akış adresine ve sürecine göre değerlendirilir.
    override func handleInboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int, readBytes: Data) -> NEFilterDataVerdict {
        guard let waiting = lock.withLock({ awaitingHello.removeValue(forKey: ObjectIdentifier(flow)) }) else { return .allow() }
        return service.dataVerdict(service.decide(waiting.descriptor, flow: flow, provider: self, signatureValid: waiting.signatureValid, dataPhase: true))
    }

    override func handle(_ report: NEFilterReport) {
        guard let flow = report.flow, let id = lock.withLock({ flowIDs[ObjectIdentifier(flow)] }) else { return }
        switch report.event {
        case .statistics:
            service.report(flowID: id, bytesIn: Int64(report.bytesInboundCount), bytesOut: Int64(report.bytesOutboundCount), closed: false)
        case .flowClosed:
            service.report(flowID: id, bytesIn: Int64(report.bytesInboundCount), bytesOut: Int64(report.bytesOutboundCount), closed: true)
            lock.withLock {
                _ = flowIDs.removeValue(forKey: ObjectIdentifier(flow))
                _ = awaitingHello.removeValue(forKey: ObjectIdentifier(flow))
            }
        default:
            break
        }
    }

    /// Network çerçevesinin uç noktasından adres metni ve bağlantı noktası.
    static func hostPort(_ endpoint: NWEndpoint?) -> (host: String, port: UInt16?)? {
        guard case .hostPort(let host, let port)? = endpoint else { return nil }
        let text: String
        switch host {
        case .ipv4(let address): text = "\(address)"
        case .ipv6(let address): text = "\(address)".split(separator: "%").first.map(String.init) ?? "\(address)"
        case .name(let name, _): text = name
        @unknown default: text = "\(host)"
        }
        return (text, port.rawValue == 0 ? nil : port.rawValue)
    }

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [service] in service.tick() }
        timer.resume()
        self.timer = timer
    }
}
