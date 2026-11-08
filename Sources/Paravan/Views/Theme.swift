// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Paravan'ın görsel dili: menekşe (giden) ve turkuaz (gelen) trafik, gül (ret) ve yeşim (izin) kararlar, kehribar uyarı.
/// Grafikler çubuk değil aynalı alan eğrisidir; kararlar simge değil renkli kenar şerididir; kipler kadranla seçilir.
enum Theme {
    static let outbound = Color(red: 0.62, green: 0.38, blue: 0.98)
    static let inbound = Color(red: 0.18, green: 0.78, blue: 0.76)
    static let allow = Color(red: 0.22, green: 0.72, blue: 0.47)
    static let deny = Color(red: 0.93, green: 0.30, blue: 0.42)
    static let caution = Color(red: 0.98, green: 0.68, blue: 0.22)
    static let shadow = Color(red: 0.95, green: 0.55, blue: 0.20)

    static let heroGradient = LinearGradient(colors: [outbound.opacity(0.55), inbound.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let cardRadius: CGFloat = 14

    static func tint(for action: RuleAction) -> Color { action == .allow ? allow : deny }
    static func tint(for mode: OperationMode) -> Color {
        switch mode {
        case .alert: caution
        case .silentAllow: allow
        case .silentDeny: deny
        }
    }
}

/// Yuvarlatılmış, hafif tonlu kart; panolar ve kenar bölmeleri bunu kullanır.
struct PanelCard<Content: View>: View {
    var tint: Color = .secondary
    var padding: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(tint.opacity(0.18), lineWidth: 1))
    }
}

/// Büyük sayı ve altında başlık: panodaki istatistik karosu.
struct StatTile: View {
    let title: String
    let value: String
    let systemImage: String
    var tint: Color = .accentColor
    var footnote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: systemImage).foregroundStyle(tint)
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value)
                .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let footnote {
                Text(footnote).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Üç konumlu kip kadranı: Uyarı / Sessiz İzin / Sessiz Ret. Seçili konum renkli kapsülle vurgulanır.
struct ModeDial: View {
    @Environment(AppSettings.self) private var settings
    let mode: OperationMode
    let onChange: (OperationMode) -> Void
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(OperationMode.allCases, id: \.self) { candidate in
                let selected = candidate == mode
                Button {
                    onChange(candidate)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: candidate.systemImage)
                        if !compact || selected {
                            Text(settings.t(candidate.titleKey)).lineLimit(1)
                        }
                    }
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .padding(.horizontal, compact ? 10 : 14)
                    .padding(.vertical, 7)
                    .frame(maxWidth: compact ? nil : .infinity)
                    .background(selected ? Theme.tint(for: candidate).opacity(0.9) : Color.clear, in: Capsule())
                    .foregroundStyle(selected ? Color.white : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(settings.t(candidate.titleKey))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.secondary.opacity(0.12), in: Capsule())
        .accessibilityIdentifier("paravan.modeDial")
    }
}

/// Kararı simge yerine sol kenardaki renkli şeritle gösteren satır zemini.
struct VerdictStripe: View {
    let action: RuleAction
    var isEnabled = true

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Theme.tint(for: action).opacity(isEnabled ? 1 : 0.3))
            .frame(width: 4)
            .accessibilityHidden(true)
    }
}

/// Alan adı / bağlantı noktası gibi kısa bilgi kapsülü.
struct Chip: View {
    let text: String
    var systemImage: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(.caption2) }
            Text(text).font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14), in: Capsule())
        .foregroundStyle(tint == .secondary ? Color.primary : tint)
    }
}

/// Halka geri sayım: otomatik onaya kalan süre.
struct CountdownRing: View {
    let remaining: Int
    let total: Int
    var tint: Color = Theme.caution

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.2), lineWidth: 4)
            Circle()
                .trim(from: 0, to: CGFloat(max(0, min(1, Double(remaining) / Double(max(1, total))))))
                .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: remaining)
            Text(String(remaining))
                .font(.system(.caption, design: .rounded).weight(.bold).monospacedDigit())
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
    }
}
