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

    static func tint(for action: RuleAction) -> Color {
        switch action {
        case .allow: allow
        case .deny: deny
        case .ask: caution
        }
    }

    static func symbol(for action: RuleAction) -> String {
        switch action {
        case .allow: "checkmark.circle.fill"
        case .deny: "xmark.circle.fill"
        case .ask: "questionmark.circle.fill"
        }
    }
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
                // Dar kutularda başlık kesilmesin: iki satıra kırılır, gerekirse biraz küçülür.
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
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
    /// Kısa adlar (dar panel); tam ad ipucunda ve erişilebilirlik etiketinde kalır.
    var short = false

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
                            Text(settings.t(short ? candidate.shortTitleKey : candidate.titleKey)).lineLimit(1).minimumScaleFactor(0.85)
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
                .help(settings.t(candidate.titleKey))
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

/// Sıralı liste: ad, toplam ve gönderilen/alınan oranını gösteren ikili çubuk.
struct TopEntriesList: View {
    @Environment(AppSettings.self) private var settings
    let entries: [TrafficSummary.Entry]
    var emptyText: String
    /// Satıra tıklanınca (ör. izleyiciyi o girdiye süzmek için); nil ise satırlar tıklanmaz.
    var onSelect: ((TrafficSummary.Entry) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if entries.isEmpty {
                Text(emptyText).font(.caption).foregroundStyle(.tertiary)
            }
            let peak = max(1, entries.map { $0.bytesIn + $0.bytesOut }.max() ?? 1)
            ForEach(entries) { entry in
                let row = VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(entry.title).font(.callout).lineLimit(1)
                        Spacer()
                        Text(settings.bytes(entry.bytesIn + entry.bytesOut)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    DualBar(sent: entry.bytesOut, received: entry.bytesIn, peak: peak)
                }
                .contentShape(Rectangle())
                if let onSelect {
                    Button { onSelect(entry) } label: { row }.buttonStyle(.plain)
                } else {
                    row
                }
            }
        }
    }
}

/// Gönderilen (menekşe) ve alınan (turkuaz) payını tek çubukta gösterir; uzunluk `peak`e göre.
struct DualBar: View {
    let sent: Int64
    let received: Int64
    let peak: Int64

    var body: some View {
        GeometryReader { proxy in
            let total = sent + received
            let share = CGFloat(total) / CGFloat(max(1, peak))
            let sentShare = total > 0 ? CGFloat(sent) / CGFloat(total) : 0
            HStack(spacing: 1) {
                Capsule().fill(Theme.outbound).frame(width: max(total > 0 ? 2 : 0, proxy.size.width * share * sentShare))
                Capsule().fill(Theme.inbound).frame(width: max(total > 0 ? 2 : 0, proxy.size.width * share * (1 - sentShare)))
                Spacer(minLength: 0)
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

/// Ayarlar bölmesinin başlığı: tonlu simge, ad ve kısa açıklama.
struct SettingsPaneHeader: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var tint: Color = Theme.outbound

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(tint.opacity(0.9), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(.title3, design: .rounded).weight(.bold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer()
        }
        .padding(16)
        // Uzun açıklama kartın ideal genişliğini büyütmesin (kenar çubuğu kartındaki boş pencere dersi).
        .frame(minWidth: 300, idealWidth: 600, maxWidth: .infinity)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .padding([.horizontal, .top], 16)
    }
}

/// Bağlantı ya da süreç satırının zemini: seçiliyken menekşe vurgulu kart.
struct SelectableCard: ViewModifier {
    let selected: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(selected ? Theme.outbound.opacity(0.18) : Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? Theme.outbound.opacity(0.6) : Color.clear, lineWidth: 1))
    }
}

extension View {
    func selectableCard(_ selected: Bool) -> some View { modifier(SelectableCard(selected: selected)) }
}

/// Açılıp kapanan süzgeç kapsülü: açıkken dolu renkli, kapalıyken ince kenarlı. İzleyicinin süzgeç çubuğu bunu kullanır.
struct ToggleChip: View {
    let title: String
    var systemImage: String?
    var tint: Color = Theme.outbound
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage { Image(systemName: systemImage).font(.caption2.weight(.bold)) }
                Text(title).font(.caption.weight(isOn ? .semibold : .regular)).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isOn ? tint.opacity(0.9) : tint.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(isOn ? 0 : 0.35), lineWidth: 1))
            .foregroundStyle(isOn ? Color.white : tint)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
