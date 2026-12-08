// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Control Center (menü çubuğu paneli)

    /// Paneldeki son etkinlik penceresi.
    static let controlCenterWindow: TimeInterval = 5 * 60

    /// En etkin süreç satırı: süreç, trafik ve varsa aracı süreç ("Zed via claude"; satır başına geçmiş taraması
    /// yerine tek geçişte bulunur).
    struct TopProcess: Identifiable {
        var id: String { process.matchKey }
        let process: ProcessIdentity
        var bytes: Int64
        var via: ProcessIdentity?
    }

    /// Son 5 dakikada en çok trafik yapan süreçler.
    func topProcesses(limit: Int = 5, now: Date = Date()) -> [TopProcess] {
        let cutoff = now.addingTimeInterval(-Self.controlCenterWindow)
        return topProcesses(limit: limit) { ($0.endedAt ?? now) >= cutoff }
    }

    private func topProcesses(limit: Int, where included: (ConnectionRecord) -> Bool) -> [TopProcess] {
        var table: [String: TopProcess] = [:]
        for record in monitoredRecords where included(record) {
            var entry = table[record.process.matchKey] ?? TopProcess(process: record.process, bytes: 0)
            entry.bytes += record.totalBytes
            // Kayıtlar başlangıç sırasında: en yeni aracı süreç kalır.
            if let via = record.via { entry.via = via }
            table[record.process.matchKey] = entry
        }
        return table.values.sorted { $0.bytes > $1.bytes }.prefix(limit).map { $0 }
    }

    /// Panelin canlı verileri tek seferde (hızlar, grafik geçmişi, kutu değerleri, en etkin süreçler, reddedilenler).
    /// Pencere görünmezken son anlık görüntü dondurulur (bkz. `WindowVisibilityProbe`), görünürken saniyede bir alınır.
    struct ControlCenterSnapshot {
        var now = Date()
        var history = TrafficHistory()
        var rates: (inbound: Double, outbound: Double) = (0, 0)
        /// Son 24 saatin gönderilen/alınan toplamı (oran halkası).
        var ratio: (sent: Int64, received: Int64) = (0, 0)
        var widgetValues: [ControlCenterWidget: String] = [:]
        var top: [TopProcess] = []
        var denied: [DeniedGroup] = []
    }

    func controlCenterSnapshot(focus: ClosedRange<Date>? = nil, now: Date = Date()) -> ControlCenterSnapshot {
        var snapshot = ControlCenterSnapshot(now: now, history: traffic, rates: currentRates, ratio: traffic(since: now.addingTimeInterval(-Self.widgetWindow)))
        for widget in controlCenterWidgets { snapshot.widgetValues[widget] = widgetValue(widget, now: now) }
        snapshot.top = focus.map { topProcesses(in: $0, now: now) } ?? topProcesses(now: now)
        snapshot.denied = recentlyDeniedGroups(now: now)
        return snapshot
    }

    /// Son 5 dakikada reddedilen (gözlem kipinde: kurallar uygulansaydı reddedilecek) bağlantılar, sürece göre; her
    /// süreçte karşı uç başına bir kayıt (en yenisi).
    struct DeniedGroup: Identifiable {
        var id: String { process.matchKey }
        let process: ProcessIdentity
        var records: [ConnectionRecord]
    }

    func recentlyDeniedGroups(now: Date = Date()) -> [DeniedGroup] {
        let cutoff = now.addingTimeInterval(-Self.controlCenterWindow)
        var groups: [String: DeniedGroup] = [:]
        var order: [String] = []
        for record in monitoredRecords.reversed() where record.startedAt >= cutoff {
            let denied = record.outcome == .denied || (monitorMode == .sampling && record.shadowOutcome == .denied)
            guard denied else { continue }
            let key = record.process.matchKey
            if groups[key] == nil {
                groups[key] = DeniedGroup(process: record.process, records: [])
                order.append(key)
            }
            if !(groups[key]?.records.contains { $0.remoteDisplay == record.remoteDisplay } ?? true) { groups[key]?.records.append(record) }
        }
        return order.compactMap { groups[$0] }
    }

    /// Sürecin etkin 5 dakikalık geçici kuralı (geri sayım rozeti için).
    func temporaryRule(for process: ProcessIdentity, action: RuleAction, remote: RemoteSpec? = nil) -> Rule? {
        rules.first { rule in
            rule.lifetime == .fiveMinutes && rule.action == action && rule.process.matchKey == process.matchKey
                && (remote.map { rule.remote == $0 } ?? true) && !rule.isExpired()
        }
    }

    /// "5 dakika reddet": sürecin bütün bağlantıları öncelikli bir geçici kuralla reddedilir.
    /// Var olan geçici kural herkesin (ya da başka bir hesabın) kuralıysa yerine yenisini koymak onu siler: kapı denetler
    /// (yeni kuralı ise `documentChanged` içindeki kapı daraltır).
    func denyForFiveMinutes(_ process: ProcessIdentity) {
        guard requireEditing() else { return }
        withGlobalRuleAuthorization(affecting: [temporaryRule(for: process, action: .deny)].compactMap { $0 }) { [self] in
            if let existing = temporaryRule(for: process, action: .deny) { rules.removeAll { $0.id == existing.id } }
            rules.append(Rule(process: process, action: .deny, direction: .any, remote: .any, lifetime: .fiveMinutes, isPriority: true, origin: .monitor))
            documentChanged()
            showToast(t(.ccTemporaryDenied, processName(process)), systemImage: "timer")
            log.info(.rules, "Temporary 5-minute deny for a process")
        }
    }

    /// "5 dakika izin ver": reddedilen bağlantının karşı ucuna (ad varsa ana makine, yoksa adres) öncelikli geçici izin.
    func allowForFiveMinutes(_ record: ConnectionRecord) {
        guard requireEditing() else { return }
        let remote: RemoteSpec = record.remoteHost.map { .host($0) } ?? .address(record.remoteAddress)
        withGlobalRuleAuthorization(affecting: [temporaryRule(for: record.process, action: .allow, remote: remote)].compactMap { $0 }) { [self] in
            if let existing = temporaryRule(for: record.process, action: .allow, remote: remote) { rules.removeAll { $0.id == existing.id } }
            rules.append(Rule(process: record.process, action: .allow, direction: record.direction, remote: remote, lifetime: .fiveMinutes, isPriority: true, origin: .monitor))
            documentChanged()
            showToast(t(.ccTemporaryAllowed, processName(record.process), record.remoteDisplay), systemImage: "timer")
            log.info(.rules, "Temporary 5-minute allow for a denied connection")
        }
    }

    /// "Zamanlayıcıyı iptal et": geçici kural hemen kalkar.
    func cancelTimer(_ ruleID: UUID) {
        guard requireEditing() else { return }
        withGlobalRuleAuthorization(for: [ruleID]) { [self] in
            rules.removeAll { $0.id == ruleID && !$0.isLocked }
            documentChanged()
        }
    }

    /// Bu bağlantıya uyan kurallar kurallar penceresinde seçilir.
    func showRules(for record: ConnectionRecord) {
        let ids = Set(matchingRules(for: record).map(\.id))
        selectedSection = .allRules
        searchText = ""
        // Yalnızca açılan bölümde görünen kurallar seçilir: görünmeyen (ör. engel listesi girdisi) seçili kalırsa sonraki
        // "kapat" ya da "kararı değiştir" ona da uygulanırdı.
        selectedRuleIDs = ids.intersection(visibleRules.map(\.id))
        presentMainWindow()
    }

    /// Bağlantıyı reddeden engel listesi girdisi listesinde gösterilir.
    func blocklistRule(for record: ConnectionRecord) -> Rule? {
        guard let id = record.ruleID, let rule = rules.first(where: { $0.id == id }), rule.origin == .blocklist, rule.groupID != nil else { return nil }
        return rule
    }

    func showInBlocklist(_ record: ConnectionRecord) {
        guard let rule = blocklistRule(for: record), let group = rule.groupID else { return }
        selectedSection = .blocklist(group)
        searchText = ""
        selectedRuleIDs = [rule.id]
        presentMainWindow()
    }

    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension AppModel {
    // MARK: - Control Center sayaç kutuları ve odak

    static let widgetWindow: TimeInterval = 24 * 3600

    /// Son 24 saatte reddedilen bağlantılar (gözlem kipinde: kurallar uygulansaydı reddedilecek olanlar).
    func deniedRecords(since cutoff: Date) -> [ConnectionRecord] {
        monitoredRecords.filter { record in
            record.startedAt >= cutoff && (record.outcome == .denied || (monitorMode == .sampling && record.shadowOutcome == .denied))
        }
    }

    /// Engel listesi kuralının reddettiği bağlantılar (gözlemde kural motoruyla bulunur).
    func blockedCount(since cutoff: Date) -> Int {
        let blocklistRules = Set(rules.filter { $0.origin == .blocklist }.map(\.id))
        guard !blocklistRules.isEmpty else { return 0 }
        let engine = settings.ruleEngine
        return deniedRecords(since: cutoff).reduce(0) { count, record in
            let ruleID = record.ruleID ?? engine.evaluate(Insights.flow(for: record), index: ruleIndex, activeProfile: activeProfileID).ruleID
            return count + (ruleID.map(blocklistRules.contains) == true ? 1 : 0)
        }
    }

    /// Dakikalık geçmişten son 24 saatin trafiği.
    func traffic(since cutoff: Date) -> (sent: Int64, received: Int64) {
        trafficMinutes.samples.reduce((Int64(0), Int64(0))) { total, sample in
            sample.date >= cutoff ? (total.0 + sample.bytesOut, total.1 + sample.bytesIn) : total
        }
    }

    func widgetValue(_ widget: ControlCenterWidget, now: Date = Date()) -> String {
        let cutoff = now.addingTimeInterval(-Self.widgetWindow)
        switch widget {
        case .openConnections: return settings.integer(connections.records.filter(\.isOpen).count)
        case .denied24h: return settings.integer(deniedRecords(since: cutoff).count)
        case .blocked24h: return settings.integer(blockedCount(since: cutoff))
        case .traffic24h:
            let total = traffic(since: cutoff)
            return settings.bytes(total.sent + total.received)
        case .sent24h: return settings.bytes(traffic(since: cutoff).sent)
        case .received24h: return settings.bytes(traffic(since: cutoff).received)
        case .trafficRate: return settings.rate(currentRates.inbound + currentRates.outbound)
        case .suggestions: return settings.integer(suggestions.count)
        case .unapprovedRules: return settings.integer(rules.filter { !$0.isApproved }.count)
        case .trafficRatio:
            let total = traffic(since: cutoff)
            return settings.percent(total.sent + total.received > 0 ? Double(total.sent) / Double(total.sent + total.received) : 0)
        case .rateMeters: return settings.rate(currentRates.inbound + currentRates.outbound)
        }
    }

    func widgetTitle(_ widget: ControlCenterWidget) -> String {
        switch widget {
        case .openConnections: t(.tileOpenConnections)
        case .denied24h: t(monitorMode == .sampling ? .widgetShadowDenied24h : .widgetDenied24h)
        case .blocked24h: t(.widgetBlocked24h)
        case .traffic24h: t(.widgetTraffic24h)
        case .sent24h: t(.widgetSent24h)
        case .received24h: t(.widgetReceived24h)
        case .trafficRate: t(.widgetRate)
        case .suggestions: t(.tileSuggestions)
        case .unapprovedRules: t(.widgetUnapproved)
        case .trafficRatio: t(.widgetRatio)
        case .rateMeters: t(.widgetRateMeters)
        }
    }

    func widgetSymbol(_ widget: ControlCenterWidget) -> String {
        switch widget {
        case .openConnections: "point.3.connected.trianglepath.dotted"
        case .denied24h: "xmark.octagon"
        case .blocked24h: "hand.raised"
        case .traffic24h: "arrow.up.arrow.down"
        case .sent24h: "arrow.up"
        case .received24h: "arrow.down"
        case .trafficRate: "speedometer"
        case .suggestions: "lightbulb"
        case .unapprovedRules: "circle.inset.filled"
        case .trafficRatio: "chart.pie"
        case .rateMeters: "gauge.with.dots.needle.33percent"
        }
    }

    /// Kutuya tıklanınca ilgili bağlantılar ya da kurallar açılır.
    func openWidget(_ widget: ControlCenterWidget, now: Date = Date()) {
        switch widget {
        case .suggestions: presentMainWindow(section: .suggestions)
        case .unapprovedRules: presentMainWindow(section: .unapproved)
        case .openConnections, .denied24h, .blocked24h, .traffic24h, .sent24h, .received24h, .trafficRate, .trafficRatio, .rateMeters:
            resetMonitorFilters()
            switch widget {
            case .openConnections: monitorFilters = [.active]
            case .denied24h, .blocked24h: monitorFilters = [monitorMode == .sampling ? .shadowDenied : .denied]
            default: break
            }
            if widget != .openConnections, widget != .trafficRate, widget != .rateMeters {
                monitorChartRange = now.addingTimeInterval(-Self.widgetWindow)...now
            }
            openWindow(WindowID.monitor)
        }
    }

    var controlCenterWidgets: [ControlCenterWidget] {
        get { settings.controlCenterWidgets.compactMap(ControlCenterWidget.init(rawValue:)) }
        set { settings.controlCenterWidgets = newValue.map(\.rawValue) }
    }

    func toggleWidget(_ widget: ControlCenterWidget) {
        var list = controlCenterWidgets
        if let index = list.firstIndex(of: widget) { list.remove(at: index) } else { list.append(widget) }
        controlCenterWidgets = list
    }

    func isWide(_ widget: ControlCenterWidget) -> Bool { settings.controlCenterWideWidgets.contains(widget.rawValue) }

    func toggleWidgetWidth(_ widget: ControlCenterWidget) {
        if let index = settings.controlCenterWideWidgets.firstIndex(of: widget.rawValue) {
            settings.controlCenterWideWidgets.remove(at: index)
        } else {
            settings.controlCenterWideWidgets.append(widget.rawValue)
        }
    }

    /// Kutular üç sütuna sırayla yerleşir; geniş kutu iki sütun kaplar ve sığmazsa yeni satıra geçer.
    var widgetRows: [[ControlCenterWidget]] {
        var rows: [[ControlCenterWidget]] = []
        var current: [ControlCenterWidget] = []
        var used = 0
        for widget in controlCenterWidgets {
            let width = isWide(widget) ? 2 : 1
            if used + width > 3 {
                rows.append(current)
                current = []
                used = 0
            }
            current.append(widget)
            used += width
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }

    /// Sürükle-bırak: kutu, bırakıldığı kutunun önüne taşınır (listede yoksa eklenir).
    func moveWidget(_ widget: ControlCenterWidget, before target: ControlCenterWidget) {
        guard widget != target else { return }
        var list = controlCenterWidgets.filter { $0 != widget }
        let index = list.firstIndex(of: target) ?? list.count
        list.insert(widget, at: index)
        controlCenterWidgets = list
    }

    func moveWidget(_ widget: ControlCenterWidget, by offset: Int) {
        var list = controlCenterWidgets
        guard let index = list.firstIndex(of: widget) else { return }
        let target = min(max(0, index + offset), list.count - 1)
        list.swapAt(index, target)
        controlCenterWidgets = list
    }

    /// Bir zaman aralığında trafiği olan süreçler (odak çerçevesi).
    func topProcesses(in interval: ClosedRange<Date>, limit: Int = 5, now: Date = Date()) -> [TopProcess] {
        topProcesses(limit: limit) { $0.startedAt <= interval.upperBound && ($0.endedAt ?? now) >= interval.lowerBound }
    }

    /// Odak aralığı izleyicide zaman süzgeci olarak açılır.
    func analyze(_ interval: ClosedRange<Date>) {
        resetMonitorFilters()
        monitorChartRange = interval
        openWindow(WindowID.monitor)
    }
}

extension AppModel {
    /// Hız göstergesi doluluğu: logaritmik ölçek, 1 KB/s altı boş, 100 MB/s ve üstü dolu.
    static func meterFraction(_ bytesPerSecond: Double) -> Double {
        guard bytesPerSecond > 1_000 else { return 0 }
        return min(1, log10(bytesPerSecond / 1_000) / 5)
    }
}
