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
        // Düğümler saniyede bir yeniden hesaplanır; ışık noktaları yalnızca açık bağlantı varken akar (12 kare/sn).
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            let nodes = nodes(now: tick.date)
            let hasActive = nodes.contains(where: \.active)
            TimelineView(.animation(minimumInterval: 1 / 12, paused: !hasActive)) { frame in
                ZStack(alignment: .bottomLeading) {
                    map(nodes: nodes, home: home, pulses: pulses(nodes: nodes, home: home, date: frame.date))
                    legend(nodes: nodes)
                }
            }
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

    private func map(nodes: [Node], home: CLLocationCoordinate2D, pulses: [Pulse]) -> some View {
        let peak = max(1, nodes.map(\.bytes).max() ?? 1)
        return Map(position: $position, selection: $selectedNode) {
            ForEach(nodes) { node in
                let tint = node.incoming ? Theme.inbound : Theme.outbound
                MapPolyline(coordinates: Self.arc(from: home, to: node.coordinate))
                    .stroke(tint.opacity(node.active ? 0.95 : 0.4), style: StrokeStyle(lineWidth: node.active ? 2.5 : 1.2, lineCap: .round))
                Annotation(model.mapTitle(node.location), coordinate: node.coordinate) {
                    NodeMarker(node: node, size: size(for: node.bytes, peak: peak))
                        .accessibilityLabel(model.mapTitle(node.location))
                }
                .tag(node.id)
            }
            ForEach(pulses) { pulse in
                Annotation(coordinate: pulse.coordinate) {
                    Circle()
                        .fill(pulse.incoming ? Theme.inbound : Theme.outbound)
                        .frame(width: 7, height: 7)
                        .shadow(color: (pulse.incoming ? Theme.inbound : Theme.outbound).opacity(0.9), radius: 4)
                        .accessibilityHidden(true)
                } label: {
                    EmptyView()
                }
                .annotationTitles(.hidden)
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
        .mapStyle(.hybrid(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControls {
            MapZoomStepper()
            MapCompass()
        }
    }

    /// Görünen bağlantılar yere göre toplanır.
    private func nodes(now: Date) -> [Node] {
        var table: [String: Node] = [:]
        let recentCutoff = now.addingTimeInterval(-Self.recentWindow)
        for record in model.visibleConnections {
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
    private func pulses(nodes: [Node], home: CLLocationCoordinate2D, date: Date) -> [Pulse] {
        let time = date.timeIntervalSinceReferenceDate
        return nodes.lazy.filter(\.active).prefix(Self.maxPulses).map { node in
            let offset = Double(abs(node.id.hashValue % 1000)) / 1000
            let phase = ((time / Self.pulsePeriod) + offset).truncatingRemainder(dividingBy: 1)
            let points = Self.arc(from: home, to: node.coordinate)
            let index = Int(phase * Double(points.count - 1))
            let point = node.incoming ? points[points.count - 1 - index] : points[index]
            return Pulse(id: "pulse-" + node.id, coordinate: point, incoming: node.incoming)
        }
    }

    private func size(for bytes: Int64, peak: Int64) -> CGFloat {
        18 + 18 * CGFloat(Double(bytes) / Double(peak)).squareRoot()
    }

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
            if let selected = selectedNode, let node = nodes.first(where: { $0.id == selected }) {
                Text("\(Countries.flag(node.location.country)) \(model.mapTitle(node.location))").font(.caption)
                Text(settings.t(.mapNodeDetail, node.connections, settings.bytes(node.bytes), node.denied)).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(settings.t(cities ? .mapLegendHintCity : .mapLegendHint)).font(.caption2).foregroundStyle(.secondary)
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
    @State private var ripple = false

    var body: some View {
        ZStack {
            if node.recent {
                Circle()
                    .stroke((node.incoming ? Theme.inbound : Theme.outbound).opacity(ripple ? 0 : 0.8), lineWidth: 2)
                    .frame(width: size, height: size)
                    .scaleEffect(ripple ? 2.4 : 1)
                    .onAppear {
                        withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { ripple = true }
                    }
            }
            Circle()
                .fill(node.denied > 0 ? Theme.deny.opacity(0.9) : Color.white.opacity(0.92))
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(node.active ? Theme.allow : Color.clear, lineWidth: 2))
                .shadow(radius: 3)
            Text(Countries.flag(node.location.country)).font(.system(size: 11))
        }
        .accessibilityHidden(true)
    }
}

/// Büyük trafik grafiği: seçili zaman aralığının tamamı, saniye yerine aralığa uygun kovalarla.
struct ChartMonitorView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let window = settings.monitorTimeRange.seconds ?? 3600
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                RatePill(rate: model.currentRates.outbound, outbound: true).frame(maxWidth: 220)
                RatePill(rate: model.currentRates.inbound, outbound: false).frame(maxWidth: 220)
                Spacer()
                Text(settings.t(settings.monitorTimeRange.titleKey)).font(.callout).foregroundStyle(.secondary)
            }
            TrafficGraphView(history: model.traffic, window: min(window, Double(model.traffic.capacity)), buckets: 90, colored: settings.monitorColoredGraph)
                .frame(maxHeight: .infinity)
            Text(settings.t(.chartHistoryNote, Int(Double(model.traffic.capacity) / 60)))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }
}
