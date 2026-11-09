// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Bağlantı uyarısı penceresi: başka uygulamalar öndeyken de görünen, odak çalmayan yüzen panel.
final class AlertWindowController {
    private var panels: [UUID: NSPanel] = [:]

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
        let panel = NSPanel(contentViewController: hosting)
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
        panel.makeKeyAndOrderFront(nil)
        NSSound(named: "Tink")?.play()
    }

    func dismiss(_ flowID: UUID) {
        panels[flowID]?.orderOut(nil)
        panels[flowID]?.close()
        panels[flowID] = nil
    }

    func dismissAll() {
        for id in Array(panels.keys) { dismiss(id) }
    }
}
