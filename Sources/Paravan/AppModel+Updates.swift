// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore

extension AppModel {
    /// Yeni Paravan sürümü var mı? Ad-hoc imzalı uygulama kendini kurmaz; doğrulanan disk kalıbını kullanıcı açar.
    func checkForAppUpdate(interactive: Bool) async {
        if case .checking = appUpdateState { return }
        appUpdateState = .checking
        defer { settings.appUpdateLastChecked = Date() }
        do {
            let release = try await AppUpdateChecker.latest(repository: AppInfo.repository, includePrereleases: settings.updateIncludePrereleases)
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

    /// Otomatik denetim açıksa günde bir (açılıştan sonra) yeniden denetlenir.
    func scheduleDailyUpdateCheck() {
        updateTask?.cancel()
        updateTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3_600))
                guard let self, !Task.isCancelled else { return }
                guard self.settings.checkUpdatesAtLaunch, self.settings.updateConsentAsked else { continue }
                let last = self.settings.appUpdateLastChecked ?? .distantPast
                if Date().timeIntervalSince(last) >= 24 * 3_600 { await self.checkForAppUpdate(interactive: false) }
            }
        }
    }

    /// Sürüm uygulama içinde doğrulanabiliyorsa indirip doğrular; Ed25519 imzası olmayan sürümlerde yalnızca
    /// sürüm sayfası açılır.
    func openAppDownload() {
        guard case .available(let release) = appUpdateState else { return }
        guard release.canDownloadAndVerify else {
            NSWorkspace.shared.open(release.pageURL)
            return
        }
        Task { await downloadAndVerifyAppUpdate(release: release) }
    }

    /// Sürümü uygulamanın kendisi indirir; Ed25519 imzası (zorunlu) ve yayımlanan SHA256SUMS.txt doğrulanmadan dosya
    /// İndirilenler'e taşınmaz (Verificator ile aynı mantık). Doğrulanan dosya Finder'da gösterilir.
    func downloadAndVerifyAppUpdate(
        release: AppRelease? = nil,
        using download: (AppRelease) async throws -> VerifiedUpdateResult = { try await AppUpdateChecker.downloadAndVerify(release: $0) }
    ) async {
        let target: AppRelease?
        if let release {
            target = release
        } else if case .available(let available) = appUpdateState {
            target = available
        } else {
            target = nil
        }
        guard let target, updateDownloadState != .downloading else { return }
        updateDownloadState = .downloading
        showToast(t(.appUpdateDownloading), systemImage: "arrow.down.circle")
        do {
            let result = try await download(target)
            updateDownloadState = .verified(result)
            log.info(.update, "Update downloaded and verified", detail: result.fileURL.path)
            showToast(t(.appUpdateVerified))
            revealVerifiedUpdate(result.fileURL)
        } catch {
            let detail = error.localizedDescription
            updateDownloadState = .failed(detail)
            log.error(.update, "Update download or cryptographic verification failed", detail: detail)
            if let failure = error as? AppUpdateChecker.VerifiedDownloadError, !failure.isTransport {
                showError(t(.appUpdateVerifyFailed), detail: detail)
            } else {
                showError(t(.updateFailed), detail: detail)
            }
        }
    }

    func openVerifiedUpdate(_ fileURL: URL) {
        NSWorkspace.shared.open(fileURL)
    }

    func revealVerifiedUpdate(_ fileURL: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    func openManual() {
        NSWorkspace.shared.open(AppLinks.manual)
    }
}
