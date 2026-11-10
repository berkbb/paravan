// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

/// İçeriği kendi `NSHostingView`'ında barındırır. SwiftUI'de pencerenin kök barındırma görünümündeki her güncelleme
/// (ör. saniyede bir yenilenen bir grafik) AppKit'in bütün pencereyi yeniden yerleştirmesine yol açar; o yerleşim
/// `MKMapView` gibi ağır alt görünümleri de "yerleş" diye dürter ve harita motoru her seferinde sahneyi yeniden çizer.
/// Ayrı bir barındırma görünümü, güncellemeleri kendi alt ağacında tutar: canlı grafik haritayı, harita listeyi dürtmez.
///
/// Ortam otomatik aktarılmaz: içerik `.environment(model).environment(settings)` ile sarılmalıdır.
struct IsolatedHost<Content: View>: NSViewRepresentable {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    func makeNSView(context: Context) -> NSHostingView<Content> {
        let host = NSHostingView(rootView: content)
        // Boyutu SwiftUI'deki çerçeve belirler; içerik kendi boyutunu dayatmaz.
        host.sizingOptions = []
        return host
    }

    func updateNSView(_ host: NSHostingView<Content>, context: Context) {
        host.rootView = content
    }
}
