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
                // İstisnalar: bu alan adları sistem çözücüsüne bırakılır.
                manager.onDemandRules = nil
                try await manager.saveToPreferences()
                log.info(.dns, "DNS encryption configured (\(config.transport.rawValue))", detail: config.endpointDescription)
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

    /// Sistem çözücüsüyle rastgele bir alan adı çözümlenir; süre ve sonuç gösterilir.
    func testDNS() async {
        let name = "paravan-\(Int.random(in: 1000...9999)).example.com"
        let clock = ContinuousClock.now
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<String, Never>) in
            let connection = NWConnection(host: NWEndpoint.Host(name), port: 443, using: .tcp)
            nonisolated(unsafe) var finished = false
            connection.stateUpdateHandler = { state in
                guard !finished else { return }
                switch state {
                case .ready:
                    finished = true
                    continuation.resume(returning: "resolved")
                    connection.cancel()
                case .failed(let error), .waiting(let error):
                    finished = true
                    continuation.resume(returning: error.localizedDescription)
                    connection.cancel()
                default: break
                }
            }
            connection.start(queue: .global())
        }
        let elapsed = AppLog.milliseconds(since: clock)
        dnsTestResult = t(.dnsTestResult, elapsed, result)
        log.info(.dns, "DNS test finished in \(elapsed) ms", detail: result)
    }
}
