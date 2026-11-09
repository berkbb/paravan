// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Control Center sayaç kutuları: seçilen sırayla ızgara; düzenleme kipinde aç/kapat ve sırala. Kutuya tıklanınca
/// ilgili bağlantılar ya da kurallar açılır.
struct ControlCenterWidgets: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var editing = false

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
                            Button { model.moveWidget(widget, by: -1) } label: { Image(systemName: "chevron.up") }
                                .help(settings.t(.ccMoveUp)).accessibilityLabel(settings.t(.ccMoveUp))
                            Button { model.moveWidget(widget, by: 1) } label: { Image(systemName: "chevron.down") }
                                .help(settings.t(.ccMoveDown)).accessibilityLabel(settings.t(.ccMoveDown))
                        }
                    }
                    .buttonStyle(.borderless)
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(model.controlCenterWidgets) { widget in
                        Button { model.openWidget(widget) } label: {
                            if widget == .trafficRatio {
                                let total = model.traffic(since: Date().addingTimeInterval(-AppModel.widgetWindow))
                                VStack(spacing: 4) {
                                    TrafficRing(bytesIn: total.received, bytesOut: total.sent, lineWidth: 6).frame(width: 44, height: 44)
                                    Text(model.widgetTitle(widget)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(8)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                            } else {
                                StatTile(title: model.widgetTitle(widget), value: model.widgetValue(widget), systemImage: model.widgetSymbol(widget), tint: tint(widget))
                            }
                        }
                        .buttonStyle(.plain)
                        .help(model.widgetTitle(widget))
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
    @Binding var focus: ClosedRange<Date>?
    static let window: TimeInterval = 300

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                TrafficGraphView(history: model.traffic, window: Self.window, colored: settings.monitorColoredGraph)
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
