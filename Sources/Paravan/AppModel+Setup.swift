// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    /// Sihirbazdaki "reklam ve izleyicileri engelle" seçeneğinin listesi (küçük, iyi bakılan bir hosts listesi).
    static var setupAdBlocklist: Blocklist? {
        suggestedBlocklists.first { $0.url.host == "pgl.yoyo.org" }
    }

    /// Sihirbazı yeniden açar (Ayarlar › Genel ya da Yardım menüsü); seçimler şimdiki ayarlarla başlar.
    func restartSetup() {
        guard requireEditing() else { return }
        presentMainWindow()
        showSetupWizard = true
        log.info(.app, "Setup wizard reopened")
    }

    /// Sihirbazın reklam engeli seçeneği şu an açık mı (yeniden açılışta başlangıç değeri)?
    var setupAdBlockingActive: Bool {
        guard let list = Self.setupAdBlocklist else { return false }
        return blocklists.contains { $0.url == list.url && $0.isEnabled }
    }

    /// Sihirbaz bitti: kip uygulanır, reklam engeli seçime göre eklenir ya da (yeniden çalıştırmada) kaldırılır; sonra
    /// güncelleme izni sorulur.
    func completeSetup(mode: OperationMode, blockAds: Bool) {
        // Sihirbaz yeniden açılabildiği için kip burada da kilide uyar: kilitliyken daha gevşek kip seçilemez.
        chooseOperationMode(mode)
        if let list = Self.setupAdBlocklist {
            let existing = blocklists.first { $0.url == list.url }
            if blockAds, existing == nil {
                addBlocklist(list)
            } else if blockAds, let existing, !existing.isEnabled {
                setBlocklistEnabled(true, existing.id)
            } else if !blockAds, let existing, !existing.isManaged {
                removeBlocklist(existing.id)
            }
        }
        settings.setupCompleted = true
        showSetupWizard = false
        log.info(.app, "Setup completed: mode \(mode.rawValue), ad blocking \(blockAds ? "on" : "off")")
        if !settings.updateConsentAsked { presentUpdateConsent() }
    }
}
