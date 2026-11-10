// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Uygulama genelindeki tek ilerleme göstergesi: ince bir halka. `fraction` verilirse halka o oranda dolar; verilmezse
/// kısa bir yay döner. macOS'un dönen çarkı bilerek kullanılmaz: kullanıcılar onu "uygulama dondu" diye okuyor.
/// Dönüş CoreAnimation'da çalışır (dönüşüm animasyonu); gövde her karede yeniden değerlendirilmez.
struct ProgressRing: View {
    /// 0…1 arası dolu oran; nil ise süresi belirsiz iş.
    var fraction: Double?
    var size: CGFloat = 14
    var lineWidth: CGFloat = 2
    var tint: Color = .accentColor
    @State private var spinning = false

    var body: some View {
        let indeterminate = fraction == nil
        ZStack {
            Circle().stroke(tint.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: fraction.map { max(0.02, min(1, $0)) } ?? 0.3)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(indeterminate ? (spinning ? 270 : -90) : -90))
                .animation(indeterminate ? .linear(duration: 1).repeatForever(autoreverses: false) : .easeOut(duration: 0.25), value: spinning)
                .animation(.easeOut(duration: 0.25), value: fraction)
        }
        .frame(width: size, height: size)
        .onAppear { if indeterminate { spinning = true } }
        .accessibilityLabel(Text(fraction.map { String(Int($0 * 100)) + " %" } ?? ""))
    }
}
