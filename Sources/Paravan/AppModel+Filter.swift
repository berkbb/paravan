// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Uzantı yaşam döngüsü

    /// Uzantının durumu yeniden okunur; çalışıyorsa XPC bağlantısı kurulur ve yapılandırma gönderilir.
    func refreshExtensionStatus() async {
        extensionStatus = await extensionManager.currentStatus()
        log.info(.filter, "Extension status: \(extensionStatus)")
        if extensionStatus == .running {
            connectXPC()
            monitorMode = .filter
            samplingTask?.cancel()
            samplingTask = nil
        } else {
            xpc?.invalidate()
            xpc = nil
            if monitorMode == .filter { monitorMode = .off }
        }
        startMonitoring()
    }

    /// Kullanıcı "Ağ Süzgecini Kur"a bastı: sistem uzantısı etkinleştirilir, onay sonrası içerik süzgeci açılır.
    func installExtension() async {
        guard case .unavailable = extensionStatus else {
            extensionStatus = .activating
            do {
                try await extensionManager.activate()
                try await extensionManager.enableFilter(description: t(.appName))
                log.info(.filter, "Network extension activated and content filter enabled")
            } catch {
                extensionStatus = .failed(error.localizedDescription)
                log.error(.filter, "Extension activation failed", detail: error.localizedDescription)
            }
            await refreshExtensionStatus()
            return
        }
    }

    func uninstallExtension() async {
        do {
            try await extensionManager.disableFilter()
            try await extensionManager.deactivate()
            log.info(.filter, "Network extension deactivated")
        } catch {
            log.error(.filter, "Extension deactivation failed", detail: error.localizedDescription)
            showError(t(.errorExtension), detail: error.localizedDescription)
        }
        await refreshExtensionStatus()
    }

    /// Kullanıcının değiştirdiği bir koruma: düzenleme kilitliyken korumayı azaltan değişiklik reddedilir (kilit uyarısı
    /// gösterilir); korumayı artıran ya da aynı bırakan değişikliğe izin verilir.
    func permitsProtectionChange(lowering: Bool) -> Bool {
        !lowering || requireEditing()
    }

    /// Ayarlar › Genel, menü çubuğu, Genel Bakış: ağ süzgeci anahtarı. Uzantı yüklüyse yapılandırma açılıp kapatılır.
    /// Yalnızca kullanıcı çağırır: kilitliyken süzgeç açılabilir, kapatılamaz.
    func setFilterEnabled(_ enabled: Bool) {
        guard !managed.isManaged(ManagedConfiguration.filterEnabled) else {
            showToast(t(.managedSettingToast), systemImage: "building.2")
            return
        }
        guard permitsProtectionChange(lowering: LockPolicy.lowers(from: settings.filterEnabled, to: enabled)) else { return }
        settings.filterEnabled = enabled
        log.info(.filter, "Network filter turned \(enabled ? "on" : "off")")
        Task {
            if extensionStatus == .running || extensionStatus == .installedDisabled {
                do {
                    if enabled { try await extensionManager.enableFilter(description: t(.appName)) } else { try await extensionManager.disableFilter() }
                } catch {
                    showError(t(.errorExtension), detail: error.localizedDescription)
                }
                await refreshExtensionStatus()
            }
        }
    }

    /// Kullanıcının seçtiği çalışma kipi (menüler, kip kadranı, araç çubuğu): kilitliyken daha gevşek kipe geçilmez.
    func chooseOperationMode(_ mode: OperationMode) {
        guard permitsProtectionChange(lowering: LockPolicy.lowers(from: settings.operationMode, to: mode)) else { return }
        setOperationMode(mode)
    }

    /// Ayarlar › Güvenlik'teki açık / kapalı korumalar: kilitliyken açılabilir, kapatılamaz.
    func setProtection(_ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>, _ isOn: Bool) {
        guard permitsProtectionChange(lowering: LockPolicy.lowers(from: settings[keyPath: keyPath], to: isOn)) else { return }
        settings[keyPath: keyPath] = isOn
    }

    /// İmza değişikliğine yanıt: kilitliyken yalnızca daha sıkı bir yanıta geçilebilir.
    func setSignatureChangeResponse(_ response: SignatureChangeResponse) {
        guard permitsProtectionChange(lowering: LockPolicy.lowers(from: settings.signatureChangeResponse, to: response)) else { return }
        settings.signatureChangeResponse = response
    }

    /// Kipi uygular; kilidi denetlemez. Kullanıcı arayüzü `chooseOperationMode` kullanır; burayı yalnızca iç çağıranlar
    /// (otomatik profil değişimi) çağırır.
    func setOperationMode(_ mode: OperationMode) {
        guard !managed.isManaged(ManagedConfiguration.operationMode) else {
            showToast(t(.managedSettingToast), systemImage: "building.2")
            return
        }
        settings.operationMode = mode
        log.info(.filter, "Operation mode: \(mode.rawValue)")
        pushConfiguration()
        if mode != .alert {
            // Bekleyen uyarılar kipin kararıyla kapatılır.
            for flow in pendingFlows { decide(flow, action: mode == .silentAllow ? .allow : .deny, template: nil, once: true) }
        }
    }

    // MARK: - XPC

    func connectXPC() {
        guard xpc == nil, let team = AppInfo.teamIdentifier else { return }
        let client = XPCClient(machServiceName: ParavanIPC.machServiceName(teamIdentifier: team))
        client.onFlowNeedsDecision = { [weak self] flow in Task { @MainActor in self?.flowNeedsDecision(flow) } }
        client.onEvents = { [weak self] events in Task { @MainActor in self?.handle(events) } }
        client.onInvalidated = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.log.warning(.filter, "Lost the connection to the network extension")
                self.xpc = nil
                await self.refreshExtensionStatus()
            }
        }
        client.connect()
        xpc = client
        pushConfiguration()
        client.requestPendingFlows { [weak self] flows in Task { @MainActor in flows.forEach { self?.flowNeedsDecision($0) } } }
        client.requestStatus { [weak self] status in Task { @MainActor in self?.filterStatus = status } }
    }

    var filterConfiguration: FilterConfiguration {
        FilterConfiguration(
            rules: rules, operationMode: settings.operationMode, activeProfileID: activeProfileID,
            // Uygulamanın kullandığı ayrıştırıcıyla okunur ve CIDR olarak yeniden yazılır: uzantı yalnızca CIDR okur;
            // ";" ile ayrılmış ya da tek adres olarak yazılmış girdiler iki tarafta aynı anlama gelsin.
            extraLocalRanges: settings.parsedExtraLocalRanges.map { IPAddress.canonicalText($0.network) + "/" + String($0.prefix) },
            alertTimeout: settings.alertAutoConfirm ? TimeInterval(settings.alertAutoConfirmSeconds) : 0,
            alertTimeoutAction: settings.alertAutoConfirmAction, denyUnsignedProcesses: settings.securityDenyUnsigned,
            reportsTraffic: true, includesLocalTraffic: settings.monitorIncludeLocal, verifyServerNames: settings.securityVerifyServerNames
        )
        .with {
            $0.hidesFromOtherUsers = settings.privacyHideFromOtherUsers
            $0.asksForNetworkTools = settings.securityAskNetworkTools
        }
    }

    func pushConfiguration() {
        // Kural dosyası okunamadıysa bellekteki fabrika kümesi kullanıcının kurallarının yerine uzantıya gönderilmez:
        // uzantı, kullanıcı karar verene dek sakladığı son yapılandırmayla sürer.
        guard !holdsUnreadableDocument else { return }
        xpc?.apply(filterConfiguration)
    }

    // MARK: - Uzantı olayları

    func flowNeedsDecision(_ flow: FlowDescriptor) {
        guard !pendingFlows.contains(where: { $0.id == flow.id }) else { return }
        // Sessiz kiplerde uzantı zaten karar verir; uyarı kipi dışında gelen istek eski bir kuyruktur.
        guard settings.operationMode == .alert else {
            decide(flow, action: settings.operationMode == .silentAllow ? .allow : .deny, template: nil, once: true)
            return
        }
        pendingFlows.append(flow)
        connections.upsert(ConnectionRecord(flow: flow, outcome: .pending))
        // İmza değişikliği bu uyarının içinde sorulur (aynı yol bekleyen akışta olduğu için ayrı panel açılmaz).
        observeSignature(of: flow.process, at: flow.date)
        showNextAlertIfNeeded()
    }

    /// Aynı anda tek uyarı penceresi; ötekiler sırada bekler (pencerede "N bekliyor" görünür).
    func showNextAlertIfNeeded() {
        guard let flow = pendingFlows.first, !alertWindows.isShowing(flow.id) else { return }
        alertWindows.present(flow: flow, model: self)
    }

    func handle(_ events: [FilterEvent]) {
        var touchedRules = false
        for event in events {
            switch event {
            case .connection(let record):
                // Uzantı bekleyen bir akışı çözdü (yeni kural ya da zaman aşımı): uyarısı kapanır. Yerel ağ kayıtları
                // izleyicide gösterilmese de bu adım atlanmaz.
                if record.outcome != .pending, pendingFlows.contains(where: { $0.id == record.id }) {
                    pendingFlows.removeAll { $0.id == record.id }
                    alertWindows.dismiss(record.id)
                    showNextAlertIfNeeded()
                }
                if !settings.monitorIncludeLocal, IPAddress.isLocal(record.remoteAddress, extra: settings.parsedExtraLocalRanges) { continue }
                let isNew = !connections.records.reversed().prefix(64).contains { $0.id == record.id }
                connections.upsert(record)
                if isNew {
                    observeSignature(of: record.process, at: record.startedAt)
                    connectionObserved(record)
                }
                if let ruleID = record.ruleID, record.outcome != .pending {
                    ruleMatched(ruleID, record: record, allowed: record.outcome == .allowed, observed: false)
                }
                if record.outcome == .denied {
                    recentlyBlockedAt = record.startedAt
                    if settings.operationMode == .silentDeny, !record.decidedByRule, settings.notifySilentModeConnections { notifySilentModeConnection(record) }
                }
                if record.outcome == .allowed, !record.decidedByRule, settings.operationMode == .silentAllow, settings.notifySilentModeConnections {
                    notifySilentModeConnection(record)
                }
            case .traffic(let id, let bytesIn, let bytesOut, let closed):
                connections.update(id: id) { record in
                    record.bytesIn = bytesIn
                    record.bytesOut = bytesOut
                    if closed { record.endedAt = Date() }
                }
            case .sample(let sample):
                recordTraffic(sample)
                lastSampleDate = sample.date
            case .ruleUsed(let id, let date):
                RuleOperations.recordUse(of: id, in: &rules, at: date)
                touchedRules = true
            case .rulesPruned(let ids):
                let previous = rules
                rules.removeAll { ids.contains($0.id) }
                retireTemporaryRules(previous)
                touchedRules = true
            }
        }
        if touchedRules {
            // Kullanım sayaçları uzantıya geri gönderilmez (o zaten biliyor); yalnızca belgeye yazılır. Bekleyen bir
            // kullanıcı değişikliği kaydı varsa ertelenmez; sayaç kaydı da art arda olaylarla süresiz ileri atılmaz.
            scheduleSave(after: Self.counterSaveDelay)
        }
    }

    /// Uygulama içindeki uyarıda otomatik onay süresi doldu.
    func alertTimedOut(_ flow: FlowDescriptor) {
        let action = settings.alertAutoConfirmAction
        decide(flow, action: action, template: nil, once: true)
        if settings.notifyAlertTimeout {
            notify(title: t(.notifyTimeoutTitle), body: t(action == .allow ? .notifyTimeoutAllowed : .notifyTimeoutDenied, flow.process.displayName, flow.remoteDisplay))
        }
    }

    private func notifySilentModeConnection(_ record: ConnectionRecord) {
        // Aynı süreç + alan için yalnızca ilk kez.
        let key = record.process.matchKey + "|" + record.domain
        guard silentNotified.insert(key).inserted else { return }
        Notifications.post(
            title: t(record.outcome == .denied ? .notifySilentDeniedTitle : .notifySilentAllowedTitle),
            body: t(.notifySilentBody, record.process.displayName, record.remoteDisplay)
        )
    }

    // MARK: - Reddetme sonuçları uyarısı

    /// Reddetmeden önce sonuç uyarısı gösterilsin mi (süreç için kapatılmadıysa)?
    func shouldWarnBeforeDeny(_ flow: FlowDescriptor) -> Bool {
        !settings.alertDenyWarningsDismissed.contains(flow.process.matchKey) && (flow.process.isAppleSystem || flow.remotePort == 53)
    }

    func dismissDenyWarnings(for process: ProcessIdentity) {
        settings.alertDenyWarningsDismissed.append(process.matchKey)
    }

    func resetDenyWarnings() {
        settings.alertDenyWarningsDismissed = []
        showToast(t(.toastDenyWarningsReset))
    }
}

/// Sessiz kipte bildirilen (süreç, alan) çiftleri; uygulama ömrü boyunca.
nonisolated(unsafe) private var silentNotifiedStorage: Set<String> = []

extension AppModel {
    var silentNotified: Set<String> {
        get { silentNotifiedStorage }
        set { silentNotifiedStorage = newValue }
    }
}
