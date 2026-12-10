// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Ağ izleyici: solda süreçler, ortada bağlantılar, sağda özet.
struct MonitorView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    /// Seçili bağlantılar (⌘ ve ⇧ ile birden çok).
    @State private var selectedRecords: Set<ConnectionRecord.ID> = []
    @State private var showSummary = true
    /// Pencere ekranda mı: açılışta geri yüklenen ama gösterilmeyen, küçültülmüş ya da örtülmüş pencerede harita ve
    /// canlı grafik kaldırılır; MapKit'in çizim döngüsü ve saniyelik yerleşimler gizli pencerede de çalışıyordu.
    @State private var windowVisible = false

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            processList
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 400)
        } detail: {
            VStack(spacing: 0) {
                MonitorFilterBar()
                Divider()
                HStack(spacing: 0) {
                    Group {
                        switch settings.monitorViewMode {
                        case .list: connectionsTable
                        case .chart: ChartMonitorView()
                        case .map: MapMonitorView()
                        case .listening: ListeningSocketsView()
                        case .devices: LocalDevicesView()
                        case .flows: ExportedFlowsView()
                        case .log: ConnectionLogView(selection: Binding(
                            get: { selectedRecords.count == 1 ? selectedRecords.first : nil },
                            set: { selectedRecords = $0.map { [$0] } ?? [] }
                        ))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    if showSummary {
                        Divider()
                        MonitorSummaryView(selectedRecords: model.connections.records.filter { selectedRecords.contains($0.id) })
                            .frame(width: 300)
                    }
                }
            }
        }
        .background {
            // ⌘G: bağlantı günlüğü ile liste arasında geçiş.
            Button("") { settings.monitorViewMode = settings.monitorViewMode == .log ? .list : .log }
                .keyboardShortcut("g", modifiers: .command)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .navigationTitle(settings.t(.navMonitor))
        .navigationSubtitle(settings.t(.monitorSubtitle, model.summary.processCount, model.summary.domainCount))
        .searchable(text: $model.monitorSearchText, placement: .toolbar, prompt: Text(settings.t(.searchMonitorPrompt)))
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker(settings.t(.monitorViewMode), selection: Binding(get: { settings.monitorViewMode }, set: { settings.monitorViewMode = $0 })) {
                    ForEach(MonitorViewMode.allCases) { mode in
                        Label(settings.t(mode.titleKey), systemImage: mode.systemImage)
                            .accessibilityLabel(settings.t(mode.titleKey))
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .help(settings.t(.monitorViewMode))
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.exportConnections()
                } label: {
                    Label(settings.t(.monitorExport), systemImage: "square.and.arrow.up")
                }
                .help(settings.t(.monitorExport))
                .disabled(model.visibleConnections.isEmpty)
                Button {
                    model.clearConnections()
                } label: {
                    Label(settings.t(.monitorClear), systemImage: "trash")
                }
                .help(settings.t(.monitorClear))
                Button {
                    showSummary.toggle()
                } label: {
                    Label(settings.t(.toolbarInspector), systemImage: "sidebar.right")
                }
                .keyboardShortcut("i", modifiers: .command)
                .help(settings.t(.toolbarInspector) + " (⌘I)")
            }
        }
        .alert(
            model.alert?.title ?? "",
            isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }),
            presenting: model.alert
        ) { alert in
            if let actionTitle = alert.actionTitle, let action = alert.action {
                Button(actionTitle, role: alert.isDestructive ? .destructive : nil, action: action)
                Button(alert.cancelTitle ?? settings.t(.buttonCancel), role: .cancel) { alert.cancelAction?() }
            } else {
                Button(settings.t(.buttonOK)) {}
            }
        } message: { alert in
            Text(alert.message)
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(toast: toast).padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: model.toast)
    }

    private var processList: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            MonitorSidebarHeader()
            Divider()
            List(selection: $model.monitorSelectedGroupKey) {
                ForEach(model.monitorGroups) { group in
                    GroupCardRow(group: group, selected: model.monitorSelectedGroupKey == group.id)
                        .tag(group.id)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
                        .listRowBackground(Color.clear)
                        .contextMenu {
                            if let process = group.process {
                                Button(settings.t(.monitorAllowProcess)) { createProcessRule(group, .allow) }
                                Button(settings.t(.monitorDenyProcess)) { createProcessRule(group, .deny) }
                                Divider()
                                if !process.path.isEmpty {
                                    Button(settings.t(.buttonShowInFinder)) { model.revealProcess(process) }
                                }
                                Divider()
                                if model.isHidden(process) {
                                    Button(settings.t(.buttonUnhide)) { model.unhideInMonitor(process.matchKey) }
                                } else {
                                    Button(settings.t(.monitorHideProcess)) { model.hideInMonitor(process) }
                                }
                            }
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay {
                if model.monitorGroups.isEmpty {
                    ContentUnavailableView {
                        Label(settings.t(.monitorEmptyTitle), systemImage: "waveform.path.ecg")
                    } description: {
                        Text(settings.t(model.monitorMode == .off ? .monitorEmptyOff : .monitorEmptyMessage))
                    }
                }
            }
            Divider()
            // Saniyede bir yenilenen grafik ve hızlar AppKit'te elle çizilir: güncelleme yalnızca yeniden çizimdir,
            // pencerenin geri kalanı (liste, harita) yerleştirilmez. Görünmeyen pencerede çizim durur.
            LiveColumnView(model: model, settings: settings)
                .frame(height: 124)
        }
        .environment(\.windowVisible, windowVisible)
        .background(WindowVisibilityProbe(visible: $windowVisible))
        .background(WindowLevelAccessor(floating: settings.monitorFloatOnTop))
    }

    private func createProcessRule(_ group: AppModel.MonitorGroup, _ action: RuleAction) {
        // Sürecin tümü için kural: gelen bir kayıttan "yalnızca gelen" kural çıkmasın; giden kayıt tercih edilir.
        guard let record = group.records.first(where: { $0.direction != .incoming }) ?? group.records.first else { return }
        model.createRule(from: record, action: action, scope: .any)
    }

    private var connectionsTable: some View {
        let records = model.groupedConnections
        return VStack(spacing: 0) {
            // Hızlı aralık çubuğu: sık kullanılan beş aralık tek tıkla.
            HStack(spacing: 8) {
                Picker(settings.t(.monitorTimeRange), selection: Binding(get: { settings.monitorTimeRange }, set: { settings.monitorTimeRange = $0 })) {
                    ForEach([TimeRange.lastTwoMinutes, .lastTenMinutes, .lastHour, .lastDay, .all]) { range in
                        Text(settings.t(range.titleKey)).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 520)
                Spacer()
                if let group = model.selectedGroup {
                    Chip(text: group.title, systemImage: settings.monitorGrouping.systemImage, tint: Theme.outbound)
                    Button {
                        model.monitorSelectedGroupKey = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(settings.t(.monitorClearFilter))
                }
                Text(settings.t(.connectionsFormat, settings.integer(records.count))).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            List(selection: $selectedRecords) {
                if settings.monitorTreeView {
                    // Ağaç: seçilen biçimde iç içe başlıklar; başlıklar katlanabilir.
                    ForEach(model.connectionNodes(settings.monitorTreeShape)) { node in
                        ConnectionTreeNode(node: node, selection: selectedRecords)
                    }
                } else {
                    ForEach(records) { record in
                        ConnectionRow(record: record, selected: selectedRecords.contains(record.id))
                            .tag(record.id)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
                            .listRowBackground(Color.clear)
                    }
                }
                // Gizleme kurallarına takılanlar tek satırda toplanır; tıklanınca gösterilir.
                if model.hiddenConnectionCount > 0 {
                    Button {
                        settings.monitorShowHidden = true
                    } label: {
                        Label(settings.t(.monitorHiddenRow, model.hiddenConnectionCount), systemImage: "eye.slash")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: ConnectionRecord.ID.self) { ids in
                if let id = ids.first, let record = model.connections.records.first(where: { $0.id == id }) {
                    // Kural oluşturan ve silen öğeler yalnızca tek satır hedefken çalışır: birden çok satır seçiliyken
                    // menü kümenin rastgele bir satırını alır ve kural başka bir programa yazılabilirdi.
                    let single = ids.count == 1
                    Menu(settings.t(.ruleAllow)) { ruleScopeButtons(record, .allow) }.disabled(!single)
                    Menu(settings.t(.ruleDeny)) { ruleScopeButtons(record, .deny) }.disabled(!single)
                    if record.via != nil || record.user != nil {
                        Button(settings.t(.monitorRuleForHelper)) { model.beginHelperRule(from: record) }.disabled(!single)
                    }
                    Button(settings.t(.ccAllowFiveMinutes)) { model.allowForFiveMinutes(record) }.disabled(!single)
                    Button(settings.t(.ccDenyFiveMinutes)) { model.denyForFiveMinutes(record.process) }.disabled(!single)
                    Button(settings.t(.monitorNewRule)) { model.beginNewRule(for: record.process) }.disabled(!single)
                    Button(settings.t(.ccShowRules)) { model.showRules(for: record) }
                    if model.blocklistRule(for: record) != nil {
                        Button(settings.t(.ccShowInBlocklist)) { model.showInBlocklist(record) }
                    }
                    if let ruleID = model.rowRuleState(record).ruleID, let rule = model.rules.first(where: { $0.id == ruleID }), !rule.isLocked {
                        Button(settings.t(.monitorDeleteRule), role: .destructive) { model.requestDelete([ruleID]) }.disabled(!single)
                    }
                    Menu(settings.t(.monitorFocusOn)) {
                        if !record.domain.isEmpty { Button(settings.t(.remoteDomain, record.domain)) { model.monitorSearchText = "host:" + record.domain } }
                        if let host = record.remoteHost, host != record.domain { Button(settings.t(.remoteHost, host)) { model.monitorSearchText = "host:" + host } }
                        Button(settings.t(.remoteAddress, record.remoteAddress)) { model.monitorSearchText = "ip:" + record.remoteAddress }
                        if let country = model.countryCode(for: record.remoteAddress) {
                            Button(model.countryName(country)) { model.monitorSearchText = "country:" + country }
                        }
                    }
                    Divider()
                    Button(settings.t(.monitorCopyEndpoint)) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(record.remoteDisplay + (record.remotePort.map { ":\($0)" } ?? ""), forType: .string)
                    }
                    Button(settings.t(.ccCopyAddress)) { model.copyToPasteboard(record.remoteAddress) }
                    Button(settings.t(.monitorCopyName)) { model.copyToPasteboard(model.processName(record.process)) }
                    if !record.process.path.isEmpty {
                        Button(settings.t(.monitorCopyPath)) { model.copyToPasteboard(record.process.path) }
                        Button(settings.t(.buttonShowInFinder)) { model.revealProcess(record.process) }
                    }
                    Button(settings.t(.monitorRemoveFromList), role: .destructive) {
                        for id in ids { model.connections.remove(id: id) }
                        selectedRecords.subtract(ids)
                    }
                    Divider()
                    Toggle(settings.t(.monitorFavoriteProcess), isOn: Binding(get: { model.isFavorite(process: record.process) }, set: { _ in model.toggleFavorite(AppModel.favoriteKey(process: record.process)) }))
                    if !record.domain.isEmpty {
                        Toggle(settings.t(.monitorFavoriteDomain, record.domain), isOn: Binding(get: { model.isFavorite(domain: record.domain) }, set: { _ in model.toggleFavorite(AppModel.favoriteKey(domain: record.domain)) }))
                    }
                    Divider()
                    if model.isHidden(record.process) {
                        Button(settings.t(.buttonUnhide)) { model.unhideInMonitor(record.process.matchKey) }
                    } else {
                        Button(settings.t(.monitorHideProcess)) { model.hideInMonitor(record.process) }
                    }
                    if !record.domain.isEmpty {
                        if model.isHidden(domain: record.domain) {
                            Button(settings.t(.buttonUnhide) + " · " + record.domain) { model.unhideInMonitor("d:" + record.domain) }
                        } else {
                            Button(settings.t(.monitorHideDomain, record.domain)) { model.hideDomainInMonitor(record.domain) }
                        }
                    }
                }
            }
            .overlay {
                if records.isEmpty {
                    ContentUnavailableView {
                        Label(settings.t(.monitorEmptyTitle), systemImage: "point.3.connected.trianglepath.dotted")
                    } description: {
                        Text(settings.t(.monitorEmptyMessage))
                    }
                }
            }
        }
        .accessibilityIdentifier("paravan.monitor.connections")
    }

    @ViewBuilder
    private func ruleScopeButtons(_ record: ConnectionRecord, _ action: RuleAction) -> some View {
        Button(settings.t(.remoteDomain, record.domain)) { model.createRule(from: record, action: action, scope: .domain) }
        if let host = record.remoteHost {
            Button(settings.t(.remoteHost, host)) { model.createRule(from: record, action: action, scope: .host) }
        }
        Button(settings.t(.remoteAddress, record.remoteAddress)) { model.createRule(from: record, action: action, scope: .address) }
        Button(settings.t(.remoteAny)) { model.createRule(from: record, action: action, scope: .any) }
        Divider()
        Button(settings.t(.lifetimeUntilQuit)) { model.createRule(from: record, action: action, scope: .domain, lifetime: .untilQuit) }
        Button(settings.t(.lifetimeUntilLogout)) { model.createRule(from: record, action: action, scope: .domain, lifetime: .untilLogout) }
    }
}

/// Sağ bölme: özet (toplamlar, reddedilen/onaysız/gelen) ve en çok trafik yapan süreçler ile alan adları; bir bağlantı
/// seçiliyse onun ayrıntıları ve uyan kurallar.
struct MonitorSummaryView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let selectedRecords: [ConnectionRecord]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if selectedRecords.count == 1, let record = selectedRecords.first {
                    connectionDetails(record)
                } else if selectedRecords.count > 1 {
                    multipleSelection(selectedRecords)
                } else {
                    summary
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var summary: some View {
        let summary = model.geoSummary
        Label(settings.t(.summaryTitle), systemImage: "list.bullet.rectangle")
            .font(.title3.weight(.semibold))
        Text(settings.t(.monitorSubtitle, summary.processCount, summary.domainCount)).font(.caption).foregroundStyle(.secondary)
        Picker(settings.t(.summaryOver), selection: Binding(get: { model.monitorSummaryWindow }, set: { model.monitorSummaryWindow = $0 })) {
            Text(settings.t(.summaryOverRange)).tag(TimeInterval?.none)
            ForEach([300.0, 3600, 86_400], id: \.self) { seconds in Text(model.durationTitle(seconds)).tag(TimeInterval?.some(seconds)) }
        }
        .font(.caption)
        HStack(spacing: 8) {
            totalPill(settings.bytes(summary.bytesOut), outbound: true)
            totalPill(settings.bytes(summary.bytesIn), outbound: false)
            TrafficRing(bytesIn: summary.bytesIn, bytesOut: summary.bytesOut, lineWidth: 6).frame(width: 46, height: 46)
        }
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            tileButton(.denied) { StatTile(title: settings.t(.tileDenied), value: settings.integer(summary.deniedCount), systemImage: "xmark.octagon", tint: Theme.deny) }
            tileButton(.unconfirmed) { StatTile(title: settings.t(.summaryUnconfirmedTitle), value: settings.integer(summary.unconfirmedCount), systemImage: "questionmark.circle", tint: Theme.caution) }
            tileButton(.incoming) { StatTile(title: settings.t(.summaryIncomingTitle), value: settings.integer(summary.incomingCount), systemImage: "arrow.down.left.circle", tint: Theme.inbound) }
            if model.monitorMode == .sampling {
                StatTile(title: settings.t(.tileShadowDenied), value: settings.integer(summary.shadowDeniedCount), systemImage: "xmark.circle", tint: Theme.shadow)
                    .help(settings.t(.shadowHelp))
            } else {
                StatTile(title: settings.t(.tileProcesses), value: settings.integer(summary.processCount), systemImage: "app.badge", tint: Theme.outbound)
            }
        }
        PanelCard(tint: Theme.outbound) {
            VStack(alignment: .leading, spacing: 8) {
                Text(settings.t(.summaryTopProcesses)).font(.headline)
                TopEntriesList(entries: summary.topProcesses, emptyText: settings.t(.summaryNone)) { entry in
                    settings.monitorGrouping = .process
                    model.monitorSelectedGroupKey = entry.key
                }
            }
        }
        PanelCard(tint: Theme.inbound) {
            VStack(alignment: .leading, spacing: 8) {
                Text(settings.t(.summaryTopDomains)).font(.headline)
                TopEntriesList(entries: summary.topDomains, emptyText: settings.t(.summaryNone)) { entry in model.monitorSearchText = "host:" + entry.key }
            }
        }
        PanelCard(tint: .secondary) {
            VStack(alignment: .leading, spacing: 8) {
                Text(settings.t(.summaryTopCountries)).font(.headline)
                TopEntriesList(entries: summary.topCountries.map { entry in
                    TrafficSummary.Entry(key: entry.key, title: Countries.flag(entry.key) + " " + model.countryName(entry.key), bytesIn: entry.bytesIn, bytesOut: entry.bytesOut, connectionCount: entry.connectionCount)
                }, emptyText: settings.t(.summaryNone)) { entry in model.monitorSearchText = "country:" + entry.key }
            }
        }
    }

    /// Özet kutusu düğmesi: tıklanınca izleyici o süzgeçle açılır (yeniden tıklanınca kalkar).
    private func tileButton(_ filter: ConnectionFilter, @ViewBuilder _ content: () -> some View) -> some View {
        Button {
            if model.monitorFilters.contains(filter) { model.monitorFilters.remove(filter) } else { model.monitorFilters.insert(filter) }
        } label: {
            content()
                .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(model.monitorFilters.contains(filter) ? Color.accentColor : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    private func totalPill(_ text: String, outbound: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: outbound ? "arrow.up" : "arrow.down").font(.caption.weight(.bold))
            Text(text).font(.callout.monospacedDigit().weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background((outbound ? Theme.outbound : Theme.inbound).opacity(0.22), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel(settings.t(outbound ? .graphSent : .graphReceived) + " " + text)
    }

    private func topList(_ entries: [TrafficSummary.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if entries.isEmpty { Text(settings.t(.summaryNone)).font(.caption).foregroundStyle(.tertiary) }
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title).font(.callout).lineLimit(1)
                    Text(settings.t(.summaryEntryDetail, settings.bytes(entry.bytesIn), settings.bytes(entry.bytesOut))).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Birden çok bağlantı seçiliyken: sayılar, toplam trafik ve seçimdeki süreçler.
    @ViewBuilder
    private func multipleSelection(_ records: [ConnectionRecord]) -> some View {
        let processes = Dictionary(grouping: records, by: \.process.matchKey).values.compactMap(\.first).map(\.process)
        let bytesIn = records.reduce(Int64(0)) { $0 + $1.bytesIn }, bytesOut = records.reduce(Int64(0)) { $0 + $1.bytesOut }
        Label(settings.t(.monitorMultipleSelected, records.count), systemImage: "square.stack.3d.up")
            .font(.title3.weight(.semibold))
        Text(settings.t(.monitorMultipleProcesses, processes.count)).font(.caption).foregroundStyle(.secondary)
        HStack(spacing: 8) {
            totalPill(settings.bytes(bytesOut), outbound: true)
            totalPill(settings.bytes(bytesIn), outbound: false)
        }
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            StatTile(title: settings.t(.tileDenied), value: settings.integer(records.filter { $0.outcome == .denied }.count), systemImage: "xmark.octagon", tint: Theme.deny)
            StatTile(title: settings.t(.tileOpenConnections), value: settings.integer(records.filter(\.isOpen).count), systemImage: "point.3.connected.trianglepath.dotted", tint: Theme.inbound)
        }
        PanelCard(tint: Theme.outbound) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(processes.prefix(12), id: \.matchKey) { process in
                    HStack(spacing: 8) {
                        ProcessIcon(process: process, size: 18)
                        Text(model.processName(process)).font(.callout).lineLimit(1)
                    }
                }
            }
        }
    }

    /// Sürecin bu listedeki bağlantı geçmişi: kaç bağlantı, son izin ve son ret.
    @ViewBuilder
    private func processHistory(_ process: ProcessIdentity) -> some View {
        let all = model.connections.records.filter { $0.process.matchKey == process.matchKey }
        let lastAllowed = all.filter { $0.outcome == .allowed }.map(\.startedAt).max()
        let lastDenied = all.filter { $0.outcome == .denied }.map(\.startedAt).max()
        row(settings.t(.inspectorConnects), settings.integer(all.count))
        if let lastAllowed { row(settings.t(.inspectorLastAllowed), settings.date(lastAllowed)) }
        if let lastDenied { row(settings.t(.inspectorLastDenied), settings.date(lastDenied)) }
    }

    @ViewBuilder
    private func connectionDetails(_ record: ConnectionRecord) -> some View {
        HStack(spacing: 10) {
            ProcessIcon(process: record.process, size: 36)
            VStack(alignment: .leading) {
                Text(record.process.displayName).font(.headline)
                Text(record.remoteDisplay).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        }
        GroupBox(settings.t(.inspectorConnectionSection)) {
            VStack(alignment: .leading, spacing: 6) {
                row(settings.t(.columnState), settings.t(record.outcome == .denied ? .stateDenied : record.outcome == .pending ? .statePending : record.isOpen ? .stateOpen : .stateClosed))
                row(settings.t(.inspectorDirection), settings.t(record.direction == .outgoing ? .directionOutgoing : record.direction == .incoming ? .directionIncoming : .directionAny))
                if let host = record.remoteHost { filterRow(settings.t(.inspectorHostname), host, query: "host:" + host) }
                filterRow(settings.t(.inspectorAddress), record.remoteAddress, query: "ip:" + record.remoteAddress)
                if let kind = model.addressKindText(for: record.remoteAddress) { row(settings.t(.inspectorAddressKind), kind) }
                if let code = model.countryCode(for: record.remoteAddress) { filterRow(settings.t(.inspectorCountry), Countries.flag(code) + " " + model.countryName(code), query: "country:" + code) }
                if let place = model.place(for: record.remoteAddress), !place.city.isEmpty {
                    row(settings.t(.inspectorCity), place.region.isEmpty ? place.city : place.city + ", " + place.region)
                }
                if let organization = model.organization(for: record.remoteAddress) { row(settings.t(.inspectorOrganization), organization.label) }
                if record.remoteHost == nil, let name = model.reverseName(for: record.remoteAddress) { row(settings.t(.inspectorReverseDNS), name) }
                if let port = record.remotePort { filterRow(settings.t(.columnPort), String(port), query: "port:" + String(port)) } else { row(settings.t(.columnPort), "–") }
                if let local = record.localAddress, let endpoint = record.localEndpoint { filterRow(settings.t(.inspectorLocalAddress), endpoint, query: "local:" + local) }
                if let service = model.serviceName(for: record) { row(settings.t(.inspectorService), service) }
                if let category = model.serviceCategory(for: record) { row(settings.t(.inspectorCategory), model.categoryTitle(category)) }
                if let interface = model.interfaceTitle(for: record.remoteAddress) { row(settings.t(.inspectorInterface), interface) }
                if !IPAddress.isBroadcastOrMulticast(record.remoteAddress) { latencyRow(record.remoteAddress) }
                HStack {
                    Spacer()
                    Button(settings.t(.captureAction), systemImage: "record.circle") { model.captureTraffic(for: record) }
                        .controlSize(.small)
                        .disabled(model.captureRunning || PacketCapture.filter(address: record.remoteAddress, port: record.remotePort) == nil)
                        .help(settings.t(.captureHelp))
                }
                filterRow(settings.t(.columnProtocol), record.ipProtocol.shortName, query: "proto:" + record.ipProtocol.shortName)
                if let state = record.tcpState { filterRow(settings.t(.inspectorTCPState), state, query: "state:" + state) }
                row(settings.t(.columnSent), settings.bytes(record.bytesOut))
                row(settings.t(.columnReceived), settings.bytes(record.bytesIn))
                if record.packetsIn > 0 || record.packetsOut > 0 {
                    row(settings.t(.inspectorPackets), settings.t(.packetsSentReceived, settings.integer(Int(clamping: record.packetsOut)), settings.integer(Int(clamping: record.packetsIn))))
                }
                row(settings.t(.inspectorStarted), settings.date(record.startedAt))
                if let ended = record.endedAt { row(settings.t(.inspectorEnded), settings.date(ended)) }
                row(settings.t(.inspectorPID), String(record.pid))
                processHistory(record.process)
                if record.isOpen, let parent = model.parentProcessText(pid: record.pid) { row(settings.t(.inspectorParent), parent) }
                if record.isOpen, let arguments = model.processArgumentsText(pid: record.pid) { row(settings.t(.inspectorArguments), arguments) }
                ForEach(model.launchJobRows(for: record.process.path)) { job in row(settings.t(.inspectorLaunchJob), job.text).help(job.help) }
                if let owner = model.systemExtensionRow(for: record.process) { row(settings.t(.inspectorSystemExtension), owner.text).help(owner.help) }
                if let via = record.via { row(settings.t(.inspectorVia), model.processName(via)) }
                if let user = record.user { row(settings.t(.inspectorUser), user) }
                if let problem = model.signatureProblem(of: record.process) {
                    Text(model.problemText(problem)).font(.caption).foregroundStyle(problem.isIssue ? Theme.caution : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if record.isOpen, let libraries = model.invalidatingLibraries(pid: record.pid, process: record.process) {
                        Text(libraries).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(Array(AlertWarning.warnings(processPath: record.process.path, host: record.remoteHost, address: record.remoteAddress, process: record.process).enumerated()), id: \.offset) { _, warning in
                    Text(model.warningText(warning)).font(.caption).foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let policy = model.accessPolicy(for: record.process) {
            GroupBox(settings.t(.iapTitle)) {
                AccessPolicyView(policy: policy, connections: model.accessPolicyDescriptions(for: Insights.flow(for: record), policy: policy))
            }
        }
        GroupBox(settings.t(.inspectorProcessSection)) {
            VStack(alignment: .leading, spacing: 6) {
                row(settings.t(.inspectorPath), record.process.path)
                if let bundle = record.process.bundleIdentifier { row(settings.t(.inspectorBundleID), bundle) }
                if let codeID = record.process.codeID { row(settings.t(.inspectorCodeID), codeID) }
                if let team = record.process.teamIdentifier { row(settings.t(.inspectorTeam), team) }
                if let developer = model.developerName(for: record.process) { row(settings.t(.inspectorDeveloper), developer) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        let matching = model.matchingRules(for: record)
        GroupBox(settings.t(.inspectorMatchingRules)) {
            VStack(alignment: .leading, spacing: 6) {
                if matching.isEmpty { Text(settings.t(.inspectorNoMatchingRules)).font(.caption).foregroundStyle(.tertiary) }
                // Kural zinciri: öncelik sırasıyla; ilk satır karar verir. Sonda çalışma kipinin varsayılan kararı.
                ForEach(matching) { rule in
                    Menu {
                        Button(settings.t(.ruleShowInList)) {
                            model.selectedSection = .allRules
                            model.selectedRuleIDs = [rule.id]
                            model.presentMainWindow()
                        }
                        Button(settings.t(.menuEditRule)) { model.beginEditing(rule) }.disabled(rule.isLocked)
                        Button(settings.t(rule.isPriority ? .ruleRemovePriority : .ruleMakePriority)) { model.setPriority(!rule.isPriority, for: [rule.id]) }
                            .disabled(rule.isLocked)
                        Button(settings.t(rule.isEnabled ? .ruleDisable : .ruleEnable)) { model.setEnabled(!rule.isEnabled, for: [rule.id]) }
                        Divider()
                        Button(settings.t(.buttonDelete), role: .destructive) { model.requestDelete([rule.id]) }.disabled(rule.isLocked)
                    } label: {
                        Label(model.processName(rule.process) + ": " + model.ruleSummary(rule), systemImage: Theme.symbol(for: rule.action))
                            .font(.caption)
                            .lineLimit(2)
                            .foregroundStyle(rule.id == matching.first?.id ? Color.primary : Color.secondary)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                }
                Label(settings.t(.inspectorDefaultRule, settings.t(settings.operationMode == .alert ? .modeAlert : settings.operationMode == .silentAllow ? .modeSilentAllow : .modeSilentDeny)), systemImage: "arrow.turn.down.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack {
            Button(settings.t(.ruleAllow)) { model.createRule(from: record, action: .allow, scope: .domain) }
            Button(settings.t(.ruleDeny)) { model.createRule(from: record, action: .deny, scope: .domain) }
            if record.via != nil || record.user != nil {
                Button(settings.t(.monitorRuleForHelper)) { model.beginHelperRule(from: record) }
            }
        }
        .buttonStyle(.glass)
        .controlSize(.small)
    }

    private func latencyRow(_ address: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(settings.t(.inspectorLatency)).font(.caption).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
            switch model.latencies[address] {
            case .measuring: ProgressRing(size: 12)
            case .measured(let milliseconds): Text(settings.t(.latencyMilliseconds, milliseconds)).font(.caption.monospacedDigit())
            case .failed: Text(settings.t(.latencyFailed)).font(.caption).foregroundStyle(.secondary)
            case nil: EmptyView()
            }
            Button(settings.t(.latencyMeasure)) { model.measureLatency(address) }
                .buttonStyle(.link)
                .font(.caption)
                .disabled(model.latencies[address] == .measuring)
                .help(settings.t(.latencyHelp))
        }
    }

    /// Tıklanınca izleyiciyi bu değere süzen satır (değer bağlantı gibi görünür).
    private func filterRow(_ title: String, _ value: String, query: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
            Button(value) { model.monitorSearchText = query }
                .buttonStyle(.link)
                .font(.caption)
                .lineLimit(3)
                .truncationMode(.middle)
                .help(settings.t(.monitorFilterBy, query))
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
            Text(value).font(.caption).textSelection(.enabled).lineLimit(3).truncationMode(.middle)
        }
    }
}

extension TimeRange {
    /// Kenar çubuğundaki kısa etiket ("10 dk").
    var shortTitleKey: LKey {
        switch self {
        case .lastTwoMinutes: .rangeShortTwoMinutes
        case .lastTenMinutes: .rangeShortTenMinutes
        case .lastHour: .rangeShortHour
        case .lastFiveHours: .rangeShortFiveHours
        case .lastDay: .rangeShortDay
        case .lastThreeDays: .rangeShortThreeDays
        case .lastWeek: .rangeShortWeek
        case .lastMonth: .rangeShortMonth
        case .all: .rangeAll
        }
    }

    var titleKey: LKey {
        switch self {
        case .lastTwoMinutes: .rangeTwoMinutes
        case .lastTenMinutes: .rangeTenMinutes
        case .lastHour: .rangeHour
        case .lastFiveHours: .rangeFiveHours
        case .lastDay: .rangeDay
        case .lastThreeDays: .rangeThreeDays
        case .lastWeek: .rangeWeek
        case .lastMonth: .rangeMonth
        case .all: .rangeAll
        }
    }
}

/// Süreç satırındaki izin/ret düğmeleri: sürecin "her bağlantı" kuralını gösterir ve değiştirir (yoksa boş).
struct ProcessRuleControl: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let process: ProcessIdentity

    /// Bu sürecin "her yere giden" kuralları (etkin profilde geçerli olanlar): kullanıcının kendi kuralları ve herkesin
    /// kuralları; başka bir hesabın ya da sistem hesaplarının kuralı bu kullanıcının bağlantılarına uymaz, gösterilmez.
    /// Kullanıcının kendi kuralı önce, sonra açık olan. `ownOnly`: yalnızca kullanıcının kendi kuralları.
    static func blanketRules(in rules: [Rule], for process: ProcessIdentity, activeProfileID: UUID?, currentUser: String, ownOnly: Bool = false) -> [Rule] {
        rules.filter { rule in
            rule.process.matchKey == process.matchKey && rule.process.codeHash == process.codeHash && rule.remote == .any
                && rule.ports == .any && rule.localPorts == .any && rule.ipProtocol == .any && rule.direction == .outgoing
                && (rule.profileID == nil || rule.profileID == activeProfileID)
                && (rule.user == currentUser || (!ownOnly && rule.user == nil))
        }
        .sorted { ($0.user != nil ? 1 : 0, $0.isEnabled ? 1 : 0) > ($1.user != nil ? 1 : 0, $1.isEnabled ? 1 : 0) }
    }

    /// Düğmelerin değiştirdiği kurallar: yönetici kimliği gerekiyorsa yalnızca kullanıcının kendi kuralları (herkesin
    /// kuralı yerine kullanıcının kendi kuralı oluşur ya da değişir), gerekmiyorsa gösterilenlerin hepsi.
    private func blanketRules(ownOnly: Bool) -> [Rule] {
        Self.blanketRules(in: model.rules, for: process, activeProfileID: model.activeProfileID, currentUser: model.currentUserName, ownOnly: ownOnly)
    }

    var body: some View {
        let current = blanketRules(ownOnly: false).first { $0.isEnabled }
        HStack(spacing: 2) {
            button(.deny, active: current?.action == .deny, symbol: "xmark", tint: .red)
            button(.allow, active: current?.action == .allow, symbol: "checkmark", tint: .blue)
        }
        .padding(2)
        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
    }

    private func button(_ action: RuleAction, active: Bool, symbol: String, tint: Color) -> some View {
        Button {
            toggle(action)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 16, height: 14)
                .background(active ? tint : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(active ? Color.white : Color.secondary)
        }
        .buttonStyle(.plain)
        .help(settings.t(action == .allow ? .monitorAllowProcess : .monitorDenyProcess))
        .accessibilityLabel(settings.t(action == .allow ? .monitorAllowProcess : .monitorDenyProcess))
    }

    /// Aynı karara ikinci tıklama kuralı kaldırır; farklı karar kuralı değiştirir; kural yoksa oluşturur.
    private func toggle(_ action: RuleAction) {
        guard model.requireEditing() else { return }
        let ownOnly = model.requiresAdministratorForGlobalRules
        let blanketRules = blanketRules(ownOnly: ownOnly)
        if let rule = blanketRules.first(where: \.isEnabled) {
            if rule.action == action {
                model.delete([rule.id])
            } else {
                model.setAction(action, for: [rule.id])
            }
            return
        }
        // Kapalı aynı kural varsa yenisi eklenmez; o açılır.
        if let disabled = blanketRules.first {
            model.enable(disabled.id, action: action)
            return
        }
        var rule = Rule(process: process, action: action, direction: .outgoing, remote: .any, isApproved: !settings.markNewRulesUnapproved, origin: .monitor)
        if ownOnly { rule.user = model.currentUserName }
        model.rules.append(rule)
        model.documentChanged()
        model.showToast(settings.t(.toastRuleCreated, process.displayName))
    }
}

/// İzleyicinin sol sütunundaki grup kartı: simge (süreç simgesi, bayrak ya da sunucu), ad, bağlantı sayısı, gönderilen/alınan
/// (renkli metin; kırpılmaz), reddedilen sayısı, süreçlerde izin-ret anahtarı ve etkinlik noktası.
struct GroupCardRow: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let group: AppModel.MonitorGroup
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(group.title).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Circle().fill(group.isActive ? Theme.allow : Color.clear).frame(width: 6, height: 6).accessibilityHidden(true)
                }
                HStack(spacing: 8) {
                    Chip(text: settings.integer(group.records.count), systemImage: "point.3.connected.trianglepath.dotted")
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right").font(.caption2.weight(.bold))
                        Text(settings.bytes(group.bytesOut))
                    }
                    .foregroundStyle(Theme.outbound)
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.left").font(.caption2.weight(.bold))
                        Text(settings.bytes(group.bytesIn))
                    }
                    .foregroundStyle(Theme.inbound)
                    if group.deniedCount > 0 {
                        Chip(text: settings.integer(group.deniedCount), systemImage: "xmark.octagon", tint: Theme.deny)
                    } else if group.shadowDeniedCount > 0 {
                        Chip(text: settings.integer(group.shadowDeniedCount), systemImage: "xmark.circle", tint: Theme.shadow)
                    }
                }
                .font(.caption.monospacedDigit())
                .lineLimit(1)
            }
            // Kalan genişliğin tümü metne verilir (araya `Spacer` konursa yığın genişliği ikisi arasında bölüştürür ve
            // yer varken de kısaltır); yalnızca sütun gerçekten darsa sayılar kısalır, düğmeler kartın dışına taşmaz.
            .frame(maxWidth: .infinity, alignment: .leading)
            if let process = group.process {
                ProcessRuleControl(process: process)
                    .fixedSize()
            }
        }
        .selectableCard(selected)
    }

    @ViewBuilder
    private var icon: some View {
        if let process = group.process {
            ProcessIcon(process: process, size: 28)
        } else if let country = group.country {
            Text(Countries.flag(country)).font(.system(size: 20)).frame(width: 28, height: 28)
        } else {
            Image(systemName: group.category?.systemImage ?? (settings.monitorGrouping == .category ? "questionmark.square.dashed" : "server.rack"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.inbound)
                .frame(width: 28, height: 28)
                .background(Theme.inbound.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

/// Süreç sütununun başlığı: gruplama/sıralama/yerel ağ/üstte tut seçenekleri menüsü ve kısa zaman aralığı menüsü.
/// (Arama araç çubuğundadır.)
struct MonitorSidebarHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        HStack(spacing: 8) {
            Menu {
                Picker(settings.t(.monitorGroupBy), systemImage: "rectangle.3.group", selection: $settings.monitorGrouping) {
                    ForEach(MonitorGrouping.allCases) { grouping in
                        Label(settings.t(grouping.titleKey), systemImage: grouping.systemImage).tag(grouping)
                    }
                }
                .pickerStyle(.menu)
                Picker(settings.t(.monitorSortBy), systemImage: "arrow.up.arrow.down", selection: $settings.monitorSorting) {
                    ForEach(MonitorSorting.allCases) { sorting in
                        Label(settings.t(sorting.titleKey), systemImage: sorting.systemImage).tag(sorting)
                    }
                }
                .pickerStyle(.menu)
                Toggle(settings.t(.monitorAutoSortLabel), systemImage: "wand.and.stars", isOn: $settings.monitorAutoSort)
                Divider()
                Toggle(settings.t(.monitorShowLocal), systemImage: "network", isOn: $settings.monitorIncludeLocal)
                Toggle(settings.t(.monitorFloatOnTop), systemImage: "macwindow.on.rectangle", isOn: $settings.monitorFloatOnTop)
                Toggle(settings.t(.monitorShowHidden), systemImage: "eye", isOn: $settings.monitorShowHidden)
                    .disabled(settings.monitorHiddenProcesses.isEmpty)
                Divider()
                Toggle(settings.t(.monitorTreeView), systemImage: "list.bullet.indent", isOn: $settings.monitorTreeView)
                if settings.monitorTreeView {
                    Button(settings.t(.monitorExpandAll)) { model.collapsedBranches.removeAll() }
                    Button(settings.t(.monitorCollapseAll)) { model.collapsedBranches = Set(model.allNodeIDs(model.connectionNodes(settings.monitorTreeShape))) }
                    Picker(settings.t(.treeShape), selection: $settings.monitorTreeShape) {
                        ForEach(MonitorTreeShape.allCases) { shape in Text(settings.t(shape.titleKey)).tag(shape) }
                    }
                }
                Picker(settings.t(.rowMeter), selection: $settings.monitorRowMeter) {
                    ForEach(RowMeterStyle.allCases) { style in Text(settings.t(style.titleKey)).tag(style) }
                }
                Toggle(settings.t(.monitorAllowedOnly), systemImage: "checkmark.circle", isOn: Binding(
                    get: { model.monitorFilters.contains(.allowed) }, set: { _ in model.toggleMonitorFilter(.allowed) }
                ))
                Toggle(settings.t(.monitorShowOtherUsers), systemImage: "person.2", isOn: $settings.monitorShowOtherUsers)
                Toggle(settings.t(.monitorShowNetworkExtensions), systemImage: "puzzlepiece.extension", isOn: $settings.monitorShowNetworkExtensions)
                Toggle(settings.t(.monitorFavoritesOnly), systemImage: "star", isOn: Binding(get: { model.monitorFavoritesOnly }, set: { model.monitorFavoritesOnly = $0 }))
                Toggle(settings.t(.monitorFlaggedOnly), systemImage: "flag", isOn: Binding(get: { model.monitorFlaggedOnly }, set: { model.monitorFlaggedOnly = $0 }))
            } label: {
                Label(settings.t(.monitorOptions), systemImage: "slider.horizontal.3")
            }
            .menuIndicator(.hidden)
            .help(settings.t(.monitorOptions))
            .accessibilityLabel(settings.t(.monitorOptions))
            .accessibilityIdentifier("paravan.monitor.options")
            // Etkin gruplama ve sıralama kapsül olarak okunur.
            Chip(text: settings.t(settings.monitorGrouping.titleKey), systemImage: settings.monitorGrouping.systemImage, tint: Theme.outbound)
            if !settings.monitorHiddenProcesses.isEmpty, !settings.monitorShowHidden {
                Chip(text: settings.t(.monitorHiddenCount, settings.monitorHiddenProcesses.count), systemImage: "eye.slash", tint: .secondary)
                    .help(settings.t(.settingsHiddenNote))
            }
            Spacer(minLength: 4)
            Menu {
                Picker(settings.t(.monitorTimeRange), selection: $settings.monitorTimeRange) {
                    ForEach(TimeRange.allCases) { range in Text(settings.t(range.titleKey)).tag(range) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(settings.t(settings.monitorTimeRange.shortTitleKey), systemImage: "clock")
            }
            .menuIndicator(.hidden)
            .help(settings.t(.monitorTimeRange))
            .accessibilityLabel(settings.t(.monitorTimeRange))
            .accessibilityIdentifier("paravan.monitor.timeRange")
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .onChange(of: settings.monitorIncludeLocal) { model.pushConfiguration() }
    }
}

/// Pencereyi bulup "üstte tut" düzeyini uygular (SwiftUI penceresine NSWindow üzerinden erişim).
struct WindowLevelAccessor: NSViewRepresentable {
    let floating: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            view.window?.level = floating ? .floating : .normal
        }
    }
}

/// Bağlantı satırı: solda karar şeridi, süreç simgesi, hedef ve ülke, bağlantı noktası, ikili bayt çubuğu, zaman.
struct ConnectionRow: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let record: ConnectionRecord
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(stripe)
                .frame(width: 4, height: 30)
                .accessibilityLabel(stateText)
            ProcessIcon(process: record.process, size: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if model.isFavorite(record) {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow).accessibilityHidden(true)
                    }
                    Text(record.process.displayName).font(.callout.weight(.medium)).lineLimit(1)
                    Image(systemName: record.direction == .incoming ? "arrow.down.left" : "arrow.up.right").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    Text(record.remoteDisplay).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                HStack(spacing: 4) {
                    if let location = model.mapLocation(for: record.remoteAddress) {
                        Chip(text: Countries.flag(location.country) + " " + model.mapTitle(location))
                    }
                    if let port = record.remotePort {
                        Chip(text: "\(record.ipProtocol.shortName) \(port)" + (model.serviceName(for: record).map { " " + $0 } ?? ""), systemImage: model.serviceCategory(for: record)?.systemImage ?? "number")
                    }
                    if let organization = model.organization(for: record.remoteAddress) {
                        Chip(text: organization.name, systemImage: "building.2")
                    }
                    if record.process.isSimulator {
                        Chip(text: settings.t(.chipSimulator), systemImage: "iphone")
                    } else if record.process.isNetworkExtension {
                        Chip(text: settings.t(.chipNetworkExtension), systemImage: "puzzlepiece.extension")
                    } else if record.process.isAppExtension {
                        Chip(text: settings.t(.chipAppExtension), systemImage: "puzzlepiece")
                    }
                    if let list = model.flaggingList(for: record) {
                        Chip(text: settings.t(.monitorFlagged, list.name), systemImage: "flag.fill", tint: Theme.deny)
                    }
                    if model.accessPolicy(for: record.process) != nil {
                        Image(systemName: "text.bubble").font(.caption2).foregroundStyle(.secondary)
                            .help(settings.t(.iapTitle)).accessibilityLabel(settings.t(.iapTitle))
                    }
                    if record.remoteHost != nil {
                        Chip(text: record.remoteAddress)
                    }
                    if record.shadowOutcome == .denied, record.outcome != .denied {
                        Chip(text: settings.t(.tileShadowDenied), systemImage: "xmark.circle", tint: Theme.shadow)
                    }
                }
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 4) {
                meter
                    .font(.caption.monospacedDigit())
                Text(settings.date(record.startedAt)).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 150, alignment: .trailing)
            RowRuleButton(record: record)
        }
        .selectableCard(selected)
        // Yeni reddedilen bağlantı birkaç saniye kırmızı vurgulanır.
        .background(Theme.deny.opacity(isFreshDenial ? 0.22 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .animation(.easeOut(duration: 0.6), value: isFreshDenial)
    }

    private var isFreshDenial: Bool {
        record.outcome == .denied && Date().timeIntervalSince(record.startedAt) < 3
    }

    @ViewBuilder
    private var meter: some View {
        switch settings.monitorRowMeter {
        case .sentReceived:
            HStack(spacing: 6) {
                Text(settings.bytes(record.bytesOut)).foregroundStyle(Theme.outbound)
                Text(settings.bytes(record.bytesIn)).foregroundStyle(Theme.inbound)
            }
        case .total:
            Text(settings.bytes(record.bytesIn + record.bytesOut))
        case .bar:
            HStack(spacing: 6) {
                let total = record.bytesIn + record.bytesOut
                DualBar(sent: record.bytesOut, received: record.bytesIn, peak: total > 0 ? Int64(Double(total) / max(0.05, AppModel.meterFraction(Double(total)))) : 1)
                    .frame(width: 60)
                Text(settings.bytes(total))
            }
        }
    }

    private var stripe: Color {
        if record.outcome == .denied { return Theme.deny }
        if record.outcome == .pending { return Theme.caution }
        if record.shadowOutcome == .denied { return Theme.shadow }
        return record.isOpen ? Theme.allow : Theme.allow.opacity(0.35)
    }

    private var stateText: String {
        if record.outcome == .denied { return settings.t(.stateDenied) }
        if record.outcome == .pending { return settings.t(.statePending) }
        if record.shadowOutcome == .denied { return settings.t(.stateShadowDenied) }
        return settings.t(record.isOpen ? .stateOpen : .stateClosed)
    }
}

/// Süzgeç çubuğu: reddedilen / gölge ret / onaysız / gelen / giden / açık / "şimdiden itibaren" kapsülleri, sıfırlama ve
/// "görünen / aralıktaki" sayısı. Süzgeçler liste, grafik ve haritaya birlikte uygulanır.
struct MonitorFilterBar: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let visible = model.visibleConnections.count
        let total = model.rangeConnectionCount
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .foregroundStyle(model.hasMonitorFilters ? Theme.outbound : Color.secondary)
                .accessibilityHidden(true)
            FlowLayout(spacing: 6) {
                chip(.denied, key: .filterDenied, symbol: "xmark.octagon", tint: Theme.deny)
                if model.monitorMode == .sampling {
                    chip(.shadowDenied, key: .filterShadowDenied, symbol: "xmark.circle", tint: Theme.shadow)
                }
                chip(.unconfirmed, key: .filterUnconfirmed, symbol: "questionmark.circle", tint: Theme.caution)
                chip(.incoming, key: .filterIncoming, symbol: "arrow.down.left", tint: Theme.inbound)
                chip(.outgoing, key: .filterOutgoing, symbol: "arrow.up.right", tint: Theme.outbound)
                chip(.active, key: .filterActive, symbol: "dot.radiowaves.left.and.right", tint: Theme.allow)
                ToggleChip(
                    title: model.monitorSince.map { settings.t(.filterSinceTime, settings.time($0)) } ?? settings.t(.filterSinceNow),
                    systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90", tint: .secondary, isOn: model.monitorSince != nil
                ) {
                    model.toggleMonitorSinceNow()
                }
                .help(settings.t(.filterSinceNow))
            }
            Spacer(minLength: 8)
            SearchScopeMenu(text: Binding(get: { model.monitorSearchText }, set: { model.monitorSearchText = $0 }), scopes: SearchScopeMenu.monitorScopes)
            if model.hasMonitorFilters {
                Button {
                    model.resetMonitorFilters()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(settings.t(.filterReset))
                .accessibilityLabel(settings.t(.filterReset))
            }
            Text(settings.t(.filterCount, settings.integer(visible), settings.integer(total)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(settings.t(.filterBarLabel))
        .accessibilityIdentifier("paravan.monitor.filters")
    }

    private func chip(_ filter: ConnectionFilter, key: LKey, symbol: String, tint: Color) -> some View {
        ToggleChip(title: settings.t(key), systemImage: symbol, tint: tint, isOn: model.monitorFilters.contains(filter)) {
            model.toggleMonitorFilter(filter)
        }
        .accessibilityIdentifier("paravan.monitor.filter." + filter.rawValue)
    }
}

/// Satırın kural düğmesi: bu bağlantıya uyan kuralın durumunu gösterir; menüden izin, ret ya da kuralı gösterme.
struct RowRuleButton: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let record: ConnectionRecord

    var body: some View {
        let state = model.rowRuleState(record)
        Menu {
            Button(settings.t(.ruleAllow) + " · " + record.domain) { model.createRule(from: record, action: .allow, scope: record.remoteHost == nil ? .address : .domain) }
            Button(settings.t(.ruleDeny) + " · " + record.domain) { model.createRule(from: record, action: .deny, scope: record.remoteHost == nil ? .address : .domain) }
            switch state {
            case .allowed(let id), .denied(let id), .conflict(let id):
                Divider()
                Button(settings.t(.ccShowRules)) {
                    model.selectedSection = .allRules
                    model.selectedRuleIDs = [id]
                    model.presentMainWindow()
                }
            default: EmptyView()
            }
        } label: {
            Image(systemName: symbol(state))
                .foregroundStyle(tint(state))
                .symbolEffect(.pulse, isActive: state == .pending)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help(state))
        .accessibilityLabel(help(state))
    }

    private func symbol(_ state: RowRuleState) -> String {
        switch state {
        case .allowed: "checkmark.circle.fill"
        case .denied: "xmark.circle.fill"
        case .noRule: "questionmark.circle"
        case .pending: "hourglass.circle.fill"
        case .identityProblem: "exclamationmark.shield.fill"
        case .conflict: "exclamationmark.arrow.triangle.2.circlepath"
        }
    }

    private func tint(_ state: RowRuleState) -> Color {
        switch state {
        case .allowed: Theme.allow
        case .denied: Theme.deny
        case .noRule: .secondary
        case .pending, .identityProblem, .conflict: Theme.caution
        }
    }

    private func help(_ state: RowRuleState) -> String {
        switch state {
        case .allowed: settings.t(.rowRuleAllowed)
        case .denied: settings.t(.rowRuleDenied)
        case .noRule: settings.t(.rowRuleNone)
        case .pending: settings.t(.statePending)
        case .identityProblem: settings.t(.rowRuleIdentity)
        case .conflict: settings.t(.rowRuleConflict)
        }
    }
}

/// Ağacın bir düğümü: başlık (sayı, ret, trafik ve dalın kural durumu) ve altında alt düğümler ya da bağlantılar.
struct ConnectionTreeNode: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let node: ConnectionNode
    let selection: Set<ConnectionRecord.ID>

    var body: some View {
        DisclosureGroup(isExpanded: Binding(
            get: { !model.collapsedBranches.contains(node.id) },
            set: { open in if open { model.collapsedBranches.remove(node.id) } else { model.collapsedBranches.insert(node.id) } }
        )) {
            if node.children.isEmpty {
                ForEach(node.records) { record in
                    ConnectionRow(record: record, selected: selection.contains(record.id))
                        .tag(record.id)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
                        .listRowBackground(Color.clear)
                }
            } else {
                ForEach(node.children) { child in ConnectionTreeNode(node: child, selection: selection) }
            }
        } label: {
            HStack(spacing: 6) {
                if let process = node.process {
                    ProcessIcon(process: process, size: 16)
                } else {
                    Image(systemName: node.symbol).font(.caption).foregroundStyle(.secondary)
                }
                Text(node.title).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Text(settings.t(.devicesConnections, node.records.count)).font(.caption).foregroundStyle(.secondary)
                if node.denied > 0 { Chip(text: String(node.denied), systemImage: "xmark.octagon", tint: Theme.deny) }
                Spacer()
                Text(settings.bytes(node.bytes)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                branchState
            }
        }
    }

    @ViewBuilder
    private var branchState: some View {
        let state = BranchRuleState.combine(node.records.prefix(200).map(model.rowRuleState))
        switch state {
        case .allowed: icon("checkmark.circle.fill", Theme.allow, .rowRuleAllowed)
        case .denied: icon("xmark.circle.fill", Theme.deny, .rowRuleDenied)
        case .mixed: icon("circle.lefthalf.filled", Theme.caution, .branchMixed)
        case .partial: icon("circle.dashed", .secondary, .branchPartial)
        case .none: EmptyView()
        }
    }

    private func icon(_ symbol: String, _ tint: Color, _ key: LKey) -> some View {
        Image(systemName: symbol).foregroundStyle(tint).help(settings.t(key)).accessibilityLabel(settings.t(key))
    }
}
