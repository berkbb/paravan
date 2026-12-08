// SPDX-License-Identifier: GPL-3.0-only
import Foundation
@preconcurrency import NetworkExtension
import ParavanCore

/// Uzantının durumu: kurallar, yapılandırma, bekleyen akışlar ve uygulamaya giden olay kuyruğu. Tek örnektir; süzgeç
/// sağlayıcısı ve XPC dinleyicisi paylaşır.
final class ExtensionService: NSObject, NSXPCListenerDelegate, ProviderXPC, @unchecked Sendable {
    static let shared = ExtensionService()

    /// Bekleyen (uyarı kipinde yanıt bekleyen) akış: karar geldiğinde sürdürülür.
    struct Pending {
        let descriptor: FlowDescriptor
        let flow: NEFilterFlow
        let provider: FilterDataProvider
        let deadline: Date?
        /// Akış veri aşamasında bekletildi (sunucu adı ilk giden baytlardan okundu): karar veri kararıyla sürdürülür.
        var dataPhase = false
    }

    /// Kural motorunun kararı; akışın aşamasına göre `NEFilterNewFlowVerdict` ya da `NEFilterDataVerdict` olur.
    enum Outcome: Equatable {
        case allow, drop, pause
    }

    struct State {
        /// Yapılandırma her değiştiğinde (kural eklenince, süresi dolanlar atılınca …) ada göre dizin yeniden kurulur.
        var configuration = FilterConfiguration() { didSet { index = RuleIndex(configuration.rules) } }
        var index = RuleIndex([])
        var engine = RuleEngine()
        var pending: [UUID: Pending] = [:]
        /// Zaman aşımı kullanıcı tarafından durdurulan bekleyen akışlar.
        var held: Set<UUID> = []
        var connections: [UUID: ConnectionRecord] = [:]
        var sampleIn: Int64 = 0
        var sampleOut: Int64 = 0
        var queue: [FilterEvent] = []
        var app: AppXPC?
        var appConnection: NSXPCConnection?
        var startedAt: Date?
        var isFiltering = false
        /// Bağlı uygulamanın kullanıcısı ve bağlantılarını gizleyen kullanıcılar.
        var appUser: String?
        var privateUsers: Set<String> = []
    }

    private let lock = NSLock()
    private nonisolated(unsafe) var storage = State()
    private let listener: NSXPCListener
    private let nameVerifier = ServerNameVerifier()
    private let persistedURL: URL

    override init() {
        // Takım kimliği uzantının kendi imzasından okunur; mach hizmeti adı uygulamayla aynı kuraldan türer.
        let team = CodeSignature.info(path: Bundle.main.bundlePath)?.teamIdentifier ?? "UNKNOWN"
        listener = NSXPCListener(machServiceName: ParavanIPC.machServiceName(teamIdentifier: team))
        persistedURL = URL(fileURLWithPath: "/Library/Application Support/Paravan", isDirectory: true).appendingPathComponent("filter-configuration.json")
        super.init()
        listener.delegate = self
        loadPersistedConfiguration()
    }

    /// Durum yalnızca kilit altında okunup yazılır (`NEFilterFlow` ve XPC nesneleri Sendable değildir).
    func withState<T>(_ body: (inout State) -> T) -> T {
        lock.withLock { body(&storage) }
    }

    func startListener() {
        listener.resume()
    }

    // MARK: - Yapılandırma

    /// Uygulama bağlanmadan önce (ör. açılışta) son yapılandırmayla süzülür.
    private func loadPersistedConfiguration() {
        guard let data = try? Data(contentsOf: persistedURL), let configuration = ParavanIPC.decode(FilterConfiguration.self, from: data) else { return }
        withState { state in
            var configuration = configuration
            configuration.rules = RuleOperations.pruneSessionRules(RuleOperations.pruneExpired(configuration.rules))
            state.configuration = configuration
            state.engine = RuleEngine(extraLocalRanges: configuration.extraLocalRanges.compactMap(IPAddress.parseCIDR), asksForNetworkTools: configuration.asksForNetworkTools, ancestors: ProcessAncestry.shared.resolver)
        }
        AppLog.shared.info(.filter, "Loaded the persisted filter configuration (\(configuration.rules.count) rules)")
    }

    private func persist(_ configuration: FilterConfiguration) {
        do {
            try FileManager.default.createDirectory(at: persistedURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            try ParavanIPC.encode(configuration).write(to: persistedURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: persistedURL.path)
        } catch {
            AppLog.shared.warning(.filter, "Filter configuration could not be persisted", detail: error.localizedDescription)
        }
    }

    var configuration: FilterConfiguration { withState { $0.configuration } }

    // MARK: - Karar

    /// Yeni akış. Ayar açıksa ve ad kararı gevşetiyorsa (adla izin, adsız sor ya da reddet …) ad önce doğrulanır: ad
    /// bağlanılan adrese çözülmüyorsa akış adına göre değil adresine göre değerlendirilir (uygulamanın bildirdiği sahte
    /// ad kurallardan geçemez). Adla karar aynı ya da daha sıkıysa ad doğrulanmadan kullanılır (ada yazılmış reddetme
    /// kuralları ve engel listeleri çözücünün yanıtı farklı olsa da uygulanır).
    /// Önbellekte sonuç yoksa çözüm arka planda yapılır ve akış o süre bekletilir; ağ uzantısının akış kuyruğu
    /// engellenmez (çözümün kendi DNS akışı da bu kuyruktan geçer).
    func decide(_ descriptor: FlowDescriptor, flow: NEFilterFlow, provider: FilterDataProvider, signatureValid: Bool, dataPhase: Bool = false) -> Outcome {
        let (config, engine, index) = withState { ($0.configuration, $0.engine, $0.index) }
        guard config.verifyServerNames, let host = descriptor.remoteHost,
              ServerNameVerifier.decisionDependsOnName(descriptor, index: index, engine: engine, activeProfile: config.activeProfileID) else {
            return evaluate(descriptor, flow: flow, provider: provider, signatureValid: signatureValid, dataPhase: dataPhase)
        }
        if let verified = nameVerifier.cachedResult(host: host, address: descriptor.remoteAddress) {
            return evaluate(verified ? descriptor : unverified(descriptor), flow: flow, provider: provider, signatureValid: signatureValid, dataPhase: dataPhase)
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let verified = nameVerifier.verify(host: host, address: descriptor.remoteAddress)
            let outcome = evaluate(verified ? descriptor : unverified(descriptor), flow: flow, provider: provider, signatureValid: signatureValid, dataPhase: dataPhase)
            // Uyarı bekleyen akış zaten bekletiliyor; öteki kararlar akışı sürdürür.
            if outcome != .pause { resume(flow, provider: provider, allow: outcome == .allow, dataPhase: dataPhase) }
        }
        return .pause
    }

    /// Adı bilinmeyen TLS akışında sunucu adı (SNI) beklenmeli mi? Adsız hâliyle reddedilecek ve hiçbir ad kuralının
    /// kurtaramayacağı akış beklenmez: `decide` onu hemen reddeder (bağlantı kurulmadan, veri geçmeden).
    func awaitsServerName(_ descriptor: FlowDescriptor, signatureValid: Bool) -> Bool {
        withState { state in
            let config = state.configuration
            let deniesWithoutRule = config.operationMode == .silentDeny
                || (config.denyUnsignedProcesses && !signatureValid && !descriptor.process.isAppleSystem)
            return state.engine.shouldAwaitServerName(descriptor, index: state.index, activeProfile: config.activeProfileID, deniesWithoutRule: deniesWithoutRule)
        }
    }

    /// Kararı akışın aşamasına uygun nesneyle verir.
    func newFlowVerdict(_ outcome: Outcome) -> NEFilterNewFlowVerdict {
        switch outcome {
        case .allow:
            let verdict = NEFilterNewFlowVerdict.allow()
            if configuration.reportsTraffic { verdict.statisticsReportFrequency = .medium }
            return verdict
        case .drop: return .drop()
        case .pause: return .pause()
        }
    }

    func dataVerdict(_ outcome: Outcome) -> NEFilterDataVerdict {
        switch outcome {
        case .allow:
            let verdict = NEFilterDataVerdict.allow()
            if configuration.reportsTraffic { verdict.statisticsReportFrequency = .medium }
            return verdict
        case .drop: return .drop()
        case .pause: return .pause()
        }
    }

    private func resume(_ flow: NEFilterFlow, provider: FilterDataProvider, allow: Bool, dataPhase: Bool) {
        if dataPhase {
            provider.resumeFlow(flow, with: dataVerdict(allow ? .allow : .drop))
        } else {
            provider.resumeFlow(flow, with: newFlowVerdict(allow ? .allow : .drop))
        }
    }

    /// Doğrulanamayan ad: akış yalnızca adresiyle değerlendirilir.
    private func unverified(_ descriptor: FlowDescriptor) -> FlowDescriptor {
        AppLog.shared.warning(.filter, "Server name does not resolve to the connected address; deciding by address", detail: (descriptor.remoteHost ?? "") + " → " + descriptor.remoteAddress)
        var copy = descriptor
        copy.remoteHost = nil
        return copy
    }

    /// Kuralları uygular; eşleşme yoksa kipe göre karar verir ya da uygulamaya sorar (akış bekletilir: `paused`).
    private func evaluate(_ descriptor: FlowDescriptor, flow: NEFilterFlow, provider: FilterDataProvider, signatureValid: Bool, dataPhase: Bool) -> Outcome {
        let (verdict, config) = withState { state -> (Verdict, FilterConfiguration) in
            (state.engine.evaluate(descriptor, index: state.index, activeProfile: state.configuration.activeProfileID), state.configuration)
        }
        var record = ConnectionRecord(flow: descriptor, outcome: .allowed)
        switch verdict {
        case .allow(let ruleID):
            record.ruleID = ruleID
            record.decidedByRule = true
            markRuleUsed(ruleID)
            track(record)
            return .allow
        case .deny(let ruleID):
            record.outcome = .denied
            record.ruleID = ruleID
            record.decidedByRule = true
            markRuleUsed(ruleID)
            track(record)
            return .drop
        case .ask:
            // İmzasız ya da geçersiz imzalı süreçler uyarı kipinde sorulmadan reddedilir (ayar açıksa).
            if config.denyUnsignedProcesses, !signatureValid, !descriptor.process.isAppleSystem {
                record.outcome = .denied
                record.decidedByRule = false
                track(record)
                AppLog.shared.info(.filter, "Denied a connection from a process without a valid code signature", detail: descriptor.process.path)
                return .drop
            }
            switch config.operationMode {
            case .silentAllow:
                record.decidedByRule = false
                track(record)
                return .allow
            case .silentDeny:
                record.outcome = .denied
                record.decidedByRule = false
                track(record)
                return .drop
            case .alert:
                record.outcome = .pending
                let deadline = config.alertTimeout > 0 ? Date().addingTimeInterval(config.alertTimeout) : nil
                let hasApp = withState { state -> Bool in
                    state.pending[descriptor.id] = Pending(descriptor: descriptor, flow: flow, provider: provider, deadline: deadline, dataPhase: dataPhase)
                    state.connections[descriptor.id] = record
                    return state.app != nil
                }
                if hasApp {
                    send { $0.flowNeedsDecision(ParavanIPC.encode(descriptor)) }
                } else {
                    // Uygulama kapalı: oturum açılmadan ya da uygulama açılmadan gelen istekler zaman aşımı kararına gider.
                    AppLog.shared.info(.filter, "No app connected; a flow waits for the timeout decision")
                }
                if let deadline { scheduleTimeout(descriptor.id, at: deadline, action: config.alertTimeoutAction) }
                return .pause
            }
        }
    }

    private func scheduleTimeout(_ id: UUID, at deadline: Date, action: RuleAction) {
        DispatchQueue.global().asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow)) { [self] in
            guard withState({ $0.pending[id] != nil && !$0.held.contains(id) }) else { return }
            AppLog.shared.info(.filter, "Alert timed out; applying \(action.rawValue)")
            resolve(FlowDecision(flowID: id, action: action, rule: nil))
        }
    }

    /// Uygulamadan gelen karar: bekleyen akış sürdürülür, yeni kural listeye eklenir.
    /// `matchedRuleID`: karar, yeni yapılandırmadaki bir kuraldan geldiyse (bekleyen akışların yeniden değerlendirilmesi).
    func resolve(_ decision: FlowDecision, matchedRuleID: UUID? = nil) {
        let pending = withState { state -> Pending? in
            if let rule = decision.rule, !state.configuration.rules.contains(where: { $0.id == rule.id }) {
                state.configuration.rules.append(rule)
            }
            if var record = state.connections[decision.flowID] {
                record.outcome = decision.action == .allow ? .allowed : .denied
                record.ruleID = decision.rule?.id ?? matchedRuleID
                record.decidedByRule = decision.rule != nil || matchedRuleID != nil
                state.connections[decision.flowID] = record
                state.queue.append(.connection(record))
            }
            state.held.remove(decision.flowID)
            return state.pending.removeValue(forKey: decision.flowID)
        }
        guard let pending else { return }
        resume(pending.flow, provider: pending.provider, allow: decision.action == .allow, dataPhase: pending.dataPhase)
        flush()
    }

    private func markRuleUsed(_ ruleID: UUID?) {
        guard let ruleID else { return }
        // Kullanım sayaçlarını uygulama tutar (olayla bildirilir). Uzantıdaki kopyada sayaç güncellenmez: yapılandırmayı
        // değiştirmek, kural karar verdiği her akışta dizinin baştan kurulmasına yol açardı.
        withState { state in
            state.queue.append(.ruleUsed(ruleID, Date()))
        }
    }

    private func track(_ record: ConnectionRecord) {
        withState { state in
            state.connections[record.id] = record
            if state.connections.count > 20_000 {
                // Kapanmış en eski kayıtlar atılır (uygulama kendi kapasitesini ayrıca uygular).
                let closed = state.connections.values.filter { !$0.isOpen }.sorted { $0.startedAt < $1.startedAt }.prefix(5_000)
                for item in closed { state.connections.removeValue(forKey: item.id) }
            }
            // Yerel ağ trafiği istenmiyorsa uygulamaya gönderilmez (uygulama zaten göstermez; XPC yükü azalır).
            let isLocal = IPAddress.isLocal(record.remoteAddress, extra: state.engine.extraLocalRanges)
            if state.configuration.includesLocalTraffic || !isLocal { state.queue.append(.connection(record)) }
        }
        flush()
    }

    /// Bayt istatistikleri (NEFilterReport).
    func report(flowID: UUID, bytesIn: Int64, bytesOut: Int64, closed: Bool) {
        withState { state in
            if var record = state.connections[flowID] {
                let deltaIn = max(0, bytesIn - record.bytesIn), deltaOut = max(0, bytesOut - record.bytesOut)
                state.sampleIn += deltaIn
                state.sampleOut += deltaOut
                record.bytesIn = bytesIn
                record.bytesOut = bytesOut
                if closed { record.endedAt = Date() }
                state.connections[flowID] = record
            }
            state.queue.append(.traffic(flowID: flowID, bytesIn: bytesIn, bytesOut: bytesOut, closed: closed))
        }
    }

    /// Saniyede bir toplam trafik örneği ve biriken olaylar uygulamaya gönderilir.
    func tick() {
        let now = Date()
        withState { state in
            state.queue.append(.sample(TrafficSample(date: now, bytesIn: state.sampleIn, bytesOut: state.sampleOut)))
            state.sampleIn = 0
            state.sampleOut = 0
            // Süresi dolan kurallar atılır ve uygulamaya hangileri olduğu bildirilir.
            let remaining = RuleOperations.pruneExpired(state.configuration.rules, now: now)
            if remaining.count != state.configuration.rules.count {
                let kept = Set(remaining.map(\.id))
                let pruned = state.configuration.rules.map(\.id).filter { !kept.contains($0) }
                state.configuration.rules = remaining
                state.queue.append(.rulesPruned(pruned))
            }
        }
        flush()
    }

    private func flush() {
        let events = withState { state -> [FilterEvent] in
            guard state.app != nil, !state.queue.isEmpty else { return [] }
            let events = state.queue.filter { UserPrivacy.visible($0, to: state.appUser, privateUsers: state.privateUsers) }
            state.queue.removeAll()
            return events
        }
        guard !events.isEmpty else { return }
        send { $0.filterEvents(ParavanIPC.encode(events)) }
    }

    private func send(_ call: (AppXPC) -> Void) {
        guard let app = withState({ $0.app }) else { return }
        call(app)
    }

    func filterStarted() {
        withState { state in
            state.isFiltering = true
            state.startedAt = Date()
        }
    }

    func filterStopped() {
        withState { state in
            state.isFiltering = false
            for pending in state.pending.values {
                if pending.dataPhase {
                    pending.provider.resumeFlow(pending.flow, with: NEFilterDataVerdict.drop())
                } else {
                    pending.provider.resumeFlow(pending.flow, with: NEFilterNewFlowVerdict.drop())
                }
            }
            state.pending.removeAll()
        }
    }

    // MARK: - NSXPCListenerDelegate

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        // Yalnızca aynı takımın imzaladığı Paravan uygulaması bağlanabilir. Uzantının takımı okunamazsa (imzasız ya da
        // ad-hoc) hiçbir istemci kabul edilmez: koşulsuz bağlantı, herhangi bir sürecin kuralları değiştirmesine izin verirdi.
        guard let team = CodeSignature.info(path: Bundle.main.bundlePath)?.teamIdentifier else {
            AppLog.shared.warning(.filter, "Rejected an XPC client because the extension has no team identifier")
            return false
        }
        let requirement = "anchor apple generic and identifier \"\(ParavanIPC.appBundleIdentifier)\" and certificate leaf[subject.OU] = \"\(team)\""
        do {
            try newConnection.setCodeSigningRequirement(requirement)
        } catch {
            AppLog.shared.warning(.filter, "Rejected an XPC client that does not satisfy the code signing requirement")
            return false
        }
        newConnection.exportedInterface = NSXPCInterface(with: ProviderXPC.self)
        newConnection.exportedObject = self
        newConnection.remoteObjectInterface = NSXPCInterface(with: AppXPC.self)
        let proxy = newConnection.remoteObjectProxyWithErrorHandler { error in
            AppLog.shared.warning(.filter, "XPC call to the app failed", detail: error.localizedDescription)
        } as? AppXPC
        newConnection.invalidationHandler = { [weak self, weak newConnection] in
            self?.withState { state in
                if state.appConnection === newConnection {
                    state.app = nil
                    state.appConnection = nil
                }
            }
            AppLog.shared.info(.filter, "App disconnected")
        }
        let user = AuditToken.userName(newConnection.effectiveUserIdentifier)
        withState { state in
            state.appConnection?.invalidate()
            state.app = proxy
            state.appConnection = newConnection
            state.appUser = user
        }
        newConnection.resume()
        AppLog.shared.info(.filter, "App connected")
        flush()
        return true
    }

    // MARK: - ProviderXPC

    func applyConfiguration(_ data: Data) {
        guard let configuration = ParavanIPC.decode(FilterConfiguration.self, from: data) else { return }
        let sender = NSXPCConnection.current().map { AuditToken.userName($0.effectiveUserIdentifier) }
        withState { state in
            state.configuration = configuration
            state.engine = RuleEngine(extraLocalRanges: configuration.extraLocalRanges.compactMap(IPAddress.parseCIDR), asksForNetworkTools: configuration.asksForNetworkTools, ancestors: ProcessAncestry.shared.resolver)
            if let sender {
                if configuration.hidesFromOtherUsers { state.privateUsers.insert(sender) } else { state.privateUsers.remove(sender) }
            }
        }
        persist(configuration)
        AppLog.shared.info(.filter, "Configuration applied: \(configuration.rules.count) rules, mode \(configuration.operationMode.rawValue)")
        resolvePendingFlowsCoveredByRules()
    }

    /// Yeni yapılandırmada bir kuralın karar verdiği bekleyen akışlar sürdürülür (ör. izleyiciden ya da başka bir
    /// uyarıdan oluşturulan kural); uygulama bağlantı olayıyla uyarıyı kapatır.
    private func resolvePendingFlowsCoveredByRules() {
        let decisions = withState { state -> [(UUID, RuleAction, UUID)] in
            state.pending.values.compactMap { pending in
                switch state.engine.evaluate(pending.descriptor, index: state.index, activeProfile: state.configuration.activeProfileID) {
                case .allow(let id?): (pending.descriptor.id, .allow, id)
                case .deny(let id?): (pending.descriptor.id, .deny, id)
                default: nil
                }
            }
        }
        for (flowID, action, ruleID) in decisions {
            markRuleUsed(ruleID)
            resolve(FlowDecision(flowID: flowID, action: action), matchedRuleID: ruleID)
        }
        if !decisions.isEmpty { AppLog.shared.info(.filter, "Resolved \(decisions.count) waiting connection(s) with the new rules") }
    }

    func holdFlow(_ data: Data) {
        guard let id = ParavanIPC.decode(UUID.self, from: data) else { return }
        withState { state in
            if state.pending[id] != nil { state.held.insert(id) }
        }
    }

    func resolveFlow(_ data: Data) {
        guard let decision = ParavanIPC.decode(FlowDecision.self, from: data) else { return }
        resolve(decision)
    }

    func requestStatus(reply: @escaping (Data) -> Void) {
        let status = withState { state in
            FilterStatus(
                isFiltering: state.isFiltering, ruleCount: state.configuration.rules.count, pendingFlowCount: state.pending.count,
                startedAt: state.startedAt, version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
            )
        }
        reply(ParavanIPC.encode(status))
    }

    func requestPendingFlows(reply: @escaping (Data) -> Void) {
        let flows = withState { $0.pending.values.map(\.descriptor).sorted { $0.date < $1.date } }
        reply(ParavanIPC.encode(flows))
    }
}
