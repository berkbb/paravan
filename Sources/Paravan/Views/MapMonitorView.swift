// SPDX-License-Identifier: GPL-3.0-only
import MapKit
import ParavanCore
import SwiftUI

/// Harita görünümü: konumumdan bağlantıların gittiği yerlere kavisli hatlar. Yer, isteğe bağlı şehir veritabanı açıksa
/// şehir, yoksa ülke merkezidir. Açık bağlantıların hattı boyunca ışık noktaları akar (giden: bana doğru değil, hedefe;
/// gelen: hedeften bana), yeni görülen düğümler halkayla dalgalanır. Düğüm boyutu trafiğine göredir.
struct MapMonitorView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var position: MapCameraPosition = .automatic
    @State private var selectedNode: String?
    /// Görünen boylam genişliği (derece): uzaklaştırınca yakın yerler kümelenir.
    @State private var span: Double = 360

    /// Harita düğümü: yer, toplam baytlar, bağlantı sayısı, reddedilen sayısı, açık/yeni durumu.
    struct Node: Identifiable {
        let id: String
        let location: MapLocation
        var bytes: Int64 = 0
        var connections = 0
        var denied = 0
        var active = false
        var incoming = false
        var recent = false
        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude) }
    }

    /// Hat boyunca akan ışık noktası.
    struct Pulse: Identifiable {
        let id: String
        let coordinate: CLLocationCoordinate2D
        let incoming: Bool
    }

    static let pulsePeriod: TimeInterval = 2.6
    static let maxPulses = 40
    static let recentWindow: TimeInterval = 12

    var body: some View {
        let home = CLLocationCoordinate2D(latitude: model.homeCoordinate.latitude, longitude: model.homeCoordinate.longitude)
        // Düğümler ve harita içeriği saniyede bir yeniden hesaplanır. Işık noktaları haritanın içinde değil, üstündeki
        // bir Canvas'ta 12 kare/sn çizilir: harita (hatlar, işaretler, kümeler) her karede yeniden kurulmaz.
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            let nodes = nodes(now: tick.date)
            ZStack(alignment: .bottomLeading) {
                map(nodes: nodes, home: home)
                legend(nodes: nodes)
            }
            .overlay(alignment: .topTrailing) {
                // Seçili yer: hangi uygulama oraya neyle bağlanıyor.
                if let selected = selectedNode, let node = nodes.first(where: { $0.id == selected }) {
                    MapRouteDetail(node: node) { selectedNode = nil }
                        .padding(12)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3), value: selectedNode)
        }
        .overlay {
            if model.geoDatabase?.isEmpty ?? true {
                ContentUnavailableView {
                    Label(settings.t(.mapNoDataTitle), systemImage: "globe.badge.chevron.backward")
                } description: {
                    Text(settings.t(model.geoLoading ? .mapLoading : .mapNoDataMessage))
                } actions: {
                    if !model.geoLoading {
                        Button(settings.t(.settingsGeoCheck)) { Task { await model.updateGeoDatabase() } }
                            .disabled(model.geoUpdating)
                    }
                }
                .background(.regularMaterial)
            }
        }
        .accessibilityIdentifier("paravan.monitor.map")
    }

    private func map(nodes: [Node], home: CLLocationCoordinate2D) -> some View {
        MapLayer(nodes: nodes, home: home, filterKeys: model.mapFilterKeys, position: $position, span: $span, selectedNode: $selectedNode)
            .equatable()
    }

    /// Ekrandaki hat: kavis noktaları ve düğüm işaretinin merkezi.
    struct Route {
        let id: String
        let points: [CGPoint]
        let marker: CGPoint
        let radius: CGFloat
    }

    /// Önce düğüm işaretleri (yarıçap + 4 pt), sonra hatlar (`tolerance` pt) denenir; en yakını kazanır. Haritanın
    /// 180. boylamdan sarılmasıyla oluşan ekran boyu sıçramalar hat sayılmaz.
    static func hitTest(_ point: CGPoint, routes: [Route], tolerance: CGFloat = 8) -> String? {
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        if let marker = routes.map({ ($0.id, distance(point, $0.marker) - $0.radius) }).filter({ $0.1 <= 4 }).min(by: { $0.1 < $1.1 }) {
            return marker.0
        }
        var best: (id: String, distance: CGFloat)?
        for route in routes {
            for (a, b) in zip(route.points, route.points.dropFirst()) where distance(a, b) < 400 {
                let d = segmentDistance(point, a, b)
                if d <= tolerance, d < (best?.distance ?? .infinity) { best = (route.id, d) }
            }
        }
        return best?.id
    }

    static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// Görünen bağlantılar yere göre toplanır.
    private func nodes(now: Date) -> [Node] {
        var table: [String: Node] = [:]
        let recentCutoff = now.addingTimeInterval(-Self.recentWindow)
        for record in model.visibleConnections(applyingMapFilter: false) {
            guard let location = model.mapLocation(for: record.remoteAddress) else { continue }
            var node = table[location.key] ?? Node(id: location.key, location: location)
            node.bytes += record.totalBytes
            node.connections += 1
            if record.outcome == .denied { node.denied += 1 }
            if record.isOpen { node.active = true }
            if record.direction == .incoming { node.incoming = true }
            if record.startedAt >= recentCutoff { node.recent = true }
            table[location.key] = node
        }
        return table.values.sorted { $0.bytes > $1.bytes }
    }

    /// Açık bağlantısı olan en yoğun düğümler için hat üzerindeki anlık nokta; her düğüm farklı evrede başlar.

    /// Büyük daire yaklaşımı: iki nokta arasında orta noktası kutuplara doğru kaydırılmış ikinci dereceden kavis.
    static func arc(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D, segments: Int = 24) -> [CLLocationCoordinate2D] {
        var points: [CLLocationCoordinate2D] = []
        var deltaLon = end.longitude - start.longitude
        if deltaLon > 180 { deltaLon -= 360 } else if deltaLon < -180 { deltaLon += 360 }
        let distance = (pow(end.latitude - start.latitude, 2) + pow(deltaLon, 2)).squareRoot()
        let bulge = min(25, distance * 0.18)
        let midLat = (start.latitude + end.latitude) / 2 + (start.latitude + end.latitude >= 0 ? bulge : -bulge)
        let midLon = start.longitude + deltaLon / 2
        for index in 0...segments {
            let t = Double(index) / Double(segments)
            let lat = pow(1 - t, 2) * start.latitude + 2 * (1 - t) * t * midLat + pow(t, 2) * end.latitude
            var lon = pow(1 - t, 2) * start.longitude + 2 * (1 - t) * t * midLon + pow(t, 2) * (start.longitude + deltaLon)
            if lon > 180 { lon -= 360 } else if lon < -180 { lon += 360 }
            points.append(CLLocationCoordinate2D(latitude: max(-85, min(85, lat)), longitude: lon))
        }
        return points
    }

    private func legend(nodes: [Node]) -> some View {
        let cities = model.usesCityData
        let activeCount = nodes.filter(\.active).count
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(settings.t(cities ? .mapLegendCities : .mapLegendTitle, nodes.count)).font(.caption.weight(.semibold))
                if activeCount > 0 {
                    Chip(text: settings.t(.mapLegendActive, activeCount), systemImage: "dot.radiowaves.left.and.right", tint: Theme.allow)
                }
            }
            if !model.mapFilterKeys.isEmpty {
                HStack(spacing: 6) {
                    Chip(text: settings.t(.mapFilterPlaces, model.mapFilterKeys.count), systemImage: "line.3.horizontal.decrease.circle", tint: Theme.outbound)
                    Button(settings.t(.filterReset)) { model.mapFilterKeys = [] }.buttonStyle(.link).font(.caption)
                }
            }
            if let selected = selectedNode, let node = nodes.first(where: { $0.id == selected }) {
                Text("\(Countries.flag(node.location.country)) \(model.mapTitle(node.location))").font(.caption)
                Text(settings.t(.mapNodeDetail, node.connections, settings.bytes(node.bytes), node.denied)).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(settings.t(cities ? .mapLegendHintCity : .mapLegendHint)).font(.caption2).foregroundStyle(.secondary)
                Text(settings.t(.mapMultiSelectHint)).font(.caption2).foregroundStyle(.secondary)
            }
            if !settings.mapManualLocation.isEmpty {
                Button(settings.t(.mapResetMyLocation)) { settings.mapManualLocation = [] }.buttonStyle(.link).font(.caption2)
            }
            if cities {
                // CC BY 4.0: veri sağlayıcısına atıf.
                Link(destination: CityDatabase.attributionURL) {
                    Text(CityDatabase.attributionText).font(.caption2).underline()
                }
                .foregroundStyle(.secondary)
                .accessibilityLabel(CityDatabase.attributionText)
            } else if let date = model.geoDatabase?.downloadedAt {
                Text(settings.t(.mapDataDate, settings.date(date))).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: 300, alignment: .leading)
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .padding(12)
    }
}

/// Düğüm işareti: trafiğe göre daire, bayrak; reddedilen varsa gül rengi; yeni düğümde dışa doğru dalgalanan halka,
/// açık bağlantıda yeşim kenar.
private struct NodeMarker: View {
    let node: MapMonitorView.Node
    let size: CGFloat
    var selected = false

    var body: some View {
        ZStack {
            // Yeni bağlantı: durağan bir hale. (Sonsuz tekrarlı dalga animasyonu her etkin işarette haritayı saniyede
            // 60 kare çizmeye zorluyordu.)
            if node.recent {
                Circle()
                    .fill((node.incoming ? Theme.inbound : Theme.outbound).opacity(0.22))
                    .frame(width: size * 2, height: size * 2)
                Circle()
                    .stroke((node.incoming ? Theme.inbound : Theme.outbound).opacity(0.7), lineWidth: 1.5)
                    .frame(width: size * 1.5, height: size * 1.5)
            }
            Circle()
                .fill(node.denied > 0 ? Theme.deny.opacity(0.9) : Color.white.opacity(0.92))
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(selected ? Color.accentColor : node.active ? Theme.allow : Color.clear, lineWidth: selected ? 3 : 2))
                .shadow(radius: selected ? 6 : 3)
            Text(Countries.flag(node.location.country)).font(.system(size: 11))
        }
        .accessibilityHidden(true)
    }
}

/// Büyük trafik grafiği: seçili zaman aralığının tamamı, saniye yerine aralığa uygun kovalarla.
struct ChartMonitorView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var dragStart: CGFloat?
    @State private var dragEnd: CGFloat?
    /// Seçilen sayfa boyutu (nil: zaman aralığı süzgecinden) ve şimdiden kaç sayfa geride olunduğu.
    @State private var pageSize: TimeInterval?
    @State private var pageOffset = 0
    /// Toplamlar bayt yerine saniyedeki hız olarak gösterilsin mi (⌥ basılıyken de)?
    @State private var showRates = false
    /// Üzerine gelinen çubuğun yatay konumu (o dilimin toplamı gösterilir).
    @State private var hoverX: CGFloat?
    static let chartBuckets = 90

    static let pageSizes: [TimeInterval] = [60, 300, 900, 3_600, 6 * 3_600, 24 * 3_600, 7 * 24 * 3_600, 30 * 24 * 3_600, 90 * 24 * 3_600, 365 * 24 * 3_600]
    /// Saatlik geçmiş bir yıl tutar.
    private var maximumWindow: TimeInterval { Double(model.trafficHours.capacity) * 3_600 }

    /// Pencere: seçilen sayfa boyutu ya da zaman aralığı (30 güne kadar).
    private var window: TimeInterval {
        min(pageSize ?? settings.monitorTimeRange.seconds ?? maximumWindow, maximumWindow)
    }

    /// Pencerenin bitişi: şimdi ya da `pageOffset` sayfa geride.
    private func windowEnd(now: Date = Date()) -> Date { now.addingTimeInterval(-Double(pageOffset) * window) }

    /// Saniyelik geçmiş yalnızca son dakikaları tutar; daha eskisi ya da uzun pencereler dakikalık geçmişten çizilir.
    private var history: TrafficHistory {
        let reach = Date().timeIntervalSince(windowEnd()) + window
        if reach <= Double(model.traffic.capacity) { return model.traffic }
        // Dakikalık geçmiş 30 günü kapsar; daha uzun ya da eski sayfalar saatlikten çizilir.
        return reach <= Double(model.trafficMinutes.capacity) * 60 && window <= 7 * 24 * 3_600 ? model.trafficMinutes : model.trafficHours
    }

    /// Seçili dilimin (yoksa görünen sayfanın) gönderilen ve alınan toplamı.
    private var visibleTotals: (sent: Int64, received: Int64, seconds: TimeInterval) {
        let end = windowEnd(), start = end.addingTimeInterval(-window)
        let range = model.monitorChartRange ?? start...end
        var sent: Int64 = 0, received: Int64 = 0
        for sample in history.samples where range.contains(sample.date) {
            sent += sample.bytesOut
            received += sample.bytesIn
        }
        return (sent, received, max(1, range.upperBound.timeIntervalSince(range.lowerBound)))
    }

    /// Seçili dilime odaklanır: sayfa boyutu dilimin süresi olur ve dilim görünür.
    private func focusOnRange() {
        guard let range = model.monitorChartRange else { return }
        let length = max(60, range.upperBound.timeIntervalSince(range.lowerBound))
        pageSize = min(maximumWindow, length * 1.2)
        pageOffset = max(0, Int(Date().timeIntervalSince(range.upperBound) / (length * 1.2)))
    }

    private func zoom(_ factor: Double) {
        let current = window
        pageSize = min(maximumWindow, max(60, current * factor))
        pageOffset = 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                RatePill(rate: model.currentRates.outbound, outbound: true, packets: model.currentPacketRates.outbound).frame(maxWidth: 260)
                RatePill(rate: model.currentRates.inbound, outbound: false, packets: model.currentPacketRates.inbound).frame(maxWidth: 260)
                Spacer()
                if let range = model.monitorChartRange {
                    Chip(text: settings.t(.chartRangeSelected, settings.date(range.lowerBound), settings.time(range.upperBound)), systemImage: "selection.pin.in.out", tint: Theme.outbound)
                    Button {
                        model.monitorChartRange = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(settings.t(.chartClearRange))
                    Button(settings.t(.chartFocusRange)) { focusOnRange() }
                        .controlSize(.small)
                }
                // Sayfalama: geri / ileri (⌘ ile en başa ya da şimdiye), yakınlaştır / uzaklaştır, sayfa boyutu, şimdi.
                ControlGroup {
                    Button { pageOffset = NSEvent.modifierFlags.contains(.command) ? max(0, Int(maximumWindow / window) - 1) : pageOffset + 1 } label: {
                        Image(systemName: "chevron.left")
                    }
                    .help(settings.t(.chartBack)).accessibilityLabel(settings.t(.chartBack))
                    .disabled(Double(pageOffset + 1) * window >= maximumWindow)
                    Button { pageOffset = NSEvent.modifierFlags.contains(.command) ? 0 : max(0, pageOffset - 1) } label: {
                        Image(systemName: "chevron.right")
                    }
                    .help(settings.t(.chartForward)).accessibilityLabel(settings.t(.chartForward))
                    .disabled(pageOffset == 0)
                }
                .fixedSize()
                ControlGroup {
                    Button { zoom(0.5) } label: { Image(systemName: "plus.magnifyingglass") }
                        .help(settings.t(.chartZoomIn)).accessibilityLabel(settings.t(.chartZoomIn))
                        .disabled(window <= 60)
                    Button { zoom(2) } label: { Image(systemName: "minus.magnifyingglass") }
                        .help(settings.t(.chartZoomOut)).accessibilityLabel(settings.t(.chartZoomOut))
                        .disabled(window >= maximumWindow)
                }
                .fixedSize()
                Menu(pageSize.map(model.durationTitle) ?? settings.t(settings.monitorTimeRange.titleKey)) {
                    Button(settings.t(.chartPageFromRange)) { pageSize = nil; pageOffset = 0 }
                    Divider()
                    ForEach(Self.pageSizes, id: \.self) { size in
                        Button(model.durationTitle(size)) { pageSize = size; pageOffset = 0 }
                    }
                }
                .fixedSize()
                Button(settings.t(.chartNow)) { pageOffset = 0 }
                    .disabled(pageOffset == 0)
            }
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    TrafficGraphView(history: history, window: window, buckets: Self.chartBuckets, colored: settings.monitorColoredGraph, end: pageOffset == 0 ? nil : windowEnd())
                    if let hoverX, dragStart == nil {
                        hoverLabel(x: hoverX, width: proxy.size.width)
                    }
                    // Ret süzgeci açıkken her çubuğun üstünde o dilimdeki ret sayısı.
                    if model.monitorFilters.contains(.denied) || model.monitorFilters.contains(.shadowDenied) {
                        DeniedTicks(counts: deniedCounts(buckets: 90), width: proxy.size.width)
                            .allowsHitTesting(false)
                    }
                    if let start = dragStart, let end = dragEnd {
                        Rectangle()
                            .fill(Theme.outbound.opacity(0.18))
                            .overlay(Rectangle().strokeBorder(Theme.outbound.opacity(0.6)))
                            .frame(width: abs(end - start), height: proxy.size.height)
                            .offset(x: min(start, end))
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): hoverX = point.x
                    case .ended: hoverX = nil
                    }
                }
                // Sürükleyerek zaman dilimi seçilir; liste, harita ve günlük bu dilime göre süzülür.
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            dragStart = value.startLocation.x
                            dragEnd = value.location.x
                        }
                        .onEnded { value in
                            let width = max(1, proxy.size.width)
                            let end = windowEnd()
                            func date(_ x: CGFloat) -> Date { end.addingTimeInterval(-window + window * Double(min(max(x, 0), width) / width)) }
                            let a = date(value.startLocation.x), b = date(value.location.x)
                            model.monitorChartRange = min(a, b)...max(a, b)
                            dragStart = nil
                            dragEnd = nil
                        }
                )
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 12) {
                let totals = visibleTotals
                let rates = showRates || NSEvent.modifierFlags.contains(.option)
                Label(rates ? settings.rate(Double(totals.sent) / totals.seconds) : settings.bytes(totals.sent), systemImage: "arrow.up")
                    .foregroundStyle(Theme.outbound)
                Label(rates ? settings.rate(Double(totals.received) / totals.seconds) : settings.bytes(totals.received), systemImage: "arrow.down")
                    .foregroundStyle(Theme.inbound)
                Text(settings.t(model.monitorChartRange == nil ? .chartTotalsPage : .chartTotalsSelection)).foregroundStyle(.secondary)
                Toggle(settings.t(.chartShowRates), isOn: $showRates).toggleStyle(.checkbox)
                Spacer()
                Text(settings.t(.chartDragHint)).foregroundStyle(.secondary)
            }
            .font(.caption.monospacedDigit())
        }
        .padding(16)
    }
}

extension ChartMonitorView {
    /// Üzerine gelinen çubuk: dilimin başlangıcı, gönderilen ve alınan.
    @ViewBuilder
    func hoverLabel(x: CGFloat, width: CGFloat) -> some View {
        let samples = history.buckets(count: Self.chartBuckets, window: window, now: windowEnd())
        let index = min(samples.count - 1, max(0, Int(x / max(1, width) * CGFloat(samples.count))))
        if samples.indices.contains(index) {
            let sample = samples[index]
            let step = width / CGFloat(samples.count)
            VStack(alignment: .leading, spacing: 2) {
                Text(settings.time(sample.date)).font(.caption2).foregroundStyle(.secondary)
                Label(settings.bytes(sample.bytesOut), systemImage: "arrow.up").foregroundStyle(Theme.outbound)
                Label(settings.bytes(sample.bytesIn), systemImage: "arrow.down").foregroundStyle(Theme.inbound)
            }
            .font(.caption.monospacedDigit())
            .padding(6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            .offset(x: min(max(0, CGFloat(index) * step + step), width - 120), y: 8)
            .allowsHitTesting(false)
            Rectangle().fill(Color.primary.opacity(0.25)).frame(width: 1).offset(x: CGFloat(index) * step + step / 2).allowsHitTesting(false)
        }
    }

    /// Görünen sayfanın dilimlerindeki ret sayıları (izleyicinin süzgeçleri uygulanmış bağlantılardan).
    func deniedCounts(buckets: Int) -> [Int] {
        let end = windowEnd(), length = window / Double(buckets)
        var counts = [Int](repeating: 0, count: buckets)
        for record in model.groupedConnections where record.outcome == .denied || record.shadowOutcome == .denied {
            let offset = record.startedAt.timeIntervalSince(end) + window
            guard offset >= 0, offset <= window else { continue }
            counts[min(buckets - 1, Int(offset / length))] += 1
        }
        return counts
    }
}

/// Grafik çubuklarının üstünde ret sayısı işaretleri.
struct DeniedTicks: View {
    let counts: [Int]
    let width: CGFloat

    var body: some View {
        let step = width / CGFloat(max(1, counts.count))
        ZStack(alignment: .topLeading) {
            ForEach(Array(counts.enumerated()), id: \.offset) { index, count in
                if count > 0 {
                    Text(String(count))
                        .font(.system(size: 8, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 2)
                        .background(Theme.deny, in: Capsule())
                        .offset(x: CGFloat(index) * step, y: 2)
                }
            }
        }
    }
}

/// Bağlantı günlüğü: görünen bağlantılar (süzgeçler, seçili grup ve grafik dilimi uygulanmış) zamana göre, en yeni üstte;
/// her satırda saat, yön, süreç, karşı uç, trafik ve sonuç rengi. Satır menüsünden kural ve kopyalama.
struct ConnectionLogView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    /// Seçilen satır izleyicinin denetleyicisinde gösterilir.
    var selection: Binding<ConnectionRecord.ID?> = .constant(nil)

    /// Gösterilen satır sayısı; listenin sonuna gelince eski satırlar 500'er eklenir.
    @State private var limit = 500

    var body: some View {
        let all = model.groupedConnections
        let shown = Array(all.prefix(limit))
        let days = ConnectionLogDays.group(shown, newestAtBottom: settings.logNewestAtBottom)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(header(all)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Toggle(settings.t(.logNewestAtBottomLabel), isOn: Binding(get: { settings.logNewestAtBottom }, set: { settings.logNewestAtBottom = $0 }))
                    .toggleStyle(.checkbox)
                    .font(.caption)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            ScrollViewReader { proxy in
                List(selection: selection) {
                    if settings.logNewestAtBottom, shown.count < all.count { loadOlder(all.count) }
                    ForEach(days, id: \.day) { group in
                        Section(settings.day(group.day)) {
                            ForEach(group.records) { record in
                                line(record).id(record.id).tag(record.id)
                                    .listRowInsets(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
                                    .contextMenu { menu(record) }
                            }
                        }
                    }
                    if !settings.logNewestAtBottom, shown.count < all.count { loadOlder(all.count) }
                }
                .listStyle(.plain)
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        let newest = settings.logNewestAtBottom ? days.last?.records.last : days.first?.records.first
                        if let newest { withAnimation { proxy.scrollTo(newest.id, anchor: settings.logNewestAtBottom ? .bottom : .top) } }
                    } label: {
                        Label(settings.t(.logJumpToNow), systemImage: settings.logNewestAtBottom ? "arrow.down.to.line" : "arrow.up.to.line")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .padding(10)
                }
            }
        }
        .accessibilityIdentifier("paravan.monitor.log")
    }

    /// Eski satırları yükleyen satır: görünür olunca kendiliğinden yükler, tıklanabilir de.
    private func loadOlder(_ total: Int) -> some View {
        Button(settings.t(.logLoadOlder, total - limit)) { limit += 500 }
            .buttonStyle(.link)
            .font(.caption)
            .frame(maxWidth: .infinity)
            .onAppear { limit += 500 }
    }

    /// Başlık: kaç satır, hangi zaman aralığı, kaç ret ve etkin süzgeçler.
    private func header(_ records: [ConnectionRecord]) -> String {
        guard let newest = records.map(\.startedAt).max(), let oldest = records.map(\.startedAt).min() else {
            return settings.t(.logHeader, settings.integer(0))
        }
        let denied = records.filter { $0.outcome == .denied || $0.shadowOutcome == .denied }.count
        var text = settings.t(.logHeaderDetail, settings.integer(records.count), settings.date(oldest), settings.date(newest), settings.integer(denied))
        if model.hasMonitorFilters || !model.monitorSearchText.isEmpty || model.monitorSelectedGroupKey != nil {
            text += " · " + settings.t(.logFiltered)
        }
        return text
    }

    /// Satırın düz metni (Satırı Kopyala).
    private func plainLine(_ record: ConnectionRecord) -> String {
        let outcome = record.outcome == .denied ? settings.t(.stateDenied) : record.shadowOutcome == .denied ? settings.t(.stateShadowDenied) : settings.t(record.isOpen ? .stateOpen : .stateClosed)
        return [
            settings.date(record.startedAt), record.direction == .incoming ? "←" : "→", model.processName(record.process),
            record.remoteDisplay + (record.remotePort.map { ":\($0)" } ?? ""), record.ipProtocol.shortName,
            "↑" + settings.bytes(record.bytesOut), "↓" + settings.bytes(record.bytesIn), outcome,
        ].joined(separator: "  ")
    }

    private func line(_ record: ConnectionRecord) -> some View {
        let denied = record.outcome == .denied || record.shadowOutcome == .denied
        let tint: Color = denied ? Theme.deny : record.direction == .incoming ? Theme.inbound : Theme.allow
        return HStack(spacing: 8) {
            Text(settings.time(record.startedAt)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
            Image(systemName: record.direction == .incoming ? "arrow.down.left" : "arrow.up.right")
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)
                .accessibilityLabel(settings.t(record.direction == .incoming ? .directionIncoming : .directionOutgoing))
            Text(model.processName(record.process)).font(.caption.weight(.medium)).lineLimit(1).frame(width: 140, alignment: .leading)
            Text(record.remoteDisplay + (record.remotePort.map { ":\($0)" } ?? ""))
                .font(.caption)
                .foregroundStyle(denied ? Theme.deny : .primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            Text(settings.bytes(record.bytesOut)).font(.caption2.monospacedDigit()).foregroundStyle(Theme.outbound)
            Text(settings.bytes(record.bytesIn)).font(.caption2.monospacedDigit()).foregroundStyle(Theme.inbound)
        }
    }

    @ViewBuilder
    private func menu(_ record: ConnectionRecord) -> some View {
        Menu(settings.t(.ruleAllow)) {
            Button(settings.t(.lifetimeForever)) { model.createRule(from: record, action: .allow, scope: record.remoteHost == nil ? .address : .domain) }
            Button(settings.t(.lifetimeFiveMinutes)) { model.allowForFiveMinutes(record) }
            Button(settings.t(.lifetimeUntilQuit)) { model.createRule(from: record, action: .allow, scope: .domain, lifetime: .untilQuit) }
        }
        Menu(settings.t(.ruleDeny)) {
            Button(settings.t(.lifetimeForever)) { model.createRule(from: record, action: .deny, scope: record.remoteHost == nil ? .address : .domain) }
            Button(settings.t(.ccDenyFiveMinutes)) { model.denyForFiveMinutes(record.process) }
            Button(settings.t(.lifetimeUntilQuit)) { model.createRule(from: record, action: .deny, scope: .domain, lifetime: .untilQuit) }
        }
        Divider()
        Button(settings.t(.ccShowRules)) { model.showRules(for: record) }
        Button(settings.t(.monitorFocusProcess)) { model.selectProcess(record.process) }
        Divider()
        Button(settings.t(.logCopyLine)) { model.copyToPasteboard(plainLine(record)) }
        Button(settings.t(.monitorCopyProcessName)) { model.copyToPasteboard(record.process.displayName) }
        if let host = record.remoteHost { Button(settings.t(.monitorCopyHostname)) { model.copyToPasteboard(host) } }
        Button(settings.t(.ccCopyAddress)) { model.copyToPasteboard(record.remoteAddress) }
    }
}

/// Günlük satırlarının günlere bölünmesi (görünümden ayrı: test edilebilir).
enum ConnectionLogDays {
    static func group(_ records: [ConnectionRecord], newestAtBottom: Bool, calendar: Calendar = .current) -> [(day: Date, records: [ConnectionRecord])] {
        let sorted = records.sorted { newestAtBottom ? $0.startedAt < $1.startedAt : $0.startedAt > $1.startedAt }
        var result: [(day: Date, records: [ConnectionRecord])] = []
        for record in sorted {
            let day = calendar.startOfDay(for: record.startedAt)
            if result.last?.day == day {
                result[result.count - 1].records.append(record)
            } else {
                result.append((day, [record]))
            }
        }
        return result
    }
}

/// Haritanın kendisi: hatlar, işaretler, kümeler ve ışık noktaları. `Equatable`: yalnızca görünür bir şey değişince
/// (düğüm kümesi, etkinlik, ret, seçim, boyut kademesi, yakınlık, süzgeç) yeniden kurulur, her saniye değil. MapKit her
/// kuruluşta bütün hat katmanlarını yeniden ürettiğinden işlemci kullanımını bu ayrım belirler.
private struct MapLayer: View, Equatable {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let nodes: [MapMonitorView.Node]
    let home: CLLocationCoordinate2D
    let filterKeys: Set<String>
    @Binding var position: MapCameraPosition
    @Binding var span: Double
    @Binding var selectedNode: String?

    static func == (lhs: MapLayer, rhs: MapLayer) -> Bool { lhs.signature == rhs.signature }

    /// Yeniden kurulmayı tetikleyen durumun özeti.
    var signature: [String] {
        let peak = max(1, nodes.map(\.bytes).max() ?? 1)
        var parts = nodes.map { node in
            "\(node.id)|\(node.active)|\(node.incoming)|\(node.recent)|\(node.denied > 0 && node.denied == node.connections)|\(Self.sizeLevel(node.bytes, peak: peak))"
        }
        parts.append("sel:" + (selectedNode ?? ""))
        parts.append("span:\(Int(log2(max(1, span)) * 2))")
        parts.append("home:\(home.latitude),\(home.longitude)")
        parts.append("filter:" + filterKeys.sorted().joined(separator: ","))
        return parts
    }

    /// İşaret boyutu 7 kademede (0…6): küçük trafik değişimleri haritayı yeniden kurmaz.
    static func sizeLevel(_ bytes: Int64, peak: Int64) -> Int {
        Int((CGFloat(Double(bytes) / Double(peak)).squareRoot() * 6).rounded())
    }

    static func size(level: Int) -> CGFloat { 18 + 18 * CGFloat(level) / 6 }

    var body: some View {
        let peak = max(1, nodes.map(\.bytes).max() ?? 1)
        let hasActive = nodes.contains(where: \.active)
        // Kavisler bir kez hesaplanır; hatlar, ışık noktaları ve tıklama sınaması aynı noktaları kullanır.
        let arcs = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, MapMonitorView.arc(from: home, to: $0.coordinate)) })
        MapReader { proxy in
            ZStack {
            Map(position: $position) {
                ForEach(nodes) { node in
                    let tint = node.incoming ? Theme.inbound : Theme.outbound
                    let isSelected = selectedNode == node.id
                    // Bir yer seçiliyken öteki hatlar soluklaşır, seçili hat kalınlaşır.
                    let dimmed = selectedNode != nil && !isSelected
                    // Hat rengi: açık bağlantı yönün rengi, yalnızca reddedilenler kırmızı, etkin olmayanlar gri.
                    let color: Color = node.active ? tint : (node.denied > 0 && node.denied == node.connections ? Theme.deny : .gray)
                    MapPolyline(coordinates: arcs[node.id] ?? [])
                        .stroke(
                            isSelected ? Color.white : color.opacity(dimmed ? 0.15 : node.active ? 0.95 : 0.55),
                            style: StrokeStyle(lineWidth: isSelected ? 4 : node.active ? 2.5 : 1.2, lineCap: .round)
                        )
                }
                // İşaretler: uzaklaştırınca yakın yerler sayaçlı tek kümede; seçili yer her zaman tek başına görünür.
                let clusters = MapClustering.clusters(
                    nodes.filter { $0.id != selectedNode }.map { MapClustering.Point(id: $0.id, latitude: $0.location.coordinate.latitude, longitude: $0.location.coordinate.longitude) },
                    span: span
                )
                ForEach(clusters, id: \.ids) { cluster in
                    if cluster.ids.count > 1 {
                        let members = nodes.filter { cluster.ids.contains($0.id) }
                        Annotation(settings.t(.mapClusterTitle, cluster.ids.count), coordinate: CLLocationCoordinate2D(latitude: cluster.latitude, longitude: cluster.longitude)) {
                            ClusterMarker(count: cluster.ids.count, active: members.contains(where: \.active), denied: members.contains { $0.denied > 0 })
                                .onTapGesture { zoom(to: cluster) }
                                .accessibilityLabel(settings.t(.mapClusterTitle, cluster.ids.count))
                                .accessibilityAddTraits(.isButton)
                        }
                    } else if let node = nodes.first(where: { $0.id == cluster.ids.first }) {
                        marker(node, peak: peak)
                    }
                }
                if let selected = selectedNode, let node = nodes.first(where: { $0.id == selected }) {
                    marker(node, peak: peak)
                }
                Annotation(settings.t(.mapMyLocation), coordinate: home) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(7)
                        .background(Color.white.opacity(0.95), in: Circle())
                        .foregroundStyle(.black)
                        .shadow(radius: 3)
                        .accessibilityLabel(settings.t(.mapMyLocation))
                }
            }
            .onMapCameraChange(frequency: .onEnd) { context in span = context.region.span.longitudeDelta }
            .mapStyle(.hybrid(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
            .mapControls {
                MapZoomStepper()
                MapCompass()
            }
            // Hatlar (MapPolyline) kendi başına tıklanamaz: tıklanan nokta ekranda en yakın hatta ya da düğüme eşlenir.
            .onTapGesture(coordinateSpace: .local) { point in
                let routes = nodes.compactMap { node -> MapMonitorView.Route? in
                    let points = (arcs[node.id] ?? []).compactMap { proxy.convert($0, to: .local) }
                    guard let marker = proxy.convert(node.coordinate, to: .local), points.count > 1 else { return nil }
                    return MapMonitorView.Route(id: node.id, points: points, marker: marker, radius: Self.size(level: Self.sizeLevel(node.bytes, peak: peak)) / 2)
                }
                selectedNode = MapMonitorView.hitTest(point, routes: routes)
            }
            // Hat boyunca akan ışık noktaları: haritanın kardeşi olarak küçük, konumlandırılmış daireler. Tam pencere
            // boyunda bir Canvas her karede yeniden rasterize ediliyor ve haritayı yerleşime zorluyordu; küçük
            // katmanlar yalnızca kendileri kımıldar. Açık bağlantı yokken durur.
            TimelineView(.animation(minimumInterval: 1 / 10, paused: !hasActive)) { frame in
                ZStack {
                    ForEach(pulses(arcs: arcs, date: frame.date)) { pulse in
                        if let point = proxy.convert(pulse.coordinate, to: .local) {
                            Circle()
                                .fill(pulse.incoming ? Theme.inbound : Theme.outbound)
                                .frame(width: 7, height: 7)
                                .shadow(color: (pulse.incoming ? Theme.inbound : Theme.outbound).opacity(0.9), radius: 3)
                                .position(point)
                        }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            }
        }
    }

    @MapContentBuilder
    private func marker(_ node: MapMonitorView.Node, peak: Int64) -> some MapContent {
        let isSelected = selectedNode == node.id
        let dimmed = selectedNode != nil && !isSelected
        Annotation(model.mapTitle(node.location), coordinate: node.coordinate) {
            NodeMarker(node: node, size: Self.size(level: Self.sizeLevel(node.bytes, peak: peak)), selected: isSelected)
                .opacity(dimmed ? 0.55 : 1)
                .overlay {
                    if filterKeys.contains(node.id) { Circle().strokeBorder(Color.accentColor, lineWidth: 3) }
                }
                .onTapGesture {
                    // ⌘ ile tıklama yeri listenin süzgecine ekler ya da çıkarır.
                    if NSEvent.modifierFlags.contains(.command) {
                        if model.mapFilterKeys.contains(node.id) { model.mapFilterKeys.remove(node.id) } else { model.mapFilterKeys.insert(node.id) }
                    } else {
                        selectedNode = isSelected ? nil : node.id
                    }
                }
                .accessibilityLabel(model.mapTitle(node.location))
                .accessibilityAddTraits(.isButton)
        }
    }

    /// Kümeye tıklanınca harita üyelerini kapsayacak biçimde yakınlaşır.
    private func zoom(to cluster: MapClustering.Cluster) {
        let latitudeDelta = max(4, (cluster.maxLatitude - cluster.minLatitude) * 1.6)
        let longitudeDelta = max(4, min(MapClustering.minimumSpan * 0.9, (cluster.maxLongitude - cluster.minLongitude) * 1.6))
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (cluster.minLatitude + cluster.maxLatitude) / 2, longitude: (cluster.minLongitude + cluster.maxLongitude) / 2),
            span: MKCoordinateSpan(latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta)
        )
        withAnimation(.easeInOut(duration: 0.6)) { position = .region(region) }
    }

    private func pulses(arcs: [String: [CLLocationCoordinate2D]], date: Date) -> [MapMonitorView.Pulse] {
        let time = date.timeIntervalSinceReferenceDate
        return nodes.lazy.filter(\.active).prefix(MapMonitorView.maxPulses).compactMap { node in
            guard let points = arcs[node.id], points.count > 1 else { return nil }
            let offset = Double(abs(node.id.hashValue % 1000)) / 1000
            let phase = ((time / MapMonitorView.pulsePeriod) + offset).truncatingRemainder(dividingBy: 1)
            let index = Int(phase * Double(points.count - 1))
            let point = node.incoming ? points[points.count - 1 - index] : points[index]
            return MapMonitorView.Pulse(id: "pulse-" + node.id, coordinate: point, incoming: node.incoming)
        }
    }
}

/// Seçili yerin ayrıntısı: oraya bağlanan uygulamalar ve her birinin sunucuları (yön, protokol ve bağlantı noktası,
/// durum, trafik). Satırlardan kural oluşturulabilir.
struct MapRouteDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let node: MapMonitorView.Node
    let close: () -> Void

    /// Aynı süreç, sunucu, bağlantı noktası ve yöndeki bağlantılar tek satırda toplanır.
    struct Line: Identifiable {
        let id: String
        var sample: ConnectionRecord
        var count = 0
        var bytesIn: Int64 = 0
        var bytesOut: Int64 = 0
        var open = false
        var denied = false
        var shadowDenied = false
    }

    struct App: Identifiable {
        let id: String
        let process: ProcessIdentity
        var lines: [Line]
        var bytes: Int64 { lines.reduce(0) { $0 + $1.bytesIn + $1.bytesOut } }
    }

    var body: some View {
        let apps = Self.apps(for: model.visibleConnections.filter { model.mapLocation(for: $0.remoteAddress)?.key == node.id })
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.t(.mapRouteTitle, Countries.flag(node.location.country) + " " + model.mapTitle(node.location)))
                        .font(.headline)
                        .lineLimit(2)
                    Text(settings.t(.mapRouteSummary, apps.count, node.connections, settings.bytes(node.bytes)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(settings.t(.mapSetMyLocationHere)) {
                        settings.mapManualLocation = [node.location.coordinate.latitude, node.location.coordinate.longitude]
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
                Spacer(minLength: 6)
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help(settings.t(.mapRouteClose))
                .accessibilityLabel(settings.t(.mapRouteClose))
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(apps) { app in
                        appSection(app)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 340)
        .frame(maxHeight: 460)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(radius: 8)
        .accessibilityIdentifier("paravan.monitor.map.route")
    }

    private func appSection(_ app: App) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProcessIcon(process: app.process, size: 22)
                Text(model.processName(app.process)).font(.callout.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(settings.bytes(app.bytes)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .contextMenu {
                if let record = app.lines.first?.sample {
                    Button(settings.t(.monitorAllowProcess)) { model.createRule(from: record, action: .allow, scope: .any) }
                    Button(settings.t(.monitorDenyProcess)) { model.createRule(from: record, action: .deny, scope: .any) }
                    if !app.process.path.isEmpty {
                        Divider()
                        Button(settings.t(.buttonShowInFinder)) { model.revealProcess(app.process) }
                    }
                }
            }
            ForEach(app.lines) { line in
                lineRow(line)
            }
        }
    }

    private func lineRow(_ line: Line) -> some View {
        let record = line.sample
        return HStack(spacing: 6) {
            Circle()
                .fill(line.denied ? Theme.deny : line.shadowDenied ? Theme.shadow : line.open ? Theme.allow : Theme.allow.opacity(0.35))
                .frame(width: 7, height: 7)
                .accessibilityLabel(settings.t(line.denied ? .stateDenied : line.shadowDenied ? .stateShadowDenied : line.open ? .stateOpen : .stateClosed))
            Image(systemName: record.direction == .incoming ? "arrow.down.left" : "arrow.up.right")
                .font(.caption2.weight(.bold))
                .foregroundStyle(record.direction == .incoming ? Theme.inbound : Theme.outbound)
                .accessibilityLabel(settings.t(record.direction == .incoming ? .directionIncoming : .directionOutgoing))
            VStack(alignment: .leading, spacing: 1) {
                Text(record.remoteDisplay).font(.caption).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                HStack(spacing: 4) {
                    Text(record.ipProtocol.shortName + (record.remotePort.map { " " + String($0) } ?? ""))
                    if record.remoteHost != nil { Text(record.remoteAddress) }
                    if line.count > 1 { Text(settings.t(.mapRouteRepeat, line.count)) }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(settings.bytes(line.bytesOut)).foregroundStyle(Theme.outbound)
                Text(settings.bytes(line.bytesIn)).foregroundStyle(Theme.inbound)
            }
            .font(.caption2.monospacedDigit())
        }
        .padding(.leading, 30)
        .contextMenu {
            Menu(settings.t(.ruleAllow)) { scopeButtons(record, .allow) }
            Menu(settings.t(.ruleDeny)) { scopeButtons(record, .deny) }
        }
    }

    @ViewBuilder
    private func scopeButtons(_ record: ConnectionRecord, _ action: RuleAction) -> some View {
        Button(settings.t(.remoteDomain, record.domain)) { model.createRule(from: record, action: action, scope: .domain) }
        if let host = record.remoteHost {
            Button(settings.t(.remoteHost, host)) { model.createRule(from: record, action: action, scope: .host) }
        }
        Button(settings.t(.remoteAddress, record.remoteAddress)) { model.createRule(from: record, action: action, scope: .address) }
    }

    /// Kayıtlar süreçlere, süreç içinde sunucu + bağlantı noktası + yöne göre toplanır; en çok trafik yapan önce.
    static func apps(for records: [ConnectionRecord]) -> [App] {
        var apps: [String: App] = [:]
        for record in records {
            let appKey = record.process.matchKey
            var app = apps[appKey] ?? App(id: appKey, process: record.process, lines: [])
            let lineKey = record.remoteDisplay + "|" + (record.remotePort.map(String.init) ?? "") + "|" + record.direction.rawValue + "|" + record.ipProtocol.shortName
            var index = app.lines.firstIndex { $0.id == lineKey }
            if index == nil {
                app.lines.append(Line(id: lineKey, sample: record))
                index = app.lines.count - 1
            }
            if let index {
                app.lines[index].count += 1
                app.lines[index].bytesIn += record.bytesIn
                app.lines[index].bytesOut += record.bytesOut
                if record.isOpen { app.lines[index].open = true }
                if record.outcome == .denied { app.lines[index].denied = true }
                if record.shadowOutcome == .denied, record.outcome != .denied { app.lines[index].shadowDenied = true }
                if record.startedAt > app.lines[index].sample.startedAt { app.lines[index].sample = record }
            }
            apps[appKey] = app
        }
        return apps.values
            .map { app in
                var app = app
                app.lines.sort { ($0.bytesIn + $0.bytesOut, $0.count) > ($1.bytesIn + $1.bytesOut, $1.count) }
                return app
            }
            .sorted { ($0.bytes, $0.lines.count) > ($1.bytes, $1.lines.count) }
    }
}

/// Küme işareti: kaç yerin toplandığını gösterir; açık bağlantı varsa parlar, reddedilen varsa kırmızı kenarlı.
struct ClusterMarker: View {
    let count: Int
    let active: Bool
    let denied: Bool

    var body: some View {
        Text(String(count))
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(.white)
            .frame(minWidth: 26, minHeight: 26)
            .padding(.horizontal, count > 9 ? 4 : 0)
            .background(Theme.outbound.opacity(active ? 0.95 : 0.6), in: Capsule())
            .overlay(Capsule().strokeBorder(denied ? Theme.deny : Color.white.opacity(0.85), lineWidth: 2))
            .shadow(color: Theme.outbound.opacity(active ? 0.8 : 0), radius: 6)
    }
}
