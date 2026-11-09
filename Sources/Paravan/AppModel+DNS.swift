// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import Network
import NetworkExtension
import ParavanCore

extension AppModel {
    /// Şifreli DNS ayarını sisteme uygular (`NEDNSSettingsManager`). Kullanıcı Sistem Ayarları'nda etkinleştirir.
    func applyDNSEncryption() async {
        dnsApplying = true
        defer { dnsApplying = false }
        let manager = NEDNSSettingsManager.shared()
        do {
            try await manager.loadFromPreferences()
            let config = settings.dnsEncryption
            // Açık ama eksik/geçersiz özel sunucu: sistem yapılandırması sessizce silinmez; kullanıcıya söylenir.
            if config.isEnabled, !config.isValid || config.provider == nil {
                log.warning(.dns, "DNS encryption is on but the server settings are incomplete; system settings left unchanged")
                showError(t(.errorDNS), detail: t(.dnsIncompleteServer))
                return
            }
            if config.isEnabled, config.isValid, let provider = config.provider {
                let dnsSettings: NEDNSSettings
                switch config.transport {
                case .https:
                    let https = NEDNSOverHTTPSSettings(servers: provider.addresses)
                    https.serverURL = provider.httpsURL
                    dnsSettings = https
                case .tls:
                    let tls = NEDNSOverTLSSettings(servers: provider.addresses)
                    tls.serverName = provider.tlsHost
                    dnsSettings = tls
                }
                dnsSettings.matchDomains = []
                manager.dnsSettings = dnsSettings
                manager.localizedDescription = t(.appName)
                // İstisnalar: bu alan adları (ve alt alan adları) şifreli sunucuya gitmez, ağın kendi çözücüsüne bırakılır.
                // Apple'ın yöntemi: önce istisnalar için "asla bağlanma" değerlendirmesi, sonra geri kalan her şey için bağlan.
                let exceptions = config.normalizedExceptions
                if exceptions.isEmpty {
                    manager.onDemandRules = nil
                } else {
                    let evaluate = NEOnDemandRuleEvaluateConnection()
                    evaluate.connectionRules = [NEEvaluateConnectionRule(matchDomains: exceptions, andAction: .neverConnect)]
                    evaluate.interfaceTypeMatch = .any
                    let connect = NEOnDemandRuleConnect()
                    connect.interfaceTypeMatch = .any
                    manager.onDemandRules = [evaluate, connect]
                }
                try await manager.saveToPreferences()
                log.info(.dns, "DNS encryption configured (\(config.transport.rawValue)), \(exceptions.count) exception(s)", detail: config.endpointDescription)
                if !manager.isEnabled {
                    alert = AlertItem(title: t(.settingsDNSEncryption), message: t(.dnsNeedsSystemApproval), actionTitle: t(.extensionOpenSettings), action: { [weak self] in self?.openNetworkSettings() })
                }
            } else {
                try await manager.removeFromPreferences()
                log.info(.dns, "DNS encryption removed")
            }
        } catch {
            log.error(.dns, "DNS settings could not be saved", detail: error.localizedDescription)
            showError(t(.errorDNS), detail: error.localizedDescription)
        }
    }

    func openNetworkSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    /// Sistem çözücüsüyle (şifreli DNS açıksa onun üzerinden) bilinen bir ad çözümlenir; süre ve ilk adres gösterilir.
    /// Bağlantı kurulmaz, yalnızca ad çözümlenir.
    func testDNS() async {
        let name = "www.apple.com"
        let clock = ContinuousClock.now
        let addresses = await Task.detached { PacketFilter.systemResolve(name) }.value
        let elapsed = AppLog.milliseconds(since: clock)
        let result = addresses.first.map { t(.dnsTestResolvedTo, $0) } ?? t(.dnsTestFailed)
        dnsTestResult = t(.dnsTestResult, elapsed, result)
        log.info(.dns, "DNS test finished in \(elapsed) ms", detail: name + " → " + (addresses.first ?? "no address"))
    }
}
