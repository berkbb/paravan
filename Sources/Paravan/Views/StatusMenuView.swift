// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Menü çubuğu penceresi: çalışma kipi, hızlar, trafik grafiği, son etkinlik, reddedilenler ve kısayollar.
struct StatusMenuView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.dismiss) private var dismiss
    @State private var focus: ClosedRange<Date>?
    /// Barındıran pencere ekranda mı (menü paneli açık ya da ayrılmış pencere görünür)?
    @State private var visible = false
    /// Pencere görünmezken gösterilen son veriler. SwiftUI kapalı paneli ve kapatılmış ama canlı tutulan ayrılmış
    /// pencereyi de her saniye güncelliyor, her güncellemede pencere boyut sınırlarını (tam yerleşim) yeniden
    /// hesaplıyordu; dondurulmuş veriler modelden okumadığından gizli pencere hiç güncellenmez.
    @State private var frozen: AppModel.ControlCenterSnapshot?
    /// Ayrı pencerede (menüden ayrılmış) gösteriliyor mu?
    var detached = false

    var body: some View {
        let data: AppModel.ControlCenterSnapshot = if !visible, let frozen { frozen } else { model.controlCenterSnapshot(focus: focus) }
        content(data)
            .padding(14)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !detached { detachHandle }
            }
            .frame(width: 340)
            // Menü çubuğu penceresinin cam zemini arkadaki duvar kâğıdını fazla gösteriyordu: koyu, okunur bir zemin.
            .background(.thickMaterial)
            .background(WindowVisibilityProbe(visible: $visible))
            .onChange(of: visible, initial: true) { _, visible in
                frozen = visible ? nil : model.controlCenterSnapshot(focus: focus)
            }
            .onAppear {
                // Menü çubuğu simgesine tıklanınca ayrılmış pencere kapanır: panel menüye geri takılır.
                if !detached { dismissWindow(id: WindowID.controlCenter) }
            }
    }

    private func content(_ data: AppModel.ControlCenterSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Başlık: durum ve süzgeç anahtarı
            HStack(spacing: 10) {
                Image(systemName: model.statusIconState.filterEnabled ? "shield.checkered" : model.monitorMode == .sampling ? "eye" : "shield.slash")
                    .font(.title2)
                    .foregroundStyle(model.statusIconState.filterEnabled ? Theme.allow : Theme.shadow)
                VStack(alignment: .leading, spacing: 1) {
                    Text(settings.t(.appName)).font(.headline)
                    Text(statusLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                // Bildirimleri sustur: geçmişe yazılmaya devam eder, sistem bildirimi gösterilmez.
                Button {
                    settings.notificationsMuted.toggle()
                } label: {
                    Image(systemName: settings.notificationsMuted ? "bell.slash.fill" : "bell")
                        .foregroundStyle(settings.notificationsMuted ? Theme.caution : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(settings.t(settings.notificationsMuted ? .ccUnmuteNotifications : .ccMuteNotifications))
                .accessibilityLabel(settings.t(settings.notificationsMuted ? .ccUnmuteNotifications : .ccMuteNotifications))
                Toggle(isOn: Binding(get: { settings.filterEnabled }, set: { model.setFilterEnabled($0) })) { EmptyView() }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled((!model.extensionStatus.isRunning && model.extensionStatus != .installedDisabled) || LockPolicy.locksSwitch(settings.filterEnabled, canEdit: model.canEdit))
                    .accessibilityLabel(settings.t(.menuFilterEnabled))
            }
            // Kilitliyken kadran yalnızca daha sıkı bir kipe geçer; en sıkı kipteyken kapalıdır.
            ModeDial(mode: settings.operationMode, onChange: { model.chooseOperationMode($0) }, short: true)
                .disabled(LockPolicy.offered(current: settings.operationMode, canEdit: model.canEdit).count < 2)
            if !model.canEdit {
                Label(settings.t(.lockRaiseOnlyHint), systemImage: "lock.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Profil seçici: profil varsa doğrudan etkinleştirilir (ya da profilsiz kalınır).
            if !model.profiles.isEmpty {
                Picker(selection: Binding(get: { model.activeProfileID }, set: { model.activateProfile($0) })) {
                    Text(settings.t(.networkNoProfile)).tag(UUID?.none)
                    ForEach(model.profiles) { profile in Text(profile.name).tag(UUID?.some(profile.id)) }
                } label: {
                    Label(settings.t(.inspectorProfile), systemImage: "person.crop.circle")
                }
                .controlSize(.small)
            }

            // Trafik: aynalı alan grafiği
            VStack(spacing: 8) {
                RatePills(rates: data.rates)
                FocusableTrafficGraph(history: data.history, frozenAt: visible ? nil : data.now, focus: $focus)
                    .frame(height: 110)
            }
            .padding(10)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))

            // Sayaç kutuları (seçilebilir)
            ControlCenterWidgets(data: data)

            // Son 5 dakikanın (ya da odak aralığının) en etkin süreçleri: menüden geçici ret, izleyici ve kurallar.
            Text(settings.t(focus == nil ? .ccTopProcesses : .ccFocusTitle)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if data.top.isEmpty {
                Text(settings.t(.statusNoActivity)).font(.caption).foregroundStyle(.tertiary)
            } else {
                ForEach(data.top) { entry in
                    ControlCenterProcessRow(entry: entry)
                }
            }
            // Son reddedilenler: sürece göre gruplu, karşı uç başına bir satır.
            let denied = data.denied
            if !denied.isEmpty {
                // Başlık bütün listeyi katlar; durum ayarlarda kalır.
                Button {
                    settings.ccDeniedCollapsed.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: settings.ccDeniedCollapsed ? "chevron.right" : "chevron.down").font(.caption2.weight(.bold))
                        Text(settings.t(.ccRecentlyDenied)).font(.caption.weight(.semibold))
                        if settings.ccDeniedCollapsed { Text(String(denied.reduce(0) { $0 + $1.records.count })).font(.caption.monospacedDigit()) }
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(settings.t(settings.ccDeniedCollapsed ? .monitorExpandAll : .monitorCollapseAll))
                if !settings.ccDeniedCollapsed {
                    ForEach(denied) { group in
                        ControlCenterDeniedGroup(group: group)
                    }
                }
            }

            Divider()
            HStack(spacing: 8) {
                // Dar panelde yalnızca simge; ad ipucunda ve erişilebilirlik etiketinde.
                Button { model.presentMainWindow(section: .overview) } label: { Image(systemName: "square.grid.2x2") }
                    .help(settings.t(.navOverview))
                    .accessibilityLabel(settings.t(.navOverview))
                Button { model.openWindow(WindowID.monitor) } label: { Image(systemName: "waveform.path.ecg") }
                    .help(settings.t(.menuShowMonitor))
                    .accessibilityLabel(settings.t(.menuShowMonitor))
                Button { model.presentMainWindow(section: .allRules) } label: { Image(systemName: "list.bullet.rectangle") }
                    .help(settings.t(.ccRulesAndProfiles))
                    .accessibilityLabel(settings.t(.ccRulesAndProfiles))
                Spacer()
                if !detached {
                    Button {
                        model.openWindow(WindowID.controlCenter)
                    } label: {
                        Image(systemName: "macwindow.on.rectangle")
                    }
                    .help(settings.t(.ccDetach))
                    .accessibilityLabel(settings.t(.ccDetach))
                }
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .help(settings.t(.statusSettings))
                .accessibilityLabel(settings.t(.statusSettings))
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .help(settings.t(.menuBarQuit))
                .accessibilityLabel(settings.t(.menuBarQuit))
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    /// Sürüm satırı tutamaktır: sürüklenince panel menüden ayrılıp kendi penceresinde açılır.
    private var detachHandle: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal").font(.caption2)
            Text(settings.t(.ccVersionLine, AppInfo.version)).font(.caption2)
        }
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .help(settings.t(.ccDragToDetach))
        .gesture(DragGesture(minimumDistance: 12).onEnded { value in
            guard abs(value.translation.width) > 30 || value.translation.height > 30 else { return }
            openWindow(id: WindowID.controlCenter)
            dismiss()
        })
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: settings.t(.ccDetach)) {
            openWindow(id: WindowID.controlCenter)
            dismiss()
        }
    }

    private var statusLine: String {
        switch model.extensionStatus {
        case .running: settings.t(settings.filterEnabled ? .filterStatusOn : .filterStatusOff)
        case .unavailable: settings.t(.filterStatusObserving)
        case .notInstalled: settings.t(.filterStatusNotInstalled)
        case .activating: settings.t(.filterStatusActivating)
        case .needsApproval: settings.t(.filterStatusNeedsApproval)
        case .installedDisabled: settings.t(.filterStatusOff)
        case .failed: settings.t(.filterStatusFailed)
        }
    }
}

/// Satır sonunda alta geçen yatay akış düzeni (kapsüller için).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Menü çubuğu simgesi: son saniyelerin trafiğini gösteren canlı çubuklar (üst yarı gönderilen, alt yarı alınan) ya da
/// kalkan; yanında çalışma kipi işareti; engellenen bağlantıda kısa süre kırmızı kalkan, izleme kapalıysa uyarı.
struct StatusMenuLabel: View {
    let model: AppModel
    let settings: AppSettings
    /// Son çizilen simge ve onu üreten durum: girdi değişmediyse (ör. 60 saniyedir trafik yok) yeniden çizilmez.
    final class RenderCache {
        var key = ""
        var image: NSImage?
    }
    @State private var cache = RenderCache()

    /// Mini yuvaların penceresi ve sayısı: 60 saniye, 8 yuva (7,5 saniyelik kovalar; her saniye yeniden hizalanır).
    static let sparkWindow: TimeInterval = 60
    static let sparkBuckets = 8

    var body: some View {
        // Modelin saati burada okunur ki etiket her saniye yeniden çizilsin; simge böylece canlı kayar.
        let now = model.clock
        let state = model.statusIconState
        let rates = model.currentRates
        let history = model.traffic
        let text = rateText(rates)
        if let image = cachedImage(state: state, history: history, text: text, now: now) {
            Image(nsImage: image).accessibilityLabel(accessibilityText(state, text))
        } else {
            Image(systemName: "shield").accessibilityLabel(accessibilityText(state, text))
        }
    }

    /// Girdiler (durum, biçim, hız metni ve 60 saniyelik kovalar) son çizimdekiyle aynıysa önceki resim kullanılır.
    private func cachedImage(state: StatusIconState, history: TrafficHistory, text: String?, now: Date) -> NSImage? {
        let colored = settings.statusRateStyle == .colored
        let buckets = history.buckets(count: Self.sparkBuckets, window: Self.sparkWindow, now: now)
        let key = "\(state.filterEnabled)|\(state.operationMode.rawValue)|\(state.inactive)|\(state.recentlyBlocked)|\(settings.statusIconStyle.rawValue)|\(settings.statusShowSilentMode)|\(text ?? "")|\(colored)|"
            + buckets.map { "\($0.bytesIn)/\($0.bytesOut)" }.joined(separator: ",")
        if cache.key == key, let cached = cache.image { return cached }
        let image = Self.render(state: state, style: settings.statusIconStyle, showsMode: settings.statusShowSilentMode, history: history, text: text, colored: colored, now: now)
        cache.key = key
        cache.image = image
        return image
    }

    private func rateText(_ rates: (inbound: Double, outbound: Double)) -> String? {
        guard settings.statusRateStyle != .off else { return nil }
        return settings.rate(rates.outbound) + " " + settings.rate(rates.inbound)
    }

    private func accessibilityText(_ state: StatusIconState, _ rateText: String?) -> String {
        settings.t(.appName) + ", " + settings.t(state.operationMode.titleKey) + (rateText.map { ", " + $0 } ?? "")
    }

    static let outboundColor = NSColor(srgbRed: 0.62, green: 0.38, blue: 0.98, alpha: 1)
    static let inboundColor = NSColor(srgbRed: 0.18, green: 0.78, blue: 0.76, alpha: 1)

    /// Simge 18 pt yüksekliğinde çizilir: son 60 saniyenin yatay eksenle bölünmüş yuvaları (üst yarı gönderilen, alt
    /// yarı alınan; renkli biçimde mor ve turkuaz), yanında kip noktası ve isteğe bağlı hızlar. Tek renkli biçimler
    /// şablon resimdir (menü çubuğunun rengini alır).
    @MainActor static func render(state: StatusIconState, style: StatusIconStyle, showsMode: Bool, history: TrafficHistory, text: String?, colored: Bool, now: Date = Date()) -> NSImage? {
        let height: CGFloat = 18
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let textSize = text.map { ($0 as NSString).size(withAttributes: [.font: font]) } ?? .zero
        let showsGlyph = style == .plain || state.inactive || state.recentlyBlocked
        let sparkWidth: CGFloat = showsGlyph ? 0 : 32
        let glyphWidth: CGFloat = showsGlyph ? 16 : 0
        let modeWidth: CGFloat = showsMode && !showsGlyph ? 8 : 0
        var width = sparkWidth + glyphWidth + modeWidth + textSize.width
        width += CGFloat([sparkWidth, glyphWidth, modeWidth, textSize.width].filter { $0 > 0 }.count - 1) * 4
        let isTemplate = !(style == .coloredBars && !showsGlyph) && !(colored && text != nil)
        let image = NSImage(size: NSSize(width: max(16, width), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            let ink = NSColor.black
            if showsGlyph {
                let name = state.inactive ? "exclamationmark.triangle.fill" : state.recentlyBlocked ? "shield.slash.fill" : (state.filterEnabled ? "shield.checkered" : "shield")
                if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) {
                    let drawn = state.recentlyBlocked && !isTemplate ? symbol.tinted(.systemRed) : symbol
                    drawn.draw(in: NSRect(x: x, y: (height - 14) / 2, width: 16, height: 14))
                }
                x += glyphWidth + 4
            }
            if sparkWidth > 0 {
                // Yatay eksenle ikiye bölünmüş yuvalar: üst yarı gönderilen, alt yarı alınan; boş yuva soluk, dolu yuva
                // eksenden dışa doğru boyanır. Karekök ölçek: küçük trafik de görünür, tepeler simgeyi doldurmaz.
                let buckets = history.buckets(count: sparkBuckets, window: sparkWindow, now: now)
                let peak = max(1, buckets.map { max($0.bytesIn, $0.bytesOut) }.max() ?? 1)
                let step = sparkWidth / CGFloat(buckets.count)
                let slotWidth = step - 1
                let gap: CGFloat = 1
                let mid = height / 2
                let halfHeight = mid - 1.5 - gap / 2
                let radius = slotWidth / 2
                func slot(_ bx: CGFloat, top: Bool, fraction: CGFloat, color: NSColor) {
                    let full = top ? NSRect(x: bx, y: mid + gap / 2, width: slotWidth, height: halfHeight) : NSRect(x: bx, y: mid - gap / 2 - halfHeight, width: slotWidth, height: halfHeight)
                    ink.withAlphaComponent(isTemplate ? 0.28 : 0.3).setFill()
                    NSBezierPath(roundedRect: full, xRadius: radius, yRadius: radius).fill()
                    guard fraction > 0 else { return }
                    let filled = max(slotWidth, fraction * halfHeight)
                    let rect = top ? NSRect(x: bx, y: full.minY, width: slotWidth, height: filled) : NSRect(x: bx, y: full.maxY - filled, width: slotWidth, height: filled)
                    color.setFill()
                    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
                }
                func scaled(_ value: Int64) -> CGFloat { value > 0 ? CGFloat((Double(value) / Double(peak)).squareRoot()) : 0 }
                for (index, bucket) in buckets.enumerated() {
                    let bx = x + CGFloat(index) * step
                    slot(bx, top: true, fraction: scaled(bucket.bytesOut), color: isTemplate ? ink : outboundColor)
                    slot(bx, top: false, fraction: scaled(bucket.bytesIn), color: isTemplate ? ink : inboundColor)
                }
                x += sparkWidth + 4
            }
            if modeWidth > 0 {
                let color: NSColor = state.operationMode == .alert ? .systemOrange : state.operationMode == .silentAllow ? .systemGreen : .systemRed
                let rect = NSRect(x: x, y: (height - 6) / 2, width: 6, height: 6)
                if isTemplate {
                    // Şablonda renk yok, yalnızca saydamlık: Sessiz İzin dolu nokta, Sessiz Ret delikli nokta (çift-tek
                    // dolgu, delik gerçekten saydam), Uyarı ince halka.
                    ink.setFill()
                    ink.setStroke()
                    switch state.operationMode {
                    case .silentAllow:
                        NSBezierPath(ovalIn: rect).fill()
                    case .silentDeny:
                        let path = NSBezierPath(ovalIn: rect)
                        path.append(NSBezierPath(ovalIn: rect.insetBy(dx: 1.6, dy: 1.6)))
                        path.windingRule = .evenOdd
                        path.fill()
                    case .alert:
                        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.6, dy: 0.6))
                        ring.lineWidth = 1.2
                        ring.stroke()
                    }
                } else {
                    color.setFill()
                    NSBezierPath(ovalIn: rect).fill()
                }
                x += modeWidth + 4
            }
            if let text {
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: isTemplate ? ink : NSColor.labelColor]
                (text as NSString).draw(at: NSPoint(x: x, y: (height - textSize.height) / 2), withAttributes: attributes)
            }
            return true
        }
        image.isTemplate = isTemplate
        return image
    }
}

extension NSImage {
    /// Sembolü verilen renkle boyar.
    func tinted(_ color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Geçici kuralın geri sayımı (kırmızı: ret, yeşil: izin) ve iptali.
struct TemporaryRuleBadge: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let rule: Rule

    var body: some View {
        if let expires = rule.expiresAt, expires > Date() {
            Menu {
                Button(settings.t(.ccCancelTimer)) { model.cancelTimer(rule.id) }
            } label: {
                Text(timerInterval: Date()...expires, countsDown: true)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Theme.tint(for: rule.action), in: Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(settings.t(.ccCancelTimer))
        }
    }
}

/// En etkin süreç satırı: simge, ad, trafik, varsa geri sayım ve işlem menüsü.
struct ControlCenterProcessRow: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let entry: AppModel.TopProcess

    var body: some View {
        let process = entry.process
        HStack(spacing: 6) {
            ProcessIcon(process: process, size: 16)
            // Yardımcı süreçle açılan bağlantılar: "Zed via claude" (aracı süreç anlık görüntüyle gelir).
            Text(model.processName(process) + (entry.via.map { " " + settings.t(.ruleVia, model.processName($0)) } ?? "")).font(.caption).lineLimit(1)
            Spacer(minLength: 4)
            if let rule = model.temporaryRule(for: process, action: .deny) { TemporaryRuleBadge(rule: rule) }
            Text(settings.bytes(entry.bytes)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            Menu {
                Button(settings.t(.ccDenyFiveMinutes)) { model.denyForFiveMinutes(process) }
                Divider()
                Button(settings.t(.ccShowInMonitor)) {
                    model.selectProcess(process)
                    model.openWindow(WindowID.monitor)
                }
                if let record = model.monitoredRecords.last(where: { $0.process.matchKey == process.matchKey }) {
                    Button(settings.t(.ccShowRules)) { model.showRules(for: record) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(model.processName(process))
        }
    }
}

/// Reddedilenler grubu: süreç, farklı bağlantı sayısı rozeti, açılıp kapanan karşı uç satırları.
struct ControlCenterDeniedGroup: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let group: AppModel.DeniedGroup
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(group.records) { record in
                HStack(spacing: 6) {
                    VerdictStripe(action: .deny).frame(height: 12)
                    Text(record.remoteDisplay).font(.caption).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    if let rule = model.temporaryRule(for: record.process, action: .allow, remote: record.remoteHost.map { .host($0) } ?? .address(record.remoteAddress)) {
                        TemporaryRuleBadge(rule: rule)
                    }
                    Menu {
                        if let timer = model.temporaryRule(for: record.process, action: .allow, remote: record.remoteHost.map { .host($0) } ?? .address(record.remoteAddress)) {
                            Button(settings.t(.ccCancelTimer)) { model.cancelTimer(timer.id) }
                        } else {
                            Button(settings.t(.ccAllowFiveMinutes)) { model.allowForFiveMinutes(record) }
                        }
                        Divider()
                        Button(settings.t(.ccShowInMonitor)) { model.showDeniedInMonitor(record.process) }
                        if model.blocklistRule(for: record) != nil {
                            Button(settings.t(.ccShowInBlocklist)) { model.showInBlocklist(record) }
                        } else {
                            Button(settings.t(.ccShowRules)) { model.showRules(for: record) }
                        }
                        Divider()
                        if record.remoteHost != nil { Button(settings.t(.ccCopyDomain)) { model.copyToPasteboard(record.domain) } }
                        Button(settings.t(.ccCopyAddress)) { model.copyToPasteboard(record.remoteAddress) }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(record.remoteDisplay)
                }
            }
        } label: {
            HStack(spacing: 6) {
                ProcessIcon(process: group.process, size: 16)
                Text(model.processName(group.process)).font(.caption).lineLimit(1)
                Spacer(minLength: 4)
                Text(settings.integer(group.records.count))
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .background(Theme.deny, in: Capsule())
            }
        }
    }
}
