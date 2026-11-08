// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore

extension AppModel {
    /// Yeni Paravan sürümü var mı? Ad-hoc imzalı uygulama kendini kurmaz; indirme bağlantısı gösterilir.
    func checkForAppUpdate(interactive: Bool) async {
        if case .checking = appUpdateState { return }
        appUpdateState = .checking
        do {
            let release = try await AppUpdateChecker.latest(repository: AppInfo.repository)
            if AppUpdateChecker.isNewer(release.version, than: AppInfo.version) {
                appUpdateState = .available(release)
                log.info(.update, "Paravan \(release.version) is available (installed \(AppInfo.version))")
                if interactive {
                    alert = AlertItem(
                        title: t(.appUpdateSection), message: t(.appUpdateAvailable, release.version, AppInfo.version),
                        actionTitle: t(.appUpdateDownload), action: { [weak self] in self?.openAppDownload() }
                    )
                }
            } else {
                appUpdateState = .upToDate
                log.info(.update, "Paravan is up to date (\(AppInfo.version))")
                if interactive { alert = AlertItem(title: t(.appUpdateSection), message: t(.appUpdateUpToDate, AppInfo.version)) }
            }
        } catch AppUpdateChecker.CheckError.noReleases {
            appUpdateState = .failed(t(.appUpdateNoReleases))
            log.warning(.update, "No GitHub releases found")
            if interactive { alert = AlertItem(title: t(.appUpdateSection), message: t(.appUpdateNoReleases)) }
        } catch {
            appUpdateState = .failed(t(.updateFailed))
            log.warning(.update, "Update check failed", detail: error.localizedDescription)
            if interactive { alert = AlertItem(title: t(.appUpdateSection), message: t(.updateFailed)) }
        }
    }

    func openAppDownload() {
        guard case .available(let release) = appUpdateState else { return }
        NSWorkspace.shared.open(release.downloadURL ?? release.pageURL)
    }

    func openManual() {
        NSWorkspace.shared.open(AppLinks.manual)
    }
}
