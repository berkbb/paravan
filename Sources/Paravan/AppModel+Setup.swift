// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    /// Sihirbazdaki "reklam ve izleyicileri engelle" seçeneğinin listesi (küçük, iyi bakılan bir hosts listesi).
    static var setupAdBlocklist: Blocklist? {
        suggestedBlocklists.first { $0.url.host == "pgl.yoyo.org" }
    }

    /// Sihirbaz bitti: kip uygulanır, istenirse engel listesi eklenir; sonra güncelleme izni sorulur.
    func completeSetup(mode: OperationMode, blockAds: Bool) {
        setOperationMode(mode)
        if blockAds, let list = Self.setupAdBlocklist, !blocklists.contains(where: { $0.url == list.url }) {
            addBlocklist(list)
        }
        settings.setupCompleted = true
        showSetupWizard = false
        log.info(.app, "Setup completed: mode \(mode.rawValue), ad blocking \(blockAds ? "on" : "off")")
        if !settings.updateConsentAsked { presentUpdateConsent() }
    }
}
