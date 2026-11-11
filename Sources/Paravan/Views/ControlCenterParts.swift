// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Control Center sayaç kutuları: seçilen sırayla ızgara; düzenleme kipinde aç/kapat ve sırala. Kutuya tıklanınca
/// ilgili bağlantılar ya da kurallar açılır.
struct ControlCenterWidgets: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    /// Kutu değerleri anlık görüntüden gelir: pencere görünmezken dondurulmuş kalır.
    let data: AppModel.ControlCenterSnapshot
    @State private var editing = false
    /// Panel içi genişlik 312 pt: üç sütun ve iki boşluk.
    static let spacing: CGFloat = 8
    static let column: CGFloat = (312 - 2 * spacing) / 3

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if editing {
                ForEach(ControlCenterWidget.allCases) { widget in
                    let shown = model.controlCenterWidgets.contains(widget)
                    HStack(spacing: 6) {
                        Toggle(isOn: Binding(get: { shown }, set: { _ in model.toggleWidget(widget) })) {
                            Label(model.widgetTitle(widget), systemImage: model.widgetSymbol(widget)).font(.caption)
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                        if shown {
                            Button { model.toggleWidgetWidth(widget) } label: {
                                Image(systemName: model.isWide(widget) ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                            }
                            .help(settings.t(model.isWide(widget) ? .ccNarrow : .ccWiden)).accessibilityLabel(settings.t(model.isWide(widget) ? .ccNarrow : .ccWiden))
                            Button { model.moveWidget(widget, by: -1) } label: { Image(systemName: "chevron.up") }
                                .help(settings.t(.ccMoveUp)).accessibilityLabel(settings.t(.ccMoveUp))
                            Button { model.moveWidget(widget, by: 1) } label: { Image(systemName: "chevron.down") }
                                .help(settings.t(.ccMoveDown)).accessibilityLabel(settings.t(.ccMoveDown))
                        }
                    }
                    .buttonStyle(.borderless)
                    // Satırlar sürüklenerek de sıralanabilir.
                    .draggable(widget.rawValue)
                    .dropDestination(for: String.self) { items, _ in
                        guard let raw = items.first, let dragged = ControlCenterWidget(rawValue: raw) else { return false }
                        model.moveWidget(dragged, before: widget)
                        return true
                    }
                }
            } else {
                // Üç eşit sütun: geniş kutu iki sütun (ve aradaki boşluk) kaplar; genişlikler sabittir, içerik
                // kutuyu daraltamaz.
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(model.widgetRows.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: Self.spacing) {
                            ForEach(row, id: \.self) { widget in
                                let span: CGFloat = model.isWide(widget) ? 2 : 1
                                tile(widget).frame(width: Self.column * span + Self.spacing * (span - 1))
                            }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button(settings.t(editing ? .ccDoneEditing : .ccEditWidgets)) { editing.toggle() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
    }

    @ViewBuilder
    private func tile(_ widget: ControlCenterWidget) -> some View {
        Button { model.openWidget(widget) } label: {
            if widget == .trafficRatio {
                let total = data.ratio
                VStack(spacing: 4) {
                    TrafficRing(bytesIn: total.received, bytesOut: total.sent, lineWidth: 6).frame(width: 44, height: 44)
                    Text(model.widgetTitle(widget)).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(8)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            } else if widget == .rateMeters {
                let rates = data.rates
                VStack(alignment: .leading, spacing: 5) {
                    meter(rates.inbound, symbol: "arrow.down", tint: Theme.inbound)
                    meter(rates.outbound, symbol: "arrow.up", tint: Theme.outbound)
                    Text(model.widgetTitle(widget)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            } else {
                StatTile(title: model.widgetTitle(widget), value: data.widgetValues[widget] ?? model.widgetValue(widget), systemImage: model.widgetSymbol(widget), tint: tint(widget))
            }
        }
        .buttonStyle(.plain)
        .help(model.widgetTitle(widget))
        .contextMenu {
            Button(settings.t(.ccOpenWidget)) { model.openWidget(widget) }
            Button(settings.t(model.isWide(widget) ? .ccNarrow : .ccWiden)) { model.toggleWidgetWidth(widget) }
            Divider()
            Button(settings.t(.ccRemoveWidget), role: .destructive) { model.toggleWidget(widget) }
        }
    }

    /// Tek yön için yatay hız göstergesi ve değeri.
    private func meter(_ rate: Double, symbol: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.caption2.weight(.bold)).foregroundStyle(tint)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.15))
                    Capsule().fill(tint).frame(width: proxy.size.width * AppModel.meterFraction(rate))
                }
            }
            .frame(height: 6)
            Text(settings.rate(rate)).font(.caption2.monospacedDigit()).frame(minWidth: 52, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func tint(_ widget: ControlCenterWidget) -> Color {
        switch widget {
        case .denied24h: model.monitorMode == .sampling ? Theme.shadow : Theme.deny
        case .blocked24h: Theme.deny
        case .suggestions: Theme.caution
        case .sent24h: Theme.outbound
        case .unapprovedRules: .accentColor
        default: Theme.inbound
        }
    }
}

/// Trafik grafiği ve odak çerçevesi: imleç grafiğin üzerindeyken çerçeve süreç listesini o aralığa süzer; ⌘ 30 sn,
/// ⌥ 50 sn, ⌥⌘ beş dakikanın tamamı. Tıklama aralığı izleyicide açar.
struct FocusableTrafficGraph: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let history: TrafficHistory
    /// Pencere görünmezken grafiğin dondurulduğu an; nil ise canlı.
    var frozenAt: Date?
    @Binding var focus: ClosedRange<Date>?
    static let window: TimeInterval = 300

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                TrafficGraphView(history: history, window: Self.window, buckets: 150, colored: settings.monitorColoredGraph, frozenAt: frozenAt)
                if let focus {
                    let now = Date()
                    let start = proxy.size.width * (1 - now.timeIntervalSince(focus.lowerBound) / Self.window)
                    let width = proxy.size.width * focus.upperBound.timeIntervalSince(focus.lowerBound) / Self.window
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        .frame(width: max(8, width), height: proxy.size.height)
                        .offset(x: max(0, start))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): focus = interval(at: point.x, width: proxy.size.width)
                case .ended: focus = nil
                }
            }
            .onTapGesture {
                if let focus { model.analyze(focus) }
            }
            .help(settings.t(.ccFocus))
        }
    }

    private func interval(at x: CGFloat, width: CGFloat) -> ClosedRange<Date> {
        let flags = NSEvent.modifierFlags
        let span: TimeInterval = flags.contains([.option, .command]) ? Self.window : flags.contains(.option) ? 50 : 30
        let now = Date()
        let center = now.addingTimeInterval(-Self.window * (1 - Double(x / max(1, width))))
        var start = center.addingTimeInterval(-span / 2)
        start = min(max(start, now.addingTimeInterval(-Self.window)), now.addingTimeInterval(-span))
        return start...start.addingTimeInterval(span)
    }
}
