// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Bildirimler: geçmiş ve uzak bildirim

    static var notificationLogURL: URL { RuleStore.defaultDirectory.appendingPathComponent("notifications.json") }

    var notificationLogStore: NotificationLogStore? {
        store.fileURL == RuleStore.defaultURL ? NotificationLogStore(fileURL: Self.notificationLogURL) : nil
    }

    func loadNotificationLog() {
        notificationLog = notificationLogStore?.load() ?? []
    }

    /// Bütün bildirimler buradan geçer: geçmişe yazılır, sisteme iletilir, açıksa uzak adrese gönderilir.
    func notify(title: String, body: String, now: Date = Date()) {
        let entry = LoggedNotification(date: now, title: title, body: body)
        notificationLog.append(entry)
        if notificationLog.count > NotificationLogStore.limit { notificationLog.removeFirst(notificationLog.count - NotificationLogStore.limit) }
        scheduleNotificationLogSave()
        if !settings.notificationsMuted { Notifications.post(title: title, body: body) }
        sendWebhook(entry, now: now)
    }

    /// Bildirim geçmişi bellekten ve diskten hemen silinir (bekleyen kayıt iptal edilir). Bildirimler program adlarını
    /// ve uzak adresleri taşıyabildiği için "Kayıtlı geçmişi sil" de bunu çağırır.
    func clearNotificationLog() {
        notificationLog.removeAll()
        notificationSaveTask?.cancel()
        notificationSaveTask = nil
        guard let logStore = notificationLogStore else { return }
        do {
            try FileManager.default.removeItem(at: logStore.fileURL)
        } catch CocoaError.fileNoSuchFile {
        } catch {
            log.warning(.app, "Notification history could not be deleted", detail: error.localizedDescription)
        }
    }

    private func scheduleNotificationLogSave() {
        guard !uninstallDeletedData, let logStore = notificationLogStore else { return }
        notificationSaveTask?.cancel()
        let entries = notificationLog
        notificationSaveTask = Task { [log] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            do { try logStore.save(entries) } catch { log.warning(.app, "Notification history could not be saved", detail: error.localizedDescription) }
        }
    }

    /// Uzak bildirim: dakikada en çok 30; hata günlüğe yazılır. Gönderimin görevi döner (testler bekler).
    @discardableResult
    func sendWebhook(_ entry: LoggedNotification, now: Date = Date(), session: URLSession = .shared) -> Task<Void, Never>? {
        guard settings.webhookEnabled, let url = Webhook.isAcceptable(settings.webhookURL) else { return nil }
        webhookSentAt.removeAll { now.timeIntervalSince($0) > 60 }
        guard webhookSentAt.count < 30 else { return nil }
        webhookSentAt.append(now)
        guard let request = try? Webhook.request(for: entry, url: url, version: AppInfo.version) else { return nil }
        return Task { [log] in
            do {
                // Yanıt gövdesi kullanılmaz: boyutu ve süresi sınırlıdır (bitmeyen bir yanıt belleği tüketemez).
                // Hiçbir yönlendirme izlenmez: bildirim yalnızca kullanıcının girdiği adrese gider (307/308 gövdeyi
                // başka bir sunucuya yeniden gönderirdi); yönlendirme yanıtı başarısız sayılır ve günlüğe yazılır.
                let (_, response) = try await CappedDownload.dataResponse(
                    for: request, session: session, limit: CappedDownload.webhookResponseLimit, deadline: CappedDownload.webhookResponseDeadline,
                    redirects: { _ in false }
                )
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if !(200..<300).contains(status) { log.warning(.app, "Remote notification was rejected (HTTP \(status))") }
            } catch {
                log.warning(.app, "Remote notification could not be sent", detail: error.localizedDescription)
            }
        }
    }

    func sendTestWebhook() {
        sendWebhook(LoggedNotification(title: t(.webhookTestTitle), body: t(.webhookTestBody)))
    }
}
