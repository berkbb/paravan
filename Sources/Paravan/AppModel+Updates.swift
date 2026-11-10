// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore

extension AppModel {
    /// Yeni Paravan sürümü var mı? Ad-hoc imzalı uygulama kendini kurmaz; indirme bağlantısı gösterilir.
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

    /// Güncellemeyi indirir ve yayındaki SHA256SUMS.txt (imza varsa Ed25519 imzası) ile doğrular. Doğrulanan dosya
    /// İndirilenler'e konup Finder'da gösterilir; doğrulanamayan dosya silinir. Doğrulama dosyası olmayan eski
    /// sürümlerde yalnızca sürüm sayfası açılır.
    func openAppDownload() {
        guard case .available(let release) = appUpdateState else { return }
        guard let download = release.downloadURL, let checksums = release.checksumsURL else {
            NSWorkspace.shared.open(release.pageURL)
            return
        }
        showToast(t(.appUpdateDownloading), systemImage: "arrow.down.circle")
        Task {
            do {
                let (temporary, _) = try await URLSession.shared.download(from: download)
                let (sums, _) = try await URLSession.shared.data(from: checksums)
                let name = download.lastPathComponent
                var verified = try UpdateChecksums.verify(fileURL: temporary, name: name, checksumsText: String(decoding: sums, as: UTF8.self))
                if verified, let signatureURL = release.signatureURL, let key = UpdateSignature.bundledPublicKey {
                    let (signature, _) = try await URLSession.shared.data(from: signatureURL)
                    verified = try UpdateSignature.isValid(fileURL: temporary, signatureBase64: String(decoding: signature, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), publicKeyBase64: key)
                }
                guard verified else {
                    try? FileManager.default.removeItem(at: temporary)
                    log.error(.update, "Downloaded update failed verification and was deleted", detail: name)
                    showError(t(.appUpdateVerifyFailed))
                    return
                }
                let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
                var target = folder.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: target.path) {
                    target = folder.appendingPathComponent(UUID().uuidString.prefix(8) + "-" + name)
                }
                try FileManager.default.moveItem(at: temporary, to: target)
                log.info(.update, "Update downloaded and verified", detail: target.path)
                showToast(t(.appUpdateVerified))
                NSWorkspace.shared.activateFileViewerSelecting([target])
            } catch {
                log.error(.update, "Update download failed", detail: error.localizedDescription)
                showError(t(.updateFailed), detail: error.localizedDescription)
            }
        }
    }

    func openManual() {
        NSWorkspace.shared.open(AppLinks.manual)
    }
}
