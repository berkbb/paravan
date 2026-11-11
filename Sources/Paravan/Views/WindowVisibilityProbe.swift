// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

/// Barındıran pencerenin ekranda olup olmadığını bildirir. SwiftUI, kapalı menü çubuğu panelini ve kapatılmış ama
/// hâlâ canlı tutulan pencereleri de her güncellemede yeniden hesaplar; canlı bölümler bu bilgiyle pencere görünmezken
/// dondurulur. Görünürlük: pencere sıralı (`isVisible`) ve örtülmemiş (`occlusionState`); simge durumuna küçültülmüş ya
/// da başka masaüstündeki pencere görünmez sayılır.
extension EnvironmentValues {
    /// Barındıran pencere ekranda mı (`WindowVisibilityProbe` ile beslenir); varsayılan görünür.
    @Entry var windowVisible = true
}

struct WindowVisibilityProbe: NSViewRepresentable {
    @Binding var visible: Bool

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = { value in
            // Pencere değişimi SwiftUI güncellemesi sırasında bildirilebilir; durum bir sonraki turda yazılır.
            DispatchQueue.main.async { if visible != value { visible = value } }
        }
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {}

    final class ProbeView: NSView {
        var onChange: ((Bool) -> Void)?
        private var last: Bool?
        private static let names = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification]

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            if let window {
                for name in Self.names { center.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: window) }
            }
            report()
        }

        @objc private func windowChanged(_ note: Notification) {
            report(closing: note.name == NSWindow.willCloseNotification)
        }

        private func report(closing: Bool = false) {
            let value = !closing && (window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false)
            guard value != last else { return }
            last = value
            onChange?(value)
        }
    }
}
