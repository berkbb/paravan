// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore

/// Kaldırma raporunun bir satırı: yapılan iş ve sonucu.
struct UninstallStep: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let done: Bool
}

extension AppModel {
    // MARK: - Kaldırma (Yardım › Kaldır…)

    /// Kullanıcı verisinin klasörü (kurallar, yedekler, geçmiş, veritabanları); testlerde geçici klasördür.
    var dataDirectory: URL { store.fileURL.deletingLastPathComponent() }

    /// Paravan'ı sistemden ayırır: ağ uzantısı, pf kuralları, oturum açma öğesi ve yönetici işaretleri kaldırılır;
    /// `deleteData` ise kurallar, ayarlar, geçmiş, günlükler ve Anahtar Zinciri anahtarı da silinir. Uygulama en sonda,
    /// `moveToTrash` açıksa Çöp Sepeti'ne taşınır. Her adımın sonucu raporlanır. Düzenleme kilitliyken hiçbir şey
    /// yapılmaz (boş rapor; kilit uyarısı gösterilir).
    func uninstall(deleteData: Bool, moveToTrash: Bool) async -> [UninstallStep] {
        guard requireEditing() else { return [] }
        var steps: [UninstallStep] = []
        let isRealApp = Bundle.main.bundleIdentifier == ParavanIPC.appBundleIdentifier

        if extensionStatus.isRunning || extensionStatus == .installedDisabled || extensionStatus == .needsApproval {
            do {
                try await extensionManager.disableFilter()
                try await extensionManager.deactivate()
                steps.append(UninstallStep(text: t(.uninstallExtension), done: true))
            } catch {
                steps.append(UninstallStep(text: t(.uninstallExtension) + " — " + error.localizedDescription, done: false))
            }
        }
        if settings.pfEnabled {
            await removePacketFilter()
            steps.append(UninstallStep(text: t(.uninstallPacketFilter), done: !settings.pfEnabled))
        }
        if loginItemState != .off {
            let removed = (try? loginItem.unregister()) != nil
            steps.append(UninstallStep(text: t(.uninstallLoginItem), done: removed))
        }
        // Root'a ait dosyalar (kilit işareti ve kopyası; veri silinecekse uzantının yapılandırması ve günlükleri) tek
        // yönetici parolasıyla kaldırılır.
        var privileged: [String] = []
        if lockMarkerPresent || [lockMarker.snapshotURL, lockMarker.legacySnapshotURL].contains(where: { FileManager.default.fileExists(atPath: $0.path) }) { privileged.append(lockMarker.removeCommand) }
        if deleteData, isRealApp { privileged.append("/bin/rm -rf '/Library/Application Support/Paravan' '/Library/Logs/Paravan'") }
        if !privileged.isEmpty {
            let ok = await runAsAdministrator(privileged.joined(separator: " ; "), failure: .uninstallFailed) != nil
            lockMarkerPresent = lockMarker.isPresent
            steps.append(UninstallStep(text: t(deleteData ? .uninstallSystemFiles : .uninstallLockMarker), done: ok))
        }
        if deleteData {
            // Bu noktadan sonra hiçbir kaydedici diske yazmaz: uygulama rapor ekranında açık kalırken silinen klasör
            // (kurallar, geçmiş, imza kayıtları, veritabanları) yeniden oluşmasın. İşaret silmeden önce kalkar.
            uninstallDeletedData = true
            saveTask?.cancel()
            historyTask?.cancel()
            signatureSaveTask?.cancel()
            signatureSaveTask = nil
            notificationSaveTask?.cancel()
            // Örnekleme iki kaydediciyi de besler.
            stopSampling()
            blocklistTask?.cancel()
            // Arka plandaki yazma, silinen klasörü yeniden oluşturmasın.
            saveQueue.discardPending()
            historyStore.erase()
            let folders = [dataDirectory] + (isRealApp ? [AppLog.defaultDirectory] : [])
            let removed = folders.allSatisfy { folder in
                !FileManager.default.fileExists(atPath: folder.path) || (try? FileManager.default.removeItem(at: folder)) != nil
            }
            steps.append(UninstallStep(text: t(.uninstallUserData), done: removed))
            if isRealApp {
                UserDefaults.standard.removePersistentDomain(forName: ParavanIPC.appBundleIdentifier)
                steps.append(UninstallStep(text: t(.uninstallSettings), done: true))
            }
        } else {
            steps.append(UninstallStep(text: t(.uninstallDataKept, dataDirectory.path), done: true))
        }
        if moveToTrash, isRealApp {
            let trashed = (try? await NSWorkspace.shared.recycle([Bundle.main.bundleURL])) != nil
            steps.append(UninstallStep(text: t(.uninstallTrash), done: trashed))
        }
        log.info(.app, "Uninstall finished: \(steps.filter(\.done).count) of \(steps.count) steps done, data \(deleteData ? "deleted" : "kept")")
        return steps
    }
}
