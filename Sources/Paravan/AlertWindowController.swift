// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Bağlantı uyarısı penceresi: başka uygulamalar öndeyken de görünen, odak çalmayan yüzen panel.
final class AlertWindowController {
    private var panels: [UUID: NSPanel] = [:]

    func isShowing(_ flowID: UUID) -> Bool { panels[flowID] != nil }

    func present(flow: FlowDescriptor, model: AppModel) {
        guard panels[flow.id] == nil else { return }
        let view = ConnectionAlertView(flow: flow)
            .environment(model)
            .environment(model.settings)
        let hosting = NSHostingController(rootView: view)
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
        panels[flow.id] = panel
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
