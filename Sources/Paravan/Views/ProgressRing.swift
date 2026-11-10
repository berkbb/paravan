// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

/// Uygulama genelindeki tek ilerleme göstergesi: ince bir halka. `fraction` verilirse halka o oranda dolar; verilmezse
/// kısa bir yay döner. macOS'un dönen çarkı bilerek kullanılmaz: kullanıcılar onu "uygulama dondu" diye okuyor.
///
/// Dönüş Core Animation'da çalışır (`CABasicAnimation`): SwiftUI'nin `repeatForever` animasyonu her karede ana iş
/// parçacığını ve pencerenin bütün yerleşimini tetikliyordu (izleyicide %30 işlemci); CA animasyonu render sunucusunda
/// döner, uygulama hiçbir şey yapmaz.
struct ProgressRing: View {
    /// 0…1 arası dolu oran; nil ise süresi belirsiz iş.
    var fraction: Double?
    var size: CGFloat = 14
    var lineWidth: CGFloat = 2
    var tint: Color = .accentColor

    var body: some View {
        if let fraction {
            ZStack {
                Circle().stroke(tint.opacity(0.2), lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: max(0.02, min(1, fraction)))
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.25), value: fraction)
            }
            .frame(width: size, height: size)
            .accessibilityLabel(Text(String(Int(fraction * 100)) + " %"))
        } else {
            SpinningArc(size: size, lineWidth: lineWidth, tint: NSColor(tint))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

/// Core Animation ile dönen yay (bkz. `ProgressRing`).
private struct SpinningArc: NSViewRepresentable {
    let size: CGFloat
    let lineWidth: CGFloat
    let tint: NSColor

    func makeNSView(context: Context) -> ArcView {
        let view = ArcView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.configure(size: size, lineWidth: lineWidth, tint: tint)
        return view
    }

    func updateNSView(_ view: ArcView, context: Context) {
        view.configure(size: size, lineWidth: lineWidth, tint: tint)
    }

    final class ArcView: NSView {
        private let track = CAShapeLayer()
        private let arc = CAShapeLayer()
        private var configuredSize: CGFloat = 0

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(track)
            layer?.addSublayer(arc)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override var intrinsicContentSize: NSSize { NSSize(width: configuredSize, height: configuredSize) }

        func configure(size: CGFloat, lineWidth: CGFloat, tint: NSColor) {
            configuredSize = size
            let bounds = CGRect(x: 0, y: 0, width: size, height: size)
            let path = CGPath(ellipseIn: bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2), transform: nil)
            for layer in [track, arc] {
                layer.bounds = bounds
                layer.position = CGPoint(x: size / 2, y: size / 2)
                layer.path = path
                layer.fillColor = nil
                layer.lineWidth = lineWidth
                layer.lineCap = .round
            }
            track.strokeColor = tint.withAlphaComponent(0.2).cgColor
            arc.strokeColor = tint.cgColor
            arc.strokeStart = 0
            arc.strokeEnd = 0.3
            if arc.animation(forKey: "spin") == nil {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = -2 * Double.pi
                spin.duration = 1
                spin.repeatCount = .infinity
                spin.isRemovedOnCompletion = false
                arc.add(spin, forKey: "spin")
            }
        }

        /// Görünüm pencereye yeniden eklenince animasyon da yeniden kurulur (CA kaldırmış olabilir).
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, arc.animation(forKey: "spin") == nil, configuredSize > 0 {
                configure(size: configuredSize, lineWidth: arc.lineWidth, tint: NSColor(cgColor: arc.strokeColor ?? NSColor.controlAccentColor.cgColor) ?? .controlAccentColor)
            }
        }
    }
}
