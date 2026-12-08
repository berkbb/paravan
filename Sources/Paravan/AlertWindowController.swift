// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Bağlantı uyarısı penceresi: başka uygulamalar öndeyken de görünen, odak çalmayan yüzen panel.
final class AlertWindowController {
    private var panels: [UUID: NSPanel] = [:]
    private var minimized: Set<UUID> = []
    private var moveObservers: [UUID: NSObjectProtocol] = [:]
    private var snapWork: [UUID: DispatchWorkItem] = [:]
    /// Küçük uyarı bırakıldığı köşeyi bildirir (ayarlara yazılır).
    var cornerChanged: ((ScreenCorner) -> Void)?
    var corner: () -> ScreenCorner = { .topRight }

    func isShowing(_ flowID: UUID) -> Bool { panels[flowID] != nil }

    func present(flow: FlowDescriptor, model: AppModel) {
        present(id: flow.id, view: ConnectionAlertView(flow: flow), model: model)
    }

    /// Kod imzası değişikliği sorusu: bağlantı uyarısıyla aynı yüzen panelde.
    func present(signatureChange change: SignatureTracker.Change, model: AppModel) {
        present(id: change.id, view: SignatureChangeAlertView(change: change), model: model)
    }

    private func present<Content: View>(id: UUID, view content: Content, model: AppModel) {
        // Yalnızca gerçek uygulama paketi panel açar (testlerde pencere ve ses yok).
        guard panels[id] == nil, Bundle.main.bundleIdentifier == ParavanIPC.appBundleIdentifier else { return }
        let view = content
            .environment(model)
            .environment(model.settings)
        let hosting = NSHostingController(rootView: view)
        // Küçültülmüş uyarı genişletilince panel içeriğe göre büyür.
        hosting.sizingOptions = [.preferredContentSize]
        AlertRealInput.shared.observeMenus()
        let panel = AlertPanel(contentViewController: hosting)
        panel.styleMask = [.titled, .fullSizeContentView, .nonactivatingPanel, .utilityWindow]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.center()
        if let screen = NSScreen.main {
            var frame = panel.frame
            frame.origin.y = screen.visibleFrame.maxY - frame.height - 80
            panel.setFrameOrigin(frame.origin)
        }
        panels[id] = panel
        let settings = model.settings
        corner = { [weak settings] in settings?.alertCorner ?? .topRight }
        cornerChanged = { [weak settings] corner in settings?.alertCorner = corner }
        // Küçük uyarı sürüklenip bırakılınca en yakın köşeye oturur.
        moveObservers[id] = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSnap(id) }
        }
        // Panel klavye odağını almadan öne gelir: başka bir uygulamada (ya da Paravan'ın bir alanında) yazılan tuşlar
        // uyarıya gidip kapsamı değiştiremez, Return bağlantıya izin veremez. Kullanıcı panele tıklayınca panel anahtar
        // pencere olur ve Return / Esc ile öteki kısayollar çalışır. VoiceOver açıkken odak uyarıya taşınır; yoksa
        // ekran okuyucu kullanan biri uyarıya ulaşamazdı.
        if Self.takesKeyboardFocusOnPresent(voiceOverRunning: NSWorkspace.shared.isVoiceOverEnabled) {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }
        NSSound(named: "Tink")?.play()
    }

    /// Uyarı küçültülünce köşesine, genişletilince ekranın üst ortasına taşınır.
    func setMinimized(_ id: UUID, _ isMinimized: Bool) {
        guard let panel = panels[id] else { return }
        if isMinimized { minimized.insert(id) } else { minimized.remove(id) }
        // İçerik boyutu bir sonraki düzende değişir; yerleştirme ondan sonra yapılır.
        DispatchQueue.main.async { [weak self] in
            guard let self, let screen = panel.screen ?? NSScreen.main else { return }
            let bounds = screen.visibleFrame
            if self.minimized.contains(id) {
                panel.setFrameOrigin(self.corner().origin(for: panel.frame.size, in: bounds))
            } else {
                panel.setFrameOrigin(CGPoint(x: bounds.midX - panel.frame.width / 2, y: bounds.maxY - panel.frame.height - 80))
            }
            self.snapWork[id]?.cancel()
        }
    }

    private func scheduleSnap(_ id: UUID) {
        guard minimized.contains(id) else { return }
        snapWork[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panels[id], self.minimized.contains(id), let screen = panel.screen ?? NSScreen.main else { return }
            // Fare hâlâ basılıysa sürükleme sürüyor: biraz sonra yeniden denenir.
            guard NSEvent.pressedMouseButtons == 0 else {
                self.scheduleSnap(id)
                return
            }
            let corner = ScreenCorner.nearest(to: panel.frame, in: screen.visibleFrame)
            let origin = corner.origin(for: panel.frame.size, in: screen.visibleFrame)
            guard origin != panel.frame.origin else { return }
            self.cornerChanged?(corner)
            panel.setFrameOrigin(origin)
        }
        snapWork[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func dismiss(_ flowID: UUID) {
        if let observer = moveObservers.removeValue(forKey: flowID) { NotificationCenter.default.removeObserver(observer) }
        snapWork.removeValue(forKey: flowID)?.cancel()
        minimized.remove(flowID)
        panels[flowID]?.orderOut(nil)
        panels[flowID]?.close()
        panels[flowID] = nil
    }

    func dismissAll() {
        for id in Array(panels.keys) { dismiss(id) }
    }

    /// Uyarı açılırken klavye odağını alır mı? Yalnızca VoiceOver açıkken (erişilebilirlik); öbür durumda odak
    /// kullanıcının çalıştığı pencerede kalır.
    static func takesKeyboardFocusOnPresent(voiceOverRunning: Bool) -> Bool { voiceOverRunning }
}

/// Odak çalmadan öne gelen uyarı paneli: ilk tıklama paneli anahtar pencere yapar ve aynı tıklama düğmeye de ulaşır
/// (kullanıcı önce paneli etkinleştirmek için bir kez daha tıklamak zorunda kalmaz).
private final class AlertPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !isKeyWindow { makeKey() }
        // Gerçek bir fare / tuş olayı iletilirken (ve onunla açılan açılır menü izlenirken) yapılan seçici değişikliği
        // gerçek girdiden doğmuştur; olaysız gelen öteki değişiklikler (erişilebilirlik eylemi) böylece ayrılır.
        let cgEvent = event.cgEvent
        let real = AlertRealInput.isReal(
            type: event.type, sourceStateID: cgEvent?.getIntegerValueField(.eventSourceStateID),
            sourcePID: cgEvent?.getIntegerValueField(.eventSourceUnixProcessID)
        )
        AlertRealInput.shared.beginDispatch(real: real)
        defer { AlertRealInput.shared.endDispatch(real: real) }
        super.sendEvent(event)
    }
}

/// Uyarı paneline gelen gerçek (donanımdan gelen) fare ve tuş olaylarını izler. Seçici ya da onay kutusu değişikliği
/// sınıflandırılabilen bir olay olmadan geldiğinde (açılır menü izlemesi ya da erişilebilirlik eylemi) değişikliğin
/// gerçek bir tıklamadan ya da tuştan doğup doğmadığını söyler.
///
/// Kapanan menüye süre tanınmaz. Ölçüm (macOS 27.2.1, 2026-12-08, uyarıdaki gibi bir SwiftUI `.menu` seçicisi): seçicinin
/// bağlaması menü izlenirken, seçimi yapan fare bırakma ya da tuş olayı `NSApp.currentEvent` iken yazılır; sıra
/// "bağlama yazıldı → didEndTracking → willSendAction → didSendAction". Gerçek seçim bu yüzden olayın kendi denetiminden
/// geçer; menü kapandıktan sonra gelen olaysız değişiklik gerçek bir seçimden doğmamıştır. SwiftUI menüyü tıklamanın
/// iletimi bittikten sonra açar (didBeginTracking iletim dışında gelir); bu menüler gerçek sayılmaz, seçimleri yine olay
/// denetimiyle kabul edilir.
final class AlertRealInput {
    static let shared = AlertRealInput()

    private var dispatchDepth = 0
    /// Gerçek bir olay iletilirken izlenmeye başlayan ve hâlâ açık olan açılır menüler.
    private var realMenus: Set<ObjectIdentifier> = []
    private var observers: [NSObjectProtocol] = []

    /// Olay donanımdan gelen bir fare ya da tuş olayı mı? Kaynağı bilinmeyen olay gerçek sayılmaz.
    nonisolated static func isReal(type: NSEvent.EventType, sourceStateID: Int64?, sourcePID: Int64?) -> Bool {
        let relevant: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .keyDown, .keyUp]
        guard relevant.contains(type), let sourceStateID else { return false }
        return !SyntheticInput.isSynthetic(sourceStateID: sourceStateID, sourcePID: sourcePID, voiceOverRunning: false)
    }

    func beginDispatch(real: Bool) {
        if real { dispatchDepth += 1 }
    }

    func endDispatch(real: Bool) {
        if real { dispatchDepth = max(0, dispatchDepth - 1) }
    }

    func menuBeganTracking(_ menu: ObjectIdentifier) {
        if dispatchDepth > 0 { realMenus.insert(menu) }
    }

    func menuEndedTracking(_ menu: ObjectIdentifier) {
        realMenus.remove(menu)
    }

    /// Şu anki değişiklik gerçek bir olayın içinde mi, ya da gerçek bir olayla açılan ve hâlâ izlenen menüden mi geliyor?
    func changeStemsFromRealInput() -> Bool {
        dispatchDepth > 0 || !realMenus.isEmpty
    }

    /// Açılır menülerin izleme başlangıç ve bitişi dinlenir (bir kez).
    func observeMenus() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [weak self] note in
            guard let menu = note.object as? NSMenu else { return }
            let id = ObjectIdentifier(menu)
            MainActor.assumeIsolated { self?.menuBeganTracking(id) }
        })
        observers.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { [weak self] note in
            guard let menu = note.object as? NSMenu else { return }
            let id = ObjectIdentifier(menu)
            MainActor.assumeIsolated { self?.menuEndedTracking(id) }
        })
    }
}
