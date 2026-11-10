// SPDX-License-Identifier: GPL-3.0-only
import CoreGraphics

/// Küçültülmüş uyarının yerleştiği ekran köşesi; sürükleyip bırakınca en yakın köşeye oturur.
public enum ScreenCorner: String, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight

    /// `size` boyutundaki pencerenin `bounds` (ekranın kullanılabilir alanı) içinde bu köşedeki başlangıç noktası
    /// (AppKit koordinatları: y aşağıdan yukarı).
    public func origin(for size: CGSize, in bounds: CGRect, margin: CGFloat = 12) -> CGPoint {
        let left = bounds.minX + margin, right = bounds.maxX - size.width - margin
        let bottom = bounds.minY + margin, top = bounds.maxY - size.height - margin
        switch self {
        case .topLeft: return CGPoint(x: left, y: top)
        case .topRight: return CGPoint(x: right, y: top)
        case .bottomLeft: return CGPoint(x: left, y: bottom)
        case .bottomRight: return CGPoint(x: right, y: bottom)
        }
    }

    /// Penceresi `frame` olan uyarı için en yakın köşe (pencerenin ortasına göre).
    public static func nearest(to frame: CGRect, in bounds: CGRect) -> ScreenCorner {
        let isLeft = frame.midX < bounds.midX, isTop = frame.midY >= bounds.midY
        switch (isTop, isLeft) {
        case (true, true): return .topLeft
        case (true, false): return .topRight
        case (false, true): return .bottomLeft
        case (false, false): return .bottomRight
        }
    }
}
